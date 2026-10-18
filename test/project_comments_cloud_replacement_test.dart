import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/project_comment_anchor_resolver.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_cache.dart';
import 'package:mixroom/helpers/cloud_project_import_context.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/project_comments_cloud_outbox.dart';
import 'package:mixroom/helpers/project_comment_assistance_cache.dart';
import 'package:mixroom/helpers/project_comment_assistance_service.dart';
import 'package:mixroom/models/project_comment_assistance.dart';
import 'package:mixroom/helpers/project_comments_cloud_store.dart';
import 'package:mixroom/helpers/project_comments_controller.dart';
import 'package:mixroom/helpers/project_comments_service.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/shared_cloud_cache_store.dart';
import 'package:mixroom/models/cloud_project_comments.dart';
import 'package:mixroom/models/project_comments.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/cloud_bundle_fixture.dart';
import 'support/cloud_comments_fixture.dart';
import 'support/cloud_download_fixture.dart';
import 'support/project_comments_fixture.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getTemporaryPath() async => '$root/tmp';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$root/docs';
}

// Actual download, checksum validation, import, replacement and registry helpers;
// only HTTP, platform directories and authentication are isolated fixtures.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root, library;
  late PathProviderPlatform prior;
  late AuthService auth;
  late File bundle;
  late CloudProjectService music;
  late ProjectCommentsService comments;
  late DownloadTestClient musicClient, commentsClient;
  final readers = <ProjectCommentsCloudReader>[];
  final outboxes = <ProjectCommentsCloudOutbox>[];
  final controllers = <ProjectCommentsController>[];
  String scope = 'shared', role = 'viewer';
  int revision = 5, reads = 0, posts = 0, readStatus = 200, musicStatus = 200;
  Future<void> Function()? beforeMusic;
  Future<http.StreamedResponse> Function(Map<String, dynamic>)? acknowledge;

  String getAccount() => role == 'owner' ? 'owner' : 'recipient';
  Map<String, dynamic> binding() =>
      cloudCommentBinding(account: getAccount(), scope: scope);
  List<Map<String, dynamic>> history() {
    final result = <Map<String, dynamic>>[];
    for (var i = 0; i < 4; i++) {
      final id = '11111111-1111-4111-8111-11111111111$i';
      final pair = cloudCommentEntries(id: id, text: '원본 의견 $i 🎵');
      final thread = pair.first['thread'] as Map<String, Object?>;
      thread['creator'] = getAccount();
      thread['anchor'] = i == 0
          ? ClipCommentAnchor.audio(
              clipRef: 'clip-1',
              sourceTimeUs: 10000,
            ).toJson()
          : i == 1
          ? ClipCommentAnchor.midi(
              clipRef: 'removed-midi',
              sourceBeat: 1,
            ).toJson()
          : TimelineCommentAnchor(timeUs: 20000).toJson();
      thread['creationContext'] = {
        ...(thread['creationContext'] as Map<String, Object?>),
        'timeUs': 20000,
        'laneRef': null,
        if (i < 2) 'clipRef': i == 0 ? 'clip-1' : 'removed-midi',
      }..removeWhere((key, value) => value == null);
      (pair.last['message'] as Map<String, Object?>).addAll({
        'authorRef': getAccount(),
        'id': 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa$i',
      });
      if (i == 2) {
        thread.addAll({
          'status': 'resolved',
          'resolvedBy': getAccount(),
          'resolvedAtUtc': commentCreatedAt,
        });
      }
      if (i == 3) {
        thread['deletedAtUtc'] = commentCreatedAt;
        (pair.last['message'] as Map<String, Object?>).addAll({
          'originalText': '',
          'deletedAtUtc': commentCreatedAt,
        });
      }
      result.addAll(pair);
      if (i == 0) {
        result.add({
          'kind': 'message',
          'thread_id': id,
          'message': {
            ...commentMessageJson(
              id: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
              text: '기존 답글',
            ),
            'version': 1,
            'authorRef': getAccount(),
            'provenance': 'serverVerified',
          },
        });
      }
    }
    return result;
  }

  CloudProjectCommentsTarget target(Map<String, dynamic> json) =>
      CloudProjectCommentsTarget.fromProject(
        json,
        accountId: getAccount(),
        access: scope == 'shared' && role != 'owner'
            ? DawProjectAccessContext.fromAuthorization(
                auth: auth,
                ownerDisplayName: 'Owner',
                authorization: {
                  'owner_user_id': 'owner',
                  'project_id': 'cp-1',
                  'group_id': 'cp-1',
                  'role': role,
                  'revision': revision,
                  'member_kind': 'original',
                },
              )
            : null,
      );
  ProjectCommentsCloudReader reader(Map<String, dynamic> json) {
    final r = ProjectCommentsCloudReader(
      library: library,
      operation: CloudDownloadOperation(auth),
      target: target(json),
      service: comments,
    );
    readers.add(r);
    return r;
  }

  void configure({String nextScope = 'shared', String nextRole = 'viewer'}) {
    scope = nextScope;
    role = nextRole;
    auth.debugPrimeSession(
      user: downloadUser(getAccount()),
      tokens: downloadTokens(),
    );
  }

  Map<String, dynamic> listing() => {
    'document_revision': revision,
    if (scope != 'shared') 'group_id': '',
    if (scope == 'workspace') ...{
      'workspace_id': 'ws-1',
      'organization_id': 'org-1',
    },
  };
  // Legacy UI callers use the same download/import helpers, followed by their
  // existing association write. Workspace downloads deliberately stay legacy.
  Future<Directory> open({
    ProjectMeta? local,
    Future<void> Function(Directory)? beforeUpdate,
    bool replaceDraft = false,
  }) async {
    final cloud = downloadProject(listing());
    final op = CloudDownloadOperation(auth);
    try {
      if (scope == 'shared') {
        return await VerifiedCloudProjectCache(music).downloadAndCommit(
          auth: auth,
          cloud: cloud,
          operation: op,
          local: local,
          audioStrategy: ImportAudioStrategy.keepAsBundled,
          beforeUpdate: beforeUpdate,
          replaceDraft: replaceDraft,
        );
      }
      expect(music.usesAuthenticatedDownload(cloud), false);
      final download = await music.downloadBundle(auth: auth, project: cloud);
      try {
        final dir =
            local?.dir ??
            await ProjectBundleImport.importMixroomBundle(
              bundleFile: download.file,
              audioStrategy: ImportAudioStrategy.keepAsBundled,
              isCloudDownload: true,
            );
        if (local != null) {
          await ProjectBundleImport.updateProjectFromMixroomBundle(
            projectDir: dir,
            bundleFile: download.file,
            audioStrategy: ImportAudioStrategy.keepAsBundled,
          );
        }
        final json = await ProjectManager.readProjectJson(dir);
        json.addAll({
          'cloudProjectId': 'cp-1',
          'cloudAccountId': getAccount(),
          if (scope == 'workspace') ...{
            'cloudWorkspaceId': 'ws-1',
            'cloudOrganizationId': 'org-1',
          },
        });
        await ProjectManager.writeProjectJson(dir, json);
        return dir;
      } finally {
        await download.cleanup();
      }
    } finally {
      op.dispose();
    }
  }

  Future<ProjectMeta> meta(Directory dir) async =>
      (await ProjectManager.listProjects()).singleWhere(
        (m) => m.dir.path == dir.path,
      );
  Future<void> until(bool Function() ready) async {
    for (var i = 0; i < 500 && !ready(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(ready(), true, reason: 'Comment fixture did not settle');
  }

  Future<Map<String, List<int>>> disk(Directory directory) async {
    final files = <String, List<int>>{};
    if (await directory.exists()) {
      await for (final f in directory.list(recursive: true)) {
        if (f is File) {
          files[f.path.substring(directory.path.length)] = await f
              .readAsBytes();
        }
      }
    }
    return files;
  }

  Future<Map<String, List<int>>> discussionDisk() =>
      disk(Directory('${library.path}/.project_comments_v1'));
  Future<Map<String, dynamic>> journal(ProjectCommentsCloudReader r) async =>
      jsonDecode(
        await File('${r.canonicalDirectoryFor(r.binding!).path}/comments.json')
            .readAsString(),
      ) as Map<String, dynamic>;

  ProjectCommentThread localThread({
    String id = '22222222-2222-4222-8222-222222222222',
  }) => ProjectCommentThread.fromJson({
    ...commentThreadJson(id: id),
    'memberRef': 'cp-1',
    'creator': getAccount(),
    'messages': [
      {
        ...commentMessageJson(id: '44444444-4444-4444-8444-444444444444'),
        'authorRef': getAccount(),
      },
    ],
  });
  Future<ProjectCommentsCloudOutbox> seed(
    Directory dir, {
    bool pending = true,
  }) async {
    final r = reader(await ProjectManager.readProjectJson(dir));
    final cached = await r.fetchAndCache();
    expect(cached.document.threads, hasLength(4));
    final source = cached.document.threads.first;
    final request = CommentAssistanceRequest.capture(
      document: cached.document, threadId: source.id,
      messageId: source.messages.first.id, canLocate: false,
      project: CommentAssistanceProjectSnapshot(tempo: 120,
        meterNumerator: 4, meterDenominator: 4, musicDigest: 'opening'));
    expect(await ProjectCommentAssistanceCache.cloud(r).save(request,
      CommentAssistanceResult(requestId: request.requestId,
        sourceFingerprint: request.sourceFingerprint, text: 'PRIVATE AI ADVICE 한국어'), auth), isTrue);
    final box = ProjectCommentsCloudOutbox(r);
    outboxes.add(box);
    await box.load();
    if (pending) {
      await box.enqueue(localThread());
      final threads = cached.document.threads;
      await box.enqueueReply(
        threads[0],
        ProjectCommentMessage.fromJson({
          ...commentMessageJson(id: '33333333-3333-4333-8333-333333333333'),
          'authorRef': getAccount(),
        }),
      );
      await box.enqueueMessageChange(
        threads[1],
        threads[1].messages.first,
        '수정 대기',
        delete: false,
      );
      await box.enqueueResolution(threads[2], false);
      await box.enqueueMessageChange(
        threads[0],
        threads[0].messages.last,
        '',
        delete: true,
      );
      await until(() => !box.sending && posts >= 4);
    }
    await box.saveDrafts({
      'new': {
        'text': 'Private composer 초안',
        'anchor': commentThread().anchor.toJson(),
        'context': commentThread().creationContext.toJson(),
      },
      cached.document.threads.first.id: {'text': 'Private reply 초안'},
    });
    return box;
  }

  Future<void> destinationAnnotations(Directory dir) async {
    await File('${dir.path}/comments.json')
        .writeAsString(jsonEncode(commentDocumentJson()));
    await File('${dir.path}/comments.json.recovery')
        .writeAsString('original recoverable bytes');
    await File('${dir.path}/comments.json.tmp')
        .writeAsString('original temporary bytes');
  }

  Future<Map<String, List<int>>> annotationDisk(Directory dir) async => {
    for (final name in [
      'comments.json',
      'comments.json.recovery',
      'comments.json.tmp',
    ])
      if (await File('${dir.path}/$name').exists())
        name: await File('${dir.path}/$name').readAsBytes(),
  };
  Future<void> incoming(String representation) async {
    bundle = await createCloudBundle(
      root,
      label: 'Revision $revision',
      frequencyHz: 220,
    );
    final archive = ZipDecoder().decodeBytes(await bundle.readAsBytes());
    final doc = commentDocumentJson();
    if (representation == 'metadata') {
      final text = utf8.encode(
        jsonEncode({'bundleVersion': 2, 'projectComments': doc}),
      );
      archive.addFile(ArchiveFile('meta.json', text.length, text));
    } else if (representation == 'unsupported') {
      final text = utf8.encode(
        jsonEncode({
          'bundleVersion': 2,
          'projectComments': {...doc, 'schemaVersion': 99},
        }),
      );
      archive.addFile(ArchiveFile('meta.json', text.length, text));
    } else if (representation == 'damaged') {
      archive.addFile(ArchiveFile('meta.json', 1, utf8.encode('{')));
    } else if (representation == 'sidecar') {
      final text = utf8.encode(jsonEncode(doc));
      archive.addFile(ArchiveFile('comments.json', text.length, text));
    }
    await bundle.writeAsBytes(ZipEncoder().encode(archive));
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('pro11_cloud_replacement_');
    await Directory('${root.path}/tmp').create();
    library = Directory('${root.path}/projects');
    ProjectManager.setRootDirectoryForTesting(library);
    prior = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root.path);
    auth = downloadAuth();
    configure();
    revision = 5;
    reads = 0;
    posts = 0;
    readStatus = 200;
    musicStatus = 200;
    beforeMusic = null;
    acknowledge = null;
    bundle = await createCloudBundle(root);
    musicClient = DownloadTestClient((r) async {
      if (scope != 'shared' && r.url.path.endsWith('/download')) {
        return downloadJson({
          'cloud_project': {
            ...listing(),
            'project_id': 'cp-1',
            'user_id': 'owner',
            'download_url': 'https://objects.test/music',
          },
        });
      }
      final bytes = await bundle.readAsBytes();
      if (scope != 'shared') {
        return http.StreamedResponse(Stream.value(bytes), 200);
      }
      final manifest = downloadManifest(bytes, {
        'revision': revision,
        'role': role,
      });
      if (r.method == 'POST') {
        return downloadJson(
          musicStatus == 200 ? manifest : {'code': 'ACCESS_DENIED'},
          status: musicStatus,
        );
      }
      await beforeMusic?.call();
      return downloadContent(bytes, manifest);
    });
    music = CloudProjectService(
      httpClient: musicClient,
      sharingApiBaseUrl: 'https://api.test',
      authenticatedDownloadsEnabled: true,
      viewerDownloadsEnabled: true,
      editorOpeningEnabled: true,
      sharingEnabled: true,
      invitationLinksEnabled: true,
      downloadGatewayUrl: 'https://gateway.test',
    );
    commentsClient = DownloadTestClient((r) async {
      if (r.method == 'GET') {
        reads++;
        return downloadJson(
          readStatus == 200
              ? cloudCommentPage(
                  binding: binding(),
                  entries: history(),
                  revision: 20,
                )
              : {
                  'code': readStatus == 403
                      ? 'COMMENT_ACCESS_DENIED'
                      : 'UNAVAILABLE',
                },
          status: readStatus,
        );
      }
      posts++;
      final payload =
          jsonDecode((r as http.Request).body) as Map<String, dynamic>;
      if (acknowledge != null) return acknowledge!(payload);
      return downloadJson({'code': 'UNAVAILABLE'}, status: 503);
    });
    comments = ProjectCommentsService(
      httpClient: commentsClient,
      baseUrl: 'https://comments.test',
      enabled: true,
      createThreadsEnabled: true,
      repliesEnabled: true,
      resolutionEnabled: true,
      messageChangesEnabled: true,
      historyImportsEnabled: true,
    );
  });
  tearDown(() async {
    for (final c in controllers) {
      c.dispose();
    }
    controllers.clear();
    for (final b in outboxes) {
      b.dispose();
    }
    outboxes.clear();
    for (final r in readers) {
      r.dispose();
    }
    readers.clear();
    comments.close();
    music.close();
    auth.dispose();
    PathProviderPlatform.instance = prior;
    ProjectManager.setRootDirectoryForTesting(null);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await root.delete(recursive: true);
  });

  for (final stale in [false, true]) {
    test('first publication freezes legacy IDs without promoting stale prepared audio ($stale)', () async {
      final prepared = await createCloudBundle(root, plugin: true, compatible: true, stale: stale);
      final dir = await ProjectBundleImport.importMixroomBundle(bundleFile: prepared,
        audioStrategy: ImportAudioStrategy.keepAsBundled);
      final json = await ProjectManager.readProjectJson(dir);
      (json['tracks'] as List).single.remove('clipId');
      await ProjectManager.writeProjectJson(dir, json);
      if (!stale) {
        await ProjectCompatibilityService.rebaseForImportedProject(projectDir: dir, sourceProject: json, strict: true);
      }
      expect(await ProjectCompatibilityService.isCurrent(dir), !stale);
      final audio = <String, List<int>>{
        await for (final file in ProjectCompatibilityService.audioDirectoryFor(dir).list())
          if (file is File) file.path: await file.readAsBytes(),
      };
      await ProjectManager.prepareFirstPublicationClipIdentities(dir, requireWrite: () {});
      expect((await ProjectManager.readProjectJson(dir))['tracks'][0]['clipId'], isNotNull);
      expect(await ProjectCompatibilityService.isCurrent(dir), !stale);
      for (final entry in audio.entries) {
        expect(await File(entry.key).readAsBytes(), entry.value);
      }
    });
  }

  test('legacy downloaded clips share identities without rewriting protected music', () async {
    final input = ZipDecoder().decodeBytes(await bundle.readAsBytes());
    final output = Archive();
    for (final entry in input.files) {
      if (entry.name != 'project.json') { output.addFile(entry); continue; }
      final json = jsonDecode(utf8.decode(entry.content as List<int>)) as Map<String, dynamic>;
      for (final track in json['tracks'] as List) { (track as Map).remove('clipId'); }
      final bytes = utf8.encode(jsonEncode(json));
      output.addFile(ArchiveFile('project.json', bytes.length, bytes));
    }
    await bundle.writeAsBytes(ZipEncoder().encode(output));
    String? expected;
    final localIds = <String>{};
    for (final route in ['owner', 'viewer', 'editor', 'personal', 'workspace']) {
      configure(nextScope: {'personal', 'workspace'}.contains(route) ? route : 'shared',
        nextRole: {'personal', 'workspace'}.contains(route) ? 'owner' : route);
      final dir = await open();
      final disk = await File('${dir.path}/project.json').readAsBytes();
      for (var opening = 0; opening < 2; opening++) {
        final json = await ProjectManager.readProjectJson(dir);
        localIds.add(json['projectId'] as String);
        final tracks = json['tracks'] as List;
        expect(tracks.single['clipId'], isNull);
        normalizeCommentClipIdentities(tracks, json['projectId'] as String,
          cloudProjectId: json['cloudProjectId'] as String);
        expected ??= tracks.single['clipId'] as String;
        expect(tracks.single['clipId'], expected, reason: '$route opening $opening');
        expect(await File('${dir.path}/project.json').readAsBytes(), disk);
      }
    }
    expect(localIds.length, greaterThan(1));
    expect(reads, 0); expect(posts, 0);
  });

  for (final route in ['owner', 'viewer', 'editor', 'personal', 'workspace']) {
    test(
      '$route actual replacement retains discussion, paused commands, deadlines and private composers',
      () async {
        configure(
          nextScope: {'personal', 'workspace'}.contains(route)
              ? route
              : 'shared',
          nextRole: route == 'personal' || route == 'workspace'
              ? 'owner'
              : route,
        );
        final dir = await open();
        final box = await seed(dir);
        final r = readers.single;
        await destinationAnnotations(dir);
        final before = await discussionDisk(),
            annotations = await annotationDisk(dir);
        final queued =
            (await journal(r))['_device']['pendingOperations'] as List;
        expect(queued, hasLength(5));
        expect(
          queued.any((p) => p['attempts'] > 0 && p['nextAttemptAt'] != null),
          true,
        );
        box.dispose();
        outboxes.remove(
          box,
        ); // Deliberately paused delivery, with its durable retry intact.
        final calls = [reads, posts];
        revision = 6;
        await incoming('metadata');
        final updated = await open(local: await meta(dir));
        expect(updated.path, dir.path);
        expect(
          (await ProjectManager.readProjectJson(dir))['tracks'][0]['label'],
          'Revision 6',
        );
        expect(
          await File('${dir.path}/audio/tone.wav').readAsBytes(),
          cloudToneWav(frequencyHz: 220),
        );
        expect(await discussionDisk(), before);
        expect(await annotationDisk(dir), annotations);
        expect([reads, posts], calls);
        final reopened = reader(await ProjectManager.readProjectJson(dir));
        final snapshot = await reopened.loadCached();
        expect(
          snapshot.state!.document.toJson(),
          (await r.loadCached()).state!.document.toJson(),
        );
        final recovered = ProjectCommentsCloudOutbox(reopened);
        outboxes.add(recovered);
        await recovered.load();
        expect(recovered.drafts['new'], box.drafts['new']);
        expect(recovered.drafts.keys, box.drafts.keys);
        expect(await discussionDisk(), before);
      },
    );
  }

  for (final representation in [
    'absent',
    'metadata',
    'sidecar',
    'damaged',
    'unsupported',
  ]) {
    test(
      '$representation incoming annotations cannot replace or seed canonical history on replacement or re-download',
      () async {
        configure(nextRole: 'owner');
        final dir = await open();
        final box = await seed(dir);
        box.dispose();
        outboxes.remove(box);
        final before = await discussionDisk();
        final calls = [reads, posts];
        revision = 6;
        await incoming(representation);
        await open(local: await meta(dir));
        expect(await discussionDisk(), before);
        await dir.delete(recursive: true);
        await dir.create(); // Occupy the old path to exercise a new directory.
        final fresh = await open();
        expect(fresh.path, isNot(dir.path));
        final r = reader(await ProjectManager.readProjectJson(fresh));
        await r.loadCached();
        expect(
          r.binding!.canonicalIdentity,
          readers.first.binding!.canonicalIdentity,
        );
        final restored = ProjectCommentsCloudOutbox(r);
        outboxes.add(restored);
        await restored.load();
        // Download-origin portable annotations are never eligible owner history.
        if (representation != 'damaged' && representation != 'unsupported') {
          await restored.prepareLocalHistory(fresh, allowNew: true);
          expect(restored.hasRecordedHistory, false);
        }
        expect(await discussionDisk(), before);
        expect([reads, posts], calls);
      },
    );
  }

  test('recipient re-download and concurrent opens retain one discussion after the managed directory disappears', () async {
    final dir = await open();
    final box = await seed(dir);
    box.dispose();
    outboxes.remove(box);
    final before = await discussionDisk();
    final calls = [reads, posts];
    await dir.delete(recursive: true);
    revision = 6;
    await incoming('sidecar');
    final results = await Future.wait([open(), open(), open()]);
    expect(results.map((d) => d.path).toSet(), hasLength(1));
    final r = reader(await ProjectManager.readProjectJson(results.first));
    expect((await r.loadCached()).state!.document.threads, hasLength(4));
    expect(await discussionDisk(), before);
    expect([reads, posts], calls);
  });

  test('an independent comment acknowledgement held across replacement is committed once', () async {
    final dir = await open();
    final box = await seed(dir, pending: false);
    final r = readers.single;
    final held = Completer<void>();
    acknowledge = (p) async {
      await held.future;
      final thread = {...localThread().toJson()}..remove('messages');
      thread['version'] = 1;
      final message = {
        ...localThread().messages.single.toJson(),
        'version': 1,
        'provenance': 'serverVerified',
      };
      return downloadJson({
        'acknowledgement': {
          'operation_id': p['operation_id'],
          'type': 'create_thread',
          'document_id': r.binding!.documentId,
          'thread_id': p['thread_id'],
          'message_id': p['message_id'],
          'thread_version': 1,
          'message_version': 1,
          'revision': 21,
          'server_created_at_utc': commentCreatedAt,
        },
        'entries': [
          {'kind': 'thread', 'thread': thread},
          {'kind': 'message', 'thread_id': p['thread_id'], 'message': message},
        ],
      });
    };
    await box.enqueue(localThread());
    await until(() => posts == 1);
    final pending = await journal(r);
    final before = await discussionDisk();
    revision = 6;
    await incoming('damaged');
    await open(local: await meta(dir));
    expect(await discussionDisk(), before);
    r.operation.check();
    expect(box.sending, true);
    held.complete();
    await until(() => !box.sending && !box.hasPending);
    final saved = await journal(r);
    expect(saved['_device']['pendingOperations'], isEmpty);
    expect(saved['threads'], hasLength(1));
    expect(posts, 1);
    expect(pending['_device']['pendingOperations'], hasLength(1));
    final reopened = ProjectCommentsCloudOutbox(r);
    outboxes.add(reopened);
    await reopened.load();
    await reopened.drainEligible();
    expect(posts, 1);
  });

  test(
    'failure before music commit retains both music and all discussion bytes',
    () async {
      configure(nextRole: 'owner');
      final dir = await open();
      final box = await seed(dir);
      box.dispose();
      outboxes.remove(box);
      await destinationAnnotations(dir);
      final before = await discussionDisk(),
          musicBefore = await File('${dir.path}/project.json').readAsBytes();
      final annotations = await annotationDisk(dir);
      revision = 6;
      await incoming('metadata');
      await expectLater(
        open(
          local: await meta(dir),
          beforeUpdate: (_) async {
            throw const FileSystemException('Fixture precommit failure');
          },
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(await File('${dir.path}/project.json').readAsBytes(), musicBefore);
      expect(
        await File('${dir.path}/audio/tone.wav').readAsBytes(),
        cloudToneWav(),
      );
      expect(await discussionDisk(), before);
      expect(await annotationDisk(dir), annotations);
    },
  );

  for (final committed in [false, true]) {
    test(
      'interrupted asset swap recovers ${committed ? 'committed' : 'uncommitted'} music without touching annotations',
      () async {
        final dir = await open();
        final box = await seed(dir);
        box.dispose();
        outboxes.remove(box);
        await destinationAnnotations(dir);
        final before = await discussionDisk(),
            annotations = await annotationDisk(dir);
        final json = await ProjectManager.readProjectJson(dir);
        final audio = Directory('${dir.path}/audio');
        await audio.rename(
          '${audio.path}${ProjectBundleImport.outgoingUpdateSuffix}',
        );
        await audio.create();
        await File('${audio.path}/tone.wav')
            .writeAsBytes(cloudToneWav(frequencyHz: 220));
        json['tempoBpm'] = 135;
        await File('${dir.path}/${ProjectBundleImport.incomingProjectJsonName}')
            .writeAsString(jsonEncode(json));
        if (committed) {
          await File(
            '${dir.path}/${ProjectBundleImport.incomingProjectJsonName}',
          ).rename('${dir.path}/project.json');
        }
        await Directory(
          '${dir.path}/${ProjectBundleImport.incomingUpdateDirectoryName}',
        ).create();
        await ProjectBundleImport.recoverInterruptedUpdate(dir);
        expect(
          (await ProjectManager.readProjectJson(dir))['tempoBpm'],
          committed ? 135 : 120,
        );
        expect(
          await File('${audio.path}/tone.wav').readAsBytes(),
          cloudToneWav(frequencyHz: committed ? 220 : 440),
        );
        await ProjectBundleImport.recoverInterruptedUpdate(dir);
        expect(await discussionDisk(), before);
        expect(await annotationDisk(dir), annotations);
      },
    );
  }

  test('committed update awaiting registry recovery preserves discussion through restart recovery', () async {
    final dir = await open();
    final box = await seed(dir);
    box.dispose();
    outboxes.remove(box);
    await destinationAnnotations(dir);
    final before = await discussionDisk(),
        annotations = await annotationDisk(dir);
    revision = 6;
    await incoming('metadata');
    final op = CloudDownloadOperation(auth);
    addTearDown(op.dispose);
    final downloaded = await music.downloadBundle(
      auth: auth,
      project: downloadProject(listing()),
      operation: op,
    );
    addTearDown(downloaded.cleanup);
    final store = SharedCloudCacheStore(library);
    await ProjectBundleImport.updateProjectFromMixroomBundle(
      projectDir: dir,
      bundleFile: downloaded.file,
      audioStrategy: ImportAudioStrategy.keepAsBundled,
      cloudContext: CloudProjectImportContext(
        operation: op,
        verified: downloaded.verified!,
        prepareCache: (directory, document) => store.prepare(
          SharedCloudCacheRecord.incoming(
            downloaded.verified!,
            directory,
            document,
            'Owner',
          ),
        ),
        commitCache: () async {
          throw const FileSystemException('Fixture registry interruption');
        },
      ),
    );
    expect(
      (await ProjectManager.readProjectJson(dir))['cloudDocumentRevision'],
      6,
    );
    await SharedCloudCacheStore(library)
        .recoverIdentity(getAccount(), 'cp-1', 'cp-1');
    expect((await store.readFor(dir, getAccount())).verified.revision, 6);
    expect((await open()).path, dir.path);
    expect(await discussionDisk(), before);
    expect(await annotationDisk(dir), annotations);
  });

  test('account and project changes during download cannot replace the old discussion or music', () async {
    configure(nextRole: 'owner');
    final dir = await open();
    final box = await seed(dir);
    box.dispose();
    outboxes.remove(box);
    final before = await discussionDisk();
    revision = 6;
    await incoming('metadata');
    beforeMusic = () async {
      auth.debugPrimeSession(
        user: downloadUser('other'),
        tokens: downloadTokens(session: 'other'),
      );
    };
    await expectLater(
      open(local: await meta(dir)),
      throwsA(isA<CloudDownloadException>()),
    );
    expect(
      (await ProjectManager.readProjectJson(dir))['cloudDocumentRevision'],
      5,
    );
    expect(await discussionDisk(), before);
    configure(nextRole: 'owner');
    beforeMusic = null;
    await expectLater(
      open(
        local: await meta(dir),
        beforeUpdate: (directory) async {
          final json = await ProjectManager.readProjectJson(directory);
          json['cloudProjectId'] = 'other-project';
          await ProjectManager.writeProjectJson(directory, json);
        },
      ),
      throwsA(
        isA<CloudDownloadException>().having(
          (e) => e.code,
          'code',
          'LOCAL_WORK_CHANGED',
        ),
      ),
    );
    expect(
      (await ProjectManager.readProjectJson(dir))['cloudDocumentRevision'],
      5,
    );
    expect(await discussionDisk(), before);
    final other = reader({
      'cloudProjectId': 'other-project',
      'cloudAccountId': 'owner',
    });
    expect((await other.loadCached()).state, isNull);
    expect(other.canCreate, false);
  });

  test('same-account session replacement cancels music independently and reuses the durable discussion on reopen', () async {
    configure(nextRole: 'owner');
    final dir = await open();
    final box = await seed(dir);
    box.dispose();
    outboxes.remove(box);
    final before = await discussionDisk();
    revision = 6;
    await incoming('sidecar');
    beforeMusic = () async {
      auth.debugPrimeSession(
        user: downloadUser('owner'),
        tokens: downloadTokens(session: 'new-session'),
      );
    };
    await expectLater(
      open(local: await meta(dir)),
      throwsA(
        isA<CloudDownloadException>().having(
          (e) => e.code,
          'code',
          'CANCELLED',
        ),
      ),
    );
    expect(
      (await ProjectManager.readProjectJson(dir))['cloudDocumentRevision'],
      5,
    );
    final reopened = reader(await ProjectManager.readProjectJson(dir));
    expect((await reopened.loadCached()).state!.document.threads, hasLength(4));
    expect(await discussionDisk(), before);
  });

  test('interrupted final JSON rename recovers committed music and retains discussion', () async {
    final dir = await open();
    final box = await seed(dir);
    box.dispose();
    outboxes.remove(box);
    await destinationAnnotations(dir);
    final before = await discussionDisk(),
        annotations = await annotationDisk(dir);
    await File('${dir.path}/project.json')
        .rename('${dir.path}/${ProjectBundleImport.incomingProjectJsonName}');
    await ProjectBundleImport.recoverInterruptedUpdate(dir);
    expect(
      (await ProjectManager.readProjectJson(dir))['cloudDocumentRevision'],
      5,
    );
    expect(await discussionDisk(), before);
    expect(await annotationDisk(dir), annotations);
    expect((await open()).path, dir.path);
  });

  test('Editor music conflict keeps its recovery draft without splitting or copying the canonical discussion', () async {
    configure(nextRole: 'editor');
    final dir = await open();
    final box = await seed(dir);
    box.dispose();
    outboxes.remove(box);
    final before = await discussionDisk();
    final json = await ProjectManager.readProjectJson(dir);
    json['tempoBpm'] = 135;
    await ProjectManager.writeProjectJson(dir, json);
    revision = 6;
    await incoming('metadata');
    await expectLater(
      open(local: await meta(dir)),
      throwsA(
        isA<CloudDownloadException>().having(
          (e) => e.code,
          'code',
          'LOCAL_WORK_CHANGED',
        ),
      ),
    );
    expect((await ProjectManager.readProjectJson(dir))['tempoBpm'], 135);
    await open(local: await meta(dir), replaceDraft: true);
    expect((await ProjectManager.readProjectJson(dir))['tempoBpm'], 120);
    final preserved = await library
        .list(recursive: true)
        .where((f) => f is File && f.path.endsWith('/.draft.json'))
        .toList();
    expect(preserved, hasLength(1));
    final recovery = (preserved.single as File).parent;
    expect((await ProjectManager.readProjectJson(recovery))['tempoBpm'], 135);
    expect(await File('${recovery.path}/comments.json').exists(), false);
    expect(await discussionDisk(), before);
  });

  test('offline reopen and Editor to Viewer replacement preserve commenting; revoked read grants no capability', () async {
    configure(nextRole: 'editor');
    final dir = await open();
    final box = await seed(dir);
    box.dispose();
    outboxes.remove(box);
    final before = await discussionDisk();
    role = 'viewer';
    revision = 6;
    await incoming('sidecar');
    await open(local: await meta(dir));
    expect(
      (await SharedCloudCacheStore(
        library,
      ).readFor(dir, getAccount())).currentRole,
      'viewer',
    );
    expect(await discussionDisk(), before);
    readStatus = 503;
    final c = ProjectCommentsController(
      directory: dir,
      authorRef: getAccount(),
      authorDisplaySnapshot: const {'displayName': 'Member'},
      originalLanguage: 'ko',
      enabled: true,
      cloudReader: reader(await ProjectManager.readProjectJson(dir)),
    );
    controllers.add(c);
    await c.load();
    expect(c.canPost, true);
    expect(c.composer.text, 'Private composer 초안');
    c.openThread('11111111-1111-4111-8111-111111111110');
    expect(c.replyComposer.text, 'Private reply 초안');
    expect(c.canReply, false); // A pending deletion already gates this thread.
    c.openThread('11111111-1111-4111-8111-111111111111');
    expect(c.canReply, true);
    expect(c.document.threads.any((t) => t.isDeleted), true);
    c.dispose();
    controllers.remove(c);
    final retained = await discussionDisk();
    musicStatus = 403;
    await expectLater(
      open(local: await meta(dir)),
      throwsA(
        isA<CloudDownloadException>().having(
          (e) => e.deniesAccess,
          'access denied',
          true,
        ),
      ),
    );
    readStatus = 403;
    final revoked = reader(await ProjectManager.readProjectJson(dir));
    await expectLater(
      revoked.fetchAndCache(),
      throwsA(isA<ProjectCommentsCloudException>()),
    );
    expect(revoked.canCreate, false);
    expect(revoked.canReply, false);
    expect(await discussionDisk(), retained);
  });
}
