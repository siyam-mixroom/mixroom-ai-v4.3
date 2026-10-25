import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/project_comments_cloud_import.dart';
import 'package:mixroom/helpers/project_comment_anchor_resolver.dart';
import 'package:mixroom/helpers/project_comments_cloud_outbox.dart';
import 'package:mixroom/helpers/project_comments_cloud_portability.dart';
import 'package:mixroom/helpers/project_comments_cloud_store.dart';
import 'package:mixroom/helpers/project_comments_controller.dart';
import 'package:mixroom/helpers/project_comments_service.dart';
import 'package:mixroom/helpers/project_comments_publication_handoff.dart';
import 'package:mixroom/helpers/cloud_project_cache.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';
import 'package:mixroom/models/cloud_project_comments.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/cloud_comments_fixture.dart';
import 'support/cloud_download_fixture.dart';
import 'support/project_comments_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root, source;
  late AuthService auth;
  late ProjectCommentsService service;
  late DownloadTestClient client;
  final controllers = <ProjectCommentsController>[];
  final readers = <ProjectCommentsCloudReader>[];
  final outboxes = <ProjectCommentsCloudOutbox>[];
  final posts = <Map<String, dynamic>>[];
  final receipts = <String, Map<String, dynamic>>{};
  final threads = <String, Map<String, dynamic>>{};
  final messages = <String, List<Map<String, dynamic>>>{};
  var revision = 0, gets = 0, postStatus = 200;
  var offline = false, lostAck = false, canImport = true;
  String scope = 'personal';
  String projectRef = 'cp-1';
  final registrations = <void Function()>[];
  Future<void> Function()? beforePost, beforeGet;

  Map<String, dynamic> project() => {
    'projectId': 'local-project',
    'cloudProjectId': projectRef,
    'cloudAccountId': auth.signedInUser!.userId,
    if (scope == 'shared') 'cloudGroupId': projectRef,
    if (scope == 'workspace') ...{
      'cloudWorkspaceId': 'ws-1',
      'cloudOrganizationId': 'org-1',
    },
    'tracks': <Object?>[],
  };
  Map<String, dynamic> binding() => {
    ...cloudCommentBinding(
      scope: scope,
      project: projectRef,
      canonical: projectRef,
    ),
    if (scope == 'shared') 'group_id': projectRef,
  };
  List<Map<String, dynamic>> entries(String id) => [
    {'kind': 'thread', 'thread': threads[id]},
    for (final message in messages[id]!)
      {'kind': 'message', 'thread_id': id, 'message': message},
  ];
  Future<void> saveSource({
    ProjectCommentsDocument? document,
    Map<String, Object?>? device,
  }) async {
    await File('${source.path}/project.json')
        .writeAsString(jsonEncode(project()));
    await const ProjectCommentsStore().update(
      source,
      (_) => ProjectCommentsState(
        document: document ?? history(),
        device:
            device ??
            const {'localHistorySource': true, 'drafts': 'PRIVATE-DRAFT'},
      ),
    );
  }

  ProjectCommentsCloudReader reader() {
    final value = ProjectCommentsCloudReader(
      library: root,
      operation: CloudDownloadOperation(auth),
      target: CloudProjectCommentsTarget.fromProject(
        project(),
        accountId: 'owner',
      ),
      service: service,
    );
    readers.add(value);
    return value;
  }

  Future<ProjectCommentsController> open() async {
    final controller = ProjectCommentsController(
      directory: source,
      authorRef: 'owner',
      authorDisplaySnapshot: const {'displayName': 'Owner'},
      originalLanguage: 'en',
      cloudReader: reader(),
    );
    controllers.add(controller);
    await controller.load();
    return controller;
  }

  Future<void> settle([bool Function()? condition]) async {
    // A persisted retry waits at least two seconds before doing its disk work.
    // Allow the same flow to settle when the full suite is compiling in parallel.
    for (var i = 0; i < 3000; i++) {
      if (condition?.call() ?? controllers.last.canRetryCloud == false) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        if (condition?.call() ?? controllers.last.canRetryCloud == false) {
          return;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    fail(
      'Cloud import did not settle. posts=${posts.length}, error=${controllers.isEmpty ? null : controllers.last.lastError}',
    );
  }

  Future<Map<String, dynamic>> journal(ProjectCommentsCloudReader r) async =>
      jsonDecode(
        await File('${r.canonicalDirectoryFor(r.binding!).path}/comments.json')
            .readAsString(),
      );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('pro11_history_');
    source = await Directory('${root.path}/owned').create();
    ProjectManager.setRootDirectoryForTesting(root);
    auth = downloadAuth();
    revision = gets = 0;
    postStatus = 200;
    offline = lostAck = false;
    canImport = true;
    scope = 'personal';
    projectRef = 'cp-1';
    beforePost = null;
    beforeGet = null;
    posts.clear();
    receipts.clear();
    threads.clear();
    messages.clear();
    client = DownloadTestClient((request) async {
      if (request.method == 'GET') {
        gets++;
        await beforeGet?.call();
        if (offline) {
          return downloadJson({'code': 'COMMENTS_UNAVAILABLE'}, status: 503);
        }
        final page = cloudCommentPage(
          binding: binding(),
          revision: revision,
          entries: threads.keys.expand(entries).toList(),
        );
        (page['capabilities'] as Map)['canImportComments'] = canImport;
        (page['capabilities']['operations'] as List).addAll(<String>[
          'import_thread',
          'import_reply',
        ]);
        return downloadJson(page);
      }
      final payload =
          jsonDecode((request as http.Request).body) as Map<String, dynamic>;
      posts.add(payload);
      await beforePost?.call();
      if (offline || postStatus != 200) {
        return downloadJson({
          'code': offline ? 'COMMENTS_UNAVAILABLE' : 'COMMENT_IMPORT_DENIED',
        }, status: offline ? 503 : postStatus);
      }
      final operation = payload['operation_id'] as String;
      if (!receipts.containsKey(operation)) {
        final id = payload['thread_id'] as String;
        final raw = payload['historical_message'] as Map;
        final message = <String, dynamic>{
          ...raw,
          'id': payload['message_id'],
          'version': 1,
          'provenance': 'imported',
          'importedBy': 'owner',
          'importedAtUtc': commentCreatedAt,
          'serverCreatedAtUtc': commentCreatedAt,
        };
        if (payload['type'] == 'import_thread') {
          if (threads.containsKey(id)) {
            return downloadJson({'code': 'COMMENT_ID_CONFLICT'}, status: 409);
          }
          threads[id] = {
            ...payload['historical_thread'],
            'id': id,
            'memberRef': projectRef,
            'version': 1,
            'creator': raw['authorRef'],
            'createdAtUtc': raw['createdAtUtc'],
            'anchor': payload['anchor'],
            'creationContext': payload['creation_context'],
            'provenance': 'imported',
            'importedBy': 'owner',
            'importedAtUtc': commentCreatedAt,
            if (payload['historical_thread']['resolvedBy'] != null)
              'resolutionProvenance': 'imported',
          };
          messages[id] = [message];
        } else {
          if (threads[id]?['deletedAtUtc'] != null) {
            return downloadJson({
              'code': 'COMMENT_THREAD_DELETED',
            }, status: 409);
          }
          messages[id]!.add(message);
        }
        receipts[operation] = {
          'acknowledgement': {
            'type': payload['type'],
            'operation_id': operation,
            'document_id': cloudCommentDocumentId(projectRef),
            'thread_id': id,
            'thread_version': threads[id]!['version'],
            'message_id': payload['message_id'],
            'message_version': 1,
            'revision': ++revision,
            'server_created_at_utc': commentCreatedAt,
          },
          'entries': [
            entries(id).first,
            {'kind': 'message', 'thread_id': id, 'message': message},
          ],
        };
      }
      if (lostAck) {
        lostAck = false;
        return downloadJson({'code': 'UNCERTAIN'}, status: 503);
      }
      return downloadJson(receipts[operation]!);
    });
    service = ProjectCommentsService(
      httpClient: client,
      baseUrl: 'https://api.test',
      enabled: true,
      createThreadsEnabled: true,
      repliesEnabled: true,
      resolutionEnabled: true,
      messageChangesEnabled: true,
      historyImportsEnabled: true,
    );
  });
  tearDown(() async {
    for (final unregister in registrations) {
      unregister();
    }
    registrations.clear();
    ProjectManager.setRootDirectoryForTesting(null);
    for (final controller in controllers) {
      controller.dispose();
    }
    for (final outbox in outboxes) {
      outbox.dispose();
    }
    for (final r in readers) {
      r.dispose();
    }
    controllers.clear();
    outboxes.clear();
    readers.clear();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    service.close();
    auth.dispose();
    await root.delete(recursive: true);
  });

  Future<ProjectCommentsController> localController() async {
    final c = ProjectCommentsController(
      directory: source,
      authorRef: 'account:owner',
      authorDisplaySnapshot: const {'displayName': 'Owner'},
      originalLanguage: 'ko',
      enabled: true,
    );
    controllers.add(c);
    await c.load();
    registrations.add(
      ProjectCommentsPublicationHandoff.register(
        auth: auth,
        controller: c,
        service: service,
        requireCurrent: () {},
      ),
    );
    return c;
  }

  Future<void> handoff() async {
    await ProjectCommentsPublicationHandoff.afterPublication(
      auth: auth,
      sessionGeneration: auth.sessionGeneration,
      directory: source,
      localProjectId: 'local-project',
      publication: downloadProject({
        'project_id': projectRef,
        'local_project_id': 'local-project',
        'group_id': scope == 'shared' ? projectRef : '',
        'workspace_id': scope == 'workspace' ? 'ws-1' : '',
        'organization_id': scope == 'workspace' ? 'org-1' : '',
      }),
      service: service,
    );
  }

  test(
    'new Education project comments survive the first cloud upload',
    () async {
      scope = 'workspace';
      final unpublished = {...project()}..remove('cloudProjectId');
      await File('${source.path}/project.json')
          .writeAsString(jsonEncode(unpublished));
      final c = await localController();
      final anchor = commentThread();
      c.beginDraft(anchor.anchor, anchor.creationContext);
      c.composer.text = 'Feedback before the first upload';
      expect(await c.post(), true);
      expect(c.isCloud, false);
      expect(gets, 0);
      expect(posts, isEmpty);
      final operation = CloudDownloadOperation(auth);
      try {
        final snapshot =
            await ProjectCommentsPublicationHandoff.snapshotForPublication(
              directory: source,
              operation: operation,
              project: unpublished,
            );
        expect(
          snapshot.document!.threads.single.messages.single.originalText,
          'Feedback before the first upload',
        );
      } finally {
        operation.dispose();
      }
      await File('${source.path}/project.json')
          .writeAsString(jsonEncode(project()));
      await handoff();
      await settle(() => receipts.length == 1 && !c.canRetryCloud);
      expect(c.isCloud, true, reason: '${c.lastError}');
      expect(c.cloudReader!.binding!.scope, 'workspace');
      expect(c.cloudReader!.binding!.workspaceId, 'ws-1');
      expect(
        c.threads.single.messages.single.originalText,
        'Feedback before the first upload',
      );
    },
  );

  test('an empty open editor does not invent a portable discussion or annotation files', () async {
    await File('${source.path}/project.json')
        .writeAsString(jsonEncode(project()));
    await localController();
    final op = CloudDownloadOperation(auth);
    try {
      final captured =
          await ProjectCommentsPublicationHandoff.snapshotForPublication(
            directory: source,
            operation: op,
            project: project(),
          );
      expect(captured.document, isNull);
      expect(await File('${source.path}/comments.json').exists(), false);
      expect(gets, 0);
      expect(posts, isEmpty);
    } finally {
      op.dispose();
    }
  });

  test(
    'publication never substitutes an unreviewed recovery discussion',
    () async {
      await saveSource();
      await File('${source.path}/comments.json').writeAsString('{damaged');
      final backup = await File('${source.path}/comments.json.recovery')
          .readAsBytes();
      var unavailable = 0;
      final op = CloudDownloadOperation(auth);
      try {
        final captured =
            await ProjectCommentsPublicationHandoff.snapshotForPublication(
              directory: source,
              operation: op,
              project: project(),
              onUnavailable: () => unavailable++,
            );
        expect(captured.document, isNull);
        expect(unavailable, 1);
        expect(
          await File('${source.path}/comments.json').readAsString(),
          '{damaged',
        );
        expect(
          await File('${source.path}/comments.json.recovery').readAsBytes(),
          backup,
        );
      } finally {
        op.dispose();
      }
    },
  );

  for (final location in ['personal', 'workspace', 'shared']) {
    test(
      'publication captures the open $location discussion without fetching or dispatching',
      () async {
        scope = location;
        await saveSource();
        final c = await localController();
        lostAck = true;
        await handoff();
        await settle(() => posts.isNotEmpty && c.canRetryCloudNow);
        c.composer.text = 'PRIVATE PUBLICATION DRAFT';
        final reads = gets, writes = posts.length;
        final op = CloudDownloadOperation(auth);
        try {
          final captured =
              await ProjectCommentsPublicationHandoff.snapshotForPublication(
                directory: source,
                operation: op,
                project: project(),
              );
          expect(
            captured.document!.documentId,
            cloudCommentDocumentId(projectRef),
          );
          expect(captured.document!.threads.single.messages, hasLength(2));
          expect(
            jsonEncode(captured.document!.toJson()),
            isNot(contains('PRIVATE PUBLICATION DRAFT')),
          );
          expect(gets, reads);
          expect(posts, hasLength(writes));
          registrations.removeLast()();
          controllers.remove(c);
          await c.flushDrafts();
          c.dispose();
          captured.validateFor(source);
          expect(captured.document!.threads.single.messages, hasLength(2));
        } finally {
          op.dispose();
        }
      },
    );

    test(
      'publication handoff keeps the open $location editor and its drafts',
      () async {
        scope = location;
        await saveSource(
          device: {
            'localHistorySource': true,
            'draftsByAuthor': {
              'account:owner': {
                'new': {'text': 'private new draft'},
                'legacy-thread': {'text': 'private reply'},
              },
              'account:someone-else': {
                'new': {'text': 'OTHER ACCOUNT SECRET'},
              },
            },
          },
        );
        final c = await localController();
        c.openThread('legacy-thread');
        c.showList();
        c.openThread('legacy-thread');
        final composer = c.composer, replyComposer = c.replyComposer;
        final before = await File('${source.path}/comments.json').readAsBytes();
        await handoff();
        expect(c.isCloud, true, reason: '${c.lastError}');
        expect(c.authorRef, 'owner');
        expect(identical(c.composer, composer), true);
        expect(identical(c.replyComposer, replyComposer), true);
        expect(c.composer.text, 'private new draft');
        expect(c.replyComposer.text, 'private reply');
        expect(c.enabled, true);
        expect(c.surface, CommentSurface.listAndThread);
        expect(
          c.selectedThreadId,
          historicalCommentId(commentDocumentId, 'thread', 'legacy-thread'),
        );
        await settle(() => receipts.length == 2 && !c.canRetryCloud);
        expect(c.threads.single.messages, hasLength(2));
        expect(
          await File('${source.path}/comments.json').readAsBytes(),
          before,
        );
        final saved = await journal(c.cloudReader!);
        expect(jsonEncode(saved), isNot(contains('OTHER ACCOUNT SECRET')));
        expect(jsonEncode(posts), isNot(contains('private new draft')));
        expect(jsonEncode(posts), isNot(contains('private reply')));
        final reads = gets;
        await handoff();
        expect(
          gets,
          reads,
          reason: 'ordinary publication must not refresh incoming comments',
        );
      },
    );
  }

  test('library publication includes eligible history before cloud bootstrap, keeping standalone export guard', () async {
    await saveSource();
    final op = CloudDownloadOperation(auth);
    try {
      final captured =
          await ProjectCommentsPublicationHandoff.snapshotForPublication(
            directory: source,
            operation: op,
            project: project(),
          );
      expect(captured.document!.toJson(), history().toJson());
      expect(gets, 0);
      expect(posts, isEmpty);
      await expectLater(
        cachedCloudCommentsPortableSnapshot(
          source: source,
          library: root,
          project: project(),
          operation: op,
        ),
        throwsStateError,
      );
    } finally {
      op.dispose();
    }
  });

  test('library publication omits an incomplete import without mutation or partial history', () async {
    await saveSource();
    final r = reader();
    await r.fetchAndCache();
    final outbox = ProjectCommentsCloudOutbox(r);
    outboxes.add(outbox);
    await outbox.load();
    await outbox.prepareLocalHistory(source, allowNew: true);
    final before = await journal(r);
    final reads = gets;
    var unavailable = 0;
    final op = CloudDownloadOperation(auth);
    try {
      final captured =
          await ProjectCommentsPublicationHandoff.snapshotForPublication(
            directory: source,
            operation: op,
            project: project(),
            onUnavailable: () => unavailable++,
          );
      expect(captured.document, isNull);
      expect(unavailable, 1);
      expect(gets, reads);
      expect(posts, isEmpty);
      expect(await journal(r), before);
    } finally {
      op.dispose();
    }
  });

  test('publication capture never trusts a downloaded sidecar or another account cache', () async {
    await saveSource(device: const {});
    final op = CloudDownloadOperation(auth);
    try {
      final captured =
          await ProjectCommentsPublicationHandoff.snapshotForPublication(
            directory: source,
            operation: op,
            project: project(),
          );
      expect(captured.document, isNull);
      final other = {...project(), 'cloudAccountId': 'someone-else'};
      final denied =
          await ProjectCommentsPublicationHandoff.snapshotForPublication(
            directory: source,
            operation: op,
            project: other,
          );
      expect(denied.document, isNull);
      captured.validateFor(source);
      auth.debugPrimeSession(
        user: downloadUser('other'),
        tokens: downloadTokens(session: 'other'),
      );
      expect(
        () => captured.validateFor(source),
        throwsA(isA<CloudDownloadException>()),
      );
    } finally {
      op.dispose();
    }
  });

  test('first publication of an existing local Frozen imports its own history once', () async {
    scope = 'shared';
    await saveSource();
    final file = File('${source.path}/project.json');
    final json = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    json['cloudMemberKind'] = 'frozen';
    await file.writeAsString(jsonEncode(json));
    final before = await File('${source.path}/comments.json').readAsBytes();
    Future<void> publish() => ProjectCommentsPublicationHandoff.afterPublication(
      auth: auth, sessionGeneration: auth.sessionGeneration, directory: source,
      localProjectId: 'local-project', service: service,
      publication: downloadProject({'project_id': projectRef, 'group_id': projectRef,
        'local_project_id': 'local-project', 'member_kind': 'frozen'}));
    await publish();
    expect(receipts, hasLength(2));
    expect(threads.values.single['memberRef'], projectRef);
    expect(messages.values.single.every((m) => m['provenance'] == 'imported'), true);
    final reads = gets, writes = posts.length;
    await publish();
    expect(gets, reads);
    expect(posts, hasLength(writes));
    expect(await File('${source.path}/comments.json').readAsBytes(), before);
  });

  test('canonical Frozen bundle context is never selected for historical import', () async {
    scope = 'shared';
    await saveSource(document: ProjectCommentsDocument(
      documentId: cloudCommentDocumentId(projectRef), threads: history().threads),
      device: const {});
    await ProjectCommentsPublicationHandoff.afterPublication(
      auth: auth, sessionGeneration: auth.sessionGeneration, directory: source,
      localProjectId: 'local-project', service: service,
      publication: downloadProject({'project_id': projectRef, 'group_id': projectRef,
        'local_project_id': 'local-project', 'member_kind': 'frozen'}));
    expect(gets, 0);
    expect(posts, isEmpty);
    expect(receipts, isEmpty);
  });

  test('library handoff drains once, retains its source, and skips completed repeats', () async {
    await saveSource();
    final sourceBytes = await File('${source.path}/comments.json')
        .readAsBytes();
    await handoff();
    expect(receipts, hasLength(2));
    expect(
      await File('${source.path}/comments.json').readAsBytes(),
      sourceBytes,
    );
    final reads = gets, writes = posts.length;
    await handoff();
    expect(gets, reads);
    expect(posts, hasLength(writes));
  });

  test('library handoff stops at persisted backoff, then reopen recovers the same receipt', () async {
    await saveSource();
    lostAck = true;
    await handoff();
    expect(posts, hasLength(1));
    final request = posts.single;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(posts, hasLength(1));
    final c = await open();
    await settle(() => receipts.length == 2 && !c.canRetryCloud);
    expect(posts[1], request);
    expect(receipts, hasLength(2));
  });

  test('failed initial bootstrap leaves offline local authoring usable and explicit retry adopts it', () async {
    await saveSource();
    final c = await localController();
    offline = true;
    await handoff();
    expect(c.isCloud, false);
    expect(c.canPost, true);
    expect(c.canRetryCloudNow, true);
    expect(c.statusMessage, contains('waiting to connect'));
    c.composer.text = 'typing while offline';
    await c.flushDrafts();
    offline = false;
    await c.retryCloudComments();
    expect(c.isCloud, true, reason: '${c.lastError}');
    expect(c.composer.text, 'typing while offline');
    await settle();
  });

  test('unavailable owner import preserves local history without granting team moderation import', () async {
    scope = 'workspace';
    canImport = false;
    await saveSource();
    final c = await localController();
    final before = await File('${source.path}/comments.json').readAsBytes();
    await handoff();
    expect(c.isCloud, false);
    expect(c.canPost, true);
    expect(c.lastError, isA<StateError>());
    expect(posts, isEmpty);
    expect(await File('${source.path}/comments.json').readAsBytes(), before);
  });

  test('existing cloud draft wins and its original local conflict remains recoverable', () async {
    await saveSource();
    final r = reader();
    await r.fetchAndCache();
    final outbox = ProjectCommentsCloudOutbox(r);
    outboxes.add(outbox);
    await outbox.load();
    await outbox.saveDrafts({
      'new': {'text': 'existing cloud draft'},
    });
    final c = await localController();
    c.composer.text = 'original local conflict';
    await c.flushDrafts();
    final before = await File('${source.path}/comments.json').readAsBytes();
    await handoff();
    expect(c.isCloud, true);
    expect(c.composer.text, 'existing cloud draft');
    expect(c.savedCloudEdits, contains('original local conflict'));
    expect(await File('${source.path}/comments.json').readAsBytes(), before);
    expect(
      await File('${source.path}/comments.json').readAsString(),
      contains('original local conflict'),
    );
    await settle();
  });

  test(
    'draft import does not restore consumed text on a repeated callback',
    () async {
      await saveSource(
        device: {
          'localHistorySource': true,
          'draftsByAuthor': {
            'account:owner': {
              'new': {'text': 'one private draft'},
            },
          },
        },
      );
      await handoff();
      final r = reader();
      await r.loadCached();
      final outbox = ProjectCommentsCloudOutbox(r);
      outboxes.add(outbox);
      await outbox.load();
      expect(outbox.drafts['new'], {'text': 'one private draft'});
      await outbox.saveDrafts({
        'new': {'text': ''},
      });
      await outbox.importLocalDrafts(commentDocumentId, 'account:owner', {
        'new': {'text': 'one private draft'},
      });
      expect(outbox.drafts['new'], {'text': ''});
    },
  );

  test('first-publication history without a canonical cache blocks silent library omission', () async {
    await saveSource();
    final operation = CloudDownloadOperation(auth);
    try {
      await expectLater(
        cachedCloudCommentsPortableSnapshot(
          source: source,
          library: root,
          project: project(),
          operation: operation,
        ),
        throwsStateError,
      );
      expect(gets, 0);
      expect(posts, isEmpty);
    } finally {
      operation.dispose();
    }
  });

  test('a library project with no annotations creates no comment files or requests', () async {
    await File('${source.path}/project.json')
        .writeAsString(jsonEncode(project()));
    await handoff();
    expect(gets, 0);
    expect(posts, isEmpty);
    expect(await File('${source.path}/comments.json').exists(), false);
    expect(
      await Directory('${root.path}/.project_comments_v1').exists(),
      false,
    );
  });

  test('empty active editor binds without inventing historical work and keeps Comments off', () async {
    await File('${source.path}/project.json')
        .writeAsString(jsonEncode(project()));
    final c = await localController();
    c.setEnabled(false);
    await handoff();
    expect(c.isCloud, true, reason: '${c.lastError}');
    expect(c.enabled, false);
    expect(c.canPost, true);
    expect(posts, isEmpty);
    expect(await File('${source.path}/comments.json').exists(), false);
  });

  test(
    'changed publication identity and account reject late handoff without HTTP',
    () async {
      await saveSource();
      await File(
        '${source.path}/project.json',
      ).writeAsString(jsonEncode({...project(), 'projectId': 'replacement'}));
      await handoff();
      expect(gets, 0);
      final generation = auth.sessionGeneration;
      auth.debugPrimeSession(
        user: downloadUser('someone-else'),
        tokens: downloadTokens(session: 'changed'),
      );
      await ProjectCommentsPublicationHandoff.afterPublication(
        auth: auth,
        sessionGeneration: generation,
        directory: source,
        localProjectId: 'local-project',
        publication: downloadProject(),
        service: service,
      );
      expect(gets, 0);
      expect(posts, isEmpty);
    },
  );

  test('comments written during bootstrap enter the frozen history without replacing the controller', () async {
    await saveSource();
    final c = await localController();
    final entered = Completer<void>(), release = Completer<void>();
    beforeGet = () async {
      entered.complete();
      await release.future;
    };
    final attempt = handoff();
    await entered.future;
    final target = c.threads.single;
    c.beginDraft(target.anchor, target.creationContext);
    c.composer.text = 'Written while the upload handoff is reading';
    expect(await c.post(), true);
    final newId = c.selectedThreadId;
    release.complete();
    await attempt;
    expect(c.isCloud, true, reason: '${c.lastError}');
    expect(c.selectedThreadId, newId);
    await settle();
    expect(receipts, hasLength(3));
    expect(c.threads, hasLength(2));
    expect(
      c.threads
          .expand((t) => t.messages)
          .any((m) => m.originalText.contains('Written while')),
      true,
    );
  });

  test(
    'simultaneous receipt callbacks share one initial read and import',
    () async {
      await saveSource();
      final entered = Completer<void>(), release = Completer<void>();
      beforeGet = () async {
        entered.complete();
        await release.future;
      };
      final first = handoff();
      await entered.future;
      final second = handoff();
      release.complete();
      await Future.wait([first, second]);
      expect(gets, 1);
      expect(receipts, hasLength(2));
    },
  );

  test('offline restart recognizes an unstaged source; staged history uses the cloud opening path', () async {
    await saveSource();
    offline = true;
    await handoff();
    expect(
      await ProjectCommentsPublicationHandoff.hasUnstagedLocalSource(
        auth: auth,
        directory: source,
        project: project(),
        service: service,
      ),
      true,
    );
    offline = false;
    await handoff();
    expect(
      await ProjectCommentsPublicationHandoff.hasUnstagedLocalSource(
        auth: auth,
        directory: source,
        project: project(),
        service: service,
      ),
      false,
    );
  });

  test('draft-only handoff is not replayed as old local text after cloud consumption', () async {
    await saveSource(
      document: ProjectCommentsDocument.empty(),
      device: {
        'localHistorySource': true,
        'draftsByAuthor': {
          'account:owner': {
            'new': {'text': 'Draft only'},
          },
        },
      },
    );
    await handoff();
    final r = reader();
    await r.loadCached();
    final outbox = ProjectCommentsCloudOutbox(r);
    outboxes.add(outbox);
    await outbox.load();
    await outbox.saveDrafts({
      'new': {'text': ''},
    });
    final reads = gets;
    await handoff();
    expect(gets, reads);
    expect(
      await ProjectCommentsPublicationHandoff.hasUnstagedLocalSource(
        auth: auth,
        directory: source,
        project: project(),
        service: service,
      ),
      false,
    );
    await outbox.load();
    expect((outbox.drafts['new'] as Map)['text'], '');
  });

  test('opening during a library handoff waits for its frozen source instead of starting a competing local writer', () async {
    await saveSource();
    final entered = Completer<void>(), release = Completer<void>();
    beforeGet = () async {
      entered.complete();
      await release.future;
    };
    final publishing = handoff();
    await entered.future;
    var decided = false;
    final opening =
        ProjectCommentsPublicationHandoff.hasUnstagedLocalSource(
          auth: auth,
          directory: source,
          project: project(),
          service: service,
        ).then((value) {
          decided = true;
          return value;
        });
    await Future<void>.delayed(Duration.zero);
    expect(decided, false);
    release.complete();
    await publishing;
    expect(await opening, false);
    expect(receipts, hasLength(2));
    beforeGet = null;
    final c = await open();
    expect(c.isCloud, true);
    expect(c.threads.single.messages, hasLength(2));
  });

  for (final reopen in [false, true]) {
    test(
      'personal-to-shared acknowledgement keeps its ${reopen ? 'reopened cloud' : 'adopted local'} editor snapshot and canonical export without a read',
      () async {
        await saveSource();
        var c = await localController();
        await handoff();
        await settle();
        if (reopen) {
          registrations.removeLast()();
          controllers.remove(c);
          c.dispose();
          c = await open();
          registrations.add(
            ProjectCommentsPublicationHandoff.register(
              auth: auth,
              controller: c,
              service: service,
              requireCurrent: () {},
            ),
          );
        }
        final canonical = c.cloudReader!.canonicalDirectoryFor(
          c.cloudReader!.binding!,
        );
        final reads = gets;
        scope = 'shared';
        await File('${source.path}/project.json')
            .writeAsString(jsonEncode(project()));
        await handoff();
        expect(gets, reads);
        expect(c.cloudReader!.binding!.scope, 'shared');
        expect(
          c.cloudReader!.canonicalDirectoryFor(c.cloudReader!.binding!).path,
          canonical.path,
        );
        expect((await c.portableSnapshot()).document!.threads, hasLength(1));
        expect(c.canPost, true);
        expect(receipts, hasLength(2));
      },
    );
  }

  test('first publication freezes legacy IDs before comments can arrive during upload', () async {
    await saveSource();
    final local = {...project(), 'name': 'Legacy local', 'tracks': <dynamic>[
      {'clipType': 'midi', 'rowIndex': 0, 'midiNotes': <Object?>[]},
    ]}..remove('cloudProjectId')..remove('cloudAccountId');
    await File('${source.path}/project.json').writeAsString(jsonEncode(local));
    final expected = jsonDecode(jsonEncode(local['tracks'])) as List;
    normalizeCommentClipIdentities(expected, local['projectId'] as String);
    final operation = CloudDownloadOperation(auth);
    try {
      await ProjectManager.prepareFirstPublicationClipIdentities(source, requireWrite: operation.check);
      final snapshot = await ProjectManager.readProjectJson(source);
      expect(snapshot['tracks'], expected);
      final bytes = await File('${source.path}/project.json').readAsBytes();
      await ProjectManager.prepareFirstPublicationClipIdentities(source, requireWrite: operation.check);
      expect(await File('${source.path}/project.json').readAsBytes(), bytes);
      // This comment arrives after music capture, before association succeeds.
      final discussion = jsonDecode(jsonEncode(history().toJson())) as Map<String, dynamic>;
      final thread = (discussion['threads'] as List).single;
      thread['anchor'] = ClipCommentAnchor.midi(clipRef: expected.single['clipId'], sourceBeat: 1).toJson();
      (thread['creationContext'] as Map)['clipRef'] = expected.single['clipId'];
      await const ProjectCommentsStore().update(source, (_) => ProjectCommentsState(
        document: ProjectCommentsDocument.fromJson(discussion), device: const {'localHistorySource': true}));
      await acknowledgeLegacyCloudUpload(directory: source, snapshot: snapshot,
        publication: downloadProject({'project_id': projectRef, 'group_id': '',
          'local_project_id': 'local-project', 'document_revision': 1}),
        operation: operation, commentsService: service);
      await handoff();
      expect(receipts, hasLength(2));
      final reopened = await ProjectManager.readProjectJson(source);
      normalizeCommentClipIdentities(reopened['tracks'] as List, reopened['projectId'] as String,
        cloudProjectId: reopened['cloudProjectId'] as String);
      expect(reopened['tracks'], expected);
      expect(threads.values.single['anchor'], thread['anchor']);
    } finally { operation.dispose(); }
  });

  test('guarded legacy acknowledgment initiates personal and team handoff after music success', () async {
    for (final location in ['personal', 'workspace']) {
      threads.clear();
      messages.clear();
      receipts.clear();
      posts.clear();
      revision = 0;
      scope = location;
      // Finish the preceding independent destination before replacing the source.
      projectRef = location == 'personal' ? 'cp-1' : 'team-project';
      await saveSource();
      final snapshot = {
        ...project(),
        'name': 'Original',
        'cloudDocumentRevision': 0,
      };
      snapshot.remove('cloudProjectId');
      snapshot.remove('cloudAccountId');
      await File('${source.path}/project.json')
          .writeAsString(jsonEncode(snapshot));
      final operation = CloudDownloadOperation(auth);
      try {
        await acknowledgeLegacyCloudUpload(
          directory: source,
          snapshot: snapshot,
          publication: downloadProject({
            'project_id': projectRef,
            'group_id': '',
            'local_project_id': 'local-project',
            'document_revision': 1,
            'workspace_id': location == 'workspace' ? 'ws-1' : '',
            'organization_id': location == 'workspace' ? 'org-1' : '',
          }),
          operation: operation,
          commentsService: service,
        );
        final current = await ProjectManager.readProjectJson(source);
        expect(current['cloudProjectId'], projectRef);
        await handoff();
        expect(receipts.length, 2);
      } finally {
        operation.dispose();
      }
    }
  });

  for (final location in ['personal', 'workspace', 'shared']) {
    test(
      'owner imports roots/replies into existing $location project once',
      () async {
        scope = location;
        await saveSource();
        final before = await File('${source.path}/comments.json').readAsBytes();
        final music = await File('${source.path}/project.json').readAsBytes();
        final c = await open();
        expect(c.lastError, isNull);
        await settle(() => receipts.length == 2 && !c.canRetryCloud);
        expect(posts.map((p) => p['type']), ['import_thread', 'import_reply']);
        expect(c.document.threads.single.messages, hasLength(2));
        expect(
          c.document.threads.single.messages.first.authorRef,
          'local-author-1',
        );
        expect(
          c.document.threads.single.messages.every(
            (m) => m.provenance == ProjectCommentProvenance.imported,
          ),
          true,
        );
        expect(
          c.canEditMessage(
            c.document.threads.single,
            c.document.threads.single.messages.first,
          ),
          false,
        );
        expect(jsonEncode(posts), isNot(contains('PRIVATE-DRAFT')));
        expect(jsonEncode(posts), isNot(contains('avatarUrl')));
        expect(
          await File('${source.path}/comments.json').readAsBytes(),
          before,
        );
        expect(await File('${source.path}/project.json').readAsBytes(), music);
        c.dispose();
        controllers.remove(c);
        final reopened = await open();
        await settle();
        expect(posts, hasLength(2));
        expect(reopened.threads.single.messages, hasLength(2));
        expect(gets, 2);
        final operation = CloudDownloadOperation(auth);
        try {
          final snapshot = await cachedCloudCommentsPortableSnapshot(
            source: source,
            library: root,
            project: project(),
            operation: operation,
          );
          expect(snapshot.document!.threads.single.messages, hasLength(2));
        } finally {
          operation.dispose();
        }
        expect(gets, 2);
        expect(posts, hasLength(2));
      },
    );
  }
  test('existing pre-marker local storage remains eligible', () async {
    await saveSource(
      device: {
        'draftsByAuthor': {'local:existing': <String, Object?>{}},
      },
    );
    final c = await open();
    await settle(() => receipts.length == 2 && !c.canRetryCloud);
  });
  test(
    'downloaded sidecar without local device provenance never seeds',
    () async {
      await saveSource(device: {});
      final c = await open();
      expect(c.lastError, isNull);
      expect(posts, isEmpty);
    },
  );
  test('managed shared cache cannot seed even with a local marker', () async {
    source = Directory(
      '${SharedCloudCachePaths.accountRoot(root, 'owner').path}/cache',
    );
    await source.create(recursive: true);
    await saveSource();
    await open();
    expect(posts, isEmpty);
  });
  for (final location in ['workspace', 'shared']) {
    test(
      '$location membership/moderation without import permission never seeds',
      () async {
        scope = location;
        canImport = false;
        await saveSource();
        await open();
        expect(posts, isEmpty);
      },
    );
  }
  test('missing annotation file creates no historical work', () async {
    await File('${source.path}/project.json')
        .writeAsString(jsonEncode(project()));
    await open();
    expect(posts, isEmpty);
  });
  test('missing binding while offline cannot bootstrap history', () async {
    offline = true;
    await saveSource();
    await open();
    expect(posts, isEmpty);
  });
  test(
    'lost receipt, restart and offline reopen retain one frozen command',
    () async {
      await saveSource();
      lostAck = true;
      final c = await open();
      await settle(() => posts.isNotEmpty);
      await settle(() => c.statusMessage.contains('waiting to sync'));
      final first = posts.single;
      c.dispose();
      controllers.remove(c);
      offline = true;
      final reopened = await open();
      expect(reopened.ready, true);
      expect(
        reopened.document.threads.single.messages.single.originalText,
        history().threads.single.messages.first.originalText,
      );
      offline = false;
      await reopened.retryCloudComments();
      await settle(() => receipts.length == 2 && !reopened.canRetryCloud);
      expect(posts.take(2), [first, first]);
      expect(threads, hasLength(1));
      expect(messages.values.single, hasLength(2));
    },
  );
  test(
    'fresh owner permission is required before selecting a new local source',
    () async {
      await saveSource(device: {});
      final c = await open();
      c.dispose();
      controllers.remove(c);
      await saveSource();
      offline = true;
      await open();
      expect(posts, isEmpty);
    },
  );
  test(
    'revoked owner permissions pause import without consuming progress',
    () async {
      await saveSource();
      postStatus = 403;
      final c = await open();
      await settle(() => c.statusMessage.contains('attention'));
      final saved = await journal(readers.last);
      expect(saved['_device']['historyImports']['cp-1']['next'], 0);
      expect(posts, hasLength(1));
      expect(receipts, isEmpty);
      expect(await File('${source.path}/comments.json').exists(), true);
    },
  );
  test('changed source binding cannot enqueue history', () async {
    await saveSource();
    final json = project()..['cloudProjectId'] = 'another';
    await File('${source.path}/project.json').writeAsString(jsonEncode(json));
    final c = await open();
    expect(c.lastError, isA<FormatException>());
    expect(posts, isEmpty);
  });
  test(
    'staged history changes are preserved and rejected on restart',
    () async {
      await saveSource();
      postStatus = 403;
      final c = await open();
      await settle(() => c.statusMessage.contains('attention'));
      final frozen = posts.single;
      c.dispose();
      controllers.remove(c);
      final changed =
          jsonDecode(jsonEncode(history().toJson())) as Map<String, dynamic>;
      changed['threads'] = [commentThreadJson(id: 'changed-thread')];
      await saveSource(document: ProjectCommentsDocument.fromJson(changed));
      final reopened = await open();
      expect(reopened.lastError, isA<FormatException>());
      expect(gets, 2);
      expect(reopened.canPost, true);
      await settle(() => reopened.statusMessage.contains('attention'));
      expect(posts.every((p) => jsonEncode(p) == jsonEncode(frozen)), true);
      expect(
        (await journal(
          readers.last,
        ))['_device']['historyImports']['cp-1']['next'],
        0,
      );
    },
  );
  test(
    'malformed/unsupported annotations stay intact and cloud music still opens',
    () async {
      for (final input in ['{damaged', '{"schemaVersion":99}']) {
        await File('${source.path}/project.json')
            .writeAsString(jsonEncode(project()));
        await File('${source.path}/comments.json').writeAsString(input);
        final c = await open();
        expect(c.ready, true);
        expect(c.lastError, isNotNull);
        expect(
          await File('${source.path}/comments.json').readAsString(),
          input,
        );
        expect(posts, isEmpty);
        c.dispose();
        controllers.remove(c);
      }
    },
  );
  test('account switch during dispatch leaves the durable operation unacknowledged locally', () async {
    await saveSource();
    beforePost = () async {
      auth.debugPrimeSession(
        user: downloadUser('other'),
        tokens: downloadTokens(session: 'other'),
      );
    };
    final c = await open();
    await settle(() => posts.isNotEmpty && !c.ready);
    final saved = await journal(readers.last);
    expect(saved['_device']['pendingOperations'], hasLength(1));
    expect(saved['_device']['historyImports']['cp-1']['next'], 0);
  });
  test(
    'large history keeps only one request in the journal at a time',
    () async {
      final json =
          jsonDecode(jsonEncode(history().toJson())) as Map<String, dynamic>;
      json['threads'] = [
        for (var i = 0; i < 25; i++) commentThreadJson(id: 'thread-$i'),
      ];
      await saveSource(document: ProjectCommentsDocument.fromJson(json));
      beforePost = () async {
        final value = await journal(readers.last);
        expect(value['_device']['pendingOperations'], hasLength(1));
      };
      final c = await open();
      await settle(() => receipts.length == 25 && !c.canRetryCloud);
      expect(
        (await journal(
          readers.last,
        ))['_device']['historyImports']['cp-1']['next'],
        25,
      );
    },
  );
  test('history import keeps a moved attachment separate from original context', () async {
    final document = history();
    final before = document.threads.first;
    final target = ClipCommentAnchor.midi(clipRef: 'new-midi', sourceBeat: 2.5);
    final moved = ProjectCommentThread.fromJson({...before.toJson(),
      'locationAnchor': target.toJson()});
    final prepared = await CloudCommentHistory.prepare(
      document.withThreads([moved]),
      CloudProjectCommentsBinding.fromJson(cloudCommentBinding()),
    );
    final root = prepared.commands.first;
    expect(root.payload['anchor'], before.toJson()['anchor']);
    expect(root.payload['creation_context'], before.creationContext.toJson());
    expect((root.payload['historical_thread'] as Map)['locationAnchor'], target.toJson());
    expect(root.carrier.anchor.toJson(), target.toJson());
    expect(prepared.document.threads.single.anchor.toJson(), target.toJson());
  });

  test(
    'legacy IDs map deterministically and valid UUIDs remain unchanged',
    () async {
      final binding = CloudProjectCommentsBinding.fromJson(
        cloudCommentBinding(),
      );
      final first = await CloudCommentHistory.prepare(history(), binding);
      final second = await CloudCommentHistory.prepare(history(), binding);
      expect(
        first.commands.map((c) => c.payload),
        second.commands.map((c) => c.payload),
      );
      expect(first.sourceDocumentId, commentDocumentId);
      expect(first.commands.first.payload['thread_id'], isNot('legacy-thread'));
      final json =
          jsonDecode(jsonEncode(history().toJson())) as Map<String, dynamic>;
      (json['threads'] as List).first['id'] =
          '11111111-1111-4111-8111-111111111111';
      final prepared = await CloudCommentHistory.prepare(
        ProjectCommentsDocument.fromJson(json),
        binding,
      );
      expect(
        prepared.commands.first.payload['thread_id'],
        '11111111-1111-4111-8111-111111111111',
      );
      json['documentId'] = commentDocumentId.toUpperCase();
      expect(
        (await CloudCommentHistory.prepare(
          ProjectCommentsDocument.fromJson(json),
          binding,
        )).sourceDocumentId,
        matches(RegExp(r'^[0-9a-f-]{36}$')),
      );
    },
  );
  test(
    'resolved/deleted history preserves provenance and redacts deleted bodies',
    () async {
      final json =
          jsonDecode(jsonEncode(history().toJson())) as Map<String, dynamic>;
      final thread = (json['threads'] as List).single;
      thread.addAll({
        'status': 'resolved',
        'resolvedBy': 'historical-person',
        'resolvedAtUtc': commentCreatedAt,
      });
      thread['messages'][0]['deletedAtUtc'] = commentCreatedAt;
      await saveSource(document: ProjectCommentsDocument.fromJson(json));
      final c = await open();
      await settle(() => receipts.length == 2 && !c.canRetryCloud);
      expect(posts.first['historical_message']['originalText'], '');
      expect(c.threads.single.status, ProjectCommentStatus.resolved);
      expect(c.threads.single.toJson()['resolutionProvenance'], 'imported');
      expect(c.threads.single.messages.last.originalText, 'Reply 한국어 🎵');
      c.dispose();
      controllers.remove(c);
      final deleted =
          jsonDecode(jsonEncode(history().toJson())) as Map<String, dynamic>;
      (deleted['threads'] as List).single['deletedAtUtc'] = commentCreatedAt;
      final prepared = await CloudCommentHistory.prepare(
        ProjectCommentsDocument.fromJson(deleted),
        CloudProjectCommentsBinding.fromJson(binding()),
      );
      expect(prepared.commands, hasLength(1));
      expect(
        (prepared.commands.single.payload['historical_message']
            as Map)['originalText'],
        '',
      );
    },
  );
  test(
    'unavailable history imports alongside new comments without inventing a location',
    () async {
      final json =
          jsonDecode(jsonEncode(history().toJson())) as Map<String, dynamic>;
      final unavailable = (json['threads'] as List).single;
      unavailable['locationUnavailable'] = true;
      final available = jsonDecode(jsonEncode(unavailable)) as Map<String, dynamic>;
      available['id'] = '22222222-2222-4222-8222-222222222222';
      available.remove('locationUnavailable');
      for (var i = 0; i < (available['messages'] as List).length; i++) {
        available['messages'][i]['id'] = '33333333-3333-4333-8333-33333333333$i';
      }
      (json['threads'] as List).add(available);
      await saveSource(document: ProjectCommentsDocument.fromJson(json));
      final c = await open();
      await settle(() => receipts.length == 4 && !c.canRetryCloud);
      expect(c.lastError, isNull);
      expect(c.threads, hasLength(2));
      final imported = c.threads.firstWhere((t) => t.toJson()['locationUnavailable'] == true);
      expect(c.canLocateThread(imported), false);
      expect(imported.anchor.toJson(), unavailable['anchor']);
      expect(imported.creationContext.toJson(), unavailable['creationContext']);
      expect(imported.messages.last.originalText, 'Reply 한국어 🎵');
      final root = posts.firstWhere((p) => p['historical_thread']?['locationUnavailable'] == true);
      expect(root['anchor'], unavailable['anchor']);
      expect(posts.where((p) => p['type'] == 'import_thread'), hasLength(2));
      c.dispose(); controllers.remove(c);
      final reopened = await open();
      await settle(() => reopened.threads.length == 2);
      expect(reopened.threads.where((t) => t.toJson()['locationUnavailable'] == true), hasLength(1));
      expect(posts, hasLength(4));
    },
  );
  for (final deleted in [false, true]) {
    test(
      'existing canonical state wins an import ID collision (deleted=$deleted)',
      () async {
        await saveSource();
        final prepared = await CloudCommentHistory.prepare(
          history(),
          CloudProjectCommentsBinding.fromJson(binding()),
        );
        final carrier = prepared.commands.first.carrier;
        threads[carrier.id] = {
          ...carrier.toJson(),
          'version': 5,
          if (deleted) 'deletedAtUtc': commentCreatedAt,
        }..remove('messages');
        messages[carrier.id] = [
          {
            ...carrier.messages.single.toJson(),
            'version': 4,
            'originalText': deleted ? '' : 'Newer cloud content',
            if (deleted) 'deletedAtUtc': commentCreatedAt,
          },
        ];
        final c = await open();
        await settle(() => c.statusMessage.contains('attention'));
        expect(posts, hasLength(1));
        expect(receipts, isEmpty);
        final actual = c.document.threads.firstWhere((t) => t.id == carrier.id);
        expect(actual.version, 5);
        expect(actual.messages.first.version, 4);
        expect(actual.isDeleted, deleted);
        expect(
          actual.messages.first.originalText,
          deleted ? '' : 'Newer cloud content',
        );
      },
    );
  }
  test(
    'a second device reuses import operations without duplicating history',
    () async {
      await saveSource();
      final c = await open();
      await settle(() => receipts.length == 2 && !c.canRetryCloud);
      final first = List.of(posts);
      final canonical = readers.last.canonicalDirectoryFor(
        readers.last.binding!,
      );
      c.dispose();
      controllers.remove(c);
      await canonical.delete(recursive: true);
      final second = await open();
      await settle(() => posts.length == 4 && !second.canRetryCloud);
      expect(posts.skip(2), first);
      expect(receipts, hasLength(2));
      expect(messages.values.single, hasLength(2));
    },
  );
  test(
    'complete local history stays visible while the first import is offline',
    () async {
      await saveSource();
      beforePost = () async {
        offline = true;
      };
      final c = await open();
      await settle(() => posts.isNotEmpty);
      expect(c.document.threads.single.messages, hasLength(2));
      final thread = c.document.threads.single;
      expect(
        c.syncStatusFor(thread.id, messageId: thread.messages.last.id),
        'Pending',
      );
      expect(c.canResolveThread(thread), false);
      c.openThread(thread.id);
      expect(c.canReply, false);
      final snapshot = await c.portableSnapshot();
      expect(snapshot.document!.threads.single.messages, hasLength(2));
      c.dispose();
      controllers.remove(c);
      final before = client.requests.length;
      final saved = await journal(readers.last);
      final operation = CloudDownloadOperation(auth);
      try {
        await expectLater(
          cachedCloudCommentsPortableSnapshot(
            source: source,
            library: root,
            project: project(),
            operation: operation,
          ),
          throwsStateError,
        );
      } finally {
        operation.dispose();
      }
      expect(client.requests, hasLength(before));
      expect(await journal(readers.last), saved);
    },
  );
  test('audio and MIDI historical anchors retain source coordinates and creation facts', () async {
    final json =
        jsonDecode(jsonEncode(history().toJson())) as Map<String, dynamic>;
    final raw = (json['threads'] as List).single;
    for (final anchor in [
      ClipCommentAnchor.audio(clipRef: 'audio-clip', sourceTimeUs: 2500000),
      ClipCommentAnchor.midi(clipRef: 'midi-clip', sourceBeat: 2.5),
    ]) {
      raw['anchor'] = anchor.toJson();
      raw['creationContext']['clipRef'] = anchor.clipRef;
      final prepared = await CloudCommentHistory.prepare(
        ProjectCommentsDocument.fromJson(json),
        CloudProjectCommentsBinding.fromJson(binding()),
      );
      expect(prepared.commands.first.payload['anchor'], anchor.toJson());
      expect(
        prepared.commands.first.payload['creation_context'],
        raw['creationContext'],
      );
    }
  });
  test(
    'invalid historical display and oversized source are retained for review',
    () async {
      final json =
          jsonDecode(jsonEncode(history().toJson())) as Map<String, dynamic>;
      (json['threads'] as List)
              .single['messages'][0]['authorDisplaySnapshot']['displayName'] =
          'a' * 257;
      await saveSource(document: ProjectCommentsDocument.fromJson(json));
      final c = await open();
      expect(c.lastError, isA<FormatException>());
      expect(posts, isEmpty);
      c.dispose();
      controllers.remove(c);
      final file = File('${source.path}/comments.json');
      await file.writeAsBytes(
        List<int>.filled(ProjectCommentLimits.fileBytes + 1, 32),
      );
      final reopened = await open();
      expect(reopened.ready, true);
      expect(reopened.lastError, isA<FormatException>());
      expect(reopened.needsRecovery, false);
      expect(reopened.canPost, true);
      expect(await file.length(), ProjectCommentLimits.fileBytes + 1);
      expect(posts, isEmpty);
    },
  );
}

ProjectCommentsDocument history() {
  final root = commentThreadJson(id: 'legacy-thread');
  root['messages'] = [
    {
      ...commentMessageJson(id: 'legacy-root'),
      'authorDisplaySnapshot': {
        'displayName': '민수',
        'username': 'minsu',
        'avatarUrl': 'https://private.invalid/photo',
      },
    },
    {
      ...commentMessageJson(id: 'legacy-reply', text: 'Reply 한국어 🎵'),
      'authorRef': 'historical-replier',
      'editedAtUtc': commentCreatedAt,
    },
  ];
  return ProjectCommentsDocument.fromJson({
    'schemaVersion': 1,
    'documentId': commentDocumentId,
    'threads': [root],
  });
}
