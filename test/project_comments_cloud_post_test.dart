import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show TextRange;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/core/privacy/comment_training_consent.dart';
import 'package:mixroom/helpers/project_comment_capture.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/project_comments_cloud_outbox.dart';
import 'package:mixroom/helpers/project_comments_cloud_store.dart';
import 'package:mixroom/helpers/cloud_project_share_capabilities.dart';
import 'package:mixroom/helpers/project_comments_controller.dart';
import 'package:mixroom/helpers/project_comments_service.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/models/cloud_project_comments.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/cloud_comments_fixture.dart';
import 'support/cloud_download_fixture.dart';

class _RetainedLink extends CloudProjectShareCapabilities {
  static const token = 'isolated-retained-capability';
  @override
  Future<String?> read(
    CloudDownloadOperation operation,
    String group,
    String project,
    String? owner,
  ) async {
    operation.check();
    expect(group, 'cp-1');
    expect(owner, 'owner');
    return token;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory library;
  late AuthService auth;
  late ProjectCommentsService service;
  late DownloadTestClient client;
  final controllers = <ProjectCommentsController>[];
  final readers = <ProjectCommentsCloudReader>[];
  final saved = <String, Map<String, dynamic>>{};
  final creates = <Map<String, dynamic>>[];
  final replies = <String, Map<String, dynamic>>{};
  final resolutions = <String, Map<String, dynamic>>{};
  final changes = <String, Map<String, dynamic>>{};
  var revision = 0, status = 200, readStatus = 200;
  var loseNextAck = false, wrongAck = false;
  var useRetryAfter = false;
  var moderation = false, threadDeletionSupported = true, moveSupported = true;
  Future<void> Function()? beforePost;
  String scope = 'personal', project = 'cp-1';
  String sharedRole = 'viewer';
  Map<String, dynamic> binding() => cloudCommentBinding(
    account: auth.signedInUser!.userId,
    project: project,
    scope: scope,
  );
  Map<String, dynamic> replyEntry(Map<String, dynamic> p) {
    final root = saved.values.firstWhere(
      (r) => r['thread_id'] == p['thread_id'],
    );
    return {
      'kind': 'message',
      'thread_id': p['thread_id'],
      'message': {
        'id': p['message_id'],
        'version':
            p['_messageVersion'] ?? (p['_messageDeleted'] == true ? 2 : 1),
        'authorRef': p['_author'],
        'authorDisplaySnapshot': {'displayName': 'Verified reply member'},
        'provenance': 'serverVerified',
        'originalText': root['_deleted'] == true || p['_messageDeleted'] == true
            ? ''
            : p['text'],
        if (root['_deleted'] == true || p['_messageDeleted'] == true)
          'deletedAtUtc': p['created_at_utc'],
        'createdAtUtc': p['created_at_utc'],
        'serverCreatedAtUtc': p['created_at_utc'],
        if (p['original_language'] != null)
          'originalLanguage': p['original_language'],
      },
    };
  }

  List<Map<String, dynamic>> entries(Map<String, dynamic> payload) {
    final now = payload['created_at_utc'];
    return [
      {
        'kind': 'thread',
        'thread': {
          'id': payload['thread_id'],
          'memberRef': payload['_member'] ?? project,
          'version':
              payload['_threadVersion'] ??
              (payload['_deleted'] == true || payload['_resolved'] == true
                  ? 2
                  : 1),
          'status': payload['_resolved'] == true ? 'resolved' : 'open',
          if (payload['_resolved'] == true) ...{
            'resolvedBy': payload['_resolvedBy'] ?? 'other',
            'resolvedAtUtc': now,
          },
          'anchor': payload['anchor'],
          if (payload['location_anchor'] != null) 'locationAnchor': payload['location_anchor'],
          'creationContext': payload['creation_context'],
          'creator': payload['_creator'] ?? auth.signedInUser!.userId,
          'createdAtUtc': now,
          if (payload['_deleted'] == true) 'deletedAtUtc': now,
        },
      },
      {
        'kind': 'message',
        'thread_id': payload['thread_id'],
        'message': {
          'id': payload['message_id'],
          'version':
              payload['_messageVersion'] ??
              (payload['_messageDeleted'] == true ? 2 : 1),
          'authorRef': payload['_creator'] ?? auth.signedInUser!.userId,
          'authorDisplaySnapshot': {'displayName': 'Verified member'},
          'provenance': payload['_provenance'] ?? 'serverVerified',
          'originalText':
              payload['_deleted'] == true || payload['_messageDeleted'] == true
              ? ''
              : payload['text'],
          if (payload['_deleted'] == true || payload['_messageDeleted'] == true)
            'deletedAtUtc': now,
          'createdAtUtc': now,
          'serverCreatedAtUtc': now,
          if (payload['original_language'] != null)
            'originalLanguage': payload['original_language'],
        },
      },
      ...replies.values
          .where((p) => p['thread_id'] == payload['thread_id'])
          .map(replyEntry),
    ];
  }

  Map<String, dynamic> receipt(Map<String, dynamic> p) => {
    'acknowledgement': {
      'operation_id': wrongAck ? 'wrong' : p['operation_id'],
      'type': p['type'],
      'document_id': cloudCommentDocumentId('cp-1'),
      'thread_id': p['thread_id'],
      if (p['type'] != 'set_resolved' && p['type'] != 'delete_thread' && p['type'] != 'move_thread')
        'message_id': p['message_id'],
      'thread_version': p['_threadVersion'] ?? 1,
      if (p['type'] != 'set_resolved' && p['type'] != 'delete_thread' && p['type'] != 'move_thread')
        'message_version': p['_ackMessageVersion'] ?? 1,
      'revision': p['_revision'],
      'server_created_at_utc':
          p['created_at_utc'] ?? '2026-10-16T00:00:00.000Z',
    },
    'entries': p['type'] == 'edit_message' || p['type'] == 'delete_message'
        ? [
            entries(
              saved.values.firstWhere((r) => r['thread_id'] == p['thread_id']),
            ).first,
            entries(
                  saved.values.firstWhere(
                    (r) => r['thread_id'] == p['thread_id'],
                  ),
                )
                .skip(1)
                .firstWhere(
                  (e) => (e['message'] as Map)['id'] == p['message_id'],
                ),
          ]
        : p['type'] == 'set_resolved' || p['type'] == 'delete_thread' || p['type'] == 'move_thread'
        ? entries(
            saved.values.firstWhere((r) => r['thread_id'] == p['thread_id']),
          ).take(1).toList()
        : p['type'] == 'add_reply'
        ? [
            entries(
              saved.values.firstWhere((r) => r['thread_id'] == p['thread_id']),
            ).first,
            replyEntry(p),
          ]
        : entries(p).take(2).toList(),
  };

  ProjectCommentsCloudReader reader() {
    final account = auth.signedInUser!.userId;
    final access = scope == 'shared' && account != 'owner'
        ? DawProjectAccessContext.fromAuthorization(
            auth: auth,
            ownerDisplayName: 'Owner',
            authorization: {
              'owner_user_id': 'owner',
              'project_id': project,
              'group_id': 'cp-1',
              'role': sharedRole,
              'revision': 1,
              'member_kind': project == 'cp-1' ? 'original' : 'frozen',
            },
          )
        : null;
    final target = CloudProjectCommentsTarget.fromProject(
      {
        'cloudAccountId': account,
        'cloudProjectId': project,
        if (scope == 'shared') 'cloudGroupId': 'cp-1',
        if (scope == 'workspace') ...{
          'cloudWorkspaceId': 'ws-1',
          'cloudOrganizationId': 'org-1',
        },
      },
      accountId: account,
      access: access,
    );
    final value = ProjectCommentsCloudReader(
      library: library,
      operation: CloudDownloadOperation(auth),
      target: target,
      service: service,
    );
    readers.add(value);
    return value;
  }

  Future<ProjectCommentsController> open() async {
    final value = ProjectCommentsController(
      directory: Directory('${library.path}/replaceable'),
      authorRef: auth.signedInUser!.userId,
      authorDisplaySnapshot: const {'displayName': 'Local member'},
      originalLanguage: 'ko',
      cloudReader: reader(),
      enabled: true,
    );
    controllers.add(value);
    await value.load();
    return value;
  }

  void enableReplies() {
    service = ProjectCommentsService(
      baseUrl: 'https://api.test/prod',
      enabled: true,
      createThreadsEnabled: true,
      repliesEnabled: true,
      resolutionEnabled: false,
      messageChangesEnabled: false,
      historyImportsEnabled: false,
      httpClient: client,
    );
  }

  void enableResolution() {
    service = ProjectCommentsService(
      baseUrl: 'https://api.test/prod',
      enabled: true,
      createThreadsEnabled: true,
      repliesEnabled: true,
      resolutionEnabled: true,
      messageChangesEnabled: false,
      historyImportsEnabled: false,
      httpClient: client,
    );
  }

  void enableMessageChanges() {
    service = ProjectCommentsService(
      baseUrl: 'https://api.test/prod',
      enabled: true,
      createThreadsEnabled: true,
      repliesEnabled: true,
      resolutionEnabled: true,
      messageChangesEnabled: true,
      historyImportsEnabled: false,
      httpClient: client,
    );
  }

  String seedOther({String member = 'cp-1'}) {
    const id = '11111111-1111-4111-8111-111111111111';
    saved['seed'] = {
      'operation_id': '22222222-2222-4222-8222-222222222222',
      'type': 'create_thread',
      'thread_id': id,
      'message_id': '33333333-3333-4333-8333-333333333333',
      'text': 'Original from another member',
      'created_at_utc': '2026-10-16T00:00:00.000Z',
      'anchor': {'type': 'timeline', 'timeUs': 1500000},
      'creation_context': {
        'timeUs': 1500000,
        'tempo': 120.0,
        'meterNumerator': 4,
        'meterDenominator': 4,
        'musicRevision': '1',
        'facts': <String, Object?>{},
      },
      '_creator': 'other',
      '_member': member,
      '_revision': ++revision,
    };
    return id;
  }

  void composeReply(ProjectCommentsController c, String id, String text) {
    c.openThread(id);
    c.replyComposer.text = text;
  }

  void compose(ProjectCommentsController c, [String text = '드럼을 조절해 주세요 🎵']) {
    c.beginDraft(
      TimelineCommentAnchor(timeUs: 1500000),
      ProjectCommentCreationContext(
        timeUs: 1500000,
        tempo: 120,
        meterNumerator: 4,
        meterDenominator: 4,
        musicRevision: '1',
        facts: const {},
      ),
    );
    c.composer.text = text;
  }

  Future<void> waitFor(FutureOr<bool> Function() ready) async {
    for (var i = 0; i < 500; i++) {
      if (await ready()) return;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('Cloud operation did not settle');
  }

  Future<Map<String, dynamic>> journal(
    ProjectCommentsController c,
  ) async => jsonDecode(
    await File(
      '${c.cloudReader!.canonicalDirectoryFor(c.cloudReader!.binding!).path}/comments.json',
    ).readAsString(),
  ) as Map<String, dynamic>;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    library = await Directory.systemTemp.createTemp('pro11_post_');
    auth = downloadAuth();
    saved.clear();
    replies.clear();
    resolutions.clear();
    changes.clear();
    creates.clear();
    revision = 0;
    status = 200;
    readStatus = 200;
    scope = 'personal';
    project = 'cp-1';
    sharedRole = 'viewer';
    loseNextAck = false;
    wrongAck = false;
    useRetryAfter = false;
    moderation = false;
    threadDeletionSupported = true;
    moveSupported = true;
    beforePost = null;
    service = ProjectCommentsService(
      baseUrl: 'https://api.test/prod',
      enabled: true,
      createThreadsEnabled: true,
      repliesEnabled: false,
      resolutionEnabled: false,
      messageChangesEnabled: false,
      historyImportsEnabled: false,
      httpClient: client = DownloadTestClient((request) async {
        expect(request.followRedirects, false);
        expect(request.headers['Authorization'], startsWith('Bearer '));
        if (request.method == 'GET') {
          final page = cloudCommentPage(
            binding: binding(),
            revision: revision,
            entries: saved.values.expand(entries).toList(),
          );
          (page['capabilities'] as Map)['canModerateComments'] = moderation;
          (page['capabilities'] as Map)['canMoveThread'] = moveSupported;
          if (moveSupported) {
            ((page['capabilities'] as Map)['operations'] as List).add('move_thread');
          }
          if (!threadDeletionSupported) {
            ((page['capabilities'] as Map)['operations'] as List).remove(
              'delete_thread',
            );
          }
          return downloadJson(
            readStatus == 200 ? page : {'code': 'COMMENTS_UNAVAILABLE'},
            status: readStatus,
          );
        }
        expect(request.method, 'POST');
        final p =
            jsonDecode((request as http.Request).body) as Map<String, dynamic>;
        creates.add(p);
        await beforePost?.call();
        if (status != 200) {
          return http.StreamedResponse(
            Stream.value(
              utf8.encode(
                jsonEncode({
                  'code': status == 403
                      ? 'COMMENT_ACCESS_DENIED'
                      : 'COMMENTS_UNAVAILABLE',
                }),
              ),
            ),
            status,
            headers: {if (useRetryAfter) 'retry-after': '10'},
          );
        }
        if (p['type'] == 'edit_message' || p['type'] == 'delete_message') {
          final root = saved.values
              .where((r) => r['thread_id'] == p['thread_id'])
              .firstOrNull;
          if (root == null) {
            return downloadJson({
              'code': 'COMMENT_THREAD_NOT_FOUND',
            }, status: 404);
          }
          final message = root['message_id'] == p['message_id']
              ? root
              : replies.values
                    .where((r) => r['message_id'] == p['message_id'])
                    .firstOrNull;
          if (message == null) {
            return downloadJson({
              'code': 'COMMENT_MESSAGE_NOT_FOUND',
            }, status: 404);
          }
          var item = changes[p['operation_id']];
          if (item == null) {
            if (root['_deleted'] == true ||
                message['_messageDeleted'] == true) {
              return downloadJson({
                'code': 'COMMENT_MESSAGE_DELETED',
              }, status: 409);
            }
            final version = message['_messageVersion'] ?? 1;
            if (version != p['expected_message_version']) {
              return downloadJson({
                'code': 'COMMENT_VERSION_CONFLICT',
              }, status: 409);
            }
            message['_messageVersion'] = version + 1;
            if (p['type'] == 'delete_message') {
              message['_messageDeleted'] = true;
              if (root['_messageDeleted'] == true &&
                  replies.values
                      .where((r) => r['thread_id'] == p['thread_id'])
                      .every((r) => r['_messageDeleted'] == true)) {
                root['_deleted'] = true;
                root['_threadVersion'] = (root['_threadVersion'] ?? 1) + 1;
              }
            } else {
              message['text'] = p['text'];
              message['original_language'] = p['original_language'];
            }
            item = {
              ...p,
              '_ackMessageVersion': version + 1,
              '_threadVersion': root['_threadVersion'] ?? 1,
              '_revision': ++revision,
            };
            changes[p['operation_id']] = item;
          }
          if (loseNextAck) {
            loseNextAck = false;
            throw const SocketException('Lost message change acknowledgement');
          }
          return downloadJson(receipt(item));
        }
        if (p['type'] == 'set_resolved' || p['type'] == 'delete_thread' || p['type'] == 'move_thread') {
          final root = saved.values
              .where((r) => r['thread_id'] == p['thread_id'])
              .firstOrNull;
          if (root == null) {
            return downloadJson({
              'code': 'COMMENT_THREAD_NOT_FOUND',
            }, status: 404);
          }
          var item = resolutions[p['operation_id']];
          if (item == null) {
            if (p['type'] == 'delete_thread' && !moderation) {
              return downloadJson({
                'code': 'COMMENT_MODERATION_DENIED',
              }, status: 403);
            }
            if (root['_deleted'] == true) {
              return downloadJson({
                'code': 'COMMENT_THREAD_DELETED',
              }, status: 409);
            }
            final version =
                root['_threadVersion'] ?? (root['_resolved'] == true ? 2 : 1);
            if (version != p['expected_thread_version']) {
              return downloadJson({
                'code': 'COMMENT_VERSION_CONFLICT',
              }, status: 409);
            }
            final changed =
                p['type'] == 'move_thread' || p['type'] == 'delete_thread' ||
                (root['_resolved'] == true) != p['resolved'];
            if (p['type'] == 'delete_thread') {
              root['_deleted'] = true;
            } else if (p['type'] == 'move_thread') {
              root['location_anchor'] = p['location_anchor'];
            } else {
              root['_resolved'] = p['resolved'];
            }
            root['_resolvedBy'] = auth.signedInUser!.userId;
            root['_threadVersion'] = version + (changed ? 1 : 0);
            item = {
              ...p,
              '_threadVersion': root['_threadVersion'],
              '_revision': ++revision,
            };
            resolutions[p['operation_id']] = item;
          }
          if (loseNextAck) {
            loseNextAck = false;
            throw const SocketException('Lost status acknowledgement');
          }
          return downloadJson(receipt(item));
        }
        if (p['type'] == 'add_reply') {
          final root = saved.values
              .where((r) => r['thread_id'] == p['thread_id'])
              .firstOrNull;
          final existingReply = replies[p['operation_id']];
          if (root == null) {
            return downloadJson({
              'code': 'COMMENT_THREAD_NOT_FOUND',
            }, status: 404);
          }
          if (existingReply == null &&
              (root['_deleted'] == true || root['_resolved'] == true)) {
            return downloadJson({
              'code': root['_deleted'] == true
                  ? 'COMMENT_THREAD_DELETED'
                  : 'COMMENT_THREAD_RESOLVED',
            }, status: 409);
          }
          final item =
              existingReply ??
              {
                ...p,
                '_author': auth.signedInUser!.userId,
                '_revision': ++revision,
                '_threadVersion':
                    root['_threadVersion'] ??
                    (root['_deleted'] == true || root['_resolved'] == true
                        ? 2
                        : 1),
              };
          replies[p['operation_id']] = item;
          if (loseNextAck) {
            loseNextAck = false;
            throw const SocketException('Lost reply response');
          }
          return downloadJson(receipt(item));
        }
        final existing = saved[p['operation_id']];
        final item =
            existing ??
            {
              ...p,
              '_member':
                  request.url.pathSegments[request.url.pathSegments.length - 3],
              '_revision': ++revision,
            };
        saved[p['operation_id']] = item;
        if (loseNextAck) {
          loseNextAck = false;
          throw const SocketException('Lost acknowledged response');
        }
        return downloadJson(receipt(item));
      }),
    );
  });
  tearDown(() async {
    for (final c in controllers) {
      c.dispose();
    }
    controllers.clear();
    for (final r in readers) {
      r.dispose();
    }
    readers.clear();
    service.close();
    auth.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await library.delete(recursive: true);
  });

