import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/project_bundle_limits.dart';
// Test the platform seam already provided by path_provider.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/cloud_download_fixture.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getTemporaryPath() async => root;
}

class _RefreshingAuth extends AuthService {
  _RefreshingAuth() : super(restoreSessionOnInit: false) {
    debugPrimeSession(user: downloadUser('owner'), tokens: downloadTokens());
  }
  int refreshes = 0;
  @override
  Future<List<String>> getRequestTokenCandidates({
    bool forceRefresh = false,
  }) async {
    if (forceRefresh) {
      refreshes++;
      debugPrimeSession(
        user: downloadUser('owner'),
        tokens: downloadTokens(access: 'fresh'),
      );
    }
    return [forceRefresh ? 'fresh' : 'stale'];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late PathProviderPlatform originalPaths;
  late AuthService auth;
  final bytes = utf8.encode('the verified immutable bundle');
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('owner_download_test_');
    originalPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root.path);
    auth = downloadAuth();
  });
  tearDown(() async {
    auth.dispose();
    PathProviderPlatform.instance = originalPaths;
    await root.delete(recursive: true);
  });
  Future<CloudProjectDownloadResult> run(
    DownloadTestClient client, {
    Map<String, dynamic> project = const {},
    String gateway = 'https://gateway.test',
    AuthService? account,
  }) => CloudProjectService(
    httpClient: client,
    authenticatedDownloadsEnabled: true,
    viewerDownloadsEnabled: false,
    editorOpeningEnabled: false,
    downloadGatewayUrl: gateway,
  ).downloadBundle(auth: account ?? auth, project: downloadProject(project));
  for (final role in ['viewer', 'editor', 'owner', 'none']) {
    test('recipient manifest role $role is authoritative', () async {
      auth.debugPrimeSession(
        user: downloadUser('recipient'),
        tokens: downloadTokens(),
      );
      final manifest = downloadManifest(bytes, {'role': role});
      final client = DownloadTestClient(
        (r) => r.method == 'POST'
            ? downloadJson(manifest)
            : downloadContent(bytes, manifest),
      );
      final service = CloudProjectService(
        httpClient: client,
        authenticatedDownloadsEnabled: true,
        viewerDownloadsEnabled: true,
        editorOpeningEnabled: false,
        downloadGatewayUrl: 'https://gateway.test',
      );
      if (role == 'viewer') {
        final result = await service.downloadBundle(
          auth: auth,
          project: downloadProject({'can_write': true}),
        );
        expect(result.verified!.role, 'viewer');
        expect(result.verified!.effectiveOwnerId, 'owner');
        expect(result.verified!.accountId, 'recipient');
        expect(await result.file.readAsBytes(), bytes);
        await result.cleanup();
      } else {
        await expectLater(
          service.downloadBundle(
            auth: auth,
            project: downloadProject({'can_write': true}),
          ),
          throwsA(isA<CloudDownloadException>()),
        );
        expect(client.requests.where((r) => r.method == 'GET'), isEmpty);
      }
    });
  }
  test('recipient authorization refresh fetches no content', () async {
    auth.debugPrimeSession(
      user: downloadUser('recipient'),
      tokens: downloadTokens(),
    );
    final client = DownloadTestClient(
      (r) => downloadJson(downloadManifest(bytes, {'role': 'viewer'})),
    );
    final service = CloudProjectService(
      httpClient: client,
      authenticatedDownloadsEnabled: true,
      viewerDownloadsEnabled: true,
      downloadGatewayUrl: 'https://gateway.test',
    );
    final operation = CloudDownloadOperation(auth);
    addTearDown(operation.dispose);
    final verified = await service.authorizeDownload(
      project: downloadProject(),
      operation: operation,
    );
    expect(verified.isViewer, true);
    expect(client.requests.single.method, 'POST');
  });
  test('disabled Viewer entry rejects recipients before HTTP', () async {
    auth.debugPrimeSession(
      user: downloadUser('recipient'),
      tokens: downloadTokens(),
    );
    final client = DownloadTestClient((r) => throw StateError('unexpected'));
    await expectLater(run(client), throwsA(isA<CloudDownloadException>()));
    expect(client.requests, isEmpty);
  });
  test(
    'verifies pinned bytes, latest manifest revision, headers, and cleanup',
    () async {
      final manifest = downloadManifest(bytes);
      final client = DownloadTestClient((r) {
        expect(r.followRedirects, false);
        expect(r.url.origin, 'https://gateway.test');
        expect(r.headers['Authorization'], startsWith('Bearer '));
        expect(r.url.query, isEmpty);
        if (r.method == 'POST') return downloadJson(manifest);
        expect(r.headers['X-Mixroom-Download-Token'], 'transfer-secret');
        return downloadContent(
          bytes,
          manifest,
          stream: Stream.fromIterable(bytes.map((b) => [b])),
        );
      });
      final result = await run(client);
      expect(await result.file.readAsBytes(), bytes);
      expect(result.project.documentRevision, 5);
      expect(result.project.documentUploadSessionId, isEmpty);
      expect(result.project.canWrite, false);
      expect(result.verified!.accountId, 'owner');
      expect(result.verified.toString(), isNot(contains('transfer-secret')));
      result.operation!.check();
      await result.cleanup();
      expect(await root.list().toList(), isEmpty);
    },
  );
  for (final change in <Map<String, dynamic>>[
    {'role': 'viewer'},
    {'role': 'editor'},
    {'owner_user_id': 'other'},
    {'group_id': 'other'},
    {'project_id': 'other'},
    {'account_user_id': 'other'},
    {'account_user_id': null},
    {'revision': 0},
    {'revision': 5.1},
    {'size_bytes': 0},
    {'size_bytes': ProjectBundleLimits.compressedBytes + 1},
    {'size_bytes': 5000000000},
    {'content_md5': 'bad'},
    {'etag': 'bad\r\nheader'},
    {'expires_at_epoch': 0},
    {'download_path': 'https://storage.test/object'},
    {'transfer_token': 'bad\r\nheader'},
  ]) {
    test('rejects manifest $change before content fetch', () async {
      final client = DownloadTestClient(
        (r) => downloadJson(downloadManifest(bytes, change)),
      );
      await expectLater(run(client), throwsA(isA<CloudDownloadException>()));
      expect(client.requests.length, 1);
      expect(await root.list().toList(), isEmpty);
    });
  }
  test('workspace authenticated download binds manifest scope and admin authority', () async {
    final scope = {'workspace_id': 'class-1', 'organization_id': 'school-1'};
    final manifest = downloadManifest(bytes, {...scope, 'can_manage_access': true, 'workspace_can_write': true});
    final client = DownloadTestClient((request) => request.method == 'POST'
        ? downloadJson(manifest) : downloadContent(bytes, manifest));
    final result = await run(client, project: scope);
    expect(result.verified!.workspaceId, 'class-1');
    expect(result.verified!.organizationId, 'school-1');
    expect(result.verified!.canManageAccess, true);
    await result.cleanup();
    final wrong = DownloadTestClient((_) => downloadJson(downloadManifest(bytes,
      {...scope, 'workspace_id': 'other-class', 'workspace_can_write': true})));
    await expectLater(run(wrong, project: scope), throwsA(isA<CloudDownloadException>()));
    expect(wrong.requests.length, 1);
    final readonlyManifest = downloadManifest(bytes, {...scope, 'workspace_can_write': false});
    final readonly = DownloadTestClient((request) => request.method == 'POST'
        ? downloadJson(readonlyManifest) : downloadContent(bytes, readonlyManifest));
    final readonlyResult = await run(readonly, project: scope);
    expect(readonlyResult.verified!.workspaceCanWrite, false);
    await readonlyResult.cleanup();
    final capped = VerifiedCloudDownload.parse(downloadManifest(bytes, {...scope,
      'owner_user_id': 'student', 'role': 'editor', 'workspace_can_write': false}),
      downloadProject({...scope, 'user_id': 'student'}), 'owner', allowViewer: true, allowEditor: true);
    expect(capped.role, 'viewer');
    expect(capped.workspaceCanWrite, false);
    for (final cap in [null, 'true', 1]) {
      final malformed = DownloadTestClient((_) => downloadJson(downloadManifest(bytes,
        {...scope, 'workspace_can_write': cap})));
      await expectLater(run(malformed, project: scope), throwsA(isA<CloudDownloadException>()));
      expect(malformed.requests.length, 1);
    }
  });

  test('Frozen bytes require matching authenticated member kind', () async {
    final manifest = downloadManifest(bytes, {'member_kind': 'frozen'});
    final client = DownloadTestClient((request) => request.method == 'POST'
        ? downloadJson(manifest) : downloadContent(bytes, manifest));
    final result = await run(client, project: {'member_kind': 'frozen'});
    expect(result.verified!.memberKind, 'frozen');
    await result.cleanup();
    final wrong = DownloadTestClient((request) => downloadJson(downloadManifest(bytes)));
    await expectLater(run(wrong, project: {'member_kind': 'frozen'}),
        throwsA(isA<CloudDownloadException>()));
    expect(wrong.requests.length, 1);
  });
  for (final project in [
    {'user_id': 'other'},
    {'member_kind': 'unsupported'},
    {'member_kind': ''},
    {'workspace_id': 'workspace'},
    {'organization_id': 'org'},
    {'status': 'deleted'},
  ]) {
    test('rejects unsupported source $project without HTTP', () async {
      final client = DownloadTestClient((r) => throw StateError('unexpected'));
      await expectLater(
        run(client, project: project),
        throwsA(isA<CloudDownloadException>()),
      );
      expect(client.requests, isEmpty);
    });
  }
  for (final gateway in [
    'http://gateway.test',
    '',
    'https://u:p@gateway.test',
    'https://gateway.test/path',
    'https://gateway.test?token=secret',
  ]) {
    test('rejects unsafe gateway $gateway', () async {
      final client = DownloadTestClient((r) => throw StateError('unexpected'));
      await expectLater(
        run(client, gateway: gateway),
        throwsA(isA<CloudDownloadException>()),
      );
      expect(client.requests, isEmpty);
    });
  }
  for (final mode in [
    'checksum',
    'short',
    'long',
    'etag',
    'revision',
    'encoding',
    'range',
    'redirect',
    'stream',
  ]) {
    test('rejects $mode and leaves no temporary bundle', () async {
      final manifest = downloadManifest(bytes);
      final client = DownloadTestClient((r) {
        if (r.method == 'POST') return downloadJson(manifest);
        return downloadContent(
          mode == 'checksum'
              ? List.filled(bytes.length, 0)
              : mode == 'short'
              ? bytes.sublist(1)
              : mode == 'long'
              ? [...bytes, 1]
              : bytes,
          manifest,
          status: mode == 'redirect' ? 302 : 200,
          headers: {
            if (mode == 'etag') 'etag': 'different',
            if (mode == 'revision') 'x-mixroom-revision': '6',
            if (mode == 'encoding') 'content-encoding': 'gzip',
            if (mode == 'range') 'content-range': 'bytes 0-5/6',
          },
          stream: mode == 'stream'
              ? Stream.error(const SocketException('broken'))
              : null,
        );
      });
      await expectLater(run(client), throwsA(isA<CloudDownloadException>()));
      expect(client.requests.every((r) => r.url.host == 'gateway.test'), true);
      expect(await root.list().toList(), isEmpty);
    });
  }
  test(
    'refreshes once before consuming content and preserves session guard',
    () async {
      final refreshed = _RefreshingAuth();
      addTearDown(refreshed.dispose);
      final manifest = downloadManifest(bytes);
      final client = DownloadTestClient((r) {
        if (r.method == 'POST') return downloadJson(manifest);
        if (r.headers['Authorization'] == 'Bearer stale') {
          return downloadJson({'code': 'AUTHENTICATION_REQUIRED'}, status: 401);
        }
        return downloadContent(bytes, manifest);
      });
      final result = await run(client, account: refreshed);
      expect(refreshed.refreshes, 1);
      result.operation!.check();
      await result.cleanup();
    },
  );
  test(
    'account A to B to A cancels even after the original account returns',
    () async {
      final operation = CloudDownloadOperation(auth);
      auth.debugPrimeSession(
        user: downloadUser('other'),
        tokens: downloadTokens(session: 'other'),
      );
      auth.debugPrimeSession(
        user: downloadUser('owner'),
        tokens: downloadTokens(),
      );
      expect(operation.check, throwsA(isA<CloudDownloadException>()));
      operation.dispose();
    },
  );
  test('account change during streaming removes partial bytes', () async {
    final manifest = downloadManifest(bytes);
    Stream<List<int>> body() async* {
      yield bytes.sublist(0, 3);
      auth.debugPrimeSession(
        user: downloadUser('other'),
        tokens: downloadTokens(session: 'other'),
      );
      yield bytes.sublist(3);
    }

    final client = DownloadTestClient(
      (r) => r.method == 'POST'
          ? downloadJson(manifest)
          : downloadContent(bytes, manifest, stream: body()),
    );
    await expectLater(run(client), throwsA(isA<CloudDownloadException>()));
    expect(await root.list().toList(), isEmpty);
  });
  test(
    'disabled server does not fall back and does not expose raw errors',
    () async {
      final client = DownloadTestClient(
        (r) => downloadJson({
          'code': 'DOWNLOADS_DISABLED',
          'error': 'transfer-secret https://signed-storage.test secret',
        }, status: 503),
      );
      await expectLater(
        run(client),
        throwsA(
          isA<CloudDownloadException>().having(
            (e) => e.toString(),
            'safe',
            isNot(contains('secret')),
          ),
        ),
      );
      expect(client.requests.length, 1);
    },
  );
  test('opening-flow cancellation discards partial content', () async {
    final operation = CloudDownloadOperation(auth);
    addTearDown(operation.dispose);
    final manifest = downloadManifest(bytes);
    Stream<List<int>> body() async* {
      yield bytes.sublist(0, 3);
      operation.cancel();
      yield bytes.sublist(3);
    }

    final client = DownloadTestClient(
      (r) => r.method == 'POST'
          ? downloadJson(manifest)
          : downloadContent(bytes, manifest, stream: body()),
    );
    await expectLater(
      CloudProjectService(
        httpClient: client,
        authenticatedDownloadsEnabled: true,
        downloadGatewayUrl: 'https://gateway.test',
      ).downloadBundle(
        auth: auth,
        project: downloadProject(),
        operation: operation,
      ),
      throwsA(isA<CloudDownloadException>()),
    );
    expect(await root.list().toList(), isEmpty);
  });
  test('body inactivity timeout removes partial content', () async {
    final operation = CloudDownloadOperation(auth);
    addTearDown(operation.dispose);
    final manifest = downloadManifest(bytes);
    Stream<List<int>> body() async* {
      yield bytes.sublist(0, 3);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      yield bytes.sublist(3);
    }

    final client = DownloadTestClient(
      (r) => r.method == 'POST'
          ? downloadJson(manifest)
          : downloadContent(bytes, manifest, stream: body()),
    );
    await expectLater(
      AuthenticatedCloudDownloader(
        client,
        'https://gateway.test',
        idleTimeout: const Duration(milliseconds: 10),
      ).download(downloadProject(), operation),
      throwsA(isA<CloudDownloadException>()),
    );
    expect(await root.list().toList(), isEmpty);
  });
  test('256 MiB download verifies with bounded 64 KiB chunks', () async {
    const chunks = 4096;
    final chunk = Uint8List(65536)..fillRange(0, 65536, 42);
    final digest = _LargeDigestSink();
    final md5Sink = md5.startChunkedConversion(digest);
    for (var i = 0; i < chunks; i++) {
      md5Sink.add(chunk);
    }
    md5Sink.close();
    final manifest = downloadManifest(bytes, {
      'size_bytes': chunks * chunk.length,
      'content_md5': base64Encode(digest.value!.bytes),
    });
    final client = DownloadTestClient(
      (r) => r.method == 'POST'
          ? downloadJson(manifest)
          : downloadContent(
              bytes,
              manifest,
              stream: Stream.fromIterable(
                Iterable.generate(chunks, (_) => chunk),
              ),
            ),
    );
    final result = await run(client);
    expect(await result.file.length(), chunks * chunk.length);
    await result.cleanup();
    expect(await root.list().toList(), isEmpty);
  }, timeout: const Timeout(Duration(seconds: 30)));
}

class _LargeDigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) {
    value = data;
  }

  @override
  void close() {}
}
