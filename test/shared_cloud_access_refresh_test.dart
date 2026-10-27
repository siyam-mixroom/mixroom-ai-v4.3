import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mixroom/config/app_api_config.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/shared_cloud_access_refresh.dart';
import 'package:mixroom/helpers/shared_cloud_cache_store.dart';

import 'support/cloud_download_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AuthService auth;
  late CloudProjectService service;
  late SharedCloudAccessRefresh refresh;
  late DownloadTestClient client;
  late SharedCloudCacheRecord record;
  final bytes = utf8.encode('verified content');
  Map<String, dynamic> body = {};
  int status = 200;
  Future<void>? hold;
  Object? failure;
  bool rawErrorPage = false;
  void configure({bool enabled = true}) {
    service = CloudProjectService(
      httpClient: client,
      accessRefreshEnabled: enabled,
      authenticatedDownloadsEnabled: true,
      viewerDownloadsEnabled: true,
      editorOpeningEnabled: true,
      sharingEnabled: true,
      invitationLinksEnabled: true,
      downloadGatewayUrl: 'https://gateway.test',
    );
    refresh = SharedCloudAccessRefresh(service, auth);
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    auth = downloadAuth()
      ..debugPrimeSession(
        user: downloadUser('recipient'),
        tokens: downloadTokens(),
      );
    body = downloadManifest(bytes, {'role': 'editor'});
    status = 200;
    hold = null;
    failure = null;
    rawErrorPage = false;
    client = DownloadTestClient((request) async {
      await hold;
      if (failure != null) throw failure!;
      if (rawErrorPage) {
        return http.StreamedResponse(
          Stream.value(utf8.encode('<html>upstream unavailable</html>')),
          status,
          headers: {'content-type': 'text/html'},
        );
      }
      return downloadJson(body, status: status);
    });
    record = SharedCloudCacheRecord(
      const VerifiedCloudDownload(
        accountId: 'recipient',
        groupId: 'cp-1',
        projectId: 'cp-1',
        ownerId: 'owner',
        role: 'editor',
        revision: 4,
        sizeBytes: 4,
        contentMd5: '1B2M2Y8AsgTpgAmY7PhCfg==',
        etag: '"old"',
      ),
      Directory('/test/cache'),
      'local',
      'fingerprint',
      'Owner',
      DateTime.now().toUtc().toIso8601String(),
      accessRole: 'editor',
      baselineTitle: 'Original',
      assetsFingerprint: 'a' * 64,
    );
    configure();
  });
  tearDown(() {
    refresh.dispose();
    service.close();
    auth.dispose();
  });
  test('normal builds check current shared access', () {
    expect(AppApiConfig.cloudProjectAccessRefreshEnabled, true);
  });
  test('disabled refresh fetches nothing', () async {
    refresh.dispose();
    service.close();
    configure(enabled: false);
    expect(
      (await refresh.refresh(record)).outcome,
      SharedAccessRefreshOutcome.unavailable,
    );
    expect(client.requests, isEmpty);
  });
  for (final role in ['editor', 'viewer']) {
    test(
      '$role refresh fetches only manifest and preserves cached provenance',
      () async {
        body['role'] = role;
        body['revision'] = 9;
        final before = jsonEncode(record.toJson());
        final result = await refresh.refresh(record);
        expect(result.outcome, SharedAccessRefreshOutcome.verified);
        expect(result.publication!.role, role);
        expect(result.publication!.revision, 9);
        expect(jsonEncode(record.toJson()), before);
        expect(client.requests.single.method, 'POST');
        expect(client.requests.single.followRedirects, false);
      },
    );
  }
  test('workspace lifecycle refresh retains scope and returns the actual reduced role', () async {
    record = SharedCloudCacheRecord(
      const VerifiedCloudDownload(accountId: 'recipient', groupId: 'cp-1', projectId: 'cp-1',
        ownerId: 'owner', role: 'editor', workspaceId: 'class-1', organizationId: 'school-1',
        revision: 4, sizeBytes: 4, contentMd5: '1B2M2Y8AsgTpgAmY7PhCfg==', etag: '"old"'),
      record.directory, record.localProjectId, record.fingerprint, record.ownerDisplayName,
      record.verifiedAt, accessRole: 'editor', baselineTitle: 'Original', assetsFingerprint: 'a' * 64);
    body.addAll({'workspace_id': 'class-1', 'organization_id': 'school-1',
      'workspace_can_write': false, 'role': 'editor'});
    final result = await refresh.refresh(record);
    expect(result.outcome, SharedAccessRefreshOutcome.verified);
    expect(result.publication!.role, 'viewer');
    expect(result.publication!.workspaceCanWrite, false);
    expect(result.publication!.workspaceId, 'class-1');
    expect(record.currentRole, 'editor'); // Caller applies the verified reduction atomically.
    expect(client.requests.length, 1);
  });

  test('overlapping requests share one result and request', () async {
    final release = Completer<void>();
    hold = release.future;
    final a = refresh.refresh(record), b = refresh.refresh(record);
    expect(identical(a, b), true);
    release.complete();
    await a;
    await b;
    expect(client.requests.length, 1);
  });
  for (final entry in {
    'ACCESS_DENIED': 403,
    'PROJECT_NOT_FOUND': 404,
    'GROUP_NOT_FOUND': 404,
  }.entries) {
    test('recognized ${entry.key} is authoritative denial', () async {
      status = entry.value;
      body = {'code': entry.key};
      final result = await refresh.refresh(record);
      expect(result.outcome, SharedAccessRefreshOutcome.denied);
      expect(result.denialCode, entry.key);
    });
  }
  for (final httpStatus in [403, 404]) {
    test('unstructured HTTP $httpStatus cannot revoke access', () async {
      status = httpStatus;
      rawErrorPage = true;
      expect(
        (await refresh.refresh(record)).outcome,
        SharedAccessRefreshOutcome.unavailable,
      );
    });
  }
  for (final code in [
    'ACCESS_DENIED',
    'PROJECT_NOT_FOUND',
    'AUTHENTICATION_REQUIRED',
  ]) {
    test('dependency failure cannot assert $code', () async {
      status = 503;
      body = {'code': code};
      expect(
        (await refresh.refresh(record)).outcome,
        SharedAccessRefreshOutcome.unavailable,
      );
    });
  }
  test('exhausted bearer refresh is denial', () async {
    status = 401;
    body = {'code': 'AUTHENTICATION_REQUIRED'};
    expect(
      (await refresh.refresh(record)).outcome,
      SharedAccessRefreshOutcome.denied,
    );
  });
  for (final code in [
    'DOWNLOADS_DISABLED',
    'DOWNLOAD_CONTENTION',
    'DOWNLOAD_DEPENDENCY_FAILURE',
    'PUBLICATION_NOT_READY',
  ]) {
    test('$code keeps established permission', () async {
      status = code == 'PUBLICATION_NOT_READY' ? 409 : 503;
      body = {'code': code};
      expect(
        (await refresh.refresh(record)).outcome,
        SharedAccessRefreshOutcome.unavailable,
      );
    });
  }
  for (final errorStatus in [403, 404]) {
    test('unrecognized $errorStatus is not permission loss', () async {
      status = errorStatus;
      body = {'code': 'NOT_FOUND'};
      expect(
        (await refresh.refresh(record)).outcome,
        SharedAccessRefreshOutcome.unavailable,
      );
    });
  }
  test('network failure is unavailable, not editor cancellation', () async {
    failure = const SocketException('offline');
    expect(
      (await refresh.refresh(record)).outcome,
      SharedAccessRefreshOutcome.unavailable,
    );
  });
  for (final field in [
    'project_id',
    'group_id',
    'owner_user_id',
    'role',
    'revision',
    'content_md5',
  ]) {
    test('malformed $field cannot confer authority', () async {
      body[field] = 'invalid';
      expect(
        (await refresh.refresh(record)).outcome,
        SharedAccessRefreshOutcome.invalid,
      );
    });
  }
  for (final cancellation in ['back', 'dispose', 'session']) {
    test('$cancellation rejects late authorization', () async {
      final release = Completer<void>();
      hold = release.future;
      final future = refresh.refresh(record);
      await Future<void>.delayed(Duration.zero);
      if (cancellation == 'back') refresh.cancel();
      if (cancellation == 'dispose') refresh.dispose();
      if (cancellation == 'session') {
        auth.debugPrimeSession(
          user: downloadUser('other'),
          tokens: downloadTokens(session: 'other'),
        );
      }
      final assertion = expectLater(
        future,
        throwsA(
          isA<CloudDownloadException>().having(
            (e) => e.code,
            'code',
            'CANCELLED',
          ),
        ),
      );
      release.complete();
      await assertion;
    });
  }
  test(
    'six-second budget rejects a late result and allows explicit retry',
    () async {
      final release = Completer<void>();
      hold = release.future;
      expect(
        (await refresh.refresh(record)).outcome,
        SharedAccessRefreshOutcome.unavailable,
      );
      hold = null;
      release.complete();
      expect(
        (await refresh.refresh(record)).outcome,
        SharedAccessRefreshOutcome.verified,
      );
    },
  );
}
