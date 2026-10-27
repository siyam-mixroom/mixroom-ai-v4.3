import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mixroom/config/app_api_config.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';
import 'package:mixroom/models/entitlement_models.dart';

import 'support/cloud_download_fixture.dart';

String get receipt => 'cloud_project_upload#${List.filled(64, 'a').join()}';
Map<String, dynamic> sharedRow([Map<String, dynamic> overrides = const {}]) => {
  'project_id': 'cp-1',
  'group_id': 'cp-1',
  'user_id': 'owner',
  'owner_user_id': 'owner',
  'role': 'viewer',
  'can_write': false,
  'owner_profile': {
    'user_id': 'owner',
    'username': 'owner',
    'display_name': 'Owner',
  },
  'name': 'Original',
  'member_kind': 'original',
  'status': 'active',
  'storage_mode': 'blob_mixroom',
  'document_revision': 4,
  'document_size_bytes': 12,
  'document_upload_session_id': receipt,
  ...overrides,
};
Map<String, dynamic> inviteResult([
  Map<String, dynamic> overrides = const {},
]) => {
  'invitation_id': 'cloud_project_invitation#${List.filled(64, 'b').join()}',
  'group_id': 'cp-1',
  'project_id': 'cp-1',
  'owner_user_id': 'owner',
  'role': 'viewer',
  'outcome': 'granted',
  'recipient': {
    'user_id': 'recipient',
    'username': 'recipient',
    'display_name': 'Recipient',
  },
  'email_event': {'status': 'pending'},
  ...overrides,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AuthService auth;
  late CloudDownloadOperation operation;
  setUp(() {
    auth = downloadAuth();
    operation = CloudDownloadOperation(auth);
  });
  tearDown(() {
    operation.dispose();
    auth.dispose();
  });
  CloudProjectService service(
    DownloadTestClient client, {
    bool enabled = true,
    bool downloads = true,
    bool viewer = true,
    bool editor = false,
    String base = 'https://api.test/prod',
  }) {
    final value = CloudProjectService(
      httpClient: client,
      sharingEnabled: enabled,
      authenticatedDownloadsEnabled: downloads,
      viewerDownloadsEnabled: viewer,
      editorOpeningEnabled: editor,
      invitationLinksEnabled: editor,
      sharingApiBaseUrl: base,
    );
    addTearDown(value.close);
    return value;
  }

  final project = downloadProject({'document_upload_session_id': receipt});
  Matcher failure(String code) =>
      throwsA(isA<CloudSharingException>().having((e) => e.code, 'code', code));

  test('workspace manager can invite without gaining unrelated owner operations', () async {
    final scoped = downloadProject({'user_id': 'student', 'owner_user_id': 'student',
      'workspace_id': 'class-1', 'organization_id': 'school-1', 'can_manage_access': true,
      'document_upload_session_id': receipt});
    final client = DownloadTestClient((_) => downloadJson(inviteResult({'owner_user_id': 'student'})));
    final value = service(client, editor: true);
    expect(value.canManageProjectAccess(scoped, 'owner'), true);
    expect(value.canRenameProject(scoped, 'owner'), false);
    final invited = await value.inviteProjectUser(operation: operation, project: scoped,
      operationId: 'workspace-invite', recipient: '@recipient', role: 'viewer');
    expect(invited.role, 'viewer');
    await expectLater(value.projectLinkSettings(operation: operation, project: scoped), failure('OWNER_REQUIRED'));
    await expectLater(value.deleteProjectMember(operation: operation, project: scoped,
      operationId: 'delete', expectedVersion: 'a' * 64), failure('OWNER_REQUIRED'));
    await expectLater(value.requestEditAccess(operation: operation, project: scoped,
      operationId: 'workspace-request'), failure('UNSUPPORTED_ROLE'));
    await expectLater(value.myEditRequest(operation: operation, project: scoped), failure('UNSUPPORTED_ROLE'));
    expect(client.requests.length, 1);
    final member = downloadProject({'workspace_id': 'class-1', 'organization_id': 'school-1'});
    expect(value.canManageProjectAccess(member, 'owner'), false);
  });

  test('workspace discovery opts in and accepts only a valid scoped descriptor', () async {
    final client = DownloadTestClient((request) {
      expect(request.url.queryParameters['include_workspace'], 'true');
      return downloadJson({'cloud_projects': [sharedRow({
        'workspace_id': 'class-1', 'organization_id': 'school-1', 'can_manage_access': false,
        'user_id': 'student', 'owner_user_id': 'student',
        'owner_profile': {'user_id': 'student', 'username': 'student', 'display_name': 'Student'}})]});
    });
    final page = await service(client).listSharedProjects(operation: operation);
    expect(page.projects.single.workspaceId, 'class-1');
    expect(page.projects.single.ownerUserId, 'student');
  });

  test('read-only workspace manager prepares accepted cloud music with no upload request', () async {
    final scoped = downloadProject({'user_id': 'student', 'owner_user_id': 'student',
      'workspace_id': 'class-1', 'organization_id': 'school-1', 'can_manage_access': true,
      'group_id': '', 'can_write': false});
    final row = sharedRow({'user_id': 'student', 'owner_user_id': 'student',
      'owner_profile': {'user_id': 'student', 'username': 'student', 'display_name': 'Student'},
      'workspace_id': 'class-1', 'organization_id': 'school-1', 'can_manage_access': true});
    final client = DownloadTestClient((request) {
      expect(request.method, 'POST');
      expect(request.url.path, '/prod/v1/cloud-projects/cp-1/prepare-sharing');
      expect(jsonDecode((request as http.Request).body), {'operation_id': 'prepare-intent'});
      return downloadJson({'cloud_project': row, 'cloud_group': {
        'group_id': 'cp-1', 'original_project_id': 'cp-1', 'default_project_id': 'cp-1',
        'owner_user_id': 'student', 'role': 'viewer', 'name': 'Original',
        'group_version': 'a' * 64, 'published_member_count': 1,
        'preparation_complete': true, 'status': 'preparing', 'cloud_project': row,
      }});
    });
    final ready = await service(client).prepareWorkspaceSharing(operation: operation,
      project: scoped, operationId: 'prepare-intent');
    expect(ready.ownerUserId, 'student');
    expect(ready.discoveryRole, 'viewer');
    expect(ready.canManageAccess, true);
    expect(client.requests.length, 1);
  });

  test('normal builds include sharing without extra defines', () {
    expect(AppApiConfig.cloudProjectSharingEnabled, true);
    final value = CloudProjectService();
    addTearDown(value.close);
    expect(value.sharingEntryEnabled, true);
  });
  test('Editor invitation binds the requested role and retains the operation ID', () async {
    final client = DownloadTestClient((request) {
      expect(jsonDecode((request as http.Request).body), {
        'operation_id': 'editor-intent', 'recipient': '@Recipient', 'role': 'editor',
      });
      return downloadJson(inviteResult({'role': 'editor'}));
    });
    final value = service(client, editor: true);
    for (var i = 0; i < 2; i++) {
      final result = await value.inviteProjectUser(operation: operation, project: project,
        operationId: 'editor-intent', recipient: '@Recipient', role: 'editor');
      expect(result.role, 'editor');
    }
    expect(client.requests, hasLength(2));
  });
  test('Editor invitation never substitutes View when entry is disabled', () async {
    final client = DownloadTestClient((_) => throw StateError('Must not send'));
    await expectLater(service(client).inviteProjectUser(operation: operation, project: project,
      operationId: 'editor-intent', recipient: 'recipient', role: 'editor'), failure('EDITOR_OPENING_DISABLED'));
    expect(client.requests, isEmpty);
  });
  test('Invitation receipt must match the requested role', () async {
    final client = DownloadTestClient((_) => downloadJson(inviteResult()));
    await expectLater(service(client, editor: true).inviteProjectUser(operation: operation, project: project,
      operationId: 'editor-intent', recipient: 'recipient', role: 'editor'), failure('INVALID_RESPONSE'));
  });
  test('Editor listing is explicitly opted in and role remains a display hint', () async {
    operation.dispose(); auth.dispose();
    auth = downloadAuth()..debugPrimeSession(user: downloadUser('recipient'), tokens: downloadTokens());
    operation = CloudDownloadOperation(auth);
    final client = DownloadTestClient((request) {
      expect(request.url.queryParameters['include_editor'], 'true');
      return downloadJson({'cloud_projects': [sharedRow({'role': 'editor'})], 'next_cursor': null});
    });
    final result = await service(client, editor: true).listSharedProjects(operation: operation);
    expect(result.projects.single.discoveryRole, 'editor');
    expect(result.projects.single.canWrite, false);
    expect(result.projects.single.withPublication(8, 50).discoveryRole, 'editor');
    expect(CloudProjectAccessItem.fromJson({'project_id': 'old'}).discoveryRole, '');
  });
  test(
    'owner invitation uses app bearer, exact intent and no redirects',
    () async {
      final client = DownloadTestClient((request) {
        expect(
          request.url.toString(),
          'https://api.test/prod/v1/cloud-projects/groups/cp-1/grants',
        );
        expect(request.method, 'POST');
        expect(request.followRedirects, false);
        expect(request.headers['Authorization'], 'Bearer access');
        expect(jsonDecode((request as http.Request).body), {
          'operation_id': 'one-intent',
          'recipient': '@Recipient',
          'role': 'viewer',
        });
        return downloadJson(inviteResult());
      });
      final value = service(client);
      final result = await value.inviteViewer(
        operation: operation,
        project: project,
        operationId: 'one-intent',
        recipient: '@Recipient',
      );
      expect(result.outcome, 'granted');
      expect(result.emailStatus, 'pending');
      expect(result.recipient.userId, 'recipient');
      expect(client.requests, hasLength(1));
    },
  );
  test('Frozen invitation receipts describe their group, including historical default members', () async {
    final frozen = downloadProject({'document_upload_session_id': receipt,
      'project_id': 'frozen-1', 'member_kind': 'frozen'});
    final client = DownloadTestClient((_) => downloadJson(inviteResult()));
    expect((await service(client).inviteViewer(operation: operation, project: frozen,
      operationId: 'same-intent', recipient: '@Recipient')).outcome, 'granted');
    final wrongGroup = DownloadTestClient((_) => downloadJson(inviteResult({'group_id': 'other'})));
    await expectLater(service(wrongGroup).inviteViewer(operation: operation, project: frozen,
      operationId: 'same-intent', recipient: '@Recipient'),
      throwsA(isA<CloudSharingException>().having((e) => e.code, 'code', 'INVALID_RESPONSE')));
  });
  test(
    'typed shared listing has encoded account-scoped cursor and no quota',
    () async {
      operation.dispose();
      auth.dispose();
      auth = AuthService(restoreSessionOnInit: false)
        ..debugPrimeSession(
          user: downloadUser('recipient'),
          tokens: downloadTokens(),
        );
      operation = CloudDownloadOperation(auth);
      final client = DownloadTestClient((request) {
        expect(request.method, 'GET');
        expect(request.url.queryParameters, {
          'view': 'shared',
          'include_workspace': 'true',
          'limit': '25',
          'cursor': 'opaque+a/b=',
        });
        expect(request.followRedirects, false);
        return downloadJson({
          'cloud_projects': [sharedRow()],
          'next_cursor': 'next',
        });
      });
      final page = await service(client)
          .listSharedProjects(operation: operation, cursor: 'opaque+a/b=');
      expect(page.projects.single.ownerUserId, 'owner');
      expect(page.projects.single.canWrite, false);
      expect(page.nextCursor, 'next');
    },
  );
  for (final flags in [
    (false, true, true),
    (true, false, true),
    (true, true, false),
  ]) {
    test('closed entry gate $flags sends no request', () async {
      final client = DownloadTestClient((_) => throw StateError('No network'));
      final value = service(
        client,
        enabled: flags.$1,
        downloads: flags.$2,
        viewer: flags.$3,
      );
      await expectLater(
        value.listSharedProjects(operation: operation),
        failure('SHARING_DISABLED'),
      );
      expect(client.requests, isEmpty);
    });
  }
  for (final base in [
    'http://api.test',
    '',
    'https://user:secret@api.test',
    'https://api.test?x=y',
  ]) {
    test('reject insecure or credentialled API origin $base', () async {
      final client = DownloadTestClient((_) => throw StateError('No network'));
      await expectLater(
        service(client, base: base).listSharedProjects(operation: operation),
        failure('SHARING_UNAVAILABLE'),
      );
      expect(client.requests, isEmpty);
    });
  }
  for (final changes in <Map<String, dynamic>>[
    {'can_write': null},
    {'role': 'editor'},
    {'owner_user_id': 'wrong'},
    {'user_id': 'recipient', 'owner_user_id': 'recipient'},
    {'member_kind': 'frozen'},
    {'workspace_id': 'workspace'},
    {'document_revision': '4'},
    {'document_upload_session_id': 'pending'},
    {'document_size_bytes': 0},
  ]) {
    test('malformed shared descriptor fails closed: $changes', () {
      expect(
        () => CloudSharedProjectPage.parse({
          'cloud_projects': [sharedRow(changes)],
        }, 'recipient'),
        throwsA(isA<CloudSharingException>()),
      );
    });
  }
  test('empty filtered page retains its next cursor', () {
    final page = CloudSharedProjectPage.parse({
      'cloud_projects': [],
      'next_cursor': 'next',
    }, 'recipient');
    expect(page.projects, isEmpty);
    expect(page.nextCursor, 'next');
  });
  test('wrong invitation receipt cannot be presented as a success', () async {
    final client = DownloadTestClient(
      (_) => downloadJson(inviteResult({'group_id': 'wrong'})),
    );
    await expectLater(
      service(client).inviteViewer(
        operation: operation,
        project: project,
        operationId: 'op',
        recipient: 'recipient',
      ),
      failure('INVALID_RESPONSE'),
    );
  });
  test('username-only and already-Viewer receipts preserve email status', () {
    final skipped = CloudViewerInvitationResult.parse(
      inviteResult({
        'email_event': {'status': 'skipped', 'reason': 'no_verified_email'},
      }),
      accountId: 'owner',
      groupId: 'cp-1',
      projectId: 'cp-1',
    );
    expect(skipped.emailStatus, 'skipped');
    final existing = CloudViewerInvitationResult.parse(
      inviteResult({
        'outcome': 'already_has_access',
        'email_event': {'status': 'not_queued'},
      }),
      accountId: 'owner',
      groupId: 'cp-1',
      projectId: 'cp-1',
    );
    expect(existing.outcome, 'already_has_access');
  });
  test('structured error hides raw body and carries Retry-After', () async {
    final client = DownloadTestClient(
      (_) => http.StreamedResponse(
        Stream.value(
          utf8.encode(
            jsonEncode({'code': 'RATE_LIMITED', 'error': 'secret raw body'}),
          ),
        ),
        429,
        headers: {'retry-after': '30'},
      ),
    );
    await expectLater(
      service(client).inviteViewer(
        operation: operation,
        project: project,
        operationId: 'op',
        recipient: 'recipient',
      ),
      throwsA(
        isA<CloudSharingException>()
            .having((e) => e.code, 'code', 'RATE_LIMITED')
            .having((e) => e.retryAfterSeconds, 'retry-after', 30)
            .having(
              (e) => e.toString(),
              'safe message',
              isNot(contains('secret')),
            ),
      ),
    );
  });
  test('redirect is an unavailable response with no second request', () async {
    final client = DownloadTestClient(
      (_) => http.StreamedResponse(
        Stream.value([]),
        302,
        headers: {'location': 'https://other.test/secret'},
      ),
    );
    await expectLater(
      service(client).listSharedProjects(operation: operation),
      failure('SHARING_UNAVAILABLE'),
    );
    expect(client.requests, hasLength(1));
  });
  test('late response after account replacement is cancelled', () async {
    final response = Completer<http.StreamedResponse>();
    final client = DownloadTestClient((_) => response.future);
    final pending = service(client).inviteViewer(
      operation: operation,
      project: project,
      operationId: 'op',
      recipient: 'recipient',
    );
    await Future<void>.delayed(Duration.zero);
    auth.debugPrimeSession(
      user: downloadUser('other'),
      tokens: downloadTokens(session: 'other'),
    );
    response.complete(downloadJson(inviteResult()));
    await expectLater(
      pending,
      throwsA(
        isA<CloudDownloadException>().having(
          (e) => e.code,
          'code',
          'CANCELLED',
        ),
      ),
    );
  });
}