  test('create is durable before HTTP and acknowledged with verified data; other cloud mutations stay gated', () async {
    final c = await open();
    expect(c.canPost, true);
    compose(c);
    beforePost = () async {
      final j = await journal(c);
      expect(j['_device']['pendingOperations'], hasLength(1));
      expect(j['threads'], hasLength(1));
    };
    expect(await c.post(), true);
    await waitFor(() => c.threads.single.version == 1);
    expect(saved, hasLength(1));
    expect(
      c.threads.single.messages.single.authorDisplaySnapshot['displayName'],
      'Verified member',
    );
    expect(c.syncStatusFor(c.threads.single.id), 'Synced');
    expect(
      creates.single.keys,
      unorderedEquals([
        'operation_id',
        'type',
        'thread_id',
        'message_id',
        'text',
        'original_language',
        'created_at_utc',
        'anchor',
        'creation_context',
      ]),
    );
    expect((await journal(c))['_device']['pendingOperations'], isEmpty);
    expect(await c.post(reply: true), false);
    expect(await c.setResolved(c.threads.single.id, true), false);
    expect(
      await c.editMessage(
        c.threads.single.id,
        c.threads.single.messages.single.id,
        'edit',
      ),
      false,
    );
  });

  for (final prefix in ['', 'account:']) {
    test('own imported comment with prefix "$prefix" moves and keeps its history', () async {
      enableMessageChanges();
      final id = seedOther();
      saved['seed']!['_creator'] = '$prefix${auth.signedInUser!.userId}';
      saved['seed']!['_provenance'] = 'imported';
      final c = await open();
      final before = c.threads.single;
      expect(c.canMoveThread(before), isTrue);
      expect(c.canEditMessage(before, before.messages.first), isFalse);
      expect(c.displayFor(before.messages.first)['accessLabel'], isNot('Historical author'));
      final anchor = TimelineCommentAnchor(timeUs: 3500000, laneRef: '2');
      expect(await c.moveThread(id, anchor), isTrue);
      await waitFor(() => c.threads.single.version == 2 && !c.canRetryCloud);
      expect(c.threads.single.anchor.toJson(), anchor.toJson());
      expect(c.threads.single.messages.first.toJson(), before.messages.first.toJson());
      c.dispose(); controllers.remove(c);
      final reopened = await open();
      expect(reopened.canMoveThread(reopened.threads.single), isTrue);
      expect(reopened.threads.single.anchor.toJson(), anchor.toJson());
      expect(reopened.threads.single.messages.first.provenance, ProjectCommentProvenance.imported);
    });
  }

  test('imported comments from another account remain immovable', () async {
    enableMessageChanges();
    final id = seedOther();
    saved['seed']!['_provenance'] = 'imported';
    final c = await open();
    expect(c.canMoveThread(c.threads.single), isFalse);
    expect(await c.moveThread(id, TimelineCommentAnchor(timeUs: 0)), isFalse);
    expect(creates, isEmpty);
  });

  test('move survives lost acknowledgement and restart without changing historical context', () async {
    enableMessageChanges();
    final c = await open();
    compose(c);
    await c.post();
    await waitFor(() => c.threads.single.version == 1 && !c.canRetryCloud);
    final thread = c.threads.single;
    expect(c.canMoveThread(thread), isTrue);
    loseNextAck = true;
    final anchor = TimelineCommentAnchor(timeUs: 3500000, laneRef: '2');
    expect(await c.moveThread(thread.id, anchor), isTrue);
    await waitFor(() => creates.any((p) => p['type'] == 'move_thread') &&
        c.syncStatusFor(thread.id) == 'Pending');
    final sent = creates.last;
    expect(c.threads.single.anchor.toJson(), anchor.toJson());
    expect(c.threads.single.toJson()['anchor'], thread.toJson()['anchor']);
    expect(c.threads.single.creationContext.toJson(), thread.creationContext.toJson());
    final pending = ((await journal(c))['_device']['pendingOperations'] as List).single as Map;
    expect(pending['payload'], sent);
    c.dispose(); controllers.remove(c);
    final reopened = await open();
    await waitFor(() => reopened.threads.single.version == 2 && !reopened.canRetryCloud);
    expect(creates.last, sent);
    expect(reopened.threads.single.anchor.toJson(), anchor.toJson());
    expect(reopened.threads.single.creationContext.toJson(), thread.creationContext.toJson());
    expect(resolutions, hasLength(1));
  });

  test('move requires backend capability and root authorship', () async {
    enableMessageChanges();
    moveSupported = false;
    final c = await open();
    compose(c);
    await c.post();
    await waitFor(() => c.threads.single.version == 1 && !c.canRetryCloud);
    expect(c.canMoveThread(c.threads.single), isFalse);
    expect(await c.moveThread(c.threads.single.id, TimelineCommentAnchor(timeUs: 0)), isFalse);
    moveSupported = true;
    seedOther();
    final reopened = await open();
    final other = reopened.threads.firstWhere((t) => t.creator == 'other');
    expect(reopened.canMoveThread(other), isFalse);
    expect(await reopened.moveThread(other.id, TimelineCommentAnchor(timeUs: 0)), isFalse);
    expect(creates.where((p) => p['type'] == 'move_thread'), isEmpty);
  });

  test('lost acknowledgement survives restart and retries identical UUID/payload without duplication', () async {
    final c = await open();
    compose(c);
    loseNextAck = true;
    await c.post();
    await waitFor(() => creates.isNotEmpty && saved.isNotEmpty);
    await waitFor(
      () =>
          !c.cloudFetching && c.syncStatusFor(c.threads.single.id) == 'Pending',
    );
    final first = creates.single;
    await c.flushDrafts();
    c.dispose();
    controllers.remove(c);
    final reopened = await open();
    await waitFor(
      () => reopened.threads.single.version == 1 && !reopened.canRetryCloud,
    );
    expect(saved, hasLength(1));
    expect(creates.last, first);
    expect(reopened.threads, hasLength(1));
  });

  for (final next in ['personal', 'shared', 'workspace']) {
    test('empty $next placement leaves no pin, draft target or cloud post', () async {
      scope = next;
      final c = await open();
      compose(c, '  ');
      c.closeSurface();
      expect(c.pendingAnchor, isNull);
      expect(c.draftPinVisible, false);
      await c.flushDrafts();
      c.dispose(); controllers.remove(c);
      final reopened = await open();
      expect(reopened.pendingAnchor, isNull);
      expect(reopened.draftPinVisible, false);
      expect(reopened.threads, isEmpty);
      expect(creates, isEmpty);
    });
  }

  test('offline cloud creation and drafts survive reopening without writing into a project cache', () async {
    final c = await open();
    status = 503;
    compose(c, 'Offline note');
    expect(await c.post(), true);
    await waitFor(() => creates.isNotEmpty);
    compose(c, 'Unsent draft');
    await c.flushDrafts();
    final id = c.threads.single.id;
    c.dispose();
    controllers.remove(c);
    readStatus = 503;
    final reopened = await open();
    expect(reopened.canPost, true);
    expect(reopened.threads.single.id, id);
    expect(reopened.composer.text, 'Unsent draft');
    expect(reopened.pendingAnchor, isA<TimelineCommentAnchor>());
    expect(reopened.draftPinVisible, false);
    expect(await reopened.directory.exists(), false);
    status = 200;
    await reopened.retryCloudComments();
    await waitFor(() => reopened.syncStatusFor(id) == 'Synced');
    expect(saved, hasLength(1));
  });

  test('personal, shared Viewer and workspace members create through their authorized route', () async {
    for (final next in ['personal', 'shared', 'workspace']) {
      scope = next;
      if (next == 'shared') {
        auth.debugPrimeSession(
          user: downloadUser('recipient'),
          tokens: downloadTokens(session: 'recipient'),
        );
      }
      if (next == 'workspace') {
        auth.debugPrimeSession(
          user: downloadUser('team-member'),
          tokens: downloadTokens(session: 'team-member'),
        );
      }
      final c = await open();
      compose(c, 'Comment in $next');
      expect(await c.post(), true);
      await waitFor(() => !c.canRetryCloud);
      expect(
        c.threads.any((t) => t.creator == auth.signedInUser!.userId),
        true,
      );
      c.dispose();
      controllers.remove(c);
      saved.clear();
      revision = 0;
    }
  });

  test(
    'permission failures pause a comment without blocking independent roots',
    () async {
      final c = await open();
      status = 403;
      compose(c, 'First');
      await c.post();
      await waitFor(
        () => c.syncStatusFor(c.threads.single.id) == 'Needs attention',
      );
      final first = c.threads.single.id;
      status = 200;
      compose(c, 'Second');
      await c.post();
      await waitFor(
        () => c.threads.any(
          (t) => t.messages.single.originalText == 'Second' && t.version == 1,
        ),
      );
      expect(c.syncStatusFor(first), 'Needs attention');
      final n = creates.length;
      c.resumeCloudComments();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(creates.length, n);
      await c.retryCloudComments();
      await waitFor(() => !c.canRetryCloud);
      expect(saved, hasLength(2));
    },
  );

  test('malformed acknowledgement preserves the original pending operation and text', () async {
    final c = await open();
    compose(c, 'Keep me');
    wrongAck = true;
    await c.post();
    await waitFor(() => saved.isNotEmpty);
    expect(c.threads.single.version, 0);
    expect(c.syncStatusFor(c.threads.single.id), 'Pending');
    final first = creates.single;
    wrongAck = false;
    await c.retryCloudComments();
    await waitFor(() => !c.canRetryCloud);
    expect(creates.last, first);
    expect(c.threads.single.messages.single.originalText, 'Keep me');
  });

