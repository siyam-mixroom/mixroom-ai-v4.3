import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_cache.dart';
import 'package:mixroom/helpers/cloud_project_import_context.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/cloud_open_resolver.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/owner_cloud_publication.dart';
// Test the platform seam already provided by path_provider.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/cloud_bundle_fixture.dart';
import 'support/cloud_download_fixture.dart';

class _NetworkHttpOverrides extends HttpOverrides {}

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getTemporaryPath() async => '$path/tmp';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$path/docs';
}

class _FixtureAuth extends AuthService {
  _FixtureAuth(this.bearer) : super(restoreSessionOnInit: false) {
    debugPrimeSession(
      user: downloadUser('owner'),
      tokens: downloadTokens(access: bearer),
    );
  }
  final String bearer;
  @override
  Future<List<String>> getRequestTokenCandidates({
    bool forceRefresh = false,
  }) async => [bearer];
}

/// Injected test transport maps the validated HTTPS gateway origin to the local
/// Workers runtime. Production code still requires HTTPS and rejects redirects.
class _LoopbackTransport extends http.BaseClient {
  _LoopbackTransport(this.gateway, this.client);
  final Uri gateway;
  final http.Client client;
  Future<void> Function()? beforeGet;
  int contentRequests = 0;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    expect(request.url.origin, 'https://worker.test');
    if (request.method == 'GET') {
      contentRequests++;
      final hook = beforeGet;
      beforeGet = null;
      await hook?.call();
    }
    final mapped =
        http.AbortableRequest(
            request.method,
            gateway.resolve(request.url.path),
            abortTrigger: request is http.Abortable
                ? request.abortTrigger
                : null,
          )
          ..followRedirects = request.followRedirects
          ..headers.addAll(request.headers);
    return client.send(mapped);
  }

  @override
  void close() => client.close();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  _runOwnerJourney(false);
  _runOwnerJourney(true);
  _runOwnerJourney(false, workspace: true);
}

