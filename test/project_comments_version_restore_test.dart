import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/project_comment_anchor_resolver.dart';
import 'package:mixroom/helpers/project_comments_cloud_portability.dart';
import 'package:mixroom/helpers/project_comments_cloud_outbox.dart';
import 'package:mixroom/helpers/project_comments_cloud_store.dart';
import 'package:mixroom/helpers/project_comments_portability.dart';
import 'package:mixroom/helpers/project_comments_service.dart';
import 'package:mixroom/models/cloud_project_comments.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/helpers/project_comment_assistance_cache.dart';
import 'package:mixroom/helpers/project_comment_assistance_service.dart';
import 'package:mixroom/models/project_comment_assistance.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/project_version_store.dart';
import 'package:mixroom/models/project_comments.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'support/cloud_bundle_fixture.dart';
import 'support/cloud_comments_fixture.dart';
import 'support/cloud_download_fixture.dart';
import 'support/project_comments_fixture.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final Directory root;
  @override
  Future<String?> getTemporaryPath() async => '${root.path}/tmp';
  @override
  Future<String?> getApplicationDocumentsPath() async => '${root.path}/docs';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root, source, library;
  late AuthService auth;
  final operations = <CloudDownloadOperation>[];
  final services = <ProjectCommentsService>[];
  final outboxes = <ProjectCommentsCloudOutbox>[];
  late PathProviderPlatform paths;
  const versions = ProjectVersionStore();
  const annotations = ProjectCommentsStore();
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    auth = downloadAuth();
    root = await Directory.systemTemp.createTemp('pro11_version_restore_');
    await Directory('${root.path}/tmp').create();
    paths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root);
    library = Directory('${root.path}/projects');
    ProjectManager.setRootDirectoryForTesting(library);
    source = await ProjectManager.createNewProjectDir(
      name: 'Versioned comments',
    );
    await File('${source.path}/audio/tone.wav').writeAsBytes(cloudToneWav());
    final json = await ProjectManager.readProjectJson(source);
    json['tracks'] = [
      {
        'clipId': 'clip-1',
        'clipType': 'audio',
        'rowIndex': 0,
        'fileName': 'tone.wav',
        'offset': 0.0,
        'trimStartMs': 0,
        'trimEndMs': 50,
      },
    ];
    await ProjectManager.writeProjectJson(source, json);
  });
  tearDown(() async {
    for (final b in outboxes) {
      b.dispose();
    }
    outboxes.clear();
    for (final op in operations) {
      op.dispose();
    }
    operations.clear();
    for (final api in services) {
      api.close();
    }
    services.clear();
    auth.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    ProjectManager.setRootDirectoryForTesting(null);
    PathProviderPlatform.instance = paths;
    await root.delete(recursive: true);
  });

  test('restoring an older music version copies the current discussion independently', () async {
    final version = (await versions.maybeCreateSnapshot(
      projectDir: source,
      reason: ProjectVersionReason.manualSave,
      minInterval: Duration.zero,
    ))!;
    await annotations.update(
      source,
      (_) => ProjectCommentsState(
        document: commentDocument(),
        device: const {
          'drafts': {'private': 'do not copy'},
        },
      ),
    );
    final before = await File('${source.path}/comments.json').readAsBytes();
    final restored = await versions.restoreVersionAsCopy(
      projectDir: source,
      versionId: version.id,
    );
    final copy = (await annotations.load(restored)).state;
    expect(copy, isNotNull);
    expect(copy!.document.documentId, isNot(commentDocumentId));
    expect(
      copy.document.threads.single.messages.single.originalText,
      commentDocument().threads.single.messages.single.originalText,
    );
    expect(copy.device, {'localHistorySource': true});
    expect(await File('${source.path}/comments.json').readAsBytes(), before);
    expect(
      await File('${restored.path}/audio/tone.wav').readAsBytes(),
      cloudToneWav(),
    );
  });
  test('saved AI output stays outside bundles, independent copies and restore copies', () async {
    await annotations.update(source, (_) => ProjectCommentsState(document: commentDocument()));
    final json = await ProjectManager.readProjectJson(source);
    final cache = ProjectCommentAssistanceCache.local(
      library: await ProjectManager.libraryDirectory(), accountId: 'owner',
      projectId: json['projectId'] as String, documentId: commentDocumentId);
    final request = CommentAssistanceRequest.capture(document: commentDocument(),
      threadId: 'thread-1', messageId: 'thread-1-root', canLocate: true,
      project: CommentAssistanceProjectSnapshot(tempo: 120,
        meterNumerator: 4, meterDenominator: 4, musicDigest: 'opening'));
    const privateText = 'PRIVATE SAVED AI OUTPUT 한국어';
    expect(await cache.save(request, CommentAssistanceResult(requestId: request.requestId,
      sourceFingerprint: request.sourceFingerprint, text: privateText), auth), isTrue);
    final cacheFile = File('${cache.directory.path}/comments.json');
    final before = await cacheFile.readAsBytes();
    final bundle = await ProjectBundle.exportMixroomBundle(projectDir: source,
      audioMode: BundleAudioMode.preserveAsIs);
    for (final entry in ZipDecoder().decodeBytes(await File(bundle).readAsBytes()).files) {
      expect(entry.name, isNot(contains('assistance')));
      if (entry.isFile && entry.name.endsWith('.json')) {
        expect(utf8.decode(entry.content), isNot(contains(privateText)));
      }
    }
    final duplicate = await ProjectManager.duplicateProject(source);
    final version = (await versions.maybeCreateSnapshot(projectDir: source,
      reason: ProjectVersionReason.manualSave, minInterval: Duration.zero))!;
    final restored = await versions.restoreVersionAsCopy(projectDir: source, versionId: version.id);
    for (final directory in [duplicate, restored]) {
      await for (final entry in directory.list(recursive: true, followLinks: false)) {
        expect(entry.path, isNot(contains('assistance')));
        if (entry is File && entry.path.endsWith('.json')) {
          expect(await entry.readAsString(), isNot(contains(privateText)));
        }
      }
    }
    expect(await cacheFile.readAsBytes(), before);
  });

  CloudDownloadOperation operation() {
    final op = CloudDownloadOperation(auth);
    operations.add(op);
    return op;
  }

  Future<ProjectVersionEntry> version() async =>
      (await versions.maybeCreateSnapshot(
        projectDir: source,
        reason: ProjectVersionReason.manualSave,
        minInterval: Duration.zero,
      ))!;
  Future<Map<String, String>> disk(Directory dir) async => {
    await for (final file in dir.list(recursive: true, followLinks: false))
      if (file is File)
        file.path.substring(dir.path.length): base64Encode(
          await file.readAsBytes(),
        ),
  };
  ProjectCommentsDocument rich() {
    final threads = [
      for (var i = 0; i < 4; i++) commentThreadJson(id: 'thread-$i'),
    ];
    for (var i = 0; i < threads.length; i++) {
      final t = threads[i];
      if (i == 1 || i == 2) {
        t['anchor'] = i == 1
            ? ClipCommentAnchor.audio(
                clipRef: 'clip-1',
                sourceTimeUs: 10000,
              ).toJson()
            : ClipCommentAnchor.midi(
                clipRef: 'new-midi',
                sourceBeat: 2,
              ).toJson();
        t['creationContext'] = <String, Object?>{
          ...t['creationContext'] as Map,
          'clipRef': i == 1 ? 'clip-1' : 'new-midi',
        };
      }
      if (i == 2) {
        t.addAll({
          'status': 'resolved',
          'resolvedBy': 'local-author-1',
          'resolvedAtUtc': commentCreatedAt,
        });
      }
      if (i == 3) {
        t['deletedAtUtc'] = commentCreatedAt;
        t['messages'] = [
          {
            ...commentMessageJson(id: 'deleted-root', text: ''),
            'deletedAtUtc': commentCreatedAt,
          },
        ];
      } else {
        (t['messages'] as List).add(
          commentMessageJson(id: 'reply-$i', text: '나중에 추가한 답글 🎵'),
        );
      }
    }
    return ProjectCommentsDocument.fromJson({
      ...commentDocumentJson(),
      'threads': threads,
    });
  }

  Future<void> writeCurrent({ProjectCommentsDocument? document}) async {
    await annotations.update(
      source,
      (_) => ProjectCommentsState(
        document: document ?? rich(),
        device: const {
          'drafts': {
            'new': {'text': 'Private main draft'},
            'thread-1': {'text': 'Private reply draft'},
          },
          'credentials': 'device-only',
        },
      ),
    );
  }

  Future<ProjectVersionEntry> legacy(String representation) async {
    final json = await ProjectManager.readProjectJson(source);
    json['tempoBpm'] = 97;
    final archive = Archive();
    void add(String name, List<int> bytes) =>
        archive.addFile(ArchiveFile(name, bytes.length, bytes));
    add('project.json', utf8.encode(jsonEncode(json)));
    add('audio/tone.wav', cloudToneWav(frequencyHz: 220));
    final old = commentDocumentJson();
    (old['threads'] as List).single['messages'] = [
      commentMessageJson(text: 'Stale bundled text must not return'),
    ];
    if (representation == 'sidecar') {
      add('comments.json', utf8.encode(jsonEncode(old)));
    }
    if (representation == 'metadata') {
      add(
        'meta.json',
        utf8.encode(jsonEncode({'bundleVersion': 2, 'projectComments': old})),
      );
    }
    if (representation == 'damaged') {
      add('meta.json', utf8.encode('{'));
    }
    if (representation == 'unsupported') {
      add(
        'comments.json',
        utf8.encode(jsonEncode({...old, 'schemaVersion': 99})),
      );
    }
    final dir = Directory('${source.path}/.mixroom_versions/bundles');
    await dir.create(recursive: true);
    await File('${dir.path}/legacy.mixroom')
        .writeAsBytes(ZipEncoder().encode(archive));
    final entry = ProjectVersionEntry(
      id: 'legacy',
      createdAt: DateTime.utc(2025),
      reason: ProjectVersionReason.manualSave,
      sizeBytes: 1,
      snapshotFileName: '',
      legacyBundleFileName: 'legacy.mixroom',
      projectName: 'Older song',
      signature: 'old',
    );
    await File('${source.path}/.mixroom_versions/manifest.json').writeAsString(
      jsonEncode({
        'version': 1,
        'entries': [entry.toJson()],
      }),
    );
    return entry;
  }

  void independent(
    ProjectCommentsState copy,
    ProjectCommentsDocument original,
  ) {
    expect(copy.document.documentId, isNot(original.documentId));
    expect(copy.document.toJson()['originDocumentId'], original.documentId);
    expect(copy.document.threads, hasLength(original.threads.length));
    expect(copy.device, {'localHistorySource': true});
    for (var i = 0; i < original.threads.length; i++) {
      final a = original.threads[i], b = copy.document.threads[i];
      expect(b.id, isNot(a.id));
      expect(b.toJson()['originThreadId'], a.id);
      expect(b.anchor.toJson(), a.anchor.toJson());
      expect(b.creationContext.toJson(), a.creationContext.toJson());
      expect(b.status, a.status);
      expect(b.isDeleted, a.isDeleted);
      expect(b.messages, hasLength(a.messages.length));
      for (var j = 0; j < a.messages.length; j++) {
        expect(b.messages[j].id, isNot(a.messages[j].id));
        expect(b.messages[j].originalText, a.messages[j].originalText);
        expect(b.messages[j].isDeleted, a.messages[j].isDeleted);
        expect(b.messages[j].authorRef, a.messages[j].authorRef);
        expect(b.messages[j].provenance, ProjectCommentProvenance.imported);
      }
    }
  }

  test('current replies/resolution/tombstones survive older music as an independent discussion without private state', () async {
    final old = await version();
    await writeCurrent();
    final current = await ProjectManager.readProjectJson(source);
    current.addAll({
      'tempoBpm': 132,
      'familyId': 'source-family',
      'mixKind': 'frozen',
      'forkedFromProjectId': 'source-member',
    });
    await ProjectManager.writeProjectJson(source, current);
    final before = await disk(source);
    final restored = await versions.restoreVersionAsCopy(
      projectDir: source,
      versionId: old.id,
    );
    independent((await annotations.load(restored)).state!, rich());
    final music = await ProjectManager.readProjectJson(restored);
    expect(music['tempoBpm'], 120);
    expect(music['projectId'], isNot(current['projectId']));
    for (final key in [
      'cloudProjectId',
      'cloudGroupId',
      'familyId',
      'mixKind',
      'forkedFromProjectId',
    ]) {
      expect(music.containsKey(key), false);
    }
    expect(await disk(source), before);
    expect(
      await File('${restored.path}/audio/tone.wav').readAsBytes(),
      cloudToneWav(),
    );
    expect(
      await File('${restored.path}/comments.json.recovery').exists(),
      false,
    );
    expect(
      await Directory('${restored.path}/.mixroom_versions').exists(),
      false,
    );
    final copy = (await annotations.load(restored)).state!;
    await annotations.update(
      restored,
      (_) => ProjectCommentsState(document: copy.document.withThreads([])),
    );
    expect(await disk(source), before);
  });
  for (final representation in [
    'none',
    'metadata',
    'sidecar',
    'damaged',
    'unsupported',
  ]) {
    test(
      'legacy $representation bundle restores music with current discussion, never old annotations',
      () async {
        final old = await legacy(representation);
        await writeCurrent();
        final before = await disk(source);
        final restored = await versions.restoreVersionAsCopy(
          projectDir: source,
          versionId: old.id,
        );
        expect(
          (await ProjectManager.readProjectJson(restored))['tempoBpm'],
          97,
        );
        expect(
          await File('${restored.path}/audio/tone.wav').readAsBytes(),
          cloudToneWav(frequencyHz: 220),
        );
        independent((await annotations.load(restored)).state!, rich());
        expect(await disk(source), before);
        expect(await Directory('${root.path}/tmp').list().toList(), isEmpty);
      },
    );
  }
  for (final oldBundle in [false, true]) {
    test(
      'music-only ${oldBundle ? 'legacy' : 'JSON'} restore stays usable without annotation files',
      () async {
        final old = oldBundle ? await legacy('sidecar') : await version();
        final before = await disk(source);
        final restored = await versions.restoreVersionAsCopy(
          projectDir: source,
          versionId: old.id,
        );
        expect(await File('${restored.path}/comments.json').exists(), false);
        expect(await disk(source), before);
      },
    );
  }
  for (final bad in ['malformed', 'unsupported', 'recovery']) {
    test(
      'current $bad discussion remains recoverable; failed copy leaves no partial project',
      () async {
        final old = await version();
        await writeCurrent();
        if (bad == 'recovery') {
          await File('${source.path}/comments.json.recovery').writeAsString(
            jsonEncode(ProjectCommentsState(document: rich()).toJson()),
          );
        }
        await File('${source.path}/comments.json').writeAsString(
          bad == 'unsupported'
              ? jsonEncode({...commentDocumentJson(), 'schemaVersion': 99})
              : '{',
        );
        final before = await disk(source);
        await expectLater(
          versions.restoreVersionAsCopy(projectDir: source, versionId: old.id),
          throwsA(
            anyOf(
              isA<FormatException>(),
              isA<UnsupportedProjectCommentsVersion>(),
              isA<ProjectCommentsRecoveryRequired>(),
            ),
          ),
        );
        expect(await ProjectManager.listProjects(), hasLength(1));
        expect(await disk(source), before);
      },
    );
  }
  test(
    'late cancellation removes the partial restore without touching its source',
    () async {
      final old = await version();
      await writeCurrent();
      final before = await disk(source);
      final snapshot = ProjectCommentsPortableSnapshot(
        source: source,
        document: rich(),
        sourceBinding: projectCommentsSourceBinding(
          await ProjectManager.readProjectJson(source),
        ),
        requireCurrent: () {
          for (final dir in library.listSync().whereType<Directory>()) {
            if (dir.path != source.path &&
                File('${dir.path}/comments.json').existsSync()) {
              throw StateError('Fixture session changed at final commit');
            }
          }
        },
      );
      await expectLater(
        versions.restoreVersionAsCopy(
          projectDir: source,
          versionId: old.id,
          commentsSnapshot: snapshot,
        ),
        throwsStateError,
      );
      expect(await ProjectManager.listProjects(), hasLength(1));
      expect(await disk(source), before);
    },
  );
  test('missing/corrupt music versions and invalid legacy archives keep the source and leave no partial copy', () async {
    final old = await version();
    await writeCurrent();
    await File(
      '${source.path}/.mixroom_versions/snapshots/${old.snapshotFileName}',
    ).writeAsString('{');
    final before = await disk(source);
    await expectLater(
      versions.restoreVersionAsCopy(projectDir: source, versionId: old.id),
      throwsFormatException,
    );
    await expectLater(
      versions.restoreVersionAsCopy(projectDir: source, versionId: 'missing'),
      throwsStateError,
    );
    expect(await disk(source), before);
    final archived = await legacy('metadata');
    await File('${source.path}/.mixroom_versions/bundles/legacy.mixroom')
        .writeAsString('invalid archive');
    final failed = await disk(source);
    await expectLater(
      versions.restoreVersionAsCopy(projectDir: source, versionId: archived.id),
      throwsA(isA<Exception>()),
    );
    expect(await ProjectManager.listProjects(), hasLength(1));
    expect(await disk(source), failed);
  });
  test('comment-only work does not create a music snapshot or change snapshot bytes', () async {
    final old = await version();
    final before = await File(
      '${source.path}/.mixroom_versions/snapshots/${old.snapshotFileName}',
    ).readAsBytes();
    await writeCurrent();
    expect(
      await versions.maybeCreateSnapshot(
        projectDir: source,
        reason: ProjectVersionReason.manualSave,
        minInterval: Duration.zero,
      ),
      isNull,
    );
    expect(
      await File(
        '${source.path}/.mixroom_versions/snapshots/${old.snapshotFileName}',
      ).readAsBytes(),
      before,
    );
  });
  for (final (oldBundle, cloud) in [(false, false), (true, false), (false, true), (true, true)]) {
    test(
      'legacy clip IDs stay anchored in ${oldBundle ? 'bundle' : 'JSON'} restore (cloud=$cloud)',
      () async {
        final json = await ProjectManager.readProjectJson(source);
        if (cloud) json.addAll({'cloudProjectId': 'cp-1', 'cloudAccountId': 'owner'});
        (json['tracks'] as List).single.remove('clipId');
        await ProjectManager.writeProjectJson(source, json);
        final normalized = jsonDecode(jsonEncode(json['tracks'])) as List;
        normalizeCommentClipIdentities(normalized, json['projectId'] as String,
          cloudProjectId: json['cloudProjectId'] as String?);
        final clip = normalized.single['clipId'] as String;
        final original = commentThreadJson();
        original['anchor'] = ClipCommentAnchor.audio(
          clipRef: clip,
          sourceTimeUs: 10000,
        ).toJson();
        original['creationContext'] = <String, Object?>{
          ...original['creationContext'] as Map,
          'clipRef': clip,
        };
        final old = oldBundle ? await legacy('none') : await version();
        await writeCurrent(
          document: ProjectCommentsDocument.fromJson({
            ...commentDocumentJson(),
            'threads': [original],
          }),
        );
        final restored = await versions.restoreVersionAsCopy(
          projectDir: source,
          versionId: old.id,
          commentsSnapshot: cloud ? ProjectCommentsPortableSnapshot(source: source,
            document: ProjectCommentsDocument.fromJson({...commentDocumentJson(), 'threads': [original]}),
            sourceBinding: projectCommentsSourceBinding(json), requireCurrent: () {}) : null,
        );
        expect(
          (await ProjectManager.readProjectJson(
            restored,
          ))['tracks'][0]['clipId'],
          clip,
        );
        expect(
          ((await annotations.load(restored))
                      .state!
                      .document
                      .threads
                      .single
                      .anchor
                  as ClipCommentAnchor)
              .clipRef,
          clip,
        );
        expect(
          (await ProjectManager.readProjectJson(source))['tracks'][0]['clipId'],
          isNull,
        );
      },
    );
  }
  for (final scope in ['personal', 'workspace', 'shared']) {
    test(
      '$scope offline discussion and pending work restore independently without delivery or journal changes',
      () async {
        final json = await ProjectManager.readProjectJson(source);
        json.addAll({
          'cloudProjectId': 'cp-1',
          'cloudAccountId': 'owner',
          if (scope == 'shared') 'cloudGroupId': 'cp-1',
          if (scope == 'workspace') ...{
            'cloudWorkspaceId': 'ws-1',
            'cloudOrganizationId': 'org-1',
          },
        });
        await ProjectManager.writeProjectJson(source, json);
        final old = await version();
        await File('${source.path}/comments.json')
            .writeAsString('Untrusted downloaded annotation');
        var reads = 0, posts = 0;
        final api = ProjectCommentsService(
          baseUrl: 'https://comments.test',
          enabled: true,
          createThreadsEnabled: true,
          httpClient: DownloadTestClient((request) {
            if (request.method == 'GET') {
              reads++;
              return downloadJson(
                cloudCommentPage(binding: cloudCommentBinding(scope: scope)),
              );
            }
            posts++;
            return downloadJson({'code': 'UNAVAILABLE'}, status: 503);
          }),
        );
        services.add(api);
        final reader = ProjectCommentsCloudReader(
          library: library,
          operation: operation(),
          service: api,
          target: CloudProjectCommentsTarget.fromProject(
            json,
            accountId: 'owner',
          ),
        );
        await reader.fetchAndCache();
        final box = ProjectCommentsCloudOutbox(reader);
        await box.load();
        outboxes.add(box);
        final local = ProjectCommentThread.fromJson({
          ...commentThreadJson(id: '22222222-2222-4222-8222-222222222222'),
          'memberRef': 'cp-1',
          'creator': 'owner',
          'messages': [
            {
              ...commentMessageJson(id: '33333333-3333-4333-8333-333333333333'),
              'authorRef': 'owner',
            },
          ],
        });
        await box.enqueue(local);
        for (var i = 0; i < 500 && (posts == 0 || box.sending); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(posts, 1);
        expect(box.sending, false);
        await box.saveDrafts({
          'new': {'text': 'Private cloud composer'},
          local.id: {'text': 'Private cloud reply'},
        });
        box.dispose();
        outboxes.remove(box);
        final before = await disk(library), sourceBefore = await disk(source);
        final snapshot = await cachedCloudCommentsPortableSnapshot(
          source: source,
          library: library,
          project: json,
          operation: operation(),
        );
        final restored = await versions.restoreVersionAsCopy(
          projectDir: source,
          versionId: old.id,
          commentsSnapshot: snapshot,
        );
        independent(
          (await annotations.load(restored)).state!,
          snapshot.document!,
        );
        expect(
          (await annotations.load(restored)).state!.document.threads.any(
            (t) => t.messages.any(
              (m) => m.originalText == local.messages.single.originalText,
            ),
          ),
          true,
        );
        expect(reads, 1);
        expect(posts, 1);
        expect(await disk(source), sourceBefore);
        final after = await disk(library);
        for (final e in before.entries.where(
          (e) => e.key.startsWith('/.project_comments_v1/'),
        )) {
          expect(after[e.key], e.value);
        }
        reader.dispose();
        auth.debugPrimeSession(
          user: downloadUser('another-account'),
          tokens: downloadTokens(session: 'another'),
        );
        await expectLater(
          versions.restoreVersionAsCopy(
            projectDir: source,
            versionId: old.id,
            commentsSnapshot: snapshot,
          ),
          throwsA(
            isA<CloudDownloadException>().having(
              (e) => e.code,
              'code',
              'CANCELLED',
            ),
          ),
        );
        expect(await ProjectManager.listProjects(), hasLength(2));
        expect(await disk(source), sourceBefore);
      },
    );
  }
  test('cloud-bound restore without an authorized snapshot never trusts its downloaded sidecar', () async {
    final json = await ProjectManager.readProjectJson(source);
    json.addAll({
      'cloudProjectId': 'cp-1',
      'cloudAccountId': 'another-account',
    });
    await ProjectManager.writeProjectJson(source, json);
    final old = await version();
    await writeCurrent();
    final before = await disk(source);
    final restored = await versions.restoreVersionAsCopy(
      projectDir: source,
      versionId: old.id,
    );
    expect(await File('${restored.path}/comments.json').exists(), false);
    expect(await disk(source), before);
  });
  for (final missing in [true, false]) {
    test(
      'version music recovery still works when current project JSON is ${missing ? 'missing' : 'damaged'}',
      () async {
        final old = await version();
        await writeCurrent();
        final file = File('${source.path}/project.json');
        if (missing) {
          await file.delete();
        } else {
          await file.writeAsString('{');
        }
        final before = await disk(source);
        final restored = await versions.restoreVersionAsCopy(
          projectDir: source,
          versionId: old.id,
        );
        expect(
          (await ProjectManager.readProjectJson(restored))['tempoBpm'],
          120,
        );
        expect(await File('${restored.path}/comments.json').exists(), false);
        expect(await disk(source), before);
      },
    );
  }
}
