import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/project_comments_controller.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/helpers/project_comments_portability.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/project_comment_anchor_resolver.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:mixroom/models/project_comment_clip_source.dart';
// Existing path-provider seam keeps these bundle operations in the test root.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'support/project_comments_fixture.dart';
import 'support/cloud_bundle_fixture.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final Directory root;
  @override
  Future<String?> getTemporaryPath() async => '${root.path}/tmp';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root, source;
  late PathProviderPlatform originalPaths;
  setUp(() async {
    root = await Directory.systemTemp.createTemp(
      'mixroom_comment_portability_',
    );
    await Directory('${root.path}/tmp').create();
    originalPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root);
    ProjectManager.setRootDirectoryForTesting(
      Directory('${root.path}/projects'),
    );
    source = await ProjectManager.createNewProjectDir(name: 'Offline comments');
    await const ProjectCommentsStore().update(
      source,
      (_) => ProjectCommentsState(
        document: commentDocument(),
        device: {
          'draftsByAuthor': {
            'me': {
              'new': {'text': 'private unsent draft'},
            },
          },
        },
      ),
    );
  });
  tearDown(() async {
    ProjectManager.setRootDirectoryForTesting(null);
    PathProviderPlatform.instance = originalPaths;
    await root.delete(recursive: true);
  });

  test(
    'export without comments preserves the legacy music fingerprint',
    () async {
      for (final name in ['comments.json', 'comments.json.recovery']) {
        await File('${source.path}/$name').delete();
      }
      final project = await ProjectManager.readProjectJson(source);
      project['tracks'] = [
        {'clipType': 'midi', 'rowIndex': 0, 'label': 'Legacy clip'},
      ];
      await ProjectManager.writeProjectJson(source, project);
      final before = await File('${source.path}/project.json').readAsBytes();
      final bundle = File(
        await ProjectBundle.exportMixroomBundle(
          projectDir: source,
          audioMode: BundleAudioMode.preserveAsIs,
        ),
      );
      final exported = (await ProjectBundle.readCanonicalProjectJsonFromBundle(
        bundle,
      ))!;
      expect(
        ProjectCompatibilityService.cloudChangeFingerprint(exported),
        ProjectCompatibilityService.cloudChangeFingerprint(project),
      );
      expect((exported['tracks'] as List).single['clipId'], isNull);
      final archive = ZipDecoder().decodeBytes(await bundle.readAsBytes());
      expect(archive.findFile('comments.json'), isNull);
      final meta = jsonDecode(
        utf8.decode(archive.findFile('meta.json')!.content),
      );
      expect((meta as Map).containsKey('projectComments'), isFalse);
      expect(await File('${source.path}/project.json').readAsBytes(), before);
    },
  );

  Future<File> inputBundle({
    String? metadata,
    String? sidecar,
    bool omitMetadata = false,
  }) async {
    final archive = Archive();
    final project = await File('${source.path}/project.json').readAsBytes();
    archive.addFile(ArchiveFile('project.json', project.length, project));
    if (!omitMetadata) {
      final bytes = utf8.encode(
        metadata ??
            jsonEncode({
              'bundleVersion': 2,
              'projectComments': commentDocumentJson(),
            }),
      );
      archive.addFile(ArchiveFile('meta.json', bytes.length, bytes));
    }
    if (sidecar != null) {
      final bytes = utf8.encode(sidecar);
      archive.addFile(ArchiveFile('comments.json', bytes.length, bytes));
    }
    final file = File('${root.path}/input.mixroom');
    await file.writeAsBytes(ZipEncoder().encode(archive));
    return file;
  }

  Future<Directory> importInput(File file) =>
      ProjectBundleImport.importMixroomBundle(
        bundleFile: file,
        audioStrategy: ImportAudioStrategy.keepAsBundled,
      );

  for (final midi in [false, true]) {
    test(
      'portable split ancestry and child comments survive independent import ($midi)',
      () async {
        final original = CommentClipGeometry(
          clipRef: 'original',
          laneRef: '0',
          startUs: 0,
          durationUs: 2000000,
          sourceStartUs: 0,
          sourceEndUs: 2000000,
          midiSourceTempo: midi ? 120 : null,
        );
        final split = original.splitSources(1000000);
        final right = CommentClipGeometry(
          clipRef: 'right',
          laneRef: '0',
          startUs: 1000000,
          durationUs: 1000000,
          sourceStartUs: 1000000,
          sourceEndUs: 2000000,
          midiSourceTempo: midi ? 120 : null,
          commentSource: split.right,
        );
        final oldAnchor = original.anchorAt(1500000)!;
        final childAnchor = right.anchorAt(1750000)!;
        final threads = [
          for (final (i, anchor) in [oldAnchor, childAnchor].indexed)
            ProjectCommentThread.fromJson({
              ...commentThreadJson(),
              'id': 'thread-$i',
              'anchor': anchor.toJson(),
              'creationContext': {
                ...commentThread().creationContext.toJson(),
                'timeUs': i == 0 ? 1500000 : 1750000,
                'clipRef': (anchor as ClipCommentAnchor).clipRef,
              },
              'messages': [commentMessageJson(id: 'root-$i')],
            }),
        ];
        await const ProjectCommentsStore().update(
          source,
          (state) => ProjectCommentsState(
            document: ProjectCommentsDocument(
              documentId: state!.document.documentId,
              threads: threads,
            ),
            device: state.device,
          ),
        );
        final project = await ProjectManager.readProjectJson(source);
        project['tracks'] = [
          for (final (i, info) in [split.left, split.right].indexed)
            {
              'clipId': i == 0 ? 'original' : 'right',
              'clipType': midi ? 'midi' : 'audio',
              'fileName': 'tone.wav',
              'rowIndex': 0,
              'offset': i.toDouble(),
              'trimStartMs': i * 1000,
              'trimEndMs': (i + 1) * 1000,
              'commentSource': info.toJson(),
              'sourceTempoBpm': midi ? 120 : 0,
            },
        ];
        await File('${source.path}/audio/tone.wav').writeAsBytes(
          cloudToneWav(duration: const Duration(seconds: 2), amplitude: .01),
        );
        await ProjectManager.writeProjectJson(source, project);
        final before = await File('${source.path}/project.json').readAsBytes();
        final bundle = File(
          await ProjectBundle.exportMixroomBundle(
            projectDir: source,
            audioMode: BundleAudioMode.preserveAsIs,
          ),
        );
        final imported = await importInput(bundle);
        final music = await ProjectManager.readProjectJson(imported);
        final loaded = (await const ProjectCommentsStore().load(imported))
            .state!;
        final geometries = (music['tracks'] as List)
            .map(
              (t) => CommentClipGeometry(
                clipRef: t['clipId'],
                laneRef: '0',
                startUs: ((t['offset'] as num) * 1000000).round(),
                durationUs: 1000000,
                sourceStartUs: (t['trimStartMs'] as num).round() * 1000,
                sourceEndUs: (t['trimEndMs'] as num).round() * 1000,
                midiSourceTempo: midi ? 120 : null,
                commentSource: ProjectCommentClipSource.tryParse(
                  t['commentSource'],
                ),
              ),
            )
            .toList();
        expect(loaded.document.documentId, isNot(commentDocumentId));
        expect(loaded.document.threads, hasLength(2));
        expect(
          resolveCommentClipAnchor(
            loaded.document.threads[0].anchor as ClipCommentAnchor,
            geometries,
          ),
          (index: 1, timeUs: 1500000),
        );
        expect(
          resolveCommentClipAnchor(
            loaded.document.threads[1].anchor as ClipCommentAnchor,
            geometries,
          ),
          (index: 1, timeUs: 1750000),
        );
        expect(
          loaded.document.threads[0].creationContext.toJson(),
          threads[0].creationContext.toJson(),
        );
        expect(await File('${source.path}/project.json').readAsBytes(), before);
        expect(loaded.device['draftsByAuthor'], isNull);
        expect(
          (music['tracks'] as List).map((t) => t['commentSource']).toList(),
          [split.left.toJson(), split.right.toJson()],
        );
      },
    );
  }

  for (final missingMetadata in [false, true]) {
    test(
      'legacy bundle without annotations imports (metadata absent: $missingMetadata)',
      () async {
        final imported = await importInput(
          await inputBundle(
            metadata: '{"bundleVersion":2}',
            omitMetadata: missingMetadata,
          ),
        );
        expect(await File('${imported.path}/project.json').exists(), true);
        expect(await File('${imported.path}/comments.json').exists(), false);
      },
    );
  }

  test(
    'earlier root sidecars win over metadata without merging documents',
    () async {
      final legacy = commentDocumentJson();
      (legacy['threads'] as List).single['messages'].single['originalText'] =
          'Earlier sidecar survives';
      final imported = await importInput(
        await inputBundle(sidecar: jsonEncode(legacy)),
      );
      final state = (await const ProjectCommentsStore().load(imported)).state!;
      expect(
        state.document.threads.single.messages.single.originalText,
        'Earlier sidecar survives',
      );
      expect(state.document.threads, hasLength(1));
    },
  );

  test(
    'a damaged root sidecar cannot be hidden by valid embedded comments',
    () async {
      final imported = await importInput(
        await inputBundle(sidecar: '{damaged-root'),
      );
      expect(
        await File('${imported.path}/comments.json').readAsString(),
        '{damaged-root',
      );
      await expectLater(
        const ProjectCommentsStore().load(imported),
        throwsFormatException,
      );
      expect(await File('${imported.path}/project.json').exists(), true);
    },
  );

  for (final malformed in [
    '{damaged-meta',
    '[]',
    '{"projectComments":null}',
    '{"projectComments":{"schemaVersion":99,"futureText":"보존"}}',
  ]) {
    test(
      'invalid embedded annotations preserve music and recovery input: $malformed',
      () async {
        final imported = await importInput(
          await inputBundle(metadata: malformed),
        );
        expect(await File('${imported.path}/project.json').exists(), true);
        final raw = await File('${imported.path}/comments.json').readAsString();
        expect(
          raw,
          contains(
            malformed.contains('futureText')
                ? '보존'
                : malformed.contains('projectComments')
                ? 'null'
                : malformed,
          ),
        );
        await expectLater(
          const ProjectCommentsStore().load(imported),
          throwsA(
            anyOf(
              isA<FormatException>(),
              isA<UnsupportedProjectCommentsVersion>(),
            ),
          ),
        );
      },
    );
  }

  test(
    'oversized metadata is retained without decoding or rejecting music',
    () async {
      final raw = List.filled(
        ProjectCommentLimits.documentBytes + 64 * 1024 + 1,
        ' ',
      ).join();
      final imported = await importInput(await inputBundle(metadata: raw));
      expect(await File('${imported.path}/project.json').exists(), true);
      expect(await File('${imported.path}/comments.json').length(), raw.length);
      await expectLater(
        const ProjectCommentsStore().load(imported),
        throwsFormatException,
      );
    },
  );

  test('untrusted metadata device state is never adopted', () async {
    final imported = await importInput(
      await inputBundle(
        metadata: jsonEncode({
          'projectComments': {
            ...commentDocumentJson(),
            '_device': {
              'cloudIdentity': 'untrusted',
              'pendingOperations': ['untrusted-operation'],
            },
          },
        }),
      ),
    );
    final state = (await const ProjectCommentsStore().load(imported)).state!;
    expect(state.device, {'localHistorySource': true});
    expect(state.document.toJson().containsKey('_device'), false);
    expect(
      state.document.threads.single.messages.single.provenance,
      ProjectCommentProvenance.imported,
    );
  });

  test('legacy cloud download does not register portable discussion as local history', () async {
    final imported = await ProjectBundleImport.importMixroomBundle(
      bundleFile: await inputBundle(),
      audioStrategy: ImportAudioStrategy.keepAsBundled,
      isCloudDownload: true,
    );
    final state = (await const ProjectCommentsStore().load(imported)).state!;
    expect(state.device, isEmpty);
    expect(state.document.threads, hasLength(1));
  });

  for (final number in ['1e999', '-1e999']) {
    test(
      'unrepresentable embedded JSON number keeps music importable: $number',
      () async {
        final raw =
            '{"bundleVersion":2,"projectComments":{'
            '"schemaVersion":1,"documentId":"$commentDocumentId",'
            '"threads":[],"futureNumber":$number}}';
        final imported = await importInput(await inputBundle(metadata: raw));
        expect(await File('${imported.path}/project.json').exists(), true);
        expect(
          await File('${imported.path}/comments.json').readAsString(),
          raw,
        );
        await expectLater(
          const ProjectCommentsStore().load(imported),
          throwsFormatException,
        );
      },
    );
  }

  test(
    'embedded annotation import does not swallow filesystem failures',
    () async {
      final staging = await Directory('${root.path}/metadata-input').create();
      await File(
        '${staging.path}/meta.json',
      ).writeAsString(jsonEncode({'projectComments': commentDocumentJson()}));
      final destination = await ProjectManager.createNewProjectDir(
        name: 'Blocked output',
      );
      await Directory('${destination.path}/comments.json').create();
      final before = await File('${destination.path}/project.json')
          .readAsBytes();
      await expectLater(
        importProjectComments(
          source: staging,
          destination: destination,
          independent: true,
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(
        await File('${destination.path}/project.json').readAsBytes(),
        before,
      );
      expect(
        await Directory('${destination.path}/comments.json').exists(),
        true,
      );
    },
  );

  for (final embedded in [true, false]) {
    test(
      'deep annotations keep music importable and retain data (metadata: $embedded)',
      () async {
        final nested =
            '${List.filled(2048, '[').join()}0${List.filled(2048, ']').join()}';
        final document =
            '{"schemaVersion":1,"documentId":"$commentDocumentId",'
            '"threads":[],"futureNested":$nested}';
        final imported = await importInput(
          await inputBundle(
            metadata: embedded
                ? '{"projectComments":$document}'
                : '{"bundleVersion":2}',
            sidecar: embedded ? null : document,
          ),
        );
        expect(await File('${imported.path}/project.json').exists(), true);
        final retained = await File('${imported.path}/comments.json')
            .readAsString();
        expect(retained, contains('"futureNested":$nested'));
      },
    );
  }

  test(
    'metadata round trip retains reply, resolution, tombstone and clip context',
    () async {
      final clip = commentThreadJson();
      clip['anchor'] = {
        'type': 'clip',
        'clipRef': 'legacy-midi',
        'sourcePosition': {'unit': 'beats', 'value': 1.25},
      };
      clip['creationContext'] = {
        ...clip['creationContext'] as Map,
        'clipRef': 'legacy-midi',
        'facts': {'pitch': 64, 'velocity': 0.5},
      };
      clip['messages'] = [
        (clip['messages'] as List).first,
        {
          ...commentMessageJson(id: 'reply', text: 'English → 한국어 🎵'),
          'editedAtUtc': '2026-10-16T01:00:00Z',
        },
      ];
      final resolved = {
        ...commentThreadJson(id: 'resolved'),
        'status': 'resolved',
        'resolvedBy': 'local-author-1',
        'resolvedAtUtc': '2026-10-16T01:00:00Z',
      };
      final deleted = {
        ...commentThreadJson(id: 'deleted'),
        'deletedAtUtc': '2026-10-16T01:00:00Z',
        'messages': [
          {
            ...commentMessageJson(id: 'deleted-root', text: ''),
            'deletedAtUtc': '2026-10-16T01:00:00Z',
          },
        ],
      };
      final document = ProjectCommentsDocument.fromJson(
        jsonDecode(
          jsonEncode({
            ...commentDocumentJson(),
            'threads': [clip, resolved, deleted],
          }),
        ) as Map<String, Object?>,
      );
      await const ProjectCommentsStore().update(
        source,
        (_) => ProjectCommentsState(document: document),
      );
      final bundle = File(
        await ProjectBundle.exportMixroomBundle(
          projectDir: source,
          audioMode: BundleAudioMode.preserveAsIs,
        ),
      );
      final imported = await importInput(bundle);
      final restored = (await const ProjectCommentsStore().load(imported))
          .state!
          .document;
      expect(restored.threads.map((t) => t.status), [
        ProjectCommentStatus.open,
        ProjectCommentStatus.resolved,
        ProjectCommentStatus.open,
      ]);
      expect(restored.threads.last.isDeleted, true);
      expect(
        restored.threads.first.creationContext.toJson(),
        document.threads.first.creationContext.toJson(),
      );
      expect(
        restored.threads.first.anchor.toJson(),
        document.threads.first.anchor.toJson(),
      );
      expect(
        restored.threads.first.messages.last.originalText,
        'English → 한국어 🎵',
      );
      expect(
        restored.threads.first.messages.last.toJson()['editedAtUtc'],
        '2026-10-16T01:00:00Z',
      );
    },
  );

  test('in-place older music updates preserve destination comments and private state', () async {
    final primary = await File('${source.path}/comments.json').readAsBytes();
    final recovery = await File('${source.path}/comments.json.recovery')
        .readAsBytes();
    final project = await ProjectManager.readProjectJson(source);
    final id = project['projectId'];
    project['tempoBpm'] = 133;
    final archive = Archive();
    final bytes = utf8.encode(jsonEncode(project));
    archive.addFile(ArchiveFile('project.json', bytes.length, bytes));
    final bundle = File('${root.path}/older-update.mixroom');
    await bundle.writeAsBytes(ZipEncoder().encode(archive));
    await ProjectBundleImport.updateProjectFromMixroomBundle(
      projectDir: source,
      bundleFile: bundle,
      audioStrategy: ImportAudioStrategy.keepAsBundled,
    );
    expect((await ProjectManager.readProjectJson(source))['tempoBpm'], 133);
    expect((await ProjectManager.readProjectJson(source))['projectId'], id);
    expect(await File('${source.path}/comments.json').readAsBytes(), primary);
    expect(
      await File('${source.path}/comments.json.recovery').readAsBytes(),
      recovery,
    );
  });

  for (final existing in [false, true]) {
    test(
      'first offline comments work on ${existing ? 'existing legacy' : 'new'} projects',
      () async {
        final directory = await ProjectManager.createNewProjectDir(
          name: 'First discussion',
        );
        if (existing) {
          final project = await ProjectManager.readProjectJson(directory);
          project['tracks'] = [
            {'clipType': 'midi', 'rowIndex': 0, 'label': 'Legacy'},
          ];
          project['createdAt'] = 1;
          await ProjectManager.writeProjectJson(directory, project);
        }
        final before = await File('${directory.path}/project.json')
            .readAsBytes();
        final controller = ProjectCommentsController(
          directory: directory,
          authorRef: 'local-author-1',
          authorDisplaySnapshot: const {'displayName': '민수'},
          originalLanguage: 'ko',
          enabled: true,
        );
        try {
          await controller.load();
          expect(controller.canPost, true);
          expect(await File('${directory.path}/comments.json').exists(), false);
          final target = commentThread();
          controller.beginDraft(target.anchor, target.creationContext);
          controller.composer.text = 'First comment';
          expect(await controller.post(), true);
          controller.replyComposer.text = 'First reply';
          expect(await controller.post(reply: true), true);
          await controller.flushDrafts();
          expect(
            await File('${directory.path}/project.json').readAsBytes(),
            before,
          );
          final state = (await const ProjectCommentsStore().load(directory))
              .state!;
          expect(state.document.threads.single.messages, hasLength(2));
        } finally {
          await controller.flushDrafts();
          controller.dispose();
        }
      },
    );
  }

  test('export with comments retains derived legacy clip targets', () async {
    final project = await ProjectManager.readProjectJson(source);
    project['tracks'] = [
      {'clipType': 'midi', 'rowIndex': 0, 'label': 'Legacy clip'},
    ];
    await ProjectManager.writeProjectJson(source, project);
    final tracks = jsonDecode(jsonEncode(project['tracks'])) as List;
    normalizeCommentClipIdentities(tracks, project['projectId'] as String);
    final id = tracks.single['clipId'];
    final thread = ProjectCommentThread.fromJson({
      ...commentThreadJson(),
      'anchor': {
        'type': 'clip',
        'clipRef': id,
        'sourcePosition': {'unit': 'beats', 'value': 1.0},
      },
      'creationContext': {
        ...commentThread().creationContext.toJson(),
        'clipRef': id,
      },
    });
    await const ProjectCommentsStore().update(
      source,
      (state) =>
          ProjectCommentsState(document: state!.document.withThreads([thread])),
    );
    final bundle = File(
      await ProjectBundle.exportMixroomBundle(
        projectDir: source,
        audioMode: BundleAudioMode.preserveAsIs,
      ),
    );
    final exported = (await ProjectBundle.readCanonicalProjectJsonFromBundle(
      bundle,
    ))!;
    expect((exported['tracks'] as List).single['clipId'], id);
    final archive = ZipDecoder().decodeBytes(await bundle.readAsBytes());
    expect(archive.findFile('comments.json'), isNull);
    final metadata = jsonDecode(
      utf8.decode(archive.findFile('meta.json')!.content as List<int>),
    ) as Map;
    expect(metadata['bundleVersion'], 2);
    final comments = metadata['projectComments'] as Map;
    expect(comments['threads'].single['anchor']['clipRef'], id);
    expect(
      (await ProjectManager.readProjectJson(source))['tracks'].single['clipId'],
      isNull,
    );
  });

  test(
    'export and import retain discussion while excluding private device files',
    () async {
      final bundle = await ProjectBundle.exportMixroomBundle(
        projectDir: source,
        audioMode: BundleAudioMode.preserveAsIs,
      );
      final archive = ZipDecoder().decodeBytes(
        await File(bundle).readAsBytes(),
      );
      final names = archive.files.map((file) => file.name).toList();
      expect(names, isNot(contains('comments.json')));
      expect(names.where((name) => name.startsWith('comments.json.')), isEmpty);
      final metadata = jsonDecode(
        utf8.decode(archive.findFile('meta.json')!.content as List<int>),
      ) as Map;
      final json = metadata['projectComments'] as Map;
      expect(json.containsKey('_device'), isFalse);
      expect(jsonEncode(json), isNot(contains('private unsent draft')));

      final imported = await ProjectBundleImport.importMixroomBundle(
        bundleFile: File(bundle),
        audioStrategy: ImportAudioStrategy.keepAsBundled,
      );
      final loaded = (await const ProjectCommentsStore().load(imported)).state!;
      expect(loaded.document.documentId, isNot(commentDocumentId));
      expect(
        loaded.document.threads.single.messages.single.originalText,
        commentDocument().threads.single.messages.single.originalText,
      );
      expect(loaded.document.threads.single.id, isNot('thread-1'));
      expect(
        loaded.document.threads.single.messages.single.provenance,
        ProjectCommentProvenance.imported,
      );
      expect(loaded.device, {'localHistorySource': true});
    },
  );

  test('duplicate under the existing source lock stays independent without deadlock', () async {
    final copy = await ProjectFileOperations.exclusive(
      source,
      () => ProjectManager.duplicateProject(source),
    ).timeout(const Duration(seconds: 10));
    final original = (await const ProjectCommentsStore().load(source)).state!;
    final copied = (await const ProjectCommentsStore().load(copy)).state!;
    expect(copied.document.documentId, isNot(original.document.documentId));
    expect(
      copied.document.threads.single.anchor.toJson(),
      original.document.threads.single.anchor.toJson(),
    );
    expect(copied.device, {'localHistorySource': true});
    expect(await File('${copy.path}/comments.json.recovery').exists(), isFalse);
    expect(original.device, isNotEmpty);
  });

  test(
    'embedded incoming discussion cannot replace an in-place destination',
    () async {
      final before = await File('${source.path}/comments.json').readAsBytes();
      final other = commentDocumentJson();
      (other['threads'] as List).single['messages'].single['originalText'] =
          'Incoming history';
      final bundle = await inputBundle(
        metadata: jsonEncode({'projectComments': other}),
      );
      await ProjectBundleImport.updateProjectFromMixroomBundle(
        projectDir: source,
        bundleFile: bundle,
        audioStrategy: ImportAudioStrategy.keepAsBundled,
      );
      expect(await File('${source.path}/comments.json').readAsBytes(), before);
    },
  );

  test(
    'export does not silently omit damaged comments or change source bytes',
    () async {
      final file = File('${source.path}/comments.json');
      await file.writeAsString('{damaged');
      final music = await File('${source.path}/project.json').readAsBytes();
      await expectLater(
        ProjectBundle.exportMixroomBundle(
          projectDir: source,
          audioMode: BundleAudioMode.preserveAsIs,
        ),
        throwsA(isA<ProjectCommentsRecoveryRequired>()),
      );
      expect(await file.readAsString(), '{damaged');
      expect(await File('${source.path}/project.json').readAsBytes(), music);
    },
  );

  test(
    'invalid imported comments do not prevent opening the music file',
    () async {
      await File('${source.path}/comments.json').writeAsString('{damaged');
      final target = await ProjectManager.createNewProjectDir(
        name: 'Imported music',
      );
      await importProjectComments(
        source: source,
        destination: target,
        independent: true,
      );
      expect(
        (await ProjectManager.readProjectJson(target))['name'],
        'Imported music',
      );
      expect(
        await File('${target.path}/comments.json').readAsString(),
        '{damaged',
      );
      await expectLater(
        const ProjectCommentsStore().load(target),
        throwsFormatException,
      );
    },
  );

  test(
    'portable serializer preserves original context and historical attribution',
    () {
      final original = commentDocument();
      final copied = independentProjectComments(original);
      expect(
        copied.threads.single.creationContext.toJson(),
        original.threads.single.creationContext.toJson(),
      );
      expect(
        copied.threads.single.messages.single.authorRef,
        original.threads.single.messages.single.authorRef,
      );
      expect(copied.toJson()['originDocumentId'], original.documentId);
      expect(copied.toJson().containsKey('_device'), isFalse);
    },
  );
}