void _runOwnerJourney(bool editorPublication, {bool workspace = false}) {
  test(
    'real ${workspace ? "workspace " : ""}${editorPublication ? "Editor" : "Owner"} publication → Worker → Dart verification → import/open → rollback/re-enable → denied access',
    () async {
      SharedPreferences.setMockInitialValues({});
      cloudDescriptor([Map<String, dynamic> changes = const {}]) => downloadProject({
        if (workspace) ...{'workspace_id': 'classroom', 'organization_id': 'school'},
        ...changes,
      });
      final root = await Directory.systemTemp.createTemp('owner_app_journey_');
      await Directory('${root.path}/tmp').create();
      final originalPaths = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _Paths(root.path);
      ProjectManager.setRootDirectoryForTesting(
        Directory('${root.path}/projects'),
      );
      addTearDown(() async {
        ProjectManager.setRootDirectoryForTesting(null);
        PathProviderPlatform.instance = originalPaths;
        await root.delete(recursive: true);
      });
      final firstBundle = await createCloudBundle(
        root,
        plugin: true,
        compatible: true,
      );
      final secondBundle = await createCloudBundle(
        root,
        label: 'Second revision',
        plugin: true,
        compatible: true,
      );
      final node = Platform.environment['DOWNLOAD_TEST_NODE'] ?? 'node';
      final harness = await Process.start(
        node,
        ['test/app-fixture.js'],
        workingDirectory:
            '${Directory.current.path}/cloudflare/cloud-project-downloads-worker',
        environment: {
          ...Platform.environment,
          'OWNER_DOWNLOAD_BUNDLE': firstBundle.path,
          if (workspace) 'OWNER_DOWNLOAD_WORKSPACE': 'true',
          if (editorPublication) 'OWNER_DOWNLOAD_EDITOR_PUBLICATION': 'true',
          if (editorPublication) 'OWNER_DOWNLOAD_REAL_INVITATIONS': 'true',
        },
      );
      final stderr = StringBuffer();
      final errorSubscription = harness.stderr
          .transform(utf8.decoder)
          .listen(stderr.write);
      final ready = Completer<Map<String, dynamic>>();
      final output = harness.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
            if (!ready.isCompleted) {
              try {
                ready.complete(jsonDecode(line) as Map<String, dynamic>);
              } catch (_) {}
            }
          });
      harness.exitCode.then((code) {
        if (!ready.isCompleted) {
          ready.completeError(StateError('Fixture failed $code: $stderr'));
        }
      });
      addTearDown(() async {
        harness.kill();
        await harness.exitCode.timeout(const Duration(seconds: 15));
        await output.cancel();
        await errorSubscription.cancel();
      });
      final info = await ready.future.timeout(const Duration(seconds: 30));
      final client = IOClient(_NetworkHttpOverrides().createHttpClient(null));
      addTearDown(client.close);
      Future<void> control(String path, [Map<String, dynamic>? body]) async {
        final response = await client.post(
          Uri.parse('${info['backend']}/control/$path'),
          body: jsonEncode(body ?? {}),
        );
        expect(response.statusCode, 200, reason: response.body);
      }

      final auth = _FixtureAuth((info['bearers'] as Map)['owner'] as String);
      addTearDown(auth.dispose);
      final transport = _LoopbackTransport(
        Uri.parse(info['gateway'] as String),
        IOClient(_NetworkHttpOverrides().createHttpClient(null)),
      );
      final service = CloudProjectService(
        httpClient: transport,
        authenticatedDownloadsEnabled: true,
        downloadGatewayUrl: 'https://worker.test',
      );
      addTearDown(service.close);
      final operation = CloudDownloadOperation(auth);
      addTearDown(operation.dispose);
      transport.beforeGet = () => control(
        editorPublication ? 'editor-publish' : 'publish',
        {'bundle_path': secondBundle.path},
      );
      final downloaded = await service.downloadBundle(
        auth: auth,
        project: cloudDescriptor(),
        operation: operation,
      );
      expect(downloaded.verified!.revision, 6);
      expect(
        await downloaded.file.readAsBytes(),
        await firstBundle.readAsBytes(),
      );
      final dir = await ProjectBundleImport.importMixroomBundle(
        bundleFile: downloaded.file,
        audioStrategy: ImportAudioStrategy.keepAsBundled,
        cloudContext: CloudProjectImportContext(
          verified: downloaded.verified!,
          operation: operation,
        ),
      );
      await downloaded.cleanup();
      var json = await ProjectManager.readProjectJson(dir);
      expect(json['cloudDocumentRevision'], 6);
      if (workspace) {
        expect(json['cloudWorkspaceId'], 'classroom');
        expect(json['cloudOrganizationId'], 'school');
        expect(downloaded.verified!.workspaceCanWrite, isTrue);
      }
      expect(await OwnerCloudPublication.hasUnpublishedChanges(dir), false);
      expect((json['tracks'] as List).single['label'], 'First revision');
      final open = await ProjectCompatibilityService.resolveForOpen(
        projectDir: dir,
        sourceProject: json,
        canHostExternalPlugins: false,
        hasPlugin: (_) => false,
      );
      expect(open.usingCompatibleAudio, true);
      expect(open.playableOnThisDevice, true);
      expect(
        await File('${dir.path}/compatibility/audio/master.wav').readAsBytes(),
        cloudToneWav(),
      );
      final meta = (await ProjectManager.listProjects()).single;
      expect(
        resolveLocalOpenAction(
          project: meta,
          cloud: cloudDescriptor({'document_revision': 7}),
        ),
        LocalOpenAction.updateInPlace,
      );
      final updated = await VerifiedCloudProjectCache(service)
          .downloadAndCommit(
            auth: auth,
            cloud: cloudDescriptor({'document_revision': 7}),
            operation: operation,
            local: meta,
            audioStrategy: ImportAudioStrategy.keepAsBundled,
            maxProjects: 1,
          );
      expect(updated.path, dir.path);
      json = await ProjectManager.readProjectJson(dir);
      expect(json['cloudDocumentRevision'], 7);
      expect(await OwnerCloudPublication.hasUnpublishedChanges(dir), false);
      expect((json['tracks'] as List).single['label'], 'Second revision');
      final savedJson = jsonEncode(json);
      if (editorPublication) {
        final revoked = await client.post(
          Uri.parse('${info['backend']}/control/revoke-editor'),
        );
        expect(revoked.statusCode, 200);
        expect((jsonDecode(revoked.body) as Map)['denied_status'], 403);
      }
      await control('disable');
      final beforeDenied = transport.contentRequests;
      await expectLater(
        service.downloadBundle(auth: auth, project: cloudDescriptor()),
        throwsA(
          isA<CloudDownloadException>().having(
            (e) => e.code,
            'code',
            'DOWNLOADS_DISABLED',
          ),
        ),
      );
      expect(transport.contentRequests, beforeDenied);
      await control('restore-backend');
      expect(jsonEncode(await ProjectManager.readProjectJson(dir)), savedJson);
      await control('enable');
      final enabled = await service.downloadBundle(
        auth: auth,
        project: cloudDescriptor(),
      );
      expect(enabled.verified!.revision, 7);
      expect(
        await enabled.file.readAsBytes(),
        await secondBundle.readAsBytes(),
      );
      await enabled.cleanup();
      await control('revoke-owner-session');
      await expectLater(
        service.downloadBundle(auth: auth, project: cloudDescriptor()),
        throwsA(isA<CloudDownloadException>()),
      );
      expect(await ProjectManager.listProjects(), hasLength(1));
      expect(jsonEncode(await ProjectManager.readProjectJson(dir)), savedJson);
      expect(await Directory('${root.path}/tmp').list().toList(), isEmpty);
    },
    skip: Platform.environment['CLOUD_UPLOAD_DYNAMODB_ENDPOINT'] == null,
    timeout: const Timeout(Duration(seconds: 90)),
  );
}
