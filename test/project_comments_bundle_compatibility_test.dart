import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/project_comment_anchor_resolver.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:mixroom/models/project_comment_clip_source.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'support/cloud_bundle_fixture.dart';
import 'support/project_comments_fixture.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getTemporaryPath() async => '$root/tmp';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const root = String.fromEnvironment('PRO11_BUNDLE_COMPAT_ROOT');
  const stage = String.fromEnvironment('PRO11_BUNDLE_COMPAT_STAGE');
  test('current bundle compatibility $stage', () async {
    final paths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root);
    await Directory('$root/tmp').create(recursive: true);
    ProjectManager.setRootDirectoryForTesting(Directory('$root/library'));
    addTearDown(() {
      PathProviderPlatform.instance = paths;
      ProjectManager.setRootDirectoryForTesting(null);
    });
    if (stage == 'produce') {
      final tone = cloudToneWav();
      await File('$root/tone.wav').writeAsBytes(tone);
      for (final name in ['new', 'legacy']) {
        final directory = await ProjectManager.createNewProjectDir(name: name);
        final project = await ProjectManager.readProjectJson(directory);
        project['tracks'] = [
          {
            'clipType': 'audio',
            'fileName': 'tone.wav',
            'rowIndex': 0,
            'label': 'Music',
            if (name == 'new') 'clipId': 'tone',
            'offset': 0.0,
            'trimStartMs': 0,
            'trimEndMs': 50,
          },
          for (var i = 1; i <= 2; i++)
            {
              'clipType': 'midi',
              'rowIndex': i,
              'label': 'MIDI $i',
              'clipId': name == 'legacy' ? 'duplicate' : 'midi-$i',
              'midiNotes': [
                {
                  'pitch': 60,
                  'startBeat': 0,
                  'lengthBeats': 1,
                  'velocity': 0.5,
                },
              ],
            },
        ];
        if (name == 'new') {
          // Exercise old readers against the optional split metadata too. Their
          // original music reader/writer remains entirely unmodified.
          (project['tracks'] as List).first['commentSource'] =
              ProjectCommentClipSource(
                anchorId: 'tone-split-child',
                isMidi: false,
                ancestors: const [
                  ProjectCommentSourceSpan(
                    anchorId: 'tone',
                    start: 0,
                    end: 50000,
                    endInclusive: true,
                  ),
                ],
              ).toJson();
        }
        if (name == 'legacy') project['version'] = 1;
        await ProjectManager.writeProjectJson(directory, project);
        await File('${directory.path}/audio/tone.wav').writeAsBytes(tone);
        final tracks = jsonDecode(jsonEncode(project['tracks'])) as List;
        normalizeCommentClipIdentities(tracks, project['projectId'] as String);
        final clip = tracks.first['clipId'];
        final thread = ProjectCommentThread.fromJson({
          ...commentThreadJson(),
          'anchor': {
            'type': 'clip',
            'clipRef': clip,
            'sourcePosition': {'unit': 'microseconds', 'value': 10000},
          },
          'creationContext': {
            ...commentThread().creationContext.toJson(),
            'clipRef': clip,
          },
          'messages': [
            commentMessageJson(id: 'thread-1-root'),
            commentMessageJson(id: 'reply-1', text: 'English ↔ 한국어 🎵'),
          ],
        });
        final doc = ProjectCommentsDocument(
          documentId: commentDocumentId,
          threads: [thread],
        );
        await const ProjectCommentsStore().update(
          directory,
          (_) => ProjectCommentsState(
            document: doc,
            device: {
              'draftsByAuthor': {'private': 'unsent private text'},
            },
          ),
        );
        final before = await File('${directory.path}/project.json')
            .readAsBytes();
        final bundle = File(
          await ProjectBundle.exportMixroomBundle(
            projectDir: directory,
            audioMode: BundleAudioMode.preserveAsIs,
          ),
        );
        await bundle.copy('$root/$name-current.mixroom');
        expect(
          await File('${directory.path}/project.json').readAsBytes(),
          before,
        );
        final archive = ZipDecoder().decodeBytes(await bundle.readAsBytes());
        expect(archive.findFile('comments.json'), isNull);
        final metadata = jsonDecode(
          utf8.decode(archive.findFile('meta.json')!.content),
        );
        expect(metadata['bundleVersion'], 2);
        expect(metadata['projectComments']['schemaVersion'], 1);
        expect(jsonEncode(metadata), isNot(contains('unsent private text')));
        final control = Archive();
        for (final file in archive.files) {
          final bytes = file.name == 'meta.json'
              ? utf8.encode(jsonEncode({'bundleVersion': 2}))
              : file.content;
          control.addFile(ArchiveFile(file.name, bytes.length, bytes));
        }
        final comments = utf8.encode(jsonEncode(doc.toJson()));
        control.addFile(
          ArchiveFile('comments.json', comments.length, comments),
        );
        await File('$root/$name-sidecar.mixroom')
            .writeAsBytes(ZipEncoder().encode(control));
        await File('$root/$name-music.json')
            .writeAsBytes(archive.findFile('project.json')!.content);
        await File('$root/$name-source.json').writeAsBytes(before);
      }
    } else {
      expect(stage, 'verify');
      for (final name in ['new', 'legacy']) {
        final source = Directory('$root/library/$name');
        expect(
          await File('${source.path}/project.json').readAsBytes(),
          await File('$root/$name-source.json').readAsBytes(),
        );
        final current = await ProjectBundleImport.importMixroomBundle(
          bundleFile: File('$root/$name-current.mixroom'),
          audioStrategy: ImportAudioStrategy.keepAsBundled,
        );
        final state = (await const ProjectCommentsStore().load(current)).state!;
        expect(state.document.documentId, isNot(commentDocumentId));
        expect(
          state.document.threads.single.messages.last.originalText,
          'English ↔ 한국어 🎵',
        );
        final music = await ProjectManager.readProjectJson(current);
        expect(
          (state.document.threads.single.anchor as ClipCommentAnchor).clipRef,
          (music['tracks'] as List).first['clipId'],
        );
        expect(state.device, {'localHistorySource': true});
        for (final reader in ['pre_comments', 'release_source']) {
          final bundle = File('$root/$reader/$name-older.mixroom');
          final imported = await ProjectBundleImport.importMixroomBundle(
            bundleFile: bundle,
            audioStrategy: ImportAudioStrategy.keepAsBundled,
          );
          final project = await ProjectManager.readProjectJson(imported);
          expect(project['tempoBpm'], 137);
          expect(project['tracks'], music['tracks']);
          expect(
            await File('${imported.path}/audio/tone.wav').readAsBytes(),
            await File('$root/tone.wav').readAsBytes(),
          );
          expect(await File('${imported.path}/comments.json').exists(), false);
          final retained = await File('${source.path}/comments.json')
              .readAsBytes();
          await ProjectBundleImport.updateProjectFromMixroomBundle(
            projectDir: source,
            bundleFile: bundle,
            audioStrategy: ImportAudioStrategy.keepAsBundled,
          );
          expect(
            (await ProjectManager.readProjectJson(source))['tempoBpm'],
            137,
          );
          expect(
            await File('${source.path}/comments.json').readAsBytes(),
            retained,
          );
        }
      }
    }
  }, skip: root.isEmpty);
}