  test('account change ignores late success and never writes acknowledgement into another account', () async {
    final c = await open();
    final gate = Completer<void>();
    beforePost = () => gate.future;
    compose(c);
    await c.post();
    await waitFor(() => creates.isNotEmpty);
    final before = await journal(c);
    auth.debugPrimeSession(
      user: downloadUser('another'),
      tokens: downloadTokens(session: 'another'),
    );
    gate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(c.threads, isEmpty);
    expect(
      (await journal(c))['_device']['pendingOperations'],
      before['_device']['pendingOperations'],
    );
  });

  test('failed durable write retains composer and starts no HTTP operation', () async {
    final c = await open();
    compose(c, 'Do not lose');
    await Directory(
      '${c.cloudReader!.canonicalDirectoryFor(c.cloudReader!.binding!).path}/comments.json',
    ).create();
    expect(await c.post(), false);
    expect(c.composer.text, 'Do not lose');
    expect(creates, isEmpty);
  });

  test(
    'Original and Frozen use one journal and only retry the opened member',
    () async {
      scope = 'shared';
      final original = await open();
      status = 403;
      compose(original, 'Original');
      await original.post();
      await waitFor(
        () =>
            original.syncStatusFor(original.threads.single.id) ==
            'Needs attention',
      );
      original.dispose();
      controllers.remove(original);
      project = 'frozen';
      final frozen = await open();
      expect(frozen.threads, isEmpty);
      status = 200;
      compose(frozen, 'Frozen');
      await frozen.post();
      await waitFor(() => !frozen.canRetryCloud);
      expect(
        (await journal(frozen))['_device']['pendingOperations'],
        hasLength(1),
      );
      expect((await journal(frozen))['threads'], hasLength(2));
      expect(creates.last['text'], 'Frozen');
    },
  );

  test('bounded retry and Retry-After are retained durably', () async {
    final c = await open();
    useRetryAfter = true;
    status = 429;
    compose(c);
    await c.post();
    await waitFor(() => creates.isNotEmpty);
    Map<String, dynamic> j = await journal(c);
    for (
      var i = 0;
      i < 50 && j['_device']['pendingOperations'][0]['nextAttemptAt'] == null;
      i++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      j = await journal(c);
    }
    expect(
      DateTime.parse(j['_device']['pendingOperations'][0]['nextAttemptAt'])
          .difference(DateTime.now().toUtc())
          .inSeconds,
      greaterThanOrEqualTo(8),
    );
    final attempts = creates.length;
    await c.retryCloudComments();
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(
      creates.length,
      attempts,
      reason: 'Explicit retry must respect Retry-After.',
    );
    c.dispose();
    controllers.remove(c);
    final directory = readers.first.canonicalDirectoryFor(
      readers.first.binding!,
    );
    await const ProjectCommentsStore().update(directory, (s) {
      final row =
          Map<String, Object?>.from(
              (s!.device['pendingOperations'] as List).single as Map,
            )
            ..['attempts'] = 4
            ..['nextAttemptAt'] = DateTime.now().toUtc().toIso8601String();
      return ProjectCommentsState(
        document: s.document,
        device: {
          ...s.device,
          'pendingOperations': [row],
        },
      );
    });
    final r = reader();
    await r.loadCached();
    final outbox = ProjectCommentsCloudOutbox(r);
    await outbox.load();
    outbox.start();
    await waitFor(() => outbox.hasFailed);
    expect(outbox.hasPending, true);
    final count = creates.length;
    outbox.start();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(creates.length, count);
    outbox.dispose();
  });

  test('successful reopen replaces own acknowledged overlays with the current full snapshot', () async {
    final c = await open();
    compose(c);
    await c.post();
    await waitFor(() => !c.canRetryCloud);
    final id = c.threads.single.id;
    c.dispose();
    controllers.remove(c);
    final reopened = await open();
    expect(reopened.threads.single.id, id);
    expect((await journal(reopened))['threads'], isEmpty);
  });

  test(
    'a journal with unknown pending metadata is preserved and cannot post',
    () async {
      final c = await open();
      status = 403;
      compose(c);
      await c.post();
      await waitFor(
        () => c.syncStatusFor(c.threads.single.id) == 'Needs attention',
      );
      final directory = readers.first.canonicalDirectoryFor(
        readers.first.binding!,
      );
      c.dispose();
      controllers.remove(c);
      final file = File('${directory.path}/comments.json');
      final j = jsonDecode(await file.readAsString());
      j['_device']['outgoingSchema'] = 99;
      await file.writeAsString(jsonEncode(j));
      final before = await file.readAsString();
      final reopened = await open();
      expect(reopened.canPost, false);
      expect(await file.readAsString(), before);
    },
  );

  test(
    'a read timeout leaves the cached account operation usable for posting',
    () async {
      final first = await open();
      first.dispose();
      controllers.remove(first);
      final oldClient = client;
      final gate = Completer<http.StreamedResponse>();
      service = ProjectCommentsService(
        baseUrl: 'https://api.test/prod',
        enabled: true,
        createThreadsEnabled: true,
        readTimeout: const Duration(milliseconds: 30),
        httpClient: DownloadTestClient(
          (request) => request.method == 'GET'
              ? gate.future
              : oldClient.handler(request),
        ),
      );
      final c = await open();
      expect(c.lastError, isA<ProjectCommentsCloudException>());
      expect(c.canPost, true);
      c.cloudReader!.operation.check();
      compose(c, 'After timed-out read');
      expect(await c.post(), true);
      await waitFor(() => !c.canRetryCloud);
      gate.complete(downloadJson(cloudCommentPage(entries: [])));
    },
  );

