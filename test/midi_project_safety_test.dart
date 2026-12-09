import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/audio_project_persistence.dart';
import 'package:mixroom/helpers/general_midi_bank.dart';
import 'package:mixroom/helpers/midi_performance_import.dart';
import 'package:mixroom/helpers/midi_project_safety.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

const _archive = MidiPerformanceImport.projectKey;
const _revision = MidiProjectSafety.revisionKey;
const _alias = MidiProjectSafety.sourceClipKey;
const _futureArchive = [
  {
    'version': 150,
    'events': [
      {'futureController': 86},
    ],
  },
];

class _TemporaryPaths extends PathProviderPlatform {
  _TemporaryPaths(this.root);
  final Directory root;

  @override
  Future<String?> getTemporaryPath() async => root.path;

  @override
  Future<String?> getApplicationDocumentsPath() async => root.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory library;
  late Directory project;
  late File primary;
  late PathProviderPlatform originalPaths;
  final persistence = JsonAudioProjectPersistence();
  const original = {
    'projectId': 'source-project',
    'name': 'Future performance',
    _archive: _futureArchive,
    _revision: 3,
    'tracks': [
      {
        'clipId': 'clip-stable',
        'clipKind': 'midi',
        _alias: 'source-stable',
        'midiNotes': [
          {'id': 'note-stable', 'pitch': 67},
        ],
      },
    ],
  };

  setUp(() async {
    library = await Directory.systemTemp.createTemp('midi-project-safety-');
    originalPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TemporaryPaths(library);
    ProjectManager.setRootDirectoryForTesting(library);
    project = await Directory(p.join(library.path, 'Source')).create();
    primary = await File(p.join(project.path, 'project.json'))
        .writeAsString(jsonEncode(original));
  });

  tearDown(() async {
    ProjectManager.setRootDirectoryForTesting(null);
    PathProviderPlatform.instance = originalPaths;
    await library.delete(recursive: true);
  });

  test('local GM lanes and clips protect publication before and after recording', () async {
    final patch = ComposerGmPatch.palette.firstWhere((patch) => patch.name == 'Electric Piano');
    final row = {'instrumentId': patch.id, 'name': 'My keys'};
    final notes = [{'pitch': 60, 'velocity': 0.8}];
    final track = {'instrumentId': patch.id, 'midiNotes': notes};
    for (final entry in [{'rows': [row]}, {'tracks': [track]}]) {
      expect(MidiProjectSafety.protects(entry), isTrue);
    }
    final source = {'rows': [row], 'tracks': [track]};
    await primary.writeAsString(jsonEncode(source));
    await expectLater(ProjectBundle.exportMixroomBundle(
      projectDir: project, audioMode: BundleAudioMode.preserveAsIs,
    ), throwsStateError);
    final copy = Map<String, dynamic>.from(source);
    MidiProjectSafety.makeCompatibleCopy(copy);
    expect(MidiProjectSafety.protects(copy), isFalse);
    expect(copy['rows'].single['name'], 'My keys');
    expect(copy['tracks'].single['instrumentId'], 'sfz.vsco.upright_piano');
    expect(copy['tracks'].single['midiNotes'], notes);
    expect(row['instrumentId'], patch.id);
    expect(track['instrumentId'], patch.id);
  });

  test('keeps the winning revision across concurrent editor saves', () async {
    final first = {...original, 'tempoBpm': 123};
    final stale = {...original, 'tempoBpm': 111};
    final firstSave = persistence.saveProjectState(
      projectDir: project,
      projectState: first,
      mode: AudioProjectSaveMode.autosave,
    );
    final staleSave = persistence.saveProjectState(
      projectDir: project,
      projectState: stale,
      mode: AudioProjectSaveMode.checkpoint,
    );
    await Future.wait([firstSave, expectLater(staleSave, throwsStateError)]);
    final loaded = await persistence.loadProjectState(project);
    expect(loaded.projectState, first);
    expect(first[_revision], 4);
    expect(loaded.projectState[_archive], _futureArchive);
    await expectLater(
      ProjectManager.writeProjectJson(project, {...first}..remove(_archive)),
      throwsStateError,
    );
    expect(await ProjectManager.readProjectJson(project), first);
  });

  test('serializes real and aliased paths within one app process', () async {
    final alias = Platform.isWindows
        ? Directory(p.join(library.path, 'source'))
        : Directory(
            (await Link(p.join(library.path, 'Alias')).create(project.path))
                .path,
          );
    final entered = Completer<void>();
    final order = <String>[];
    final first = ProjectFileOperations.exclusiveWrite(project, () async {
      entered.complete();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      order.add('first committed');
    });
    await entered.future;
    await Future.wait([
      first,
      ProjectFileOperations.exclusiveWrite(alias, () async {
        order.add('second entered');
      }),
    ]);
    expect(order, ['first committed', 'second entered']);
  });

  test(
    'blocked commit keeps primary and permits retry from a recovery file',
    () async {
      final proposed = {...original, 'tempoBpm': 134};
      var checks = 0;
      final guarded = JsonAudioProjectPersistence(
        requireWrite: () {
          if (++checks == 3) throw StateError('permission revoked');
        },
      );
      await expectLater(
        guarded.saveProjectState(
          projectDir: project,
          projectState: proposed,
          mode: AudioProjectSaveMode.checkpoint,
        ),
        throwsStateError,
      );
      expect(await ProjectManager.readProjectJson(project), original);
      expect(proposed[_revision], 3);

      final stranded = File('${primary.path}.replace-backup-acceptance');
      await primary.rename(stranded.path);
      final recovered = await persistence.loadProjectState(project);
      expect(recovered.usedRecoveryBackup, isTrue);
      expect(recovered.projectState, original);
      await persistence.saveProjectState(
        projectDir: project,
        projectState: proposed,
        mode: AudioProjectSaveMode.checkpoint,
      );
      expect(proposed[_revision], 4);
      expect(
        (await persistence.loadProjectState(project)).projectState[_archive],
        _futureArchive,
      );
    },
  );

  test(
    'the last import can be undone without removing stale-save protection',
    () async {
      final afterUndo = {...original, _archive: null};
      await persistence.saveProjectState(
        projectDir: project,
        projectState: afterUndo,
        mode: AudioProjectSaveMode.autosave,
      );
      expect(afterUndo[_revision], 4);
      expect((await ProjectManager.readProjectJson(project))[_archive], isNull);
      await expectLater(
        persistence.saveProjectState(
          projectDir: project,
          projectState: {...original},
          mode: AudioProjectSaveMode.autosave,
        ),
        throwsStateError,
      );
    },
  );

  test(
    'portable and compatible bundles keep the canonical project independent',
    () async {
      Future<File> bundle(MidiProjectBundleMode mode) async => File(
        await ProjectBundle.exportMixroomBundle(
          projectDir: project,
          audioMode: BundleAudioMode.preserveAsIs,
          independent: true,
          midiMode: mode,
          outputDirectory: await library.createTemp('bundle-'),
        ),
      );
      await expectLater(
        ProjectBundle.exportMixroomBundle(
          projectDir: project,
          audioMode: BundleAudioMode.preserveAsIs,
          outputDirectory: library,
        ),
        throwsStateError,
      );
      final exact = await bundle(MidiProjectBundleMode.preserve);
      final compatible = await bundle(MidiProjectBundleMode.compatibleCopy);
      final copied = await ProjectBundleImport.importMixroomBundle(
        bundleFile: compatible,
        audioStrategy: ImportAudioStrategy.keepAsBundled,
      );
      final copy = await ProjectManager.readProjectJson(copied);
      expect(copy['projectId'], isNot('source-project'));
      expect(copy[_archive], isNull);
      expect(copy[_revision], isNull);
      final track = (copy['tracks'] as List).single as Map;
      expect(track[_alias], isNull);
      expect((track['midiNotes'] as List).single, {
        'id': 'note-stable',
        'pitch': 67,
      });
      expect(
        (await ProjectBundle.readCanonicalProjectJsonFromBundle(
          exact,
        ))![_archive],
        _futureArchive,
      );
      await expectLater(
        ProjectBundleImport.updateProjectFromMixroomBundle(
          projectDir: project,
          bundleFile: compatible,
          audioStrategy: ImportAudioStrategy.keepAsBundled,
        ),
        throwsStateError,
      );
      expect(await ProjectManager.readProjectJson(project), original);
    },
  );

  test('compresses the complete import undo above the ordinary byte cap', () {
    const limit = 256 * 1024;
    final command = <String, dynamic>{
      'type': 'compound',
      'atomicRedo': true,
      'actions': [
        {'type': 'testMidiPerformanceImport', 'entry': _futureArchive.single},
        {
          'type': 'clipPresenceAdd',
          'midiNotes': [
            for (var i = 0; i < 5000; i++)
              {
                'id': 'stable-note-$i',
                'pitch': 67,
                'startBeat': i / 4,
                'lengthBeats': .2,
              },
          ],
        },
      ],
    };
    final json = utf8.encode(jsonEncode(command));
    expect(json.length, greaterThan(limit));
    final packed = MidiImportUndoPayload.pack(command, json, byteLimit: limit)!;
    expect(utf8.encode(jsonEncode(packed)).length, lessThan(limit));
    expect(MidiImportUndoPayload.unpack(packed, byteLimit: limit), command);
    expect(
      MidiImportUndoPayload.unpack({...packed, 'data': '!'}, byteLimit: limit),
      isNull,
    );
    expect(
      MidiImportUndoPayload.unpack({
        ...packed,
        'data': base64Encode(gzip.encode(List.filled(8 * 1024 * 1024 + 1, 48))),
      }, byteLimit: limit),
      isNull,
    );
  });
}