  test('a timed-out create retries the same operation without cancelling the editor session', () async {
    final oldClient = client;
    final gate = Completer<void>();
    var hang = true;
    service = ProjectCommentsService(
      baseUrl: 'https://api.test/prod',
      enabled: true,
      createThreadsEnabled: true,
      createTimeout: const Duration(milliseconds: 30),
      httpClient: DownloadTestClient((request) async {
        final response = await oldClient.handler(request);
        if (request.method == 'POST' && hang) await gate.future;
        return response;
      }),
    );
    final c = await open();
    compose(c);
    await c.post();
    await waitFor(() => saved.isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(c.canRetryCloud, true);
    c.cloudReader!.operation.check();
    hang = false;
    gate.complete();
    await c.retryCloudComments();
    await waitFor(() => !c.canRetryCloud);
    expect(saved, hasLength(1));
    expect(creates.last, creates.first);
  });

  test('another opening folding acknowledgements cannot remove this open view own changes', () async {
    final first = await open();
    compose(first);
    await first.post();
    await waitFor(() => !first.canRetryCloud);
    final id = first.threads.single.id;
    final second = await open();
    expect(second.threads.single.id, id);
    expect((await journal(second))['threads'], isEmpty);
    compose(first, 'Draft in the older opening');
    await first.flushDrafts();
    expect(first.threads.single.id, id);
  });

  test(
    'an older pinned snapshot cannot prune a later acknowledgement',
    () async {
      final c = await open();
      compose(c);
      await c.post();
      await waitFor(() => !c.canRetryCloud);
      final outbox = ProjectCommentsCloudOutbox(c.cloudReader!);
      await outbox.load();
      await outbox.reconcile(
        ProjectCommentsState(
          document: ProjectCommentsDocument(documentId: c.document.documentId),
          device: const {'lastFetchedRevision': 0},
        ),
      );
      expect(
        outbox
            .overlay(ProjectCommentsDocument(documentId: c.document.documentId))
            .threads,
        hasLength(1),
      );
      outbox.dispose();
    },
  );

  test('journal recovery stays explicit and does not discard a pending operation', () async {
    final c = await open();
    status = 403;
    compose(c);
    await c.post();
    await waitFor(
      () => c.syncStatusFor(c.threads.single.id) == 'Needs attention',
    );
    await c.flushDrafts();
    final file = File(
      '${c.cloudReader!.canonicalDirectoryFor(c.cloudReader!.binding!).path}/comments.json',
    );
    await file.writeAsString('{damaged');
    compose(c, 'Keep new draft');
    expect(await c.post(), false);
    expect(c.needsRecovery, true);
    expect(c.canPost, false);
    expect(await file.readAsString(), '{damaged');
    await c.restoreRecovery();
    expect(c.needsRecovery, false);
    expect(c.threads, hasLength(1));
    expect(c.composer.text, 'Keep new draft');
  });

  test('read cache recovery keeps this device acknowledged posts visible', () async {
    final c = await open();
    compose(c, 'Keep my saved post visible');
    await c.post();
    await waitFor(() => !c.canRetryCloud);
    final id = c.threads.single.id;
    await c.flushDrafts();
    final file = File(
      '${c.cloudReader!.directoryFor(c.cloudReader!.binding!).path}/comments.json',
    );
    await file.writeAsString('{damaged');
    c.dispose();
    controllers.remove(c);

    final reopened = await open();
    expect(reopened.needsRecovery, true);
    expect(reopened.threads.single.id, id);
    await reopened.restoreRecovery();
    expect(reopened.needsRecovery, false);
    expect(reopened.threads.single.id, id);
    expect(reopened.syncStatusFor(id), 'Synced');
    expect(saved, hasLength(1));
  });

  test(
    'restoring a pending journal resumes delivery without manual retry',
    () async {
      final c = await open();
      status = 503;
      compose(c, 'Deliver after recovery');
      await c.post();
      await waitFor(() => creates.isNotEmpty);
      // Wait for the failure metadata to be durably recorded before taking the
      // recovery snapshot, so its backoff must also survive restoration.
      await waitFor(() async {
        final pending =
            (await journal(c))['_device']['pendingOperations'] as List;
        return pending.single['nextAttemptAt'] != null;
      });
      await c.flushDrafts();
      final directory = c.cloudReader!.canonicalDirectoryFor(
        c.cloudReader!.binding!,
      );
      final file = File('${directory.path}/comments.json');
      final snapshot = await file.readAsString();
      await File('${directory.path}/comments.json.recovery')
          .writeAsString(snapshot);
      await file.writeAsString('{damaged');
      c.dispose();
      controllers.remove(c);

      final reopened = await open();
      expect(reopened.needsRecovery, true);
      expect(reopened.canPost, false);
      status = 200;
      await reopened.restoreRecovery();
      expect(reopened.needsRecovery, false);
      await waitFor(() => !reopened.canRetryCloud);
      expect(saved, hasLength(1));
      expect(creates.last, creates.first);
      expect(reopened.threads.single.version, 1);
    },
  );

  test(
    'a lost create acknowledgement cannot resurrect a remotely deleted root',
    () async {
      final c = await open();
      compose(c);
      loseNextAck = true;
      await c.post();
      await waitFor(() => saved.isNotEmpty);
      saved.values.single['_deleted'] = true;
      revision++;
      c.dispose();
      controllers.remove(c);
      final reopened = await open();
      expect(reopened.threads, isEmpty);
      await waitFor(() => !reopened.canRetryCloud);
      expect(reopened.threads, isEmpty);
      expect(reopened.document.threads.single.isDeleted, true);
      expect(saved, hasLength(1));
    },
  );

  test(
    'authenticated link Viewer sends retained capability only in the header',
    () async {
      scope = 'shared';
      auth.debugPrimeSession(
        user: downloadUser('recipient'),
        tokens: downloadTokens(session: 'recipient'),
      );
      service = ProjectCommentsService(
        baseUrl: 'https://api.test/prod',
        enabled: true,
        createThreadsEnabled: true,
        httpClient: client,
        shareCapabilities: _RetainedLink(),
      );
      final c = await open();
      compose(c);
      await c.post();
      await waitFor(() => !c.canRetryCloud);
      final request = client.requests.last;
      expect(request.headers['X-Mixroom-Share-Token'], _RetainedLink.token);
      expect(request.url.toString(), isNot(contains(_RetainedLink.token)));
      expect(
        jsonEncode(await journal(c)),
        isNot(contains(_RetainedLink.token)),
      );
    },
  );

  test('a recovered newer thread status preserves fetched replies and cannot be pruned by older entity versions', () async {
    final c = await open();
    compose(c);
    await c.post();
    await waitFor(() => !c.canRetryCloud);
    final root = c.threads.single;
    final reply = {
      ...root.messages.single.toJson(),
      'id': 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
      'authorRef': 'other',
      'originalText': 'Keep the reply',
    };
    final snapshot = ProjectCommentsState(
      document: c.document.withThreads([
        ProjectCommentThread.fromJson({
          ...root.toJson(),
          'messages': [root.messages.single.toJson(), reply],
        }),
      ]),
      device: const {'lastFetchedRevision': 10},
    );
    final dir = c.cloudReader!.canonicalDirectoryFor(c.cloudReader!.binding!);
    await const ProjectCommentsStore().update(
      dir,
      (s) => ProjectCommentsState(
        document: s!.document.withThreads([
          ProjectCommentThread.fromJson({
            ...root.toJson(),
            'version': 2,
            'status': 'resolved',
            'resolvedBy': 'owner',
            'resolvedAtUtc': root.createdAtUtc.toIso8601String(),
          }),
        ]),
        device: s.device,
      ),
    );
    final outbox = ProjectCommentsCloudOutbox(c.cloudReader!);
    await outbox.load();
    await outbox.reconcile(snapshot);
    final visible = outbox.overlay(snapshot.document).threads.single;
    expect(visible.status, ProjectCommentStatus.resolved);
    expect(visible.messages, hasLength(2));
    expect(visible.messages.last.originalText, 'Keep the reply');
    outbox.dispose();
  });

  void fillServer(int additional) {
    final template = creates.first;
    String id(int i) =>
        'cccccccc-cccc-4ccc-8ccc-${i.toRadixString(16).padLeft(12, '0')}';
    for (var i = 0; i < additional; i++) {
      saved[id(i)] = {
        ...template,
        'operation_id': id(i),
        'thread_id': id(i + 10000),
        'message_id': id(i + 20000),
        '_member': 'cp-1',
        '_revision': ++revision,
      };
    }
  }

  test('a full visible discussion rejects a new root before HTTP and keeps its draft', () async {
    final first = await open();
    compose(first);
    await first.post();
    await waitFor(() => !first.canRetryCloud);
    first.dispose();
    controllers.remove(first);
    fillServer(ProjectCommentLimits.threads - 1);
    final c = await open();
    expect(c.threads, hasLength(ProjectCommentLimits.threads));
    compose(c, 'Keep this over-capacity draft');
    final count = creates.length;
    expect(await c.post(), false);
    expect(creates.length, count);
    expect(c.composer.text, 'Keep this over-capacity draft');
    expect(c.statusMessage, contains('draft is kept'));
  });

  test('a full refreshed snapshot keeps an oversized pending overlay durable without listener errors', () async {
    final first = await open();
    status = 503;
    compose(first);
    await first.post();
    await waitFor(() => creates.isNotEmpty);
    await first.flushDrafts();
    first.dispose();
    controllers.remove(first);
    fillServer(ProjectCommentLimits.threads);
    final c = await open();
    expect(c.canPost, false);
    expect(c.canRetryCloud, true);
    expect(c.statusMessage, contains('pending work is kept'));
    expect((await journal(c))['_device']['pendingOperations'], hasLength(1));
    expect((await journal(c))['threads'], hasLength(1));
  });
  test('cloud reply is durable before HTTP and its sparse receipt preserves the thread', () async {
    enableReplies();
    final id = seedOther();
    // A fetched third-party reply must not be copied into the outgoing journal.
    replies['remote'] = {
      'operation_id': 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
      'type': 'add_reply',
      'thread_id': id,
      'message_id': 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
      'text': 'Existing reply',
      'created_at_utc': '2026-10-16T00:01:00.000Z',
      '_author': 'third-member',
      '_revision': ++revision,
    };
    final c = await open();
    final gets = client.requests.where((r) => r.method == 'GET').length;
    composeReply(c, id, '새 답글 🎵');
    beforePost = () async {
      final j = await journal(c);
      expect(j['_device']['pendingOperations'], hasLength(1));
      expect(j['threads'].single['messages'], hasLength(2));
      expect(j['threads'].single['creator'], 'other');
    };
    expect(await c.post(reply: true), true);
    await waitFor(() => !c.canRetryCloud);
    expect(c.threads.single.creator, 'other');
    expect(c.threads.single.version, 1);
    expect(c.threads.single.messages.map((m) => m.originalText), [
      'Original from another member',
      'Existing reply',
      '새 답글 🎵',
    ]);
    final message = c.threads.single.messages.last;
    expect(message.provenance, ProjectCommentProvenance.serverVerified);
    expect(
      message.authorDisplaySnapshot['displayName'],
      'Verified reply member',
    );
    expect(c.syncStatusFor(id, messageId: message.id), 'Synced');
    expect(client.requests.where((r) => r.method == 'GET'), hasLength(gets));
    expect(
      creates.single.keys,
      unorderedEquals([
        'operation_id',
        'type',
        'thread_id',
        'message_id',
        'text',
        'original_language',
        'created_at_utc',
      ]),
    );
    expect(await c.setResolved(id, true), false);
    final reopened = await open();
    expect(reopened.threads.single.messages, hasLength(3));
    expect((await journal(reopened))['threads'], isEmpty);
  });

  test('offline root and multiple replies resume in dependency order with frozen payloads', () async {
    enableReplies();
    final c = await open();
    status = 503;
    compose(c, 'Offline root');
    expect(await c.post(), true);
    final id = c.threads.single.id;
    composeReply(c, id, 'First offline reply');
    expect(await c.post(reply: true), true);
    composeReply(c, id, 'Second offline reply');
    expect(await c.post(reply: true), true);
    await waitFor(
      () async =>
          ((await journal(c))['_device']['pendingOperations'] as List)
              .first['nextAttemptAt'] !=
          null,
    );
    final operations =
        (await journal(c))['_device']['pendingOperations'] as List;
    expect(operations, hasLength(3));
    expect(operations[1]['dependsOn'], operations.first['operationId']);
    expect(operations[2]['dependsOn'], operations.first['operationId']);
    expect(creates.every((p) => p['type'] == 'create_thread'), true);
    final original = Map<String, dynamic>.from(creates.first);
    await c.flushDrafts();
    c.dispose();
    controllers.remove(c);
    readStatus = 503;
    status = 200;
    final reopened = await open();
    expect(reopened.threads.single.messages, hasLength(3));
    await waitFor(() => !reopened.canRetryCloud);
    expect(saved, hasLength(1));
    expect(replies, hasLength(2));
    expect(creates.where((p) => p['type'] == 'create_thread').last, original);
    expect(
      creates.where((p) => p['type'] == 'add_reply').map((p) => p['text']),
      ['First offline reply', 'Second offline reply'],
    );
  });

  test('lost reply acknowledgement retries the same operation and preserves remote deletion', () async {
    enableReplies();
    final id = seedOther();
    final c = await open();
    loseNextAck = true;
    composeReply(c, id, 'Reply with uncertain delivery');
    await c.post(reply: true);
    await waitFor(
      () async =>
          replies.isNotEmpty &&
          ((await journal(c))['_device']['pendingOperations'] as List)
                  .single['nextAttemptAt'] !=
              null,
    );
    final first = Map<String, dynamic>.from(creates.single);
    replies.values.single['_messageDeleted'] = true;
    await c.flushDrafts();
    c.dispose();
    controllers.remove(c);
    readStatus = 503;
    final reopened = await open();
    await waitFor(() => !reopened.canRetryCloud);
    expect(replies, hasLength(1));
    expect(creates.last, first);
    expect(reopened.threads.single.messages.last.isDeleted, true);
    expect(reopened.threads.single.messages.last.originalText, '');
  });

  for (final blocked in ['resolved', 'deleted', 'access']) {
    test(
      'a remotely $blocked reply stays saved and paused without blocking another thread',
      () async {
        enableReplies();
        final id = seedOther();
        final c = await open();
        if (blocked == 'access') {
          status = 403;
        } else {
          saved.values.single[blocked == 'resolved'
                  ? '_resolved'
                  : '_deleted'] =
              true;
        }
        composeReply(c, id, 'Preserve blocked text');
        expect(await c.post(reply: true), true);
        await waitFor(() => c.syncStatusFor(id) == 'Needs attention');
        final j = await journal(c);
        expect(
          j['_device']['pendingOperations'].single['payload']['text'],
          'Preserve blocked text',
        );
        expect(
          j['threads'].single['messages'].last['originalText'],
          'Preserve blocked text',
        );
        final n = creates.length;
        c.resumeCloudComments();
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(creates, hasLength(n));
        status = 200;
        compose(c, 'Independent root');
        expect(await c.post(), true);
        await waitFor(
          () =>
              saved.length == 2 &&
              c.threads.any((t) => t.creator == c.authorRef && t.version == 1),
        );
        expect(c.syncStatusFor(id), 'Needs attention');
      },
    );
  }

  test('reply drafts are per thread and survive offline reopen beside the main draft', () async {
    enableReplies();
    final id = seedOther();
    final c = await open();
    compose(c, 'Second parent');
    await c.post();
    await waitFor(() => !c.canRetryCloud);
    final second = c.threads.firstWhere((t) => t.id != id).id;
    composeReply(c, id, 'Draft A');
    composeReply(c, second, 'Draft B');
    compose(c, 'Main draft');
    await c.flushDrafts();
    c.dispose();
    controllers.remove(c);
    readStatus = 503;
    final reopened = await open();
    expect(reopened.composer.text, 'Main draft');
    reopened.openThread(id);
    expect(reopened.replyComposer.text, 'Draft A');
    reopened.openThread(second);
    expect(reopened.replyComposer.text, 'Draft B');
    expect(await reopened.directory.exists(), false);
  });

  test('legacy root journals upgrade atomically without changing the original operation', () async {
    final c = await open();
    status = 503;
    compose(c, 'Legacy pending root');
    await c.post();
    await waitFor(
      () async =>
          creates.isNotEmpty &&
          ((await journal(c))['_device']['pendingOperations'] as List)
                  .single['nextAttemptAt'] !=
              null,
    );
    final original = Map<String, dynamic>.from(creates.single);
    await c.flushDrafts();
    c.dispose();
    controllers.remove(c);
    final file = File(
      '${c.cloudReader!.canonicalDirectoryFor(c.cloudReader!.binding!).path}/comments.json',
    );
    final legacy = jsonDecode(await file.readAsString()) as Map;
    final device = legacy['_device'] as Map;
    device['outgoingSchema'] = 1;
    device['pendingCreates'] = (device.remove('pendingOperations') as List).map(
      (raw) {
        final row = Map<String, dynamic>.from(raw as Map);
        row.remove('payload');
        row.remove('projectId');
        row.remove('dependsOn');
        return row;
      },
    ).toList();
    await file.writeAsString(jsonEncode(legacy));
    enableReplies();
    readStatus = 503;
    final reopened = await open();
    composeReply(reopened, reopened.threads.single.id, 'Reply to legacy root');
    expect(await reopened.post(reply: true), true);
    expect((await journal(reopened))['_device']['outgoingSchema'], 2);
    status = 200;
    await reopened.retryCloudComments();
    await waitFor(() => !reopened.canRetryCloud);
    expect(creates.where((p) => p['type'] == 'create_thread').last, original);
    expect(replies, hasLength(1));
  });

  test('an older cache without a reply capability remains read-only for replies offline', () async {
    enableReplies();
    final id = seedOther();
    final c = await open();
    await c.flushDrafts();
    c.dispose();
    controllers.remove(c);
    final file = File(
      '${c.cloudReader!.directoryFor(c.cloudReader!.binding!).path}/comments.json',
    );
    final data = jsonDecode(await file.readAsString()) as Map;
    (data['_device'] as Map).remove('canReplyComments');
    await file.writeAsString(jsonEncode(data));
    readStatus = 503;
    final reopened = await open();
    expect(reopened.canPost, true);
    expect(reopened.canReply, false);
    composeReply(reopened, id, 'Keep this draft');
    expect(await reopened.post(reply: true), false);
    expect(reopened.replyComposer.text, 'Keep this draft');
    expect(creates, isEmpty);
  });

  test('reply persistence failure and invalid or composing input retain the draft without HTTP', () async {
    enableReplies();
    final id = seedOther();
    final c = await open();
    composeReply(c, id, 'a' * 4001);
    expect(await c.post(reply: true), false);
    expect(c.replyComposer.text, 'a' * 4001);
    c.replyComposer.value = const TextEditingValue(
      text: '한글',
      composing: TextRange(start: 0, end: 2),
    );
    expect(await c.post(reply: true), false);
    c.replyComposer.text = 'Retain on disk failure';
    final directory = c.cloudReader!.canonicalDirectoryFor(
      c.cloudReader!.binding!,
    );
    await Directory('${directory.path}/comments.json.tmp').create();
    expect(await c.post(reply: true), false);
    expect(c.replyComposer.text, 'Retain on disk failure');
    expect(creates, isEmpty);
  });

  test('changing the selected thread during a reply commit preserves the other draft', () async {
    enableReplies();
    final id = seedOther();
    final c = await open();
    compose(c, 'Second parent');
    await c.post();
    await waitFor(() => !c.canRetryCloud);
    final second = c.threads.firstWhere((t) => t.id != id).id;
    composeReply(c, id, 'Submitted reply');
    await c.flushDrafts();
    final entered = Completer<void>(), release = Completer<void>();
    final held = ProjectFileOperations.exclusive(
      c.cloudReader!.canonicalDirectoryFor(c.cloudReader!.binding!),
      () async {
        entered.complete();
        await release.future;
      },
    );
    await entered.future;
    final posting = c.post(reply: true);
    c.openThread(second);
    c.replyComposer.text = 'New draft elsewhere';
    release.complete();
    await held;
    expect(await posting, true);
    await waitFor(() => !c.canRetryCloud);
    expect(c.selectedThreadId, second);
    expect(c.replyComposer.text, 'New draft elsewhere');
    c.openThread(id);
    expect(c.replyComposer.text, '');
  });

  test('shared Viewer, team and personal commenters post replies without music-write permission', () async {
    enableReplies();
    for (final next in ['personal', 'shared', 'workspace']) {
      scope = next;
      auth.debugPrimeSession(
        user: downloadUser(
          next == 'personal'
              ? 'owner'
              : next == 'workspace'
              ? 'team-member'
              : 'recipient',
        ),
        tokens: downloadTokens(session: next),
      );
      saved.clear();
      replies.clear();
      creates.clear();
      seedOther();
      final c = await open();
      composeReply(c, c.threads.single.id, 'Reply in $next');
      expect(await c.post(reply: true), true);
      await waitFor(() => !c.canRetryCloud);
      expect(replies.values.single['_author'], auth.signedInUser!.userId);
      expect(creates.single['type'], 'add_reply');
      c.dispose();
      controllers.remove(c);
    }
  });

  test('a cross-Frozen reply uses the opened route without granting broader offline history', () async {
    enableReplies();
    scope = 'shared';
    final id = seedOther(member: 'frozen');
    final c = await open();
    expect(c.canLocateThread(c.threads.single), false);
    composeReply(c, id, 'Cross-member reply');
    expect(c.surface, CommentSurface.thread);
    status = 503;
    expect(await c.post(reply: true), true);
    await waitFor(
      () async =>
          ((await journal(c))['_device']['pendingOperations'] as List)
              .single['nextAttemptAt'] !=
          null,
    );
    await c.flushDrafts();
    c.dispose();
    controllers.remove(c);
    readStatus = 503;
    final reopened = await open();
    expect(reopened.threads, isEmpty);
    expect(reopened.canRetryCloud, true);
    status = 200;
    await reopened.retryCloudComments();
    await waitFor(() => !reopened.canRetryCloud);
    expect(replies, hasLength(1));
    expect(
      client.requests.last.url.path,
      contains('/cp-1/comments/operations'),
    );
    expect(reopened.threads, isEmpty);
    readStatus = 200;
    final fresh = await open();
    expect(fresh.threads.single.memberRef, 'frozen');
    expect(fresh.threads.single.messages, hasLength(2));
    expect(fresh.canLocateThread(fresh.threads.single), false);
  });

  test(
    'malformed reply receipts keep the original message and pending operation',
    () async {
      enableReplies();
      final id = seedOther();
      final c = await open();
      wrongAck = true;
      composeReply(c, id, 'Retain uncertain reply');
      expect(await c.post(reply: true), true);
      await waitFor(
        () async =>
            replies.isNotEmpty &&
            ((await journal(c))['_device']['pendingOperations'] as List)
                    .single['nextAttemptAt'] !=
                null,
      );
      expect(c.canRetryCloud, true);
      expect(
        c.threads.single.messages.last.originalText,
        'Retain uncertain reply',
      );
      final original = creates.single;
      wrongAck = false;
      await c.retryCloudComments();
      await waitFor(() => !c.canRetryCloud);
      expect(creates.last, original);
      expect(replies, hasLength(1));
    },
  );

  test('account switching while a reply is in flight leaves its original account queue intact', () async {
    enableReplies();
    final id = seedOther();
    final c = await open();
    final entered = Completer<void>(), release = Completer<void>();
    beforePost = () async {
      entered.complete();
      await release.future;
    };
    composeReply(c, id, 'Original account reply');
    await c.post(reply: true);
    await entered.future;
    final before = await journal(c);
    auth.debugPrimeSession(
      user: downloadUser('another'),
      tokens: downloadTokens(session: 'another'),
    );
    release.complete();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(c.threads, isEmpty);
    expect(
      (await journal(c))['_device']['pendingOperations'],
      before['_device']['pendingOperations'],
    );
  });
  test(
    'a paused offline parent holds its replies without sending or losing them',
    () async {
      enableReplies();
      final c = await open();
      status = 403;
      compose(c, 'Blocked parent');
      await c.post();
      final id = c.threads.single.id;
      await waitFor(() => c.syncStatusFor(id) == 'Needs attention');
      final attempts = creates.length;
      composeReply(c, id, 'Child waiting for its parent');
      expect(await c.post(reply: true), true);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(creates, hasLength(attempts));
      expect(
        c.syncStatusFor(id, messageId: c.threads.single.messages.last.id),
        'Needs attention',
      );
      status = 200;
      await c.retryCloudComments();
      await waitFor(() => !c.canRetryCloud);
      expect(saved, hasLength(1));
      expect(replies, hasLength(1));
    },
  );

  test(
    'reply capability is independent of enabling root creation in this client',
    () async {
      service = ProjectCommentsService(
        baseUrl: 'https://api.test/prod',
        enabled: true,
        createThreadsEnabled: false,
        repliesEnabled: true,
        httpClient: client,
      );
      final id = seedOther();
      final c = await open();
      expect(c.canPost, false);
      expect(c.canReply, true);
      composeReply(c, id, 'Reply with roots disabled');
      expect(await c.post(reply: true), true);
      await waitFor(() => !c.canRetryCloud);
      expect(replies, hasLength(1));
      expect(creates.single['type'], 'add_reply');
    },
  );
  test(
    'cloud resolve and reopen retain replies, attribution, context and drafts',
    () async {
      enableResolution();
      final id = seedOther();
      final c = await open();
      composeReply(c, id, 'Keep this unsent reply');
      compose(c, 'Keep this unsent root');
      final original = c.threads.single.toJson();
      final reads = client.requests.where((r) => r.method == 'GET').length;
      beforePost = () async {
        final j = await journal(c);
        expect(
          j['_device']['pendingOperations'].single['type'],
          'set_resolved',
        );
        expect(j['threads'].single['status'], 'open');
        expect(c.canResolveThread(c.threads.single), false);
      };
      expect(await c.setResolved(id, true), true);
      await waitFor(() => !c.canRetryCloud);
      expect(c.threads.single.status, ProjectCommentStatus.resolved);
      expect(c.threads.single.version, 2);
      expect(c.threads.single.toJson()['resolvedBy'], 'owner');
      expect(
        c.syncStatusFor(id, messageId: c.threads.single.messages.first.id),
        'Synced',
      );
      expect(c.threads.single.anchor.toJson(), original['anchor']);
      expect(
        c.threads.single.creationContext.toJson(),
        original['creationContext'],
      );
      expect(c.threads.single.messages.first.authorRef, 'other');
      expect(c.replyComposer.text, 'Keep this unsent reply');
      expect(c.composer.text, 'Keep this unsent root');
      expect(await c.post(reply: true), false);
      beforePost = null;
      expect(await c.setResolved(id, false), true);
      await waitFor(() => !c.canRetryCloud);
      expect(c.threads.single.version, 3);
      expect(c.threads.single.status, ProjectCommentStatus.open);
      expect(c.threads.single.toJson()['resolvedBy'], isNull);
      expect(c.threads.single.toJson()['resolvedAtUtc'], isNull);
      expect(client.requests.where((r) => r.method == 'GET'), hasLength(reads));
      await c.flushDrafts();
      c.dispose();
      controllers.remove(c);
      final reopened = await open();
      reopened.openThread(id);
      expect(reopened.replyComposer.text, 'Keep this unsent reply');
      expect(reopened.composer.text, 'Keep this unsent root');
      expect(reopened.threads.single.version, 3);
    },
  );

  test(
    'offline root replies and resolution persist and send in dependency order',
    () async {
      enableResolution();
      final c = await open();
      status = 503;
      compose(c, 'Offline root');
      await c.post();
      final id = c.threads.single.id;
      composeReply(c, id, 'First reply');
      await c.post(reply: true);
      composeReply(c, id, 'Second reply');
      await c.post(reply: true);
      expect(await c.setResolved(id, true), true);
      expect(c.threads.single.status, ProjectCommentStatus.resolved);
      expect(await c.setResolved(id, false), false);
      expect(c.canReply, false);
      await waitFor(
        () async =>
            (await journal(
              c,
            ))['_device']['pendingOperations'].first['nextAttemptAt'] !=
            null,
      );
      final pending =
          (await journal(c))['_device']['pendingOperations'] as List;
      final payloads = pending.map((p) => p['payload']).toList();
      expect(payloads.last['expected_thread_version'], 1);
      c.dispose();
      controllers.remove(c);
      readStatus = 503;
      final reopened = await open();
      expect(reopened.threads.single.status, ProjectCommentStatus.resolved);
      expect(reopened.threads.single.messages, hasLength(3));
      status = 200;
      final sent = creates.length;
      await reopened.retryCloudComments();
      await waitFor(() => !reopened.canRetryCloud);
      expect(creates.skip(sent).map((p) => p['type']), [
        'create_thread',
        'add_reply',
        'add_reply',
        'set_resolved',
      ]);
      expect(creates.skip(sent), payloads);
      expect(reopened.threads.single.version, 2);
      expect(reopened.threads.single.messages, hasLength(3));
    },
  );

  for (final deleted in [false, true]) {
    test(
      'lost status receipt retains newer server state (deleted: $deleted)',
      () async {
        enableResolution();
        final id = seedOther();
        final c = await open();
        loseNextAck = true;
        await c.setResolved(id, true);
        await waitFor(() => resolutions.isNotEmpty && creates.isNotEmpty);
        await waitFor(
          () async =>
              (await journal(
                c,
              ))['_device']['pendingOperations'].single['nextAttemptAt'] !=
              null,
        );
        final original = creates.single;
        saved['seed']!.addAll({
          '_resolved': false,
          '_deleted': deleted,
          '_threadVersion': 3,
        });
        ++revision;
        c.dispose();
        controllers.remove(c);
        final reopened = await open();
        await waitFor(() => !reopened.canRetryCloud);
        expect(creates.last, original);
        expect(resolutions, hasLength(1));
        expect(reopened.threads, hasLength(deleted ? 0 : 1));
        if (!deleted) {
          expect(reopened.threads.single.version, 3);
          expect(reopened.threads.single.status, ProjectCommentStatus.open);
        }
      },
    );
  }

  test(
    'status conflict requires fresh review and an explicit new operation',
    () async {
      enableResolution();
      final id = seedOther();
      final c = await open();
      saved['seed']!.addAll({'_resolved': false, '_threadVersion': 3});
      ++revision;
      expect(await c.setResolved(id, true), true);
      await waitFor(() => c.syncStatusFor(id) == 'Needs attention');
      expect(c.threads.single.status, ProjectCommentStatus.open);
      expect(c.statusMessage, contains('Reopen the project to review'));
      expect(c.canResolveThread(c.threads.single), false);
      expect(c.canRetryCloudNow, false);
      final first = creates.single;
      await c.retryCloudComments();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(creates, hasLength(1));
      c.dispose();
      controllers.remove(c);
      final reopened = await open();
      expect(reopened.threads.single.version, 3);
      expect(reopened.canResolveThread(reopened.threads.single), true);
      expect(await reopened.setResolved(id, true), true);
      await waitFor(() => !reopened.canRetryCloud);
      expect(creates.last['expected_thread_version'], 3);
      expect(creates.last['operation_id'], isNot(first['operation_id']));
      expect(reopened.threads.single.version, 4);
    },
  );

  for (final desired in [true, false]) {
    test(
      'fresh review clears a rejected status already applied by another commenter: $desired',
      () async {
        enableResolution();
        scope = desired ? 'workspace' : 'shared';
        auth.debugPrimeSession(
          user: downloadUser('recipient'),
          tokens: downloadTokens(session: scope),
        );
        final id = seedOther();
        saved['seed']!.addAll({
          '_resolved': !desired,
          '_threadVersion': desired ? 1 : 2,
        });
        final c = await open();
        saved['seed']!.addAll({
          '_resolved': desired,
          '_threadVersion': desired ? 2 : 3,
        });
        ++revision;
        await c.setResolved(id, desired);
        await waitFor(() => c.syncStatusFor(id) == 'Needs attention');
        c.dispose();
        controllers.remove(c);
        final reopened = await open();
        expect(reopened.canRetryCloud, false);
        expect(
          (reopened.threads.single.status == ProjectCommentStatus.resolved),
          desired,
        );
        expect(reopened.statusMessage, isNot(contains('review')));
        final j = await journal(reopened);
        expect(j['_device']['pendingOperations'], isEmpty);
        expect(j['_device']['ackRevisions'], isEmpty);
        expect(j['threads'], isEmpty);
        expect(creates, hasLength(1));
        expect(resolutions, isEmpty);
      },
    );
  }

  test('fresh deletion clears a rejected status without a permanent attention state', () async {
    enableResolution();
    final id = seedOther();
    final c = await open();
    saved['seed']!.addAll({'_deleted': true, '_threadVersion': 2});
    ++revision;
    await c.setResolved(id, true);
    await waitFor(() => c.syncStatusFor(id) == 'Needs attention');
    c.dispose();
    controllers.remove(c);
    final reopened = await open();
    expect(reopened.threads, isEmpty);
    expect(reopened.canRetryCloud, false);
    expect(reopened.statusMessage, isNot(contains('review')));
    expect((await journal(reopened))['threads'], isEmpty);
    expect(creates, hasLength(1));
  });

  test(
    'settled status conflicts preserve acknowledged replies and unsent drafts',
    () async {
      enableResolution();
      final id = seedOther();
      final c = await open();
      composeReply(c, id, 'Acknowledged reply');
      await c.post(reply: true);
      await waitFor(() => !c.canRetryCloud);
      compose(c, 'Unsent main');
      composeReply(c, id, 'Unsent reply');
      await c.flushDrafts();
      saved['seed']!.addAll({'_resolved': true, '_threadVersion': 2});
      ++revision;
      await c.setResolved(id, true);
      await waitFor(() => c.syncStatusFor(id) == 'Needs attention');
      c.dispose();
      controllers.remove(c);
      final reopened = await open();
      reopened.openThread(id);
      expect(reopened.canRetryCloud, false);
      expect(reopened.threads.single.messages, hasLength(2));
      expect(
        reopened.threads.single.messages.last.originalText,
        'Acknowledged reply',
      );
      expect(reopened.composer.text, 'Unsent main');
      expect(reopened.replyComposer.text, 'Unsent reply');
      expect(replies, hasLength(1));
    },
  );

  test(
    'missing fetched thread cannot clear a rejected status as if deleted',
    () async {
      enableResolution();
      final id = seedOther();
      final c = await open();
      saved.clear();
      ++revision;
      await c.setResolved(id, true);
      await waitFor(() => c.syncStatusFor(id) == 'Needs attention');
      c.dispose();
      controllers.remove(c);
      final reopened = await open();
      expect(reopened.canRetryCloud, true);
      expect(
        (await journal(reopened))['_device']['pendingOperations'],
        hasLength(1),
      );
      expect(creates, hasLength(1));
    },
  );

  test(
    'matching fresh status still recovers an uncertain operation receipt',
    () async {
      enableResolution();
      final id = seedOther();
      final c = await open();
      loseNextAck = true;
      await c.setResolved(id, true);
      await waitFor(
        () async =>
            (await journal(
              c,
            ))['_device']['pendingOperations'].single['nextAttemptAt'] !=
            null,
      );
      final original = creates.single;
      c.dispose();
      controllers.remove(c);
      final reopened = await open();
      await waitFor(() => !reopened.canRetryCloud);
      expect(creates, hasLength(2));
      expect(creates.last, original);
      expect(resolutions, hasLength(1));
      expect(reopened.threads.single.status, ProjectCommentStatus.resolved);
    },
  );

  test('paused offline status keeps later replies gated until status delivery', () async {
    enableResolution();
    final id = seedOther();
    final c = await open();
    status = 503;
    await c.setResolved(id, true);
    await waitFor(
      () async =>
          (await journal(
            c,
          ))['_device']['pendingOperations'].single['nextAttemptAt'] !=
          null,
    );
    await c.flushDrafts();
    c.dispose();
    controllers.remove(c);
    final file = File(
      '${c.cloudReader!.canonicalDirectoryFor(c.cloudReader!.binding!).path}/comments.json',
    );
    final j = jsonDecode(await file.readAsString()) as Map;
    final row = j['_device']['pendingOperations'].single as Map;
    row['paused'] = true;
    row['attempts'] = 5;
    await file.writeAsString(jsonEncode(j));
    readStatus = 503;
    final reopened = await open();
    composeReply(reopened, id, 'Reply draft stays here');
    expect(reopened.canReply, false);
    expect(await reopened.post(reply: true), false);
    expect(reopened.replyComposer.text, 'Reply draft stays here');
    status = 200;
    await reopened.retryCloudComments();
    await waitFor(() => !reopened.canRetryCloud);
    expect(replies, isEmpty);
    expect(reopened.threads.single.status, ProjectCommentStatus.resolved);
    expect(reopened.replyComposer.text, 'Reply draft stays here');
  });

  test('status write failure keeps both drafts and starts no HTTP', () async {
    enableResolution();
    final id = seedOther();
    final c = await open();
    compose(c, 'Unsent main');
    composeReply(c, id, 'Unsent reply');
    final dir = c.cloudReader!.canonicalDirectoryFor(c.cloudReader!.binding!);
    await Directory('${dir.path}/comments.json.tmp').create();
    expect(await c.setResolved(id, true), false);
    expect(c.threads.single.status, ProjectCommentStatus.open);
    expect(c.composer.text, 'Unsent main');
    expect(c.replyComposer.text, 'Unsent reply');
    expect(creates, isEmpty);
  });

  test('older caches require an explicit resolution capability before offline use', () async {
    enableResolution();
    final id = seedOther();
    final c = await open();
    expect(c.canResolveThread(c.threads.single), true);
    c.dispose();
    controllers.remove(c);
    final file = File(
      '${c.cloudReader!.directoryFor(c.cloudReader!.binding!).path}/comments.json',
    );
    final data = jsonDecode(await file.readAsString()) as Map;
    (data['_device'] as Map).remove('canResolveComments');
    await file.writeAsString(jsonEncode(data));
    readStatus = 503;
    final reopened = await open();
    expect(reopened.canResolveThread(reopened.threads.single), false);
    expect(await reopened.setResolved(id, true), false);
    expect(creates, isEmpty);
  });

  test(
    'status receipts are sparse and preserve all fetched and own replies',
    () async {
      enableResolution();
      final id = seedOther();
      final c = await open();
      composeReply(c, id, 'Own reply');
      await c.post(reply: true);
      await waitFor(() => !c.canRetryCloud);
      final other = {
        ...replies.values.single,
        'message_id': '44444444-4444-4444-8444-444444444444',
        '_author': 'other',
        'text': 'Remote reply',
      };
      replies['remote'] = other;
      ++revision;
      c.dispose();
      controllers.remove(c);
      final reopened = await open();
      expect(reopened.threads.single.messages, hasLength(3));
      await reopened.setResolved(id, true);
      await waitFor(() => !reopened.canRetryCloud);
      expect(reopened.threads.single.messages.map((m) => m.originalText), [
        'Original from another member',
        'Own reply',
        'Remote reply',
      ]);
    },
  );

  test('permission denial retains the status action without blocking another thread', () async {
    enableResolution();
    final id = seedOther();
    final c = await open();
    status = 403;
    await c.setResolved(id, true);
    await waitFor(() => c.syncStatusFor(id) == 'Needs attention');
    expect(c.threads.single.status, ProjectCommentStatus.open);
    status = 200;
    compose(c, 'Independent thread');
    await c.post();
    await waitFor(() => saved.length == 2);
    expect(resolutions, isEmpty);
    await c.retryCloudComments();
    await waitFor(() => !c.canRetryCloud);
    expect(resolutions, hasLength(1));
  });

  test(
    'resolution capability works without enabling creation or replies',
    () async {
      service = ProjectCommentsService(
        baseUrl: 'https://api.test/prod',
        enabled: true,
        createThreadsEnabled: false,
        repliesEnabled: false,
        resolutionEnabled: true,
        httpClient: client,
      );
      final id = seedOther();
      final c = await open();
      expect(c.canPost, false);
      expect(c.canReply, false);
      expect(c.canResolveThread(c.threads.single), true);
      await c.setResolved(id, true);
      await waitFor(() => !c.canRetryCloud);
      expect(creates.single['type'], 'set_resolved');
    },
  );

  test(
    'status receipts reject a wrong operation and retry the original request',
    () async {
      enableResolution();
      final id = seedOther();
      final c = await open();
      wrongAck = true;
      await c.setResolved(id, true);
      await waitFor(
        () async =>
            (await journal(
              c,
            ))['_device']['pendingOperations'].single['nextAttemptAt'] !=
            null,
      );
      expect(c.canRetryCloud, true);
      final original = creates.single;
      wrongAck = false;
      await c.retryCloudComments();
      await waitFor(() => !c.canRetryCloud);
      expect(creates.last, original);
      expect(resolutions, hasLength(1));
    },
  );

  for (final route in ['personal', 'workspace', 'viewer', 'editor']) {
    test(
      'authorized $route can resolve another author thread without music writes',
      () async {
        enableResolution();
        scope = route == 'viewer' || route == 'editor' ? 'shared' : route;
        sharedRole = route == 'editor' ? 'editor' : 'viewer';
        auth.debugPrimeSession(
          user: downloadUser(route == 'personal' ? 'owner' : 'recipient'),
          tokens: downloadTokens(session: route),
        );
        final id = seedOther();
        final c = await open();
        expect(c.canResolveThread(c.threads.single), true);
        expect(await c.setResolved(id, true), true);
        await waitFor(() => !c.canRetryCloud);
        expect(
          c.threads.single.toJson()['resolvedBy'],
          auth.signedInUser!.userId,
        );
        expect(
          creates.single.keys,
          unorderedEquals([
            'operation_id',
            'type',
            'thread_id',
            'expected_thread_version',
            'resolved',
          ]),
        );
        expect(await Directory('${library.path}/replaceable').exists(), false);
      },
    );
  }

  test(
    'cross-member status keeps the opened route and no broader offline history',
    () async {
      enableResolution();
      scope = 'shared';
      final id = seedOther(member: 'frozen');
      final c = await open();
      expect(c.canLocateThread(c.threads.single), false);
      status = 503;
      await c.setResolved(id, true);
      await waitFor(
        () async =>
            (await journal(
              c,
            ))['_device']['pendingOperations'].single['nextAttemptAt'] !=
            null,
      );
      c.dispose();
      controllers.remove(c);
      readStatus = 503;
      final reopened = await open();
      expect(reopened.threads, isEmpty);
      status = 200;
      await reopened.retryCloudComments();
      await waitFor(() => !reopened.canRetryCloud);
      expect(
        client.requests.last.url.path,
        contains('/cp-1/comments/operations'),
      );
      expect(reopened.threads, isEmpty);
    },
  );

  test('account switching ignores a late status receipt and preserves the original queue', () async {
    enableResolution();
    final id = seedOther();
    final c = await open();
    final entered = Completer<void>(), release = Completer<void>();
    beforePost = () async {
      entered.complete();
      await release.future;
    };
    await c.setResolved(id, true);
    await entered.future;
    auth.debugPrimeSession(
      user: downloadUser('another'),
      tokens: downloadTokens(session: 'new'),
    );
    release.complete();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(c.threads, isEmpty);
    final j = await journal(c);
    expect(j['_device']['pendingOperations'], hasLength(1));
    expect(j['threads'].single['status'], 'open');
  });

  test(
    'resolution request validation rejects unsupported or malformed fields',
    () {
      final payload = cloudCommentResolutionPayload(
        '11111111-1111-4111-8111-111111111111',
        ProjectCommentThread.fromJson(
          cloudCommentEntries().first['thread'] as Map<String, Object?>
            ..['messages'] = [cloudCommentEntries().last['message']],
        ),
        true,
      );
      for (final invalid in [
        {...payload, 'resolved': 'true'},
        {...payload, 'expected_thread_version': 0},
        {...payload, 'expected_thread_version': 1.5},
        {...payload, 'message_id': 'unexpected'},
        {...payload, 'type': 'delete_thread'},
      ]) {
        expect(
          () => validateCloudCommentWritePayload(invalid),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'reply commit does not mark an unrelated unsaved main draft as persisted',
    () async {
      enableReplies();
      final id = seedOther();
      final c = await open();
      compose(c, 'Second parent');
      await c.post();
      await waitFor(() => !c.canRetryCloud);
      final second = c.threads.firstWhere((t) => t.id != id).id;
      composeReply(c, second, 'Existing second reply draft');
      await c.flushDrafts();
      compose(c, 'Unsent main draft before reply');
      composeReply(c, id, 'Submitted first reply');
      final entered = Completer<void>(), release = Completer<void>();
      final held = ProjectFileOperations.exclusive(
        c.cloudReader!.canonicalDirectoryFor(c.cloudReader!.binding!),
        () async {
          entered.complete();
          await release.future;
        },
      );
      await entered.future;
      final posting = c.post(reply: true);
      c.openThread(second);
      release.complete();
      await held;
      expect(await posting, true);
      await waitFor(() => !c.canRetryCloud);
      await c.flushDrafts();
      c.dispose();
      controllers.remove(c);
      readStatus = 503;
      final reopened = await open();
      expect(reopened.composer.text, 'Unsent main draft before reply');
      reopened.openThread(second);
      expect(reopened.replyComposer.text, 'Existing second reply draft');
      reopened.openThread(id);
      expect(reopened.replyComposer.text, '');
    },
  );
  for (final context in [
    'personal',
    'workspace',
    'shared-viewer',
    'shared-editor',
  ]) {
    test('own root/reply edits and tombstones work in $context', () async {
      enableMessageChanges();
      scope = context.startsWith('shared') ? 'shared' : context;
      sharedRole = context == 'shared-editor' ? 'editor' : 'viewer';
      final c = await open();
      compose(c, 'Original root');
      await c.post();
      await waitFor(() => !c.canRetryCloud);
      final id = c.threads.single.id,
          rootId = c.threads.single.messages.first.id;
      composeReply(c, id, 'Original reply');
      await c.post(reply: true);
      await waitFor(() => !c.canRetryCloud);
      final replyId = c.threads.single.messages.last.id;
      expect(await c.editMessage(id, rootId, '수정된 루트 🎵'), true);
      await waitFor(() => !c.canRetryCloud);
      expect(c.threads.single.messages.first.originalText, '수정된 루트 🎵');
      expect(c.threads.single.messages.first.version, 2);
      expect(await c.editMessage(id, replyId, 'Edited reply'), true);
      await waitFor(() => !c.canRetryCloud);
      expect(c.threads.single.messages.last.version, 2);
      expect(await c.editMessage(id, rootId, '', delete: true), true);
      await waitFor(() => !c.canRetryCloud);
      expect(c.threads.single.messages.first.isDeleted, true);
      expect(c.threads.single.messages.last.originalText, 'Edited reply');
      expect(await c.editMessage(id, replyId, '', delete: true), true);
      await waitFor(() => !c.canRetryCloud);
      expect(c.threads, isEmpty);
      expect(c.document.threads.single.isDeleted, true);
      expect(await Directory('${library.path}/replaceable').exists(), false);
      final reopened = await open();
      expect(reopened.threads, isEmpty);
    });
  }

  test(
    'editing another author or imported attribution never queues HTTP',
    () async {
      enableMessageChanges();
      final id = seedOther();
      final c = await open();
      final root = c.threads.single.messages.first;
      expect(c.canEditMessage(c.threads.single, root), false);
      expect(await c.editMessage(id, root.id, 'Overwrite'), false);
      expect(await c.editMessage(id, root.id, '', delete: true), false);
      final historical = ProjectCommentMessage.fromJson({
        ...root.toJson(),
        'authorRef': c.authorRef,
        'provenance': 'imported',
      });
      expect(c.canEditMessage(c.threads.single, historical), false);
      expect(creates, isEmpty);
    },
  );

  test('offline edit is durable before HTTP and preserves unrelated drafts on reopen', () async {
    enableMessageChanges();
    final c = await open();
    compose(c, 'Original');
    await c.post();
    await waitFor(() => !c.canRetryCloud);
    final thread = c.threads.single, message = c.threads.single.messages.single;
    compose(c, 'Keep main draft');
    composeReply(c, thread.id, 'Keep reply draft');
    await c.flushDrafts();
    status = 503;
    beforePost = () async {
      final pending =
          (await journal(c))['_device']['pendingOperations'] as List;
      expect(pending.single['type'], 'edit_message');
      expect(pending.single['payload']['text'], 'Offline replacement');
    };
    expect(
      await c.editMessage(thread.id, message.id, 'Offline replacement'),
      true,
    );
    await waitFor(
      () async =>
          (await journal(
            c,
          ))['_device']['pendingOperations'].single['nextAttemptAt'] !=
          null,
    );
    final request = Map<String, dynamic>.from(creates.last);
    c.dispose();
    controllers.remove(c);
    readStatus = 503;
    final reopened = await open();
    expect(
      reopened.threads.single.messages.single.originalText,
      'Offline replacement',
    );
    expect(reopened.composer.text, 'Keep main draft');
    reopened.openThread(thread.id);
    expect(reopened.replyComposer.text, 'Keep reply draft');
    status = 200;
    beforePost = null;
    await reopened.retryCloudComments();
    await waitFor(() => !reopened.canRetryCloud);
    expect(creates.last, request);
    expect(reopened.threads.single.messages.single.version, 2);
    expect(client.requests.where((r) => r.method == 'GET'), hasLength(2));
  });

  for (final delete in [false, true]) {
    test(
      'lost ${delete ? 'deletion' : 'edit'} acknowledgement cannot resurrect newer remote state',
      () async {
        enableMessageChanges();
        final c = await open();
        compose(c, 'Original');
        await c.post();
        await waitFor(() => !c.canRetryCloud);
        final t = c.threads.single, m = c.threads.single.messages.single;
        loseNextAck = true;
        expect(
          await c.editMessage(t.id, m.id, 'Our replacement', delete: delete),
          true,
        );
        await waitFor(() => changes.length == 1);
        final request = Map<String, dynamic>.from(creates.last);
        final root = saved.values.single;
        if (!delete) {
          root['_messageVersion'] = 3;
          root['text'] = 'Newer remote edit';
        }
        await waitFor(() => !c.canRetryCloud);
        expect(creates.last, request);
        expect(changes, hasLength(1));
        if (delete) {
          expect(c.threads, isEmpty);
        } else {
          expect(
            c.threads.single.messages.single.originalText,
            'Newer remote edit',
          );
          expect(c.threads.single.messages.single.version, 3);
        }
      },
    );
  }

  test(
    'conflicted edit retains text, needs fresh review, then uses new UUID',
    () async {
      enableMessageChanges();
      final c = await open();
      compose(c, 'Original');
      await c.post();
      await waitFor(() => !c.canRetryCloud);
      final t = c.threads.single, m = c.threads.single.messages.single;
      saved.values.single['_messageVersion'] = 2;
      saved.values.single['text'] = 'Competing edit';
      expect(await c.editMessage(t.id, m.id, 'Keep my replacement'), true);
      await waitFor(() => c.savedCloudEdits.isNotEmpty);
      final rejected = creates.last['operation_id'];
      expect(c.canRetryCloudNow, false);
      expect(
        c.canEditMessage(c.threads.single, c.threads.single.messages.single),
        false,
      );
      await c.retryCloudComments();
      expect(creates.last['operation_id'], rejected);
      c.dispose();
      controllers.remove(c);
      final reopened = await open();
      final current = reopened.threads.single;
      expect(current.messages.single.originalText, 'Competing edit');
      expect(
        reopened.editTextFor(current.messages.single),
        'Keep my replacement',
      );
      expect(reopened.canEditMessage(current, current.messages.single), true);
      expect(
        await reopened.editMessage(t.id, m.id, 'Reviewed replacement'),
        true,
      );
      await waitFor(() => !reopened.canRetryCloud);
      expect(creates.last['operation_id'], isNot(rejected));
      expect(creates.last['expected_message_version'], 2);
      expect(reopened.threads.single.messages.single.version, 3);
      expect(reopened.savedCloudEdits, isEmpty);
    },
  );

  test(
    'remote deletion keeps rejected edit text accessible without resurrection',
    () async {
      enableMessageChanges();
      final c = await open();
      compose(c, 'Original');
      await c.post();
      await waitFor(() => !c.canRetryCloud);
      final t = c.threads.single, m = c.threads.single.messages.single;
      saved.values.single['_deleted'] = true;
      expect(await c.editMessage(t.id, m.id, 'Retain this work'), true);
      await waitFor(() => c.savedCloudEdits.isNotEmpty);
      c.dispose();
      controllers.remove(c);
      final reopened = await open();
      expect(reopened.threads, isEmpty);
      expect(reopened.savedCloudEdits, ['Retain this work']);
      expect(reopened.canRetryCloudNow, false);
      expect(
        (await journal(reopened))['_device']['pendingOperations'],
        hasLength(1),
      );
    },
  );

  test('delete waits for an uncertain creation and preserves exact creation request after retry', () async {
    enableMessageChanges();
    status = 503;
    final c = await open();
    compose(c, 'Original unsent');
    await c.post();
    await waitFor(
      () async =>
          (await journal(
            c,
          ))['_device']['pendingOperations'].single['nextAttemptAt'] !=
          null,
    );
    final original = Map<String, dynamic>.from(creates.single);
    await c.retryCloudComments(); // retry resets attempt count, never dispatch history
    final t = c.threads.single, m = c.threads.single.messages.single;
    expect(await c.editMessage(t.id, m.id, '', delete: true), true);
    expect(c.canReply, false);
    expect(creates, hasLength(1));
    status = 200;
    await c.retryCloudComments();
    await waitFor(() => !c.canRetryCloud);
    expect(creates[1], original);
    expect(creates.last['type'], 'delete_message');
    expect(saved, hasLength(1));
    expect(changes, hasLength(1));
    expect(c.threads, isEmpty);
  });

  for (final racing in [false, true]) {
    test(
      racing ? 'claim sends the latest atomically coalesced creation payload' : 'unsent creation edits coalesce and cancellation removes its dependent replies',
      () async {
        enableMessageChanges();
        await CommentTrainingConsent.setEnabled(
          true,
          accountId: auth.signedInUser!.userId,
        );
        final r = reader();
        await r.fetchAndCache();
        final outbox = ProjectCommentsCloudOutbox(r);
        await outbox.load();
        // Explicit future deadline models a durable never-dispatched creation.
        const tid = '11111111-1111-4111-8111-111111111111',
            mid = '33333333-3333-4333-8333-333333333333';
        final root = ProjectCommentThread.fromJson({
          ...(cloudCommentEntries().first['thread'] as Map<String, Object?>),
          'id': tid,
          'version': 0,
          'creator': auth.signedInUser!.userId,
          'messages': [
            {
              ...(cloudCommentEntries().last['message']
                  as Map<String, Object?>),
              'id': mid,
              'version': 0,
              'authorRef': auth.signedInUser!.userId,
              'provenance': 'local',
            },
          ],
        });
        final payload = cloudCommentCreatePayload(
          '22222222-2222-4222-8222-222222222222',
          root,
        );
        await const ProjectCommentsStore().update(
          r.canonicalDirectoryFor(r.binding!),
          (s) => ProjectCommentsState(
            document: ProjectCommentsDocument(
              documentId: r.binding!.documentId,
              threads: [root],
            ),
            device: {
              ...?s?.device,
              'outgoingSchema': 2,
              'cloudIdentity': r.binding!.canonicalIdentity,
              'ackRevisions': <String, Object?>{},
              'pendingOperations': [
                {
                  'operationId': payload['operation_id'],
                  'threadId': tid,
                  'type': 'create_thread',
                  'projectId': project,
                  'payload': payload,
                  'attempts': 0,
                  'paused': false,
                  'dispatched': false,
                  'nextAttemptAt': DateTime.now()
                      .toUtc()
                      .add(const Duration(hours: 1))
                      .toIso8601String(),
                },
              ],
            },
          ),
        );
        await outbox.load();
        expect(
          await outbox.enqueueMessageChange(
            root,
            root.messages.single,
            'Coalesced 한글',
            delete: false,
          ),
          false,
        );
        final view = outbox.overlay(
          ProjectCommentsDocument(documentId: r.binding!.documentId),
        );
        expect(
          view.threads.single.messages.single.originalText,
          'Coalesced 한글',
        );
        final disk = (await const ProjectCommentsStore().load(
          r.canonicalDirectoryFor(r.binding!),
        )).state!;
        final row = (disk.device['pendingOperations'] as List).single as Map;
        expect(row['operationId'], payload['operation_id']);
        expect((row['payload'] as Map)['text'], 'Coalesced 한글');
        final capture =
            (disk.device[commentCaptureQueueKey] as List).single['event'];
        expect(capture['operation_id'], payload['operation_id']);
        expect(capture['delivery'], 'queued');
        expect(capture['original_text'], 'Coalesced 한글');
        if (racing) {
          await const ProjectCommentsStore().update(
            r.canonicalDirectoryFor(r.binding!),
            (state) {
              final row = Map<String, Object?>.from(
                (state!.device['pendingOperations'] as List).single as Map,
              );
              row['nextAttemptAt'] = DateTime.now()
                  .toUtc()
                  .subtract(const Duration(seconds: 1))
                  .toIso8601String();
              return ProjectCommentsState(
                document: state.document,
                device: {
                  ...state.device,
                  'pendingOperations': [row],
                },
              );
            },
          );
          await outbox.load();
          final entered = Completer<void>(), release = Completer<void>();
          final held = ProjectFileOperations.exclusive(
            r.canonicalDirectoryFor(r.binding!),
            () async {
              entered.complete();
              await release.future;
            },
          );
          await entered.future;
          final editing = outbox.enqueueMessageChange(
            view.threads.single,
            view.threads.single.messages.single,
            'Latest atomic replacement',
            delete: false,
          );
          outbox.start();
          release.complete();
          await held;
          await editing;
          await waitFor(() => !outbox.hasPending);
          expect(creates.single['text'], 'Latest atomic replacement');
          expect(
            outbox
                .overlay(
                  ProjectCommentsDocument(documentId: r.binding!.documentId),
                )
                .threads
                .single
                .messages
                .single
                .originalText,
            'Latest atomic replacement',
          );
          final delivered = (await const ProjectCommentsStore().load(
            r.canonicalDirectoryFor(r.binding!),
          )).state!;
          final events = (delivered.device[commentCaptureQueueKey] as List)
              .map((r) => (r as Map)['event'] as Map)
              .toList();
          final edits = events
              .where((e) => e['event_type'] == 'edited')
              .toList();
          expect(edits, hasLength(2));
          expect(
            edits.every((e) => e['operation_id'] == payload['operation_id']),
            true,
          );
          expect(edits.map((e) => e['event_id']).toSet(), hasLength(2));
          outbox.dispose();
          return;
        }
        final reply = ProjectCommentMessage(
          id: '44444444-4444-4444-8444-444444444444',
          authorRef: auth.signedInUser!.userId,
          authorDisplaySnapshot: const {'displayName': 'Member'},
          originalText: 'Unsent reply',
          createdAtUtc: DateTime.now().toUtc(),
        );
        await outbox.enqueueReply(view.threads.single, reply);
        await outbox.saveDrafts({
          'new': {'text': 'Keep main draft'},
          tid: {'text': 'Unsent reply draft'},
        });
        expect(
          await outbox.enqueueMessageChange(
            view.threads.single,
            view.threads.single.messages.single,
            '',
            delete: true,
          ),
          true,
        );
        expect(
          outbox
              .overlay(
                ProjectCommentsDocument(documentId: r.binding!.documentId),
              )
              .threads,
          isEmpty,
        );
        expect(outbox.hasPending, false);
        final cancelled = (await const ProjectCommentsStore().load(
          r.canonicalDirectoryFor(r.binding!),
        )).state!;
        final lastEvent =
            (cancelled.device[commentCaptureQueueKey] as List).last['event'];
        expect(lastEvent['delivery'], 'cancelled');
        expect(lastEvent['operation_id'], payload['operation_id']);
        expect(outbox.drafts['new'], {'text': 'Keep main draft'});
        expect(outbox.drafts.containsKey(tid), false);
        expect(creates, isEmpty);
        outbox.dispose();
      },
    );
  }

  test(
    'failed durable edit leaves canonical text and sends no change',
    () async {
      enableMessageChanges();
      final c = await open();
      compose(c, 'Original');
      await c.post();
      await waitFor(() => !c.canRetryCloud);
      final t = c.threads.single, m = c.threads.single.messages.single;
      final dir = c.cloudReader!.canonicalDirectoryFor(c.cloudReader!.binding!);
      await File('${dir.path}/comments.json').delete();
      await Directory('${dir.path}/comments.json').create();
      expect(await c.editMessage(t.id, m.id, 'Retained dialog text'), false);
      expect(c.threads.single.messages.single.originalText, 'Original');
      expect(changes, isEmpty);
      expect(creates, hasLength(1));
    },
  );

  test('message change payloads reject invalid versions, bodies and injected authority', () {
    const valid = {
      'operation_id': '11111111-1111-4111-8111-111111111111',
      'type': 'edit_message',
      'thread_id': '22222222-2222-4222-8222-222222222222',
      'message_id': '33333333-3333-4333-8333-333333333333',
      'expected_message_version': 1,
      'text': 'Valid',
    };
    validateCloudCommentWritePayload(valid);
    for (final invalid in [
      {...valid, 'expected_message_version': 0},
      {...valid, 'expected_message_version': 1.5},
      {...valid, 'text': ''},
      {...valid, 'author_ref': 'someone'},
      {...valid, 'created_at_utc': '2026-01-01T00:00:00Z'},
      {...valid, 'type': 'delete_message'},
      {...valid, 'text': 'a' * 4001},
    ]) {
      expect(
        () => validateCloudCommentWritePayload(invalid),
        throwsFormatException,
      );
    }
  });
  test(
    'older cached capabilities keep edit and delete disabled offline',
    () async {
      enableMessageChanges();
      final c = await open();
      compose(c, 'Existing cloud comment');
      await c.post();
      await waitFor(() => !c.canRetryCloud);
      final reader = c.cloudReader!;
      await reader.fetchAndCache();
      await const ProjectCommentsStore().update(
        reader.directoryFor(reader.binding!),
        (state) {
          final device = {...state!.device}
            ..remove('canEditComments')
            ..remove('canDeleteComments');
          return ProjectCommentsState(document: state.document, device: device);
        },
      );
      c.dispose();
      controllers.remove(c);
      readStatus = 503;
      final reopened = await open();
      final t = reopened.threads.single,
          m = reopened.threads.single.messages.single;
      expect(reopened.canEditMessage(t, m), false);
      expect(reopened.canEditMessage(t, m, delete: true), false);
      expect(await reopened.editMessage(t.id, m.id, 'Blocked'), false);
      expect(changes, isEmpty);
    },
  );

  test('account switch ignores a late edit acknowledgement and retains its original journal', () async {
    enableMessageChanges();
    final c = await open();
    compose(c, 'Original');
    await c.post();
    await waitFor(() => !c.canRetryCloud);
    final t = c.threads.single, m = c.threads.single.messages.single;
    final entered = Completer<void>(), release = Completer<void>();
    beforePost = () async {
      entered.complete();
      await release.future;
    };
    expect(await c.editMessage(t.id, m.id, 'Keep original account edit'), true);
    await entered.future;
    auth.debugPrimeSession(
      user: downloadUser('another'),
      tokens: downloadTokens(session: 'new'),
    );
    release.complete();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(c.threads, isEmpty);
    expect(
      (await journal(
        c,
      ))['_device']['pendingOperations'].single['payload']['text'],
      'Keep original account edit',
    );
  });

  test('malformed edit receipt retains immutable command until a valid acknowledgement', () async {
    enableMessageChanges();
    final c = await open();
    compose(c, 'Original');
    await c.post();
    await waitFor(() => !c.canRetryCloud);
    final t = c.threads.single, m = c.threads.single.messages.single;
    wrongAck = true;
    expect(
      await c.editMessage(t.id, m.id, 'Verified only after receipt'),
      true,
    );
    await waitFor(
      () async =>
          (await journal(
            c,
          ))['_device']['pendingOperations'].single['nextAttemptAt'] !=
          null,
    );
    final command = Map<String, dynamic>.from(creates.last);
    expect(c.canRetryCloud, true);
    expect(c.threads.single.messages.single.version, 1);
    wrongAck = false;
    await c.retryCloudComments();
    await waitFor(() => !c.canRetryCloud);
    expect(creates.last, command);
    expect(changes, hasLength(1));
    expect(c.threads.single.messages.single.version, 2);
  });
  test('paused root deletion gates replies and status while independent threads continue', () async {
    enableMessageChanges();
    final c = await open();
    compose(c, 'Root');
    await c.post();
    await waitFor(() => !c.canRetryCloud);
    final id = c.threads.single.id;
    composeReply(c, id, 'Surviving reply');
    await c.post(reply: true);
    await waitFor(() => !c.canRetryCloud);
    final root = c.threads.single.messages.first;
    status = 403;
    expect(await c.editMessage(id, root.id, '', delete: true), true);
    await waitFor(() => c.syncStatusFor(id) == 'Needs attention');
    expect(c.canReply, false);
    expect(c.canResolveThread(c.threads.single), false);
    c.replyComposer.text = 'Keep unsent reply';
    expect(await c.post(reply: true), false);
    status = 200;
    compose(c, 'Independent root');
    await c.post();
    await waitFor(
      () =>
          c.threads.length == 2 &&
          c.threads.any((t) => t.id != id && t.version == 1),
    );
    c.openThread(id);
    expect(c.replyComposer.text, 'Keep unsent reply');
    await c.retryCloudComments();
    await waitFor(() => !c.canRetryCloud);
    final deletedRoot = c.threads.firstWhere((t) => t.id == id);
    expect(deletedRoot.messages.first.isDeleted, true);
    expect(deletedRoot.messages.last.originalText, 'Surviving reply');
    expect(c.canReply, true);
    expect(c.canResolveThread(deletedRoot), true);
  });
  for (final role in [
    'personal owner',
    'workspace admin',
    'workspace member',
    'shared viewer',
    'shared editor',
  ]) {
    test('$role receives only server-authorized moderation controls', () async {
      enableMessageChanges();
      scope = role.startsWith('workspace')
          ? 'workspace'
          : role.startsWith('shared')
          ? 'shared'
          : 'personal';
      moderation = role.endsWith('owner') || role.endsWith('admin');
      if (scope == 'shared') {
        auth.debugPrimeSession(
          user: downloadUser('recipient'),
          tokens: downloadTokens(session: 'recipient'),
        );
        sharedRole = role.endsWith('editor') ? 'editor' : 'viewer';
      }
      final id = seedOther();
      final c = await open();
      final thread = c.threads.single,
          message = c.threads.single.messages.first;
      expect(c.canEditMessage(thread, message), false);
      expect(await c.editMessage(id, message.id, 'Cannot edit others'), false);
      expect(c.canDeleteThread(thread), moderation);
      expect(c.canEditMessage(thread, message, delete: true), moderation);
      if (moderation) {
        expect(await c.editMessage(id, message.id, '', delete: true), true);
        await waitFor(() => !c.canRetryCloud);
        expect(c.document.threads.single.isDeleted, true);
        expect(c.document.threads.single.messages.single.authorRef, 'other');
      } else {
        expect(await c.deleteThread(id), false);
        expect(await c.editMessage(id, message.id, '', delete: true), false);
        expect(creates, isEmpty);
      }
    });
  }

  test('moderation preserves historical attribution and a deleted root with replies', () async {
    enableMessageChanges();
    moderation = true;
    final id = seedOther();
    saved['seed']!['_provenance'] = 'imported';
    replies['seed-reply'] = {
      'thread_id': id,
      'message_id': '44444444-4444-4444-8444-444444444444',
      'text': 'Keep this reply 한국어',
      '_author': 'someone',
      'created_at_utc': '2026-10-16T00:01:00.000Z',
    };
    final c = await open();
    final root = c.threads.single.messages.first;
    expect(root.provenance, ProjectCommentProvenance.imported);
    expect(await c.editMessage(id, root.id, 'Cannot edit history'), false);
    expect(await c.editMessage(id, root.id, '', delete: true), true);
    await waitFor(() => !c.canRetryCloud);
    expect(c.threads.single.messages.first.isDeleted, true);
    expect(c.threads.single.messages.first.authorRef, 'other');
    expect(
      c.threads.single.messages.first.provenance,
      ProjectCommentProvenance.imported,
    );
    expect(c.threads.single.messages.last.originalText, 'Keep this reply 한국어');
    expect(c.canDeleteThread(c.threads.single), true);
    expect(await c.deleteThread(id), true, reason: '${c.lastError}');
    await waitFor(() => !c.canRetryCloud);
    expect(c.threads, isEmpty);
    expect(
      c.document.threads.single.messages.every(
        (m) => m.isDeleted && m.originalText.isEmpty,
      ),
      true,
    );
    expect((await open()).threads, isEmpty);
  });

  test('offline thread deletion survives restart with unchanged ID, drafts and exact-once delivery', () async {
    enableMessageChanges();
    moderation = true;
    final id = seedOther();
    final c = await open();
    compose(c, 'Private main draft');
    composeReply(c, id, 'Private reply draft');
    await c.flushDrafts();
    status = 503;
    expect(await c.deleteThread(id), true, reason: '${c.lastError}');
    await waitFor(() => c.syncStatusFor(id) == 'Pending');
    final pending =
        ((await journal(c))['_device']['pendingOperations'] as List).single
            as Map;
    final operation = pending['operationId'];
    expect(c.threads, isEmpty);
    c.dispose();
    controllers.remove(c);
    readStatus = 503;
    final reopened = await open();
    expect(reopened.threads, isEmpty);
    expect(reopened.composer.text, 'Private main draft');
    final draftMap = (await journal(
      reopened,
    ))['_device']['replyDraftsByMember']['cp-1'];
    expect(draftMap[id]['text'], 'Private reply draft');
    status = 200;
    await reopened.retryCloudComments();
    await waitFor(() => !reopened.canRetryCloud);
    expect(resolutions, hasLength(1));
    expect(
      creates
          .where((p) => p['type'] == 'delete_thread')
          .map((p) => p['operation_id'])
          .toSet(),
      {operation},
    );
    expect(reopened.document.threads.single.isDeleted, true);
  });

  test('lost thread deletion acknowledgement replays unchanged and cannot resurrect replies', () async {
    enableMessageChanges();
    moderation = true;
    final id = seedOther();
    final c = await open();
    loseNextAck = true;
    expect(await c.deleteThread(id), true, reason: '${c.lastError}');
    await waitFor(() => creates.isNotEmpty && c.syncStatusFor(id) == 'Pending');
    final operation = creates.single['operation_id'];
    await c.retryCloudComments();
    await waitFor(() => !c.canRetryCloud);
    expect(resolutions, hasLength(1));
    expect(creates.every((p) => p['operation_id'] == operation), true);
    expect(c.threads, isEmpty);
    expect((await open()).threads, isEmpty);
  });

  test(
    'demotion pauses deletion, restores the readable thread and keeps drafts',
    () async {
      enableMessageChanges();
      moderation = true;
      final id = seedOther();
      final c = await open();
      composeReply(c, id, 'Keep my unsent reply');
      await c.flushDrafts();
      beforePost = () async {
        moderation = false;
      };
      expect(await c.deleteThread(id), true, reason: '${c.lastError}');
      await waitFor(() => c.syncStatusFor(id) == 'Needs attention');
      expect(
        c.threads.single.messages.single.originalText,
        'Original from another member',
      );
      expect(c.replyComposer.text, 'Keep my unsent reply');
      expect(resolutions, isEmpty);
      final reopened = await open();
      await waitFor(() => reopened.syncStatusFor(id) == 'Needs attention');
      expect(reopened.canDeleteThread(reopened.threads.single), false);
      expect(
        (await journal(reopened))['_device']['pendingOperations'],
        hasLength(1),
      );
      expect(reopened.needsRecovery, false);
    },
  );

  test('thread version conflict requires reopening and explicit confirmation against newer version', () async {
    enableMessageChanges();
    moderation = true;
    final id = seedOther();
    final c = await open();
    saved['seed']!['_threadVersion'] = 2;
    expect(await c.deleteThread(id), true, reason: '${c.lastError}');
    await waitFor(() => c.syncStatusFor(id) == 'Needs attention');
    expect(c.canDeleteThread(c.threads.single), false);
    final previous = creates.single['operation_id'];
    final reopened = await open();
    expect(reopened.canDeleteThread(reopened.threads.single), true);
    expect(await reopened.deleteThread(id), true);
    await waitFor(() => !reopened.canRetryCloud);
    expect(creates.last['expected_thread_version'], 2);
    expect(creates.last['operation_id'], isNot(previous));
    expect(reopened.threads, isEmpty);
  });

  test(
    'old server operation list cannot enable whole-thread deletion',
    () async {
      enableMessageChanges();
      moderation = true;
      threadDeletionSupported = false;
      final id = seedOther();
      final c = await open();
      expect(
        c.canEditMessage(
          c.threads.single,
          c.threads.single.messages.first,
          delete: true,
        ),
        true,
      );
      expect(c.canDeleteThread(c.threads.single), false);
      expect(await c.deleteThread(id), false);
      expect(creates, isEmpty);
    },
  );

  test('thread deletion waits for existing outgoing work rather than discarding it', () async {
    enableMessageChanges();
    moderation = true;
    final id = seedOther();
    final c = await open();
    status = 503;
    composeReply(c, id, 'Preserve pending reply');
    expect(await c.post(reply: true), true);
    await waitFor(() => creates.isNotEmpty);
    expect(c.canDeleteThread(c.threads.single), false);
    expect(await c.deleteThread(id), false);
    status = 200;
    await c.retryCloudComments();
    await waitFor(() => !c.canRetryCloud);
    expect(c.canDeleteThread(c.threads.single), true);
    expect(
      c.threads.single.messages.last.originalText,
      'Preserve pending reply',
    );
  });

  test('thread deletion payload rejects message fields, missing versions and unknown data', () {
    final valid = {
      'operation_id': '22222222-2222-4222-8222-222222222222',
      'type': 'delete_thread',
      'thread_id': '11111111-1111-4111-8111-111111111111',
      'expected_thread_version': 1,
    };
    validateCloudCommentWritePayload(valid);
    for (final invalid in [
      {...valid, 'expected_thread_version': 0},
      {...valid, 'message_id': '33333333-3333-4333-8333-333333333333'},
      {...valid, 'resolved': true},
      {...valid, 'text': 'Extra'},
    ]) {
      expect(
        () => validateCloudCommentWritePayload(invalid),
        throwsFormatException,
      );
    }
  });
  test('moderator deletes another member reply without changing its author or root', () async {
    enableMessageChanges();
    moderation = true;
    final id = seedOther();
    replies['someone-reply'] = {
      'thread_id': id,
      'message_id': '44444444-4444-4444-8444-444444444444',
      'text': 'Other member reply',
      '_author': 'someone',
      'created_at_utc': '2026-10-16T00:01:00.000Z',
    };
    final c = await open();
    final reply = c.threads.single.messages.last;
    expect(c.canEditMessage(c.threads.single, reply), false);
    expect(await c.editMessage(id, reply.id, '', delete: true), true);
    await waitFor(() => !c.canRetryCloud);
    expect(
      c.threads.single.messages.first.originalText,
      'Original from another member',
    );
    expect(c.threads.single.messages.last.isDeleted, true);
    expect(c.threads.single.messages.last.authorRef, 'someone');
    expect((await open()).threads.single.messages.last.isDeleted, true);
  });

  test(
    'malformed whole-thread receipt keeps the exact frozen deletion for retry',
    () async {
      enableMessageChanges();
      moderation = true;
      final id = seedOther();
      final c = await open();
      wrongAck = true;
      expect(await c.deleteThread(id), true);
      await waitFor(
        () => creates.isNotEmpty && c.syncStatusFor(id) == 'Pending',
      );
      final operation = creates.single['operation_id'];
      expect(c.canRetryCloud, true);
      expect(resolutions, hasLength(1));
      wrongAck = false;
      await c.retryCloudComments();
      await waitFor(() => !c.canRetryCloud);
      expect(creates.every((p) => p['operation_id'] == operation), true);
      expect(c.threads, isEmpty);
      expect(resolutions, hasLength(1));
    },
  );

  test('account change during thread deletion keeps the original journal and ignores late receipt', () async {
    enableMessageChanges();
    moderation = true;
    final id = seedOther();
    final c = await open();
    final entered = Completer<void>(), release = Completer<void>();
    beforePost = () async {
      entered.complete();
      await release.future;
    };
    expect(await c.deleteThread(id), true);
    await entered.future;
    auth.debugPrimeSession(
      user: downloadUser('another'),
      tokens: downloadTokens(session: 'another'),
    );
    release.complete();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(c.threads, isEmpty);
    expect((await journal(c))['_device']['pendingOperations'], hasLength(1));
    expect((await journal(c))['_device']['ackRevisions'], isEmpty);
  });

  test('missing cached moderation capabilities do not grant offline deletion of others', () async {
    enableMessageChanges();
    moderation = true;
    final id = seedOther();
    final c = await open();
    await const ProjectCommentsStore().update(
      c.cloudReader!.directoryFor(c.cloudReader!.binding!),
      (state) => ProjectCommentsState(
        document: state!.document,
        device: {...state.device}
          ..remove('canModerateComments')
          ..remove('canDeleteThread'),
      ),
    );
    c.dispose();
    controllers.remove(c);
    readStatus = 503;
    final reopened = await open();
    final thread = reopened.threads.single;
    expect(reopened.canDeleteThread(thread), false);
    expect(
      reopened.canEditMessage(thread, thread.messages.first, delete: true),
      false,
    );
    expect(await reopened.deleteThread(id), false);
    expect(creates, isEmpty);
  });
}
