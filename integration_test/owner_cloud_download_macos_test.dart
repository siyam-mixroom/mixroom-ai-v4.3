import 'dart:async';
import 'package:mixroom/helpers/shared_cloud_draft_recovery.dart';

import 'package:uuid/uuid.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:archive/archive.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/daw_project_copy.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';
import 'package:mixroom/helpers/shared_cloud_cache_store.dart';
import 'package:mixroom/screens/audio_editor.dart';
import 'package:mixroom/screens/audio_timeline_pro.dart';
import 'package:mixroom/widgets/shared_project_access_banner.dart';
import 'package:mixroom/widgets/cloud_project_notice_dialog.dart';
import 'package:mixroom/widgets/account_glass_ui.dart';
import 'package:mixroom/widgets/audio_startup_recovery_card.dart';
import 'package:mixroom/widgets/effects_panel.dart';
import 'package:mixroom/helpers/desktop_file_ingress_service.dart';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:integration_test/integration_test.dart';
import 'package:juce_audio_engine/juce_audio_engine.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/config/analytics_config.dart';
import 'package:mixroom/config/app_api_config.dart';
import 'package:mixroom/helpers/app_glass_quality.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/cloud_project_cache.dart';
import 'package:mixroom/helpers/owner_cloud_publication.dart';
import 'package:mixroom/helpers/project_recent_history.dart';
import 'package:mixroom/models/cloud_owner_upload.dart';
import 'package:mixroom/helpers/cloud_sync_preferences.dart';
import 'package:mixroom/helpers/platform_capabilities.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/helpers/project_version_store.dart';
import 'package:mixroom/helpers/project_undo_history_store.dart';
import 'package:mixroom/helpers/audio_project_persistence.dart';
import 'package:mixroom/helpers/subscription_limits.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';
import 'package:mixroom/screens/projects.dart';
import 'package:mixroom/screens/auth_gate.dart';
import 'package:mixroom/screens/login.dart';
import 'package:mixroom/helpers/open_mixroom_service.dart';
import 'package:mixroom/helpers/project_invitation_destination.dart';
import 'package:provider/provider.dart';
// Use the existing platform seam to isolate native app support/temp paths.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/support/cloud_bundle_fixture.dart';
import '../test/support/cloud_download_fixture.dart';
import 'test_harness.dart';

class _IsolatedSavePicker extends FilePicker {
  _IsolatedSavePicker(this.root);
  final String root;
  final outputs = <String>[];
  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    final path = '$root/${outputs.length}-${fileName ?? 'export.wav'}';
    outputs.add(path);
    return path;
  }
}

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getTemporaryPath() async => '$root/tmp';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$root/documents';
  @override
  Future<String?> getApplicationSupportPath() async => '$root/support';
  @override
  Future<String?> getDownloadsPath() async => '$root/downloads';
}

class _OfflineHttp extends HttpOverrides {
  final rejectedHosts = <String>[];
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.findProxy = (uri) {
      if (!['127.0.0.1', 'localhost', '::1'].contains(uri.host)) {
        rejectedHosts.add(uri.host);
        throw StateError('Native verification rejected an external service.');
      }
      return 'DIRECT';
    };
    return client;
  }
}

class _Auth extends AuthService {
  _Auth(this.bearer, {this.account = 'owner'})
    : super(restoreSessionOnInit: false) {
    restore();
  }
  final String bearer, account;
  void restore({String session = 'owner'}) => debugPrimeSession(
    user: downloadUser(account),
    tokens: downloadTokens(session: session, access: bearer),
  );
  @override
  Future<List<String>> getRequestTokenCandidates({
    bool forceRefresh = false,
  }) async => isSignedIn ? [bearer] : [];
}

/// Only listing is a fixture seam. Every download uses the production service.
class _Service extends CloudProjectService {
  _Service(
    this.state,
    _Transport transport, {
    bool enabled = true,
    bool viewerEnabled = cloudProjectViewModeEnabled,
    bool editorEnabled = _editorOpening,
  }) : super(
         httpClient: transport,
         authenticatedDownloadsEnabled: enabled,
         viewerDownloadsEnabled: viewerEnabled,
         downloadGatewayUrl: 'https://worker.test',
         sharingEnabled: _sharingUi || _editorOpening,
         editorUploadsEnabled: _editorPublication,
         editorAutoUploadsEnabled: _editorAutoPublication,
         accessRefreshEnabled: _accessRefresh,
         ownerUploadsEnabled:
             _editorPublication ||
             const bool.fromEnvironment(
               'DAW_OWNER_PUBLICATION_NATIVE_VERIFICATION',
             ),
         uploadStorageOrigins: 'https://objects.example',
         sharingApiBaseUrl: 'https://api.test',
         invitationLinksEnabled: _invitationEmail || _editorOpening || _qaCorrections,
         editorOpeningEnabled: editorEnabled,
       );
  final Future<Map<String, dynamic>> Function() state;
  CloudProjectAccessSnapshot? snapshot;
  int listingReads = 0;
  final verifiedDownloads = <Map<String, Object>>[];
  @override
  Future<CloudProjectDownloadResult> downloadBundle({
    required AuthService auth,
    required CloudProjectAccessItem project,
    CloudDownloadOperation? operation,
  }) async {
    final result = await super.downloadBundle(
      auth: auth,
      project: project,
      operation: operation,
    );
    final verified = result.verified!;
    final digest = await md5.bind(result.file.openRead()).first;
    expectSync(base64Encode(digest.bytes), verified.contentMd5);
    expectSync(await result.file.length(), verified.sizeBytes);
    verifiedDownloads.add({
      'account': verified.accountId,
      'group': verified.groupId,
      'project': verified.projectId,
      'revision': verified.revision,
      'size': verified.sizeBytes,
      'content_md5': verified.contentMd5,
      'checksum_and_size_match': true,
    });
    return result;
  }

  @override
  Future<CloudProjectAccessSnapshot> listProjects({
    required AuthService auth,
  }) async {
    final json = await state();
    snapshot = CloudProjectAccessSnapshot.fromJson({
      ...json,
      'storage': {
        'used_bytes': (json['cloud_projects'] as List).fold<int>(
          0,
          (sum, row) => sum + (row['document_size_bytes'] as int),
        ),
      },
      'summary': {'cloud_project_count': _familySharing ? json['cloud_facts']['owner_quota']['project_count'] : (json['cloud_projects'] as List).length},
    });
    listingReads++;
    return snapshot!;
  }
}

class _Entitlement extends IntegrationTestEntitlementService {
  _Entitlement(this.service);
  final _Service service;
  bool enforce = false;
  bool cachedListing = true;
  @override
  bool get areCloudProjectsEnabled => true;
  @override
  bool get isEnforcementEnabled => enforce;
  @override
  EntitlementSnapshot? get entitlement =>
      enforce ? EntitlementSnapshot.free(userId: 'owner') : null;
  @override
  CloudProjectAccessSnapshot? get cloudProjectsAccess =>
      cachedListing ? service.snapshot : null;
  @override
  Future<void> refreshAccountSurface({bool force = false}) async {}
}

class _Transport extends http.BaseClient {
  _Transport(this.gateway, this.client, {this.backend});
  final Uri? backend;
  final Uri gateway;
  final http.Client client;
  Future<void> Function()? beforeGet;
  Future<void> Function()? beforePut;
  Future<void> Function()? afterCompletion;
  Future<void> Function()? beforeManifest;
  bool loseCompletionResponse = false, failRecoveryStatus = false;
  int contentRequests = 0;
  final outcomes = <Map<String, Object>>[];
  Map<String, dynamic>? invitationPayload;
  Map<String, dynamic>? removalPayload;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final upload =
        request.url.origin == 'https://objects.example' &&
        request.method == 'PUT';
    final publication =
        request.url.origin == 'https://api.test' &&
        request.url.path.contains('/upload-sessions');
    final storage = request.url.origin == 'https://worker.test';
    final sharing =
        request.url.origin == 'https://api.test' &&
        backend != null &&
        (request.url.path == '/v1/cloud-projects/groups/me' ||
            request.url.path == '/v1/cloud-projects/share/resolve' ||
            RegExp(r'^/v1/cloud-projects/groups/[A-Za-z0-9_-]+(?:/(grants(?:/[A-Za-z0-9_-]+)?|access|members(?:/[A-Za-z0-9_-]+)?|link(?:/reset)?|requests(?:/(?:me|cloud_project_edit_request(?:%23|#)[0-9a-f]{64}))?))?$')
                .hasMatch(request.url.path));
    if ((!storage && !sharing && !upload && !publication) ||
        (!upload && !request.url.path.startsWith('/v1/cloud-projects/'))) {
      throw StateError('Unexpected cloud origin or legacy request.');
    }
    if (storage && request.method == 'POST') {
      final hook = beforeManifest; beforeManifest = null; await hook?.call();
    }
    if (storage && request.method == 'GET') {
      contentRequests++;
      final hook = beforeGet;
      beforeGet = null;
      await hook?.call();
    }
    final destination = storage ? gateway : backend!;
    final mapped =
        http.AbortableRequest(
            request.method,
            destination.replace(
              path: request.url.path,
              query: request.url.query,
            ),
            abortTrigger: request is http.Abortable
                ? request.abortTrigger
                : null,
          )
          ..followRedirects = false
          ..headers.addAll(request.headers);
    mapped.bodyBytes = await request.finalize().toBytes();
    if (upload) {
      final hook = beforePut;
      beforePut = null;
      await hook?.call();
    }
    if (publication && request.method == 'GET' && failRecoveryStatus) {
      failRecoveryStatus = false;
      return http.StreamedResponse(
        Stream.value(utf8.encode('{"code":"UPLOAD_UNAVAILABLE"}')),
        503,
      );
    }
    // Test-only request bookkeeping contains intent IDs/versions, never headers.
    if (sharing && request.method == 'POST' && request.url.path.endsWith('/grants')) {
      invitationPayload =
          jsonDecode(utf8.decode(mapped.bodyBytes)) as Map<String, dynamic>;
    } else if (sharing && request.method == 'DELETE') {
      removalPayload =
          jsonDecode(utf8.decode(mapped.bodyBytes)) as Map<String, dynamic>;
    }
    var response = await client.send(mapped);
    String? outcomeCode;
    if(sharing && response.statusCode >= 400) {
      final bytes=await response.stream.toBytes();
      try {
        final data=jsonDecode(utf8.decode(bytes));
        if(data is Map && data['code'] is String && RegExp(r'^[A-Z_]{1,80}$').hasMatch(data['code']))outcomeCode=data['code'];
      } on FormatException { /* Preserve safe diagnostic absence. */ }
      response=http.StreamedResponse(Stream.value(bytes),response.statusCode,headers:response.headers);
    }
    outcomes.add({
      'method': request.method,
      'path': request.url.path,
      'status': response.statusCode,
      if(outcomeCode!=null)'outcome_code':outcomeCode,
      if (publication && request.method == 'POST' && request.url.path.endsWith('/upload-sessions'))
        'operation_id': (jsonDecode(utf8.decode(mapped.bodyBytes)) as Map)['operation_id'],
    });
    if (publication &&
        request.url.path.endsWith('/complete') &&
        response.statusCode == 200 &&
        loseCompletionResponse) {
      loseCompletionResponse = false;
      failRecoveryStatus = true;
      await response.stream.drain<void>();
      throw http.ClientException(
        'Test-owned lost successful completion response',
      );
    }
    if (publication && request.url.path.endsWith('/complete') && response.statusCode == 200) {
      final hook = afterCompletion; afterCompletion = null; await hook?.call();
    }
    return response;
  }

  @override
  void close() => client.close();
}

Finder _semantic(String id) => find.byWidgetPredicate(
  (widget) => widget is Semantics && widget.properties.identifier == id,
);
const _editorSharing = bool.fromEnvironment('DAW_EDITOR_SHARING_NATIVE_VERIFICATION');
const _linkSharing = bool.fromEnvironment('DAW_LINK_SHARING_NATIVE_VERIFICATION');
const _deviceSharing = bool.fromEnvironment('DAW_DEVICE_SHARING_NATIVE_VERIFICATION');
const _familySharing = bool.fromEnvironment('DAW_FAMILY_SHARING_NATIVE_VERIFICATION');
const _sharingCorrections = bool.fromEnvironment('DAW_SHARING_CORRECTIONS_NATIVE_VERIFICATION');
const _frozenRecoveryCorrections = bool.fromEnvironment('DAW_FROZEN_RECOVERY_NATIVE_VERIFICATION');
const _auditCorrections = bool.fromEnvironment('DAW_AUDIT_CORRECTIONS_NATIVE_VERIFICATION');
const _qaCorrections = bool.fromEnvironment('DAW_QA_CORRECTIONS_NATIVE_VERIFICATION');
const _directAccess = bool.fromEnvironment('DAW_DIRECT_ACCESS_NATIVE_VERIFICATION');
const _editorAutoPublication = bool.fromEnvironment('DAW_EDITOR_AUTO_PUBLICATION_NATIVE_VERIFICATION');
const _editorExitPublication = bool.fromEnvironment('DAW_EDITOR_EXIT_PUBLICATION_NATIVE_VERIFICATION');
const _editorTimerPublication = bool.fromEnvironment('DAW_EDITOR_TIMER_NATIVE_VERIFICATION');
const _accessRefresh = bool.fromEnvironment('DAW_ACCESS_REFRESH_NATIVE_VERIFICATION');
const _editorPublication = bool.fromEnvironment(
  'DAW_EDITOR_PUBLICATION_NATIVE_VERIFICATION',
);
const _editorOpening = bool.fromEnvironment(
  'DAW_EDITOR_OPENING_NATIVE_VERIFICATION',
);
const _sharingUi = bool.fromEnvironment('DAW_SHARING_UI_NATIVE_VERIFICATION');
const _invitationEmail = bool.fromEnvironment(
  'DAW_INVITATION_EMAIL_NATIVE_VERIFICATION',
);
const _retainedViewerDisabled = bool.fromEnvironment(
  'DAW_RETAINED_VIEWER_DISABLED_NATIVE_VERIFICATION',
);
Finder get _cloudCard {
  final family = find.byKey(const ValueKey('cloud_group_cp-1'));
  if (_sharingUi && family.evaluate().isNotEmpty) return family;
  return find.byKey(
    ValueKey(_sharingUi ? 'shared_project_cp-1' : 'cloud_project_card_cp-1'),
  );
}
final _editor = find.byKey(const ValueKey('audio_editor_screen'));

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.onlyPumps;
  const enabled = bool.fromEnvironment('OWNER_CLOUD_NATIVE_VERIFICATION');
  testWidgets(
    'verified owner Projects → native DAW → preservation → disable/restore',
    (tester) async {
      expect(Platform.isMacOS, true);
      expect(AnalyticsConfig.hasPostHog, false);
      expect(AnalyticsConfig.sentryDsn, isEmpty);
      expect(AppApiConfig.enableProjectSnapshotTelemetry, false);
      expect(AppApiConfig.authenticatedCloudDownloadsEnabled, false);
      for (final endpoint in [
        AppApiConfig.apiBaseUrl,
        const String.fromEnvironment('SUBSCRIPTION_API_BASE_URL'),
        const String.fromEnvironment('LLM_PROXY_API_BASE_URL'),
      ]) {
        expect(endpoint, 'http://127.0.0.1:1');
      }
      final config = jsonDecode(
        await File(const String.fromEnvironment('OWNER_CLOUD_NATIVE_CONFIG'))
            .readAsString(),
      ) as Map<String, dynamic>;
      final workspace = Directory(config['workspace'] as String);
      final artifacts = Directory(config['artifacts'] as String);
      final bundles = Directory(config['bundles'] as String);
      var library = Directory('${workspace.path}/projects');
      var libraryGeneration = 0;
      final originalPaths = PathProviderPlatform.instance;
      final originalHttp = HttpOverrides.current;
      final offline = _OfflineHttp();
      HttpOverrides.global = offline;
      PathProviderPlatform.instance = _Paths(workspace.path);
      for (final path in [
        'tmp',
        'support',
        'documents',
        'downloads',
        'projects',
      ]) {
        await Directory('${workspace.path}/$path').create(recursive: true);
      }
      SharedPreferences.setMockInitialValues({
        'mixroom.app_user.welcome_seen.v1.integration-user': true,
        'mixroom.daw_onboarding.seen.v1.owner': true,
        'mixroom.app_user.welcome_seen.v1.owner': true,
        'mixroom.daw_onboarding.seen.v1.guest': true,
        'mixroom.daw_onboarding.seen.v1.recipient': true,
        'mixroom.daw_onboarding.seen.v1.editor': true,
        'mixroom.app_user.welcome_seen.v1.editor': true,
      });
      ProjectManager.setRootDirectoryForTesting(library);
      PlatformCapabilities.debugResetForCurrentPlatform();
      await LiquidGlassWidgets.initialize();
      final client = IOClient(offline.createHttpClient(null));
      final backend = Uri.parse(config['backend'] as String);
      final gateway = Uri.parse(config['gateway'] as String);
      for (final uri in [backend, gateway]) {
        expect(uri.host, anyOf('127.0.0.1', 'localhost'));
      }
      Future<Map<String, dynamic>> state() async {
        final response = await client.get(backend.resolve('/control/state'));
        expect(response.statusCode, 200);
        return jsonDecode(response.body) as Map<String, dynamic>;
      }

      Future<void> control(String path, [Map<String, dynamic>? data]) async {
        final response = await client.post(
          backend.resolve('/control/$path'),
          body: jsonEncode(data ?? {}),
        );
        expect(
          response.statusCode,
          200,
          reason: 'Fixture control $path failed',
        );
      }

      Future<List<dynamic>> deliveredEmails() async {
        await control('deliver-emails');
        final response = await client.get(
          backend.resolve('/control/email-messages'),
        );
        expect(response.statusCode, 200);
        return jsonDecode(response.body)['messages'] as List<dynamic>;
      }

      Future<void> deliverNativeUrl(String url) async {
        final app = File(Platform.resolvedExecutable).parent.parent.parent.path;
        expect(app.endsWith('Mixroom.app'), true);
        // LaunchServices may choose another running instance with the same
        // bundle ID. Deliver the standard native URL Apple event to this owned
        // process; AppDelegate and the production Dart channel still handle it.
        final handoffFile = File('${workspace.path}/native-url-${const Uuid().v4()}.txt');
        await handoffFile.writeAsString(url, flush:true);
        try {
        final result = await Process.run('/usr/bin/osascript', [
          '-l', 'JavaScript', '-e',
          'function run(argv) { ObjC.import("Foundation"); '
          r'var target = $.NSAppleEventDescriptor.descriptorWithProcessIdentifier(Number(argv[0])); '
          r'var event = $.NSAppleEventDescriptor.appleEventWithEventClassEventIDTargetDescriptorReturnIDTransactionID('
          '0x4755524c, 0x4755524c, target, -1, 0); '
          r'event.setParamDescriptorForKeyword($.NSAppleEventDescriptor.descriptorWithString($.NSString.stringWithContentsOfFileEncodingError(argv[1], $.NSUTF8StringEncoding, null)), 0x2d2d2d2d); '
          'event.sendEventWithOptionsTimeoutError(1, 10, null); return "sent"; }',
          '$pid', handoffFile.path,
        ]);
        expect(result.exitCode, 0, reason: 'Owned native URL delivery failed.');
        } finally { await handoffFile.delete(); }
      }

      late _Auth auth;
      final auths = <_Auth>[];
      Map<String, dynamic>? lastRecipientListing;
      Future<Map<String, dynamic>> serviceListing() async {
        if (_sharingUi || _editorOpening) {
          return auth.account == 'owner'
              ? state()
              : {'cloud_projects': <Object>[]};
        }
        if (!const bool.fromEnvironment('DAW_RECIPIENT_NATIVE_VERIFICATION')) {
          return state();
        }
        final response = await client.get(
          backend.resolve('/v1/cloud-projects/groups/me?view=shared'),
          headers: {
            'Authorization':
                'Bearer ${(config['bearers'] as Map)['recipient']}',
          },
        );
        if (response.statusCode == 200) {
          final listing = jsonDecode(response.body) as Map<String, dynamic>;
          if ((listing['cloud_projects'] as List).isNotEmpty) {
            lastRecipientListing = listing;
          }
        } else {
          expect(response.statusCode, anyOf(401, 503));
        }
        // Retained discovery deliberately exercises stale-listing denial after
        // revocation/disable. It never establishes permission or imports bytes.
        expect(lastRecipientListing, isNotNull);
        return lastRecipientListing!;
      }

      auth = _Auth(
        (config['bearers'] as Map)[(cloudProjectViewModeEnabled ||
                        _retainedViewerDisabled) &&
                    !_sharingUi
                ? 'recipient'
                : 'owner']
            as String,
        account:
            (cloudProjectViewModeEnabled || _retainedViewerDisabled) &&
                !_sharingUi
            ? 'recipient'
            : 'owner',
      );
      auths.add(auth);
      var transport = _Transport(
        gateway,
        IOClient(offline.createHttpClient(null)),
        backend: backend,
      );
      var service = _Service(serviceListing, transport);
      final services = <_Service>[service];
      final transports = <_Transport>[transport];
      var entitlement = _Entitlement(service);
      final captureKey = GlobalKey();
      final report = <String, dynamic>{
        'platform': 'macOS',
        'dart_version': Platform.version,
        'steps': <Map<String, dynamic>>[],
        'limitations': [
          'Local auth/storage fixtures; actual DynamoDB transactions, Worker and JUCE.',
          'No audible listening claim, installed third-party plugin verification, live provider/IAM, deployment, or other-platform proof.',
        ],
      };
      Future<void> record(
        String name, [
        Map<String, dynamic> details = const {},
      ]) async {
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull, reason: name);
        final boundary =
            captureKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await boundary
            .toImage(pixelRatio: 1)
            .timeout(const Duration(seconds: 20));
        final bytes = await image
            .toByteData(format: ui.ImageByteFormat.png)
            .timeout(const Duration(seconds: 20));
        await File('${artifacts.path}/$name.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
        final projects = await ProjectManager.listProjects();
        final caches = <Map<String, dynamic>>[];
        for (final project in projects) {
          final json = await ProjectManager.readProjectJson(project.dir);
          caches.add({
            'local_project_id': json['projectId'],
            'folder': project.dir.path.split('/').last,
            'cloud_account': json['cloudAccountId'],
            'cloud_group': json['cloudGroupId'],
            'cloud_project': json['cloudProjectId'],
            'revision': json['cloudDocumentRevision'],
            'tempo': json['tempoBpm'],
            'family': json['familyId'],
            'forked_from': json['forkedFromProjectId'],
          });
        }
        (report['steps'] as List).add({
          'name': name,
          ...details,
          'local_project_count': projects.length,
          'grouped_cache_count': projects
              .where((p) => p.cloudGroupId != null)
              .length,
          'caches': caches,
        });
        await File('${artifacts.path}/report.json')
            .writeAsString(const JsonEncoder.withIndent('  ').convert(report));
        debugPrint('OWNER_NATIVE_STEP $name');
      }

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 1));
        await JuceAudioEngine.shutdown();
        report['completed'] = report['completed'] == true;
        report['download_outcomes'] = [
          for (final t in transports) ...t.outcomes,
        ];
        report['verified_downloads'] = [
          for (final s in services) ...s.verifiedDownloads,
        ];
        report['external_hosts_rejected'] = offline.rejectedHosts;
        await File('${artifacts.path}/report.json')
            .writeAsString(const JsonEncoder.withIndent('  ').convert(report));
        service.close();
        entitlement.dispose();
        for (final instance in auths) {
          instance.dispose();
        }
        client.close();
        ProjectManager.setRootDirectoryForTesting(null);
        PathProviderPlatform.instance = originalPaths;
        HttpOverrides.global = originalHttp;
      });
      Future<void> waitFor(
        bool Function() ready, {
        String reason = 'UI did not become ready',
        int attempts = 300,
      }) async {
        for (var i = 0; i < attempts; i++) {
          await tester.pump(const Duration(milliseconds: 100))
              .timeout(const Duration(seconds: 20), onTimeout: () {
            throw TimeoutException('Native frame stalled while waiting: $reason');
          });
          if (ready()) {
            return;
          }
        }
        if (captureKey.currentContext != null) {
          await record('failed-wait', {'reason': reason});
        }
        fail(reason);
      }

      // Native mouse hover uses pointer 0. Reserve a separate range for test
      // gestures so real desktop movement cannot collide with synthetic input.
      var nativeGesturePointer = 1000000;
      Future<void> tap(Finder finder) async {
        if (finder.evaluate().isNotEmpty && finder.hitTestable().evaluate().isEmpty) {
          await tester.ensureVisible(finder.first); await tester.pump(const Duration(milliseconds:300));
        }
        await waitFor(
          () => finder.hitTestable().evaluate().isNotEmpty,
          reason: 'UI target did not become interactive (${finder.runtimeType})',
        );
        expect(finder.hitTestable(), findsWidgets);
        // Finder descriptions can traverse elements removed by an asynchronous
        // route change. Logging must not race the actual interaction check.
        debugPrint('OWNER_NATIVE_ACTION ${finder.runtimeType}');
        await tester
            .tap(finder.hitTestable().first, pointer: nativeGesturePointer++)
            .timeout(const Duration(seconds: 20));
        await tester
            .pump(const Duration(milliseconds: 400))
            .timeout(const Duration(seconds: 20));
      }

      Future<void> openProjectSettings() async {
        if (find.byKey(const Key('project_settings_close_button')).evaluate().isEmpty) {
          await tap(_semantic('daw.project_settings'));
        }
        final back = find.byKey(const Key('project_settings_back'));
        if (back.evaluate().isNotEmpty) await tap(back);
      }

      Future<void> openSharedActions() async {
        final actions = find.byKey(const Key('daw_viewer_actions'));
        if (actions.evaluate().isEmpty) {
          await openProjectSettings();
          await tap(find.byKey(const ValueKey('project_settings_sharing')));
        }
        await tap(actions);
      }

      Future<void> mount({bool cloud = true}) async {
        debugPrint('OWNER_NATIVE_MOUNT begin');
        final previousListingReads = service.listingReads;
        final emptyLibrary = (await ProjectManager.listProjects()).isEmpty;
        debugPrint('OWNER_NATIVE_MOUNT library read');
        await tester
            .pumpWidget(const SizedBox.shrink())
            .timeout(const Duration(seconds: 20));
        await tester.pump(const Duration(seconds: 1));
        debugPrint('OWNER_NATIVE_MOUNT previous route removed');
        await tester.pumpWidget(
          RepaintBoundary(
            key: captureKey,
            child: AppGlassQualityScope(
              child: buildIntegrationTestApp(
                authServiceOverride: auth,
                entitlementServiceOverride: entitlement,
                theme: ThemeData(
                  brightness: Brightness.dark,
                  fontFamily: 'Pretendard',
                ),
                home: ProjectsScreen(
                  key: UniqueKey(),
                  hideDemoProjects: true,
                  cloudProjectService: service,
                ),
              ),
            ),
          ),
        ).timeout(const Duration(seconds: 20));
        debugPrint('OWNER_NATIVE_MOUNT Projects created');
        if (_deviceSharing || _qaCorrections) {
          await waitFor(() => find.text('Recent').evaluate().isNotEmpty);
          await tap(find.text('Browse'));
          await waitFor(() => find.byKey(const ValueKey('browse_source_menu')).evaluate().isNotEmpty);
        } else {
          await waitFor(() => find.text('On Device').evaluate().isNotEmpty);
          await tap(find.text('On Device'));
        }
        if (emptyLibrary) {
          // Projects normally reuses a cached library while refreshing. After
          // a test-only root switch, wait until that old library is gone.
          await waitFor(
            () => find
                .byWidgetPredicate(
                  (widget) =>
                      widget is Semantics &&
                      (widget.properties.label ?? '').startsWith(
                        'Open project ',
                      ),
                )
                .evaluate()
                .isEmpty,
            reason: 'Projects still displays the previous test library',
          );
        }
        if (cloud) {
          if ((_deviceSharing || _qaCorrections) && auth.account == 'owner') {
            await tap(find.byKey(const ValueKey('browse_source_menu')));
            await tap(find.byKey(const ValueKey('browse_source_cloudProjects')));
            return;
          }
          await tap(
            find.text(
              _sharingUi && auth.account != 'owner'
                  ? 'Shared with Me'
                  : 'Cloud',
            ),
          );
          await waitFor(
            () =>
                (_sharingUi || service.listingReads > previousListingReads) &&
                _cloudCard.hitTestable().evaluate().isNotEmpty &&
                (_sharingUi ||
                    tester.widget<Semantics>(_cloudCard).properties.enabled ==
                        true),
            reason: 'Fresh cloud listing did not become ready for opening',
          );
          // A card can become hit-testable while its PageView is still moving.
          // Wait for the real tab transition before sending the opening click.
          final expectedPage = _sharingUi && auth.account != 'owner'
              ? 2
              : 1;
          await waitFor(() {
            final page = tester.widget<PageView>(find.byType(PageView));
            return page.controller?.hasClients == true &&
                (page.controller!.page! - expectedPage).abs() < 0.001;
          }, reason: 'Projects tab transition did not finish');
          await tester.pump(const Duration(milliseconds: 300));
        }
      }

      Future<void> readyEditor() async {
        await waitFor(
          () => _editor.evaluate().isNotEmpty,
          reason: 'Cloud open did not navigate to DAW',
        );
        var ready = false;
        for (var i = 0; i < 400; i++) {
          await tester
              .pump(const Duration(milliseconds: 100))
              .timeout(const Duration(seconds: 20));
          if (find.byType(AudioStartupRecoveryCard).evaluate().isNotEmpty) {
            await record('native-startup-failed', {
              'diagnostic':
                  JuceAudioEngine.lastPlaybackStartupResultV2?.diagnosticCode,
            });
            fail('The real native audio engine could not start.');
          }
          final diagnostics = await JuceAudioEngine.getEngineDiagnostics()
              .timeout(const Duration(seconds: 10));
          if (diagnostics.clipCount > 0 && diagnostics.sampleRate > 0) {
            ready = true;
            break;
          }
        }
        expect(
          ready,
          true,
          reason: 'Native engine did not load the downloaded audio',
        );
        await tester.pump(const Duration(milliseconds: 800));
      }

      Future<void> back() async {
        final closeSettings = find.byKey(const Key('project_settings_close_button'));
        if (closeSettings.evaluate().isNotEmpty) await tap(closeSettings);
        await tap(find.byKey(const ValueKey('audio_editor_back_button')));
        await waitFor(
          () => _editor.evaluate().isEmpty,
          reason: 'Editor did not return to Projects',
        );
        await tester.pump(const Duration(milliseconds: 800));
        // Wait for native teardown as well as route removal. Repeated playback
        // and return caught a CoreAudio/callback-lock inversion during shutdown.
        final shutdown = Stopwatch()..start();
        await JuceAudioEngine.shutdown().timeout(const Duration(seconds: 20));
        final shutdowns = report.putIfAbsent(
          'native_shutdowns',
          () => <Map<String, dynamic>>[],
        ) as List;
        shutdowns.add({
          'completed': true,
          'milliseconds': shutdown.elapsedMilliseconds,
        });
      }

      Future<Directory> cache() async => (await ProjectManager.listProjects())
          .singleWhere(
            (p) =>
                p.cloudGroupId == 'cp-1' &&
                (!_editorPublication || p.cloudAccountId == auth.account),
          )
          .dir;
      Future<Map<String, dynamic>> cachedJson() async =>
          ProjectManager.readProjectJson(await cache());
      var operation = 0;
      Future<int> publish(File file) async {
        await control('publish', {
          'bundle_path': file.path,
          'operation_id': 'native-${++operation}',
        });
        return ((await state())['cloud_projects'] as List)
                .single['document_revision']
            as int;
      }

      Map<String, dynamic>? nativeTemplate;
      Future<File> bundle(
        String label, {
        bool plugin = false,
        bool builtInEffect = false,
        bool compatible = false,
        bool stale = false,
        bool missingMidiRender = false,
        double frequency = 220,
      }) => createCloudBundle(
        bundles,
        label: label,
        plugin: plugin,
        builtInEffect: builtInEffect,
        compatible: compatible,
        stale: stale,
        missingMidiRender: missingMidiRender,
        duration: const Duration(seconds: 3),
        frequencyHz: frequency,
        amplitude: 0.02,
        projectTemplate: nativeTemplate,
      );
      Future<void> resetLibrary() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 1));
        await JuceAudioEngine.shutdown();
        // Previous editor/version-store work may still settle asynchronously.
        // Give each independent case its own root rather than deleting a root
        // that an outgoing operation could still be finishing against.
        library = Directory(
          '${workspace.path}/projects-${++libraryGeneration}',
        );
        await library.create();
        ProjectManager.setRootDirectoryForTesting(library);
        ProjectManager.cloudProjectSyncInFlight.value = const {};
        entitlement.enforce = false;
      }

      Future<void> openCloud() async {
        await tap(_cloudCard);
        await readyEditor();
      }

      var edits = 0;
      Future<void> editTempo({int bpm = 126}) async {
        final text = '$bpm';
        final edit = ++edits;
        await tap(_semantic('daw.tempo_settings'));
        await tap(find.byIcon(Icons.dialpad_rounded));
        final field = find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextField),
        );
        await tap(field);
        // macOS test launches may not acquire the OS IME. Deliver a keyboard
        // edit through EditableText's public user-input boundary; the real
        // field, validation, Apply action and project mutation still run.
        tester
            .state<EditableTextState>(
              find.descendant(of: field, matching: find.byType(EditableText)),
            )
            .userUpdateTextEditingValue(
              TextEditingValue(
                text: text,
                selection: TextSelection.collapsed(offset: text.length),
              ),
              SelectionChangedCause.keyboard,
            );
        await tester.pump();
        expect(tester.widget<TextField>(field).controller!.text, text);
        await record('tempo-numeric-entry-$edit');
        expect(tester.widget<TextField>(field).controller!.text, text);
        await tap(find.text('Apply'));
        await record('tempo-applied-$edit');
        expect(
          tester
              .widget<CupertinoPicker>(find.byType(CupertinoPicker).first)
              .scrollController!
              .selectedItem,
          999 - bpm,
          reason: 'Numeric tempo entry must update the visible picker',
        );
        await tap(_semantic('daw.tempo_settings'));
        await tester.pump(const Duration(milliseconds: 500));
      }

      Future<void> assertIdentity(
        Map<String, dynamic> json,
        int revision,
      ) async {
        expect(json['cloudAccountId'], 'owner');
        expect(json['cloudGroupId'], 'cp-1');
        expect(json['cloudProjectId'], 'cp-1');
        expect(json['cloudDocumentRevision'], revision);
      }

      Future<void> playback(String step) async {
        await JuceAudioEngine.setMasterMeterEnabled(true);
        final start = await JuceAudioEngine.getTransportSeconds();
        final before = await JuceAudioEngine.getEngineDiagnostics();
        debugPrint('OWNER_NATIVE_PLAYBACK_START ${jsonEncode({'step': step, 'seconds': start, 'rows': before.rowCount, 'clips': before.clipCount})}');
        await tap(_semantic('daw.transport.play_pause'));
        var peak = 0.0;
        var end = start;
        var after = before;
        // Widget pumps do not guarantee an equal amount of native audio time.
        // Wait for measured JUCE activity, with a bounded real-time deadline.
        final deadline = Stopwatch()..start();
        while (deadline.elapsed < const Duration(seconds: 3)) {
          await tester.pump(const Duration(milliseconds: 100));
          for (final meter in await JuceAudioEngine.getMasterMeterValues()) {
            if (meter.isFinite) peak = math.max(peak, meter.abs());
          }
          end = await JuceAudioEngine.getTransportSeconds();
          after = await JuceAudioEngine.getEngineDiagnostics();
          if (end - start >= 0.25 &&
              after.realtimeCallbackCount > before.realtimeCallbackCount &&
              peak > 0.0001) {
            break;
          }
        }
        debugPrint('OWNER_NATIVE_PLAYBACK_RESULT ${jsonEncode({'step': step, 'seconds': end, 'elapsed_ms': deadline.elapsedMilliseconds, 'peak': peak, 'rows': after.rowCount, 'clips': after.clipCount, 'callbacks': after.realtimeCallbackCount - before.realtimeCallbackCount})}');
        expect(end - start, greaterThanOrEqualTo(0.25));
        expect(
          after.realtimeCallbackCount,
          greaterThan(before.realtimeCallbackCount),
        );
        expect(peak, greaterThan(0.0001));
        await tap(_semantic('daw.transport.play_pause'));
        final paused = await JuceAudioEngine.getTransportSeconds();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          await JuceAudioEngine.getTransportSeconds(),
          closeTo(paused, 0.05),
        );
        await record(step, {
          'transport_delta': end - start,
          'peak': peak,
          'callback_delta':
              after.realtimeCallbackCount - before.realtimeCallbackCount,
          'sample_rate': after.sampleRate,
        });
      }

      Future<Directory> frozen(Directory original) async {
        final originalJson = await ProjectManager.readProjectJson(original);
        final dir = await ProjectManager.createNewProjectDir(
          name: 'Owner Original Frozen mix',
        );
        final fork = await ProjectManager.readProjectJson(dir);
        ProjectManager.applyFrozenMixFamily(
          originalJson: originalJson,
          forkJson: fork,
        );
        await ProjectManager.writeProjectJson(original, originalJson);
        await ProjectManager.writeProjectJson(dir, fork);
        return dir;
      }

      Future<Map<String, Object>> inventory(Directory directory) async => {
        await for (final entity in directory.list(
          recursive: true,
          followLinks: false,
        ))
          entity.path.substring(directory.path.length): {
            'modified_us':
                (await entity.stat()).modified.microsecondsSinceEpoch,
            'sha256': entity is File
                ? sha256.convert(await entity.readAsBytes()).toString()
                : 'directory',
          },
      };
      if (_qaCorrections) {
        report['journey'] = 'legacy and local Share entry → Viewer row FX layout → library scrolling';
        await CloudSyncPreferences.saveMode(CloudSyncMode.manual);
        nativeTemplate = {
          'tracks': [<String, dynamic>{}],
          'master': <String, dynamic>{},
          'rowEffects': [
            {'row': 0, 'effects': [
              {'effectId': 'Distortion', 'displayName': 'Distortion',
               'pluginOrigin': 'builtin', 'bypassed': false,
               'params': {'drive': 57.0}},
            ]},
          ],
        };
        final initial = await bundle('QA legacy Original');
        // Reproduce an existing legacy source: no group or member_kind. All
        // grouping, publication and invitations below use production UI/APIs.
        await control('existing-original', {'bundle_path': initial.path});
        final legacy = await ProjectBundleImport.importMixroomBundle(
          bundleFile: initial, audioStrategy: ImportAudioStrategy.keepAsBundled);
        final legacyJson = await ProjectManager.readProjectJson(legacy);
        legacyJson['cloudProjectId'] = 'cp-1';
        legacyJson['cloudDocumentRevision'] = 4;
        legacyJson['cloudChangeFingerprint'] = ProjectCompatibilityService.cloudChangeFingerprint(legacyJson);
        await ProjectManager.writeProjectJson(legacy, legacyJson);
        Future<void> localOpen(Directory directory) async {
          await mount(cloud: false);
          final id = (await ProjectManager.readProjectJson(directory))['projectId'];
          await tap(_semantic('device_project_$id'));
          await readyEditor();
        }
        Future<void> shareFromDaw() async {
          await tap(_semantic('daw.export'));
          await tap(find.byKey(const Key('daw_owner_share')));
          // The modal is present before asynchronous preparation/resolution.
          expect(find.byType(Dialog), findsWidgets);
          await waitFor(() => find.byKey(const ValueKey('cloud_share_recipient')).evaluate().isNotEmpty ||
            find.text('Project sharing is unavailable. Please retry.').evaluate().isNotEmpty,
            attempts: 600, reason: 'Share did not reach access management');
          expect(find.byKey(const ValueKey('cloud_share_recipient')), findsOneWidget,
            reason: 'Share failed; safe transport outcomes: ${transport.outcomes}');
          expect(find.byKey(const ValueKey('cloud_prepare_publish')), findsNothing);
        }
        int initializations() => transport.outcomes.where((row) => row['method'] == 'POST' &&
          '${row['path']}'.endsWith('/upload-sessions')).length;
        await localOpen(legacy);
        await shareFromDaw();
        expect((await state())['cloud_projects'].single['document_revision'], 5);
        expect(initializations(), 1);
        await record('qa-legacy-owner-share-prepared');
        final field = find.byKey(const ValueKey('cloud_share_recipient'));
        tester.state<EditableTextState>(find.descendant(of: field, matching: find.byType(EditableText)))
          .userUpdateTextEditingValue(const TextEditingValue(text: '@recipient'), SelectionChangedCause.keyboard);
        await tester.pump();
        await tap(find.byKey(const ValueKey('cloud_share_send')));
        await waitFor(() => find.text('View access granted.').evaluate().isNotEmpty);
        await tap(find.byKey(const ValueKey('cloud_share_close')));
        await shareFromDaw();
        expect(initializations(), 1, reason: 'Already published Share must not republish');
        await record('qa-existing-share-no-publication');
        await tap(find.byKey(const ValueKey('cloud_share_close')));
        await back();
        final fresh = await ProjectBundleImport.importMixroomBundle(
          bundleFile: await bundle('QA device-only Original'), audioStrategy: ImportAudioStrategy.keepAsBundled);
        final freshId = (await ProjectManager.readProjectJson(fresh))['projectId'];
        await localOpen(fresh);
        await shareFromDaw();
        final freshJson = await ProjectManager.readProjectJson(fresh);
        expect(freshJson['projectId'], freshId);
        expect(freshJson['cloudDocumentRevision'], 1);
        expect(initializations(), 2);
        await record('qa-device-only-share-prepared');
        await tap(find.byKey(const ValueKey('cloud_share_close')));
        await back();
        // A real native-GPU list with enough rows to exercise clipped scroll
        // boundaries. These are ordinary local projects, not seeded grants.
        for (var i = 0; i < 12; i++) {
          await ProjectManager.createNewProjectDir(name: 'QA scrolling project ${i + 1}');
        }
        await mount(cloud: false);
        await record('qa-library-scroll-top');
        final list = find.byType(ListView).hitTestable().first;
        await tester.drag(list, const Offset(0, -280), pointer: nativeGesturePointer++);
        await tester.pump(const Duration(milliseconds: 600));
        await record('qa-library-scroll-middle');
        // Constrain the production library so its two real cloud groups scroll
        // beneath quota/sync controls, matching the reported clipping boundary.
        await tester.binding.setSurfaceSize(const Size(900, 500));
        try {
          await tester.pump(const Duration(milliseconds: 400));
          await tap(find.byKey(const ValueKey('browse_source_menu')));
          await tap(find.byKey(const ValueKey('browse_source_cloudProjects')));
          await waitFor(() => find.byKey(const ValueKey('cloud_group_cp-1')).evaluate().isNotEmpty);
          await record('qa-cloud-library-scroll-top');
          await tester.drag(find.byType(ListView).hitTestable().first,
            const Offset(0, -150), pointer: nativeGesturePointer++);
          await tester.pump(const Duration(milliseconds: 600));
          await record('qa-cloud-library-scroll-middle');
        } finally {
          await tester.binding.setSurfaceSize(null);
          await tester.pump(const Duration(milliseconds: 400));
        }
        auth = _Auth((config['bearers'] as Map)['recipient'] as String, account: 'recipient');
        auths.add(auth);
        await mount(cloud: false);
        await tap(find.text('Shared with Me'));
        await waitFor(() => find.byKey(const ValueKey('cloud_group_cp-1')).hitTestable().evaluate().isNotEmpty);
        await tap(find.byKey(const ValueKey('cloud_group_cp-1')));
        await readyEditor();
        final viewer = (await ProjectManager.listProjects()).singleWhere((row) =>
          SharedCloudCachePaths.isManaged(row.dir) && row.cloudAccountId == 'recipient').dir;
        final before = await inventory(viewer);
        await playback('qa-viewer-native-playback');
        await tap(find.text('Track').hitTestable());
        final timeline = tester.widget<AudioCanvasTimeline>(find.byType(AudioCanvasTimeline));
        timeline.controller!.ensureRowExpanded(0, tab: 1);
        await tester.pump(const Duration(milliseconds: 600));
        await record('qa-viewer-row-effects-chain');
        await tap(find.text('Distortion').hitTestable().first);
        await waitFor(() => find.text('Drive').evaluate().isNotEmpty,
          reason: 'Viewer effect parameters did not load in the inspector');
        expect(find.text('Drive'), findsWidgets);
        expect(find.byKey(const Key('daw_view_only_banner')), findsOneWidget);
        expect(find.descendant(of: find.byType(RowEffectsPanel), matching: find.byType(Slider)), findsNothing);
        await record('qa-viewer-row-effects-parameters');
        await back();
        expect(await inventory(viewer), before);
        await record('qa-viewer-source-unchanged', {'source_unchanged': true, 'initialization_count': initializations()});
        report['completed'] = true;
        return;
      }
      if (_familySharing) {
        report['journey'] = 'whole family preparation → verified members → Editor Frozen creation/rename/publication → surviving deletion';
        await CloudSyncPreferences.saveMode(CloudSyncMode.manual);
        final restartFile = File('${workspace.path}/frozen-recovery-restart.json');
        final restart = _frozenRecoveryCorrections && await restartFile.exists()
            ? jsonDecode(await restartFile.readAsString()) as Map<String, dynamic> : null;
        if (restart == null) expect((await state())['cloud_projects'], isEmpty);
        await mount(cloud: false);
        final ownerOriginal = restart == null
            ? await ProjectBundleImport.importMixroomBundle(bundleFile: await bundle('family-original', builtInEffect: true, compatible: true),
                audioStrategy: ImportAudioStrategy.keepAsBundled)
            : Directory(restart['original_directory']);
        final ownerJson = await ProjectManager.readProjectJson(ownerOriginal);
        final ownerId = ownerJson['projectId'] as String;
        final groupId = personalCloudProjectId('owner', ownerId);
        var ownerFrozen = restart == null ? await saveIndependentDawProjectCopy(source: ownerOriginal,
            access: DawProjectAccessPolicy.local(), maxProjects: 99, useCompatibleAudio: true)
            : Directory(restart['frozen_directory']);
        final frozenJson = await ProjectManager.readProjectJson(ownerFrozen);
        if (restart == null) {
          ProjectManager.applyFrozenMixFamily(originalJson: ownerJson, forkJson: frozenJson);
          await ProjectManager.writeProjectJson(ownerOriginal, ownerJson);
          await ProjectManager.writeProjectJson(ownerFrozen, frozenJson);
        }
        final frozenId = frozenCloudProjectId('owner', groupId, 'owner', frozenJson['projectId']);
        void account(String id) { auth = _Auth((config['bearers'] as Map)[id] as String, account: id); auths.add(auth); }
        Future<Map<String, dynamic>> remote(String id) async => Map<String, dynamic>.from(
            ((await state())['cloud_projects'] as List).singleWhere((row) => row['project_id'] == id));
        Future<Directory> memberCache(String id, String user) async => (await ProjectManager.listProjects())
            .singleWhere((row) => row.cloudProjectId == id && row.cloudAccountId == user && SharedCloudCachePaths.isManaged(row.dir)).dir;
        Future<void> localOpen(Directory directory) async {
          await mount(cloud: false);
          final json = await ProjectManager.readProjectJson(directory);
          final card = _semantic('device_project_${json['projectId']}');
          final member = find.byKey(ValueKey('device_member_${json['projectId']}'));
          await waitFor(() => find.byType(ProjectsScreen).evaluate().isNotEmpty);
          if (card.hitTestable().evaluate().isNotEmpty) {
            await tap(card);
          } else {
            final familyCards = find.byWidgetPredicate((widget) => widget is Semantics &&
                (widget.properties.identifier ?? '').startsWith('device_project_')).evaluate().toList();
            for (final element in familyCards) {
              final familyCard = find.byWidget(element.widget);
              if (find.descendant(of: familyCard, matching: find.byIcon(Icons.expand_more_rounded)).evaluate().isNotEmpty) {
                await tap(familyCard);
                if (member.hitTestable().evaluate().isNotEmpty) break;
              }
            }
          }
          await waitFor(() => _editor.evaluate().isNotEmpty || member.hitTestable().evaluate().isNotEmpty);
          if (_editor.evaluate().isEmpty) {
            await tap(member);
          }
          await waitFor(() => _editor.evaluate().isNotEmpty || find.text('Project versions differ').evaluate().isNotEmpty);
          if (find.text('Project versions differ').evaluate().isNotEmpty) {
            await record('family-retained-draft-choice');
            await tap(find.text('Keep this device'));
          }
          await readyEditor();
        }
        Future<void> cloudMember(String id, {String? ownerConflictChoice}) async {
          await mount(cloud: false);
          if (auth.account == 'owner') {
            await tap(find.byKey(const ValueKey('browse_source_menu')));
            await tap(find.byKey(const ValueKey('browse_source_cloudProjects')));
          } else { await tap(find.text('Shared with Me')); }
          final expand = find.byKey(ValueKey('cloud_group_expand_$groupId'));
          await waitFor(() => expand.hitTestable().evaluate().isNotEmpty);
          await tap(expand);
          final member = find.byKey(ValueKey('shared_project_$id'));
          await waitFor(() => member.hitTestable().evaluate().isNotEmpty);
          await tap(member);
          if (ownerConflictChoice != null) {
            await waitFor(() => find.byType(AudioEditorScreen).evaluate().isNotEmpty ||
              find.text('Project versions differ').evaluate().isNotEmpty);
            if (find.text('Project versions differ').evaluate().isNotEmpty) {
              await tap(find.text(ownerConflictChoice));
            }
          }
          await readyEditor();
        }
        Future<void> panel() async {
          account('owner'); await mount();
          await waitFor(() => find.byKey(ValueKey('cloud_group_$groupId')).evaluate().isNotEmpty);
          await tap(find.byKey(ValueKey('cloud_group_menu_$groupId')));
          await tap(find.text('Share project'));
          await waitFor(() => find.byKey(const ValueKey('cloud_share_recipient')).evaluate().isNotEmpty ||
              find.text('Manage access').evaluate().isNotEmpty);
          if (find.text('Manage access').evaluate().isNotEmpty) await tap(find.text('Manage access'));
          await waitFor(() => find.byKey(const ValueKey('cloud_share_recipient')).evaluate().isNotEmpty);
        }
        Future<void> invite(String id, {bool edit = false}) async {
          final field = find.byKey(const ValueKey('cloud_share_recipient'));
          tester.state<EditableTextState>(find.descendant(of: field, matching: find.byType(EditableText)))
              .userUpdateTextEditingValue(TextEditingValue(text: '@$id'), SelectionChangedCause.keyboard);
          await tester.pump();
          await tap(find.byKey(const ValueKey('cloud_share_role')));
          await tap(find.byKey(ValueKey(edit ? 'cloud_share_role_editor' : 'cloud_share_role_viewer')));
          await tap(find.byKey(const ValueKey('cloud_share_send')));
          await waitFor(() => find.text(edit ? 'Edit access granted.' : 'View access granted.').evaluate().isNotEmpty);
        }
        Future<void> closePanel() async => tap(find.byKey(const ValueKey('cloud_share_close')));
        Future<void> action(String name) async { await openSharedActions(); await tap(find.text(name)); }
        Future<void> rename(String name) async {
          await openProjectSettings();
          final field = find.byKey(const Key('project_settings_name_field'));
          await waitFor(() => field.evaluate().isNotEmpty);
          final edit = find.descendant(of: field, matching: find.byType(EditableText));
          tester.state<EditableTextState>(edit).userUpdateTextEditingValue(TextEditingValue(text: name), SelectionChangedCause.keyboard);
          await tester.pump();
          tester.widget<EditableText>(edit).onSubmitted?.call(name);
          await tester.pump(const Duration(milliseconds: 500));
          await tap(find.byKey(const Key('project_settings_close_button')));
        }
        if (restart == null) {
        await localOpen(ownerOriginal); await playback('family-owner-native-playback');
        await control('fail-member-publication');
        await tap(_semantic('daw.export')); await tap(find.byKey(const Key('daw_owner_share')));
        await waitFor(() => find.byKey(const ValueKey('cloud_preparation_error')).evaluate().isNotEmpty, attempts: 600);
        expect((await state())['cloud_facts']['group']['remaining_frozen'], [frozenId]);
        expect((await state())['cloud_facts']['active_grants'], 0);
        await record('family-partial-preparation-owner-only');
        await control('restore-member-publication');
        await tap(find.byKey(const ValueKey('cloud_prepare_publish')));
        await waitFor(() => find.byKey(const ValueKey('cloud_share_recipient')).evaluate().isNotEmpty, attempts: 600);
        expect((await state())['cloud_facts']['group']['published_member_count'], 2);
        expect((await state())['cloud_facts']['owner_quota']['project_count'], 1);
        expect((await state())['cloud_facts']['owner_quota']['reserved_bytes'], 0);
        expect((await ProjectManager.readProjectJson(ownerOriginal))['projectId'], ownerId);
        await invite('recipient'); await invite('editor', edit: true);
        if (_sharingCorrections) {
          await record('ui-owner-share-people-links');
          await tap(find.byKey(const ValueKey('cloud_share_role')));
          await record('ui-invitation-role-menu');
          await tester.tapAt(const Offset(1, 1), pointer: nativeGesturePointer++); await tester.pump(const Duration(milliseconds: 500));
          await tap(find.byKey(const ValueKey('cloud_person_menu_editor')));
          await record('ui-people-role-menu');
          await tap(find.byKey(const ValueKey('cloud_change_viewer_editor')));
          await record('ui-role-change-confirmation');
          await tap(find.text('Cancel'));
          await tap(find.byKey(const Key('cloud_review_requests')));
          await record('ui-review-requests-empty');
          await tap(find.byKey(const Key('cloud_access_panel_close')));
        }
        await closePanel(); await back();
        }
        if (_sharingCorrections && !_frozenRecoveryCorrections) {
          final writesBefore = transport.outcomes.where((row) => row['method'] == 'POST' &&
              '${row['path']}'.endsWith('/upload-sessions')).length;
          await panel();
          expect(find.byKey(const ValueKey('cloud_prepare_publish')), findsNothing);
          expect(transport.outcomes.where((row) => row['method'] == 'POST' &&
              '${row['path']}'.endsWith('/upload-sessions')).length, writesBefore);
          await record('acceptance-owner-clean-share-no-publication');
          await closePanel();
        }
        if (_frozenRecoveryCorrections) {
          report['journey'] = 'committed Owner/Editor Frozen recovery → link-only exact-member Recent reopening';
          List<Map<String, Object>> writes() => transport.outcomes.where((row) =>
              row['method'] == 'PUT' || row['method'] == 'POST' &&
              '${row['path']}'.contains('/upload-sessions')).toList();
          Future<Map<String, dynamic>> interruptedCreation(String caller, Directory source) async {
            File? journal;
            Map<String, dynamic>? intent;
            transport.afterCompletion = () async {
              final accountRoot = Directory('${library.path}/.cloud-publications/${sha256.convert(utf8.encode(caller))}');
              await for (final entry in accountRoot.list(recursive: true, followLinks: false)) {
                if (entry is! File || !entry.path.endsWith('/intent.json')) continue;
                final data = jsonDecode(await entry.readAsString()) as Map<String, dynamic>;
                if (data['source_mode'] != 'create_member' || data['source_project_id'] != groupId) continue;
                expect(journal, isNull, reason: 'Ambiguous test-owned Frozen intent');
                journal = entry; intent = data;
              }
              expect(journal, isNotNull);
              final candidate = Directory(intent!['directory']);
              final json = await ProjectManager.readProjectJson(candidate);
              json['projectId'] = 'test-interrupted-acknowledgement';
              await ProjectManager.writeProjectJson(candidate, json);
            };
            if (caller == 'owner') {
              await openProjectSettings();
              await tap(find.byKey(const ValueKey('project_settings_sharing')));
              await tap(find.byKey(const Key('daw_create_shared_frozen')));
            } else { await action('Create Frozen mix in shared project'); }
            await waitFor(() => journal != null && jsonDecode(journal!.readAsStringSync())['receipt'] != null,
                attempts: 600, reason: 'Frozen commit did not retain its receipt');
            await tester.pump(const Duration(seconds: 1));
            if (caller == 'owner') await tap(find.byKey(const Key('project_settings_close_button')));
            await record('frozen-$caller-committed-acknowledgement-interrupted');
            await back();
            final saved = jsonDecode(await journal!.readAsString()) as Map<String, dynamic>;
            final candidate = Directory(saved['directory']);
            final current = await ProjectManager.readProjectJson(candidate);
            current['projectId'] = saved['local_project_id'];
            await ProjectManager.writeProjectJson(candidate, current);
            // Replay exactly the incomplete safe receipt written before F01.
            (saved['receipt'] as Map).remove('member_kind');
            (saved['receipt'] as Map).remove('source_project_id');
            (saved['receipt']['cloud_project'] as Map).remove('source_project_id');
            await journal!.writeAsString(jsonEncode(saved), flush: true);
            return {'journal': journal!.path, 'project_id': saved['project_id'],
              'candidate': candidate.path, 'source': source.path,
              'completed_receipts': (await state())['cloud_facts']['completed_receipts']};
          }
          if (restart == null) {
            await localOpen(ownerOriginal);
            final retained = await interruptedCreation('owner', ownerOriginal);
            await restartFile.writeAsString(jsonEncode({...retained,
              'original_directory': ownerOriginal.path, 'frozen_directory': ownerFrozen.path}), flush: true);
            report['restart_requested'] = true;
            await record('frozen-owner-real-process-restart-requested');
            return;
          }
          await localOpen(ownerOriginal);
          await openProjectSettings();
          await tap(find.byKey(const ValueKey('project_settings_sharing')));
          await waitFor(() => find.byKey(const Key('daw_retry_shared_frozen')).evaluate().isNotEmpty);
          await record('frozen-owner-retry-action-after-process-restart');
          // Let ordinary Owner startup persistence settle before attributing
          // any file change specifically to the recovery action.
          await tester.pump(const Duration(seconds: 3));
          final ownerSource = await inventory(ownerOriginal);
          await control('disable-publication');
          await tap(find.byKey(const Key('daw_retry_shared_frozen')));
          await waitFor(() => !File(restart['journal']).existsSync(), attempts: 600);
          expect(writes(), isEmpty, reason: 'Completed recovery must issue no initialization, PUT or completion');
          expect((await state())['cloud_facts']['completed_receipts'], restart['completed_receipts']);
          expect(await inventory(ownerOriginal), ownerSource);
          await File('${artifacts.path}/frozen-owner-source-comparison.json').writeAsString(jsonEncode({
            'before': ownerSource, 'after': await inventory(ownerOriginal), 'unchanged': true}));
          expect(await File(restart['journal']).exists(), false);
          await waitFor(() => find.byType(AudioEditorScreen).evaluate().length == 1,
              reason: 'Recovery editor handoff did not finish');
          if (tester.widget<AudioEditorScreen>(find.byType(AudioEditorScreen)).projectDir.path == ownerOriginal.path) {
            // Recovery deliberately keeps a dirty source open. Normal Back is
            // a separate local-save action, outside the recovery comparison.
            await record('frozen-recovered-with-source-work-kept-open');
            await tap(find.byKey(const Key('project_settings_close_button'))); await back();
            final recovered = (await ProjectManager.listProjects()).singleWhere((row) => row.cloudProjectId == restart['project_id']).dir;
            await localOpen(recovered);
          } else { await readyEditor(); }
          await playback('frozen-owner-recovered-native-playback'); await back();
          await control('enable-publication');
          account('editor'); await cloudMember(groupId);
          final editorSource = await memberCache(groupId, 'editor');
          final retained = await interruptedCreation('editor', editorSource);
          final ownerAuth = _Auth((config['bearers'] as Map)['owner'] as String, account: 'owner'); auths.add(ownerAuth);
          final management = CloudDownloadOperation(ownerAuth);
          try {
            final descriptor = CloudProjectAccessItem.fromJson(await remote(groupId));
            final people = await service.listProjectAccess(operation: management, project: descriptor);
            await service.changeProjectRole(operation: management, project: descriptor,
                grant: people.grants.singleWhere((row) => row.recipient.userId == 'editor'),
                role: 'viewer', operationId: 'frozen-recovery-downgrade');
          } finally { management.dispose(); }
          await control('disable-publication');
          await localOpen(editorSource);
          expect(find.text('View Only'), findsWidgets);
          await openSharedActions();
          await waitFor(() => find.text('Retry Frozen mix recovery').evaluate().isNotEmpty);
          await record('frozen-editor-retry-action-after-downgrade');
          final editorBefore = await inventory(editorSource), beforeWrites = writes().length;
          await tap(find.text('Retry Frozen mix recovery'));
          await waitFor(() => find.byType(AudioEditorScreen).evaluate().length == 1 &&
              tester.widget<AudioEditorScreen>(find.byType(AudioEditorScreen)).projectDir.path != editorSource.path,
              attempts: 1200);
          await readyEditor();
          final editorTarget = tester.widget<AudioEditorScreen>(find.byType(AudioEditorScreen)).projectDir;
          final targetRecord = await SharedCloudCacheStore(library).readFor(editorTarget, 'editor');
          expect(targetRecord.currentRole, 'viewer'); expect(targetRecord.verified.memberKind, 'frozen');
          expect(targetRecord.verified.projectId, retained['project_id']);
          expect(writes().length, beforeWrites);
          expect((await state())['cloud_facts']['completed_receipts'], retained['completed_receipts']);
          expect(await inventory(editorSource), editorBefore);
          await File('${artifacts.path}/frozen-editor-source-comparison.json').writeAsString(jsonEncode({
            'before': editorBefore, 'after': await inventory(editorSource), 'unchanged': true}));
          await playback('frozen-editor-recovered-as-viewer-native-playback'); await back();
          await control('enable-publication');
          // The production Owner panel enables Anyone and removes the direct
          // Viewer grant. No test fixture seeds or revokes this permission.
          await panel();
          await tap(find.byKey(const Key('cloud_general_access')));
          await tap(find.byKey(const Key('cloud_general_access_anyone')));
          await waitFor(() => find.text('Link settings confirmed.').evaluate().isNotEmpty);
          await tap(find.byKey(const Key('cloud_copy_invitation_link')));
          await waitFor(() => find.text('Invitation link copied.').evaluate().isNotEmpty);
          final copied = Uri.parse((await Clipboard.getData(Clipboard.kTextPlain))!.text!);
          await Clipboard.setData(const ClipboardData(text: ''));
          final token = copied.queryParameters['token']!;
          await tap(find.byKey(const Key('cloud_person_menu_recipient')));
          await tap(find.byKey(const Key('cloud_remove_menu_recipient')));
          await tap(find.byKey(const Key('cloud_remove_confirm')));
          await waitFor(() => find.byKey(const Key('cloud_person_menu_recipient')).evaluate().isEmpty);
          await record('family-link-removal-retains-possible-view-access');
          await closePanel();
          account('recipient'); await mount(cloud: false);
          await deliverNativeUrl('mixroom://share/$token');
          await tester.pump(const Duration(milliseconds: 500)); await OpenMixroomService.init(); await readyEditor();
          final linkOriginal = await memberCache(groupId, 'recipient');
          await back();
          final recipientOperation = CloudDownloadOperation(auth);
          try {
            final descriptor = await service.resolveInvitation(operation: recipientOperation,
                groupId: groupId, projectId: frozenId, shareToken: token);
            // Recent records only successful DAW startup; route this exact
            // member through the production Projects destination resolver.
            expect(descriptor.memberKind, 'frozen');
          } finally { recipientOperation.dispose(); }
          await deliverNativeUrl('mixroom://projects/$groupId/members/$frozenId'); await readyEditor();
          final linkedFrozen = await memberCache(frozenId, 'recipient');
          final beforeFiles = await inventory(linkedFrozen);
          await playback('family-link-only-frozen-native-playback'); await back();
          expect(await inventory(linkedFrozen), beforeFiles);
          await File('${artifacts.path}/family-link-viewer-source-comparison.json').writeAsString(jsonEncode({
            'before': beforeFiles, 'after': await inventory(linkedFrozen), 'unchanged': true}));
          final last = (await ProjectRecentHistory(library).list('recipient')).singleWhere((row) => row.groupId == groupId);
          expect(last.cloudProjectId, frozenId);
          // Remove through the actual On Device action, retaining Recent.
          await mount(cloud: false);
          final local = await ProjectManager.readProjectJson(linkedFrozen);
          final card = find.byKey(ValueKey('device_member_${local['projectId']}'));
          final originalCard = _semantic('device_project_${(await ProjectManager.readProjectJson(linkOriginal))['projectId']}');
          if (card.evaluate().isEmpty) await tap(originalCard);
          final menu = find.descendant(of: card, matching: find.byWidgetPredicate((widget) =>
              widget is IconButton && widget.tooltip == 'Project options')).first;
          await tap(menu); await tap(find.text('Remove from Device'));
          await tap(find.text('Delete').hitTestable());
          await waitFor(() => !linkedFrozen.existsSync());
          await tap(find.text('Recent'));
          await tap(find.byKey(ValueKey('recent_project_${last.localProjectId}'))); await readyEditor();
          final reopened = await memberCache(frozenId, 'recipient');
          expect((await ProjectManager.readProjectJson(reopened))['cloudProjectId'], frozenId);
          expect((await ProjectManager.listProjects()).where((row) => row.cloudAccountId == 'recipient' && row.cloudProjectId == frozenId), hasLength(1));
          await record('family-recent-reopens-exact-frozen-after-device-removal'); await back();
          await panel();
          await tap(find.byKey(const Key('cloud_general_access'))); await tap(find.byKey(const Key('cloud_general_access_restricted')));
          await waitFor(() => find.text('Link settings confirmed.').evaluate().isNotEmpty); await closePanel();
          account('recipient');
          final denied = CloudDownloadOperation(auth), objectsBefore = transport.contentRequests;
          try {
            await expectLater(service.resolveInvitation(operation: denied, groupId: groupId, projectId: frozenId, shareToken: token),
                throwsA(isA<CloudSharingException>()));
          } finally { denied.dispose(); }
          expect(transport.contentRequests, objectsBefore);
          account('editor');
          final direct = CloudDownloadOperation(auth);
          try { expect((await service.resolveInvitation(operation: direct, groupId: groupId, projectId: frozenId, shareToken: token)).projectId, frozenId); }
          finally { direct.dispose(); }
          await panel();
          await tap(find.byKey(const Key('cloud_link_reset')));
          await tap(find.byKey(const Key('cloud_link_confirm')));
          await waitFor(() => find.text('Link settings confirmed.').evaluate().isNotEmpty);
          await record('family-reset-preserves-direct-access'); await closePanel();
          account('recipient');
          final resetDenied = CloudDownloadOperation(auth);
          try { await expectLater(service.resolveInvitation(operation: resetDenied, groupId: groupId,
              projectId: frozenId, shareToken: token), throwsA(isA<CloudSharingException>())); }
          finally { resetDenied.dispose(); }
          account('editor'); final resetDirect = CloudDownloadOperation(auth);
          try { expect((await service.resolveInvitation(operation: resetDirect, groupId: groupId,
              projectId: frozenId, shareToken: token)).projectId, frozenId); }
          finally { resetDirect.dispose(); }
          expect(transport.contentRequests, objectsBefore);
          if (_auditCorrections) {
            report['journey'] = 'audit corrections: Frozen recovery/link → Owner Share/sync/conflict → Editor winning-receipt downgrade → orphaned draft recovery';
            account('owner'); await localOpen(ownerFrozen);
            final shareWrites = writes().length;
            await tap(_semantic('daw.export')); await tap(find.byKey(const Key('daw_owner_share')));
            await waitFor(() => find.byKey(const ValueKey('cloud_share_recipient')).evaluate().isNotEmpty ||
              find.text('Manage access').hitTestable().evaluate().isNotEmpty);
            // This recovered source may retain a device draft. Manage its
            // existing publication explicitly without uploading those changes.
            if (find.text('Manage access').hitTestable().evaluate().isNotEmpty) {
              await tap(find.text('Manage access').hitTestable());
            }
            await waitFor(() => find.byKey(const ValueKey('cloud_share_recipient')).evaluate().isNotEmpty);
            expect(writes().length, shareWrites);
            await record('audit-owner-frozen-daw-share-without-publication');
            await closePanel(); await back();
            Future<void> deviceMenu(Directory directory) async {
              await mount(cloud: false);
              final json = await ProjectManager.readProjectJson(directory);
              final member = find.byKey(ValueKey('device_member_${json['projectId']}'));
              Finder host = _semantic('device_project_${json['projectId']}');
              if (host.evaluate().isEmpty) {
                final roots = find.byWidgetPredicate((widget) => widget is Semantics &&
                  (widget.properties.identifier ?? '').startsWith('device_project_')).evaluate().toList();
                for (final element in roots) {
                  final card = find.byWidget(element.widget);
                  final expand = find.descendant(of: card, matching: find.byIcon(Icons.expand_more_rounded));
                  if (expand.evaluate().isNotEmpty) {
                    await tap(expand.first);
                    if (member.hitTestable().evaluate().isNotEmpty) break;
                  }
                }
                host = member;
              }
              await tap(find.descendant(of: host, matching: find.byWidgetPredicate((widget) =>
                widget is IconButton && widget.tooltip == 'Project options')).first);
            }
            final beforeSync = (await remote(frozenId))['document_revision'] as int;
            await deviceMenu(ownerFrozen); await tap(find.text('Sync Now'));
            await waitFor(() => !ProjectManager.cloudProjectSyncInFlight.value.contains(frozenId) &&
              (jsonDecode(File('${ownerFrozen.path}/project.json').readAsStringSync()) as Map)['cloudDocumentRevision'] == beforeSync + 1,
              attempts: 600, reason: 'Owner Frozen Sync Now did not acknowledge');
            await record('audit-owner-frozen-projects-sync');
            await localOpen(ownerFrozen); await editTempo(); await back();
            final dirtyOwner = await ProjectManager.readProjectJson(ownerFrozen);
            expect(dirtyOwner['tempoBpm'], 126);
            // A second device has a separate local binding but uses the real
            // publication service, same base and production transaction.
            final competingRoot = await Directory('${workspace.path}/other-device').create();
            final competing = await ProjectManager.duplicateProject(ownerFrozen, destinationRoot: competingRoot);
            final competingJson = await ProjectManager.readProjectJson(competing);
            competingJson.addAll({'cloudAccountId': 'owner', 'cloudGroupId': groupId,
              'cloudProjectId': frozenId, 'cloudMemberKind': 'frozen', 'mixKind': 'frozen',
              'cloudDocumentRevision': beforeSync + 1, 'name': dirtyOwner['name'], 'tempoBpm': 132});
            await ProjectManager.writeProjectJson(competing, competingJson);
            final competingResult = await OwnerCloudPublication(service).publish(auth: auth, directory: competing, cloudProjectId: frozenId);
            expect(competingResult!.metadataRecovered, true);
            await mount();
            final expand = find.byKey(ValueKey('cloud_group_expand_$groupId')); await tap(expand);
            await tap(find.byKey(ValueKey('shared_project_$frozenId')));
            await waitFor(() => find.text('Project versions differ').evaluate().isNotEmpty);
            await record('audit-owner-family-card-dirty-choice');
            await tap(find.text('Keep both')); await readyEditor();
            expect((await ProjectManager.readProjectJson(ownerFrozen))['tempoBpm'], 132);
            final preserved = (await ProjectManager.listProjects()).where((row) =>
              row.cloudProjectId == null && row.name.contains('Copy')).toList();
            expect(await Future.wait(preserved.map((row) async =>
              (await ProjectManager.readProjectJson(row.dir))['tempoBpm'])), contains(126));
            await record('audit-owner-keep-both-preserves-source-and-copy'); await back();
            await panel(); await invite('recipient'); await closePanel();
            final ownerOperation = CloudDownloadOperation(auth);
            try {
              final descriptor = CloudProjectAccessItem.fromJson(await remote(frozenId));
              final people = await service.listProjectAccess(operation: ownerOperation, project: descriptor);
              await service.changeProjectRole(operation: ownerOperation, project: descriptor,
                grant: people.grants.singleWhere((row) => row.recipient.userId == 'editor'),
                role: 'editor', operationId: 'audit-promote-editor');
            } finally { ownerOperation.dispose(); }
            account('editor'); await cloudMember(frozenId);
            final draft = await memberCache(frozenId, 'editor');
            final baseline = await SharedCloudCacheStore(library).readFor(draft, 'editor');
            expect(baseline.isEditor, true);
            await editTempo();
            final completed = Completer<void>(), release = Completer<void>();
            transport.afterCompletion = () async { completed.complete(); await release.future; };
            await action('Save to cloud'); await waitFor(() => completed.isCompleted, attempts: 600);
            await editTempo(bpm: 128);
            final management = CloudDownloadOperation(ownerAuth);
            try {
              final descriptor = CloudProjectAccessItem.fromJson(await remote(frozenId));
              final people = await service.listProjectAccess(operation: management, project: descriptor);
              await service.changeProjectRole(operation: management, project: descriptor,
                grant: people.grants.singleWhere((row) => row.recipient.userId == 'editor'),
                role: 'viewer', operationId: 'audit-winning-receipt-downgrade');
            } finally { management.dispose(); }
            await action('Refresh access');
            release.complete();
            await waitFor(() => !ProjectManager.cloudProjectSyncInFlight.value.contains(frozenId), attempts: 600);
            bool recoveryReady() => tester.widget<SharedProjectActionsMenu>(
                find.byType(SharedProjectActionsMenu)).actions.any((a) => a.value == 'recover-cloud' && a.enabled);
            await waitFor(() =>
              (jsonDecode(File('${draft.path}/project.json').readAsStringSync()) as Map)['cloudDocumentRevision'] == baseline.verified.revision + 1 ||
              recoveryReady(), attempts: 600, reason: 'Committed result did not become acknowledged or recoverable');
            if (recoveryReady()) await action('Recover cloud save');
            await waitFor(() =>
              (jsonDecode(File('${draft.path}/project.json').readAsStringSync()) as Map)['cloudDocumentRevision'] == baseline.verified.revision + 1 &&
              !ProjectManager.cloudProjectSyncInFlight.value.contains(frozenId), attempts: 600,
              reason: 'Historical receipt recovery did not advance the accepted base');
            final current = await SharedCloudCacheStore(library).readFor(draft, 'editor');
            expect(current.currentRole, 'viewer');
            expect(current.verified.revision, baseline.verified.revision + 1);
            expect(await SharedCloudDraftRecovery.latest(current), isNotNull);
            await playback('audit-reduced-draft-native-playback'); await back();
            await deviceMenu(draft); await tap(find.text('Remove from Device'));
            await tap(find.text('Delete').hitTestable()); await waitFor(() => !draft.existsSync());
            await waitFor(() => find.text('Recover device drafts').evaluate().isNotEmpty);
            await tap(find.text('Recover device drafts'));
            await waitFor(() => find.byType(CloudProjectNoticeDialog).evaluate().isNotEmpty);
            await record('audit-orphaned-private-draft-picker');
            await tap(find.descendant(of: find.byType(CloudProjectNoticeDialog), matching: find.byType(AccountGlassAction)).first);
            await readyEditor();
            final recovered = tester.widget<AudioEditorScreen>(find.byType(AudioEditorScreen)).projectDir;
            expect((await ProjectManager.readProjectJson(recovered))['tempoBpm'], 128);
            expect((await ProjectManager.readProjectJson(recovered))['cloudGroupId'], isNull);
            expect(find.byKey(const Key('daw_view_only_banner')), findsNothing);
            await playback('audit-independent-private-recovery-playback'); await back();
            account('recipient'); await cloudMember(frozenId);
            expect((await ProjectManager.readProjectJson(await memberCache(frozenId, 'recipient')))['tempoBpm'], 126);
            await playback('audit-viewer-editor-publication-delivery'); await back();
            account('owner'); await cloudMember(frozenId, ownerConflictChoice: 'Take the cloud version');
            expect((await ProjectManager.readProjectJson(ownerFrozen))['tempoBpm'], 126);
            await record('audit-owner-viewer-winning-revision-delivery'); await back();
          }
          report['completed'] = true;
          await record('complete', {'real_process_restart': true, 'no_republication': true, 'exact_recent_member': true});
          return;
        }
        account('recipient'); await cloudMember(frozenId);
        final viewerFrozen = await memberCache(frozenId, 'recipient');
        expect((await ProjectManager.listProjects()).where((row) => row.cloudAccountId == 'recipient'), hasLength(1));
        final viewerBefore = await inventory(viewerFrozen);
        await playback('family-frozen-only-viewer-playback'); await back();
        await localOpen(viewerFrozen); expect(find.byKey(const Key('daw_view_only_banner')), findsOneWidget);
        if (_sharingCorrections) {
          await openSharedActions();
          await record('ui-viewer-actions');
          await tap(find.text('Request Edit Access'));
          await record('ui-viewer-project-access');
          await tap(find.byKey(const Key('cloud_access_panel_close')));
        }
        final originalPicker = FilePicker.platform;
        final familyPicker = _IsolatedSavePicker('${workspace.path}/downloads');
        FilePicker.platform = familyPicker; addTearDown(() => FilePicker.platform = originalPicker);
        await action('Export project');
        await waitFor(() => familyPicker.outputs.any((path) => path.endsWith('.mixroom') && File(path).existsSync()));
        final exportedBundle = File(familyPicker.outputs.firstWhere((path) => path.endsWith('.mixroom')));
        final exportedArchive = ZipDecoder().decodeBytes(await exportedBundle.readAsBytes());
        final exportedProject = jsonDecode(utf8.decode(exportedArchive.files.singleWhere((entry) => entry.name == 'project.json').content as List<int>)) as Map;
        expect(exportedProject.keys.any((key) => '$key'.startsWith('cloud')), false);
        expect(exportedProject.containsKey('familyId'), false);
        await action('Export audio');
        if (_sharingCorrections) {
          await waitFor(() => find.text('Start export').hitTestable().evaluate().isNotEmpty);
          await record('ui-viewer-audio-export');
        }
        await tap(find.text('Start export'));
        await waitFor(() => familyPicker.outputs.any((path) => path.endsWith('.wav') && File(path).existsSync()), attempts: 600);
        await back();
        expect(await inventory(viewerFrozen), viewerBefore);
        await File('${artifacts.path}/family-viewer-source-comparison.json').writeAsString(jsonEncode({
          'before': viewerBefore, 'after': await inventory(viewerFrozen), 'listening_export_reopen_unchanged': true}));
        await record('family-frozen-only-protected-reopen', {'source_unchanged': true});
        if (_sharingCorrections) {
          // Inspect the Original's real built-in effect graph as a Viewer.
          // The Frozen-only case above remains independent of this download.
          await cloudMember(groupId);
          final inspectionSource = await memberCache(groupId, 'recipient');
          final inspectionBefore = await inventory(inspectionSource);
          await tap(find.text('FX').hitTestable());
          await tap(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Expand Master Rack'));
          await record('ui-viewer-effects-chain');
          await tap(find.text('EQ Parametric').hitTestable());
          expect(find.descendant(of: find.byType(MasterEffectsPanel), matching: find.byType(Slider)), findsNothing);
          await record('ui-viewer-effect-parameters');
          await tap(find.text('Mix').hitTestable());
          await tap(find.text('Track').hitTestable());
          final timeline = tester.widget<AudioCanvasTimeline>(find.byType(AudioCanvasTimeline));
          timeline.controller!.ensureRowExpanded(0, tab: 2);
          await tester.pump(const Duration(milliseconds: 500));
          final automation = find.byWidgetPredicate((widget) => widget.runtimeType.toString() == '_AutomationLane');
          await waitFor(() => automation.hitTestable().evaluate().isNotEmpty);
          final savedPoints = timeline.getAutomationPointsForTarget(0, 'volume').map((p) => [p.x, p.volume]).toList();
          await tester.longPressAt(tester.getRect(automation.first).center);
          await tester.pump(const Duration(milliseconds: 500));
          expect(timeline.getAutomationPointsForTarget(0, 'volume').map((p) => [p.x, p.volume]).toList(), savedPoints);
          expect(find.byKey(const Key('daw_view_only_banner')), findsOneWidget);
          await record('acceptance-viewer-track-mix-automation-inspection');
          await back();
          expect(await inventory(inspectionSource), inspectionBefore);
          await record('ui-viewer-effects-source-unchanged');
          account('editor'); await cloudMember(frozenId);
          await playback('corrections-editor-frozen-playback');
          final draft = await memberCache(frozenId, 'editor');
          var initial = await SharedCloudCacheStore(library).readFor(draft, 'editor');
          expect(initial.verified.memberKind, 'frozen');
          if (_editorAutoPublication) {
            await action('Auto cloud saves');
            final exitRevision = initial.verified.revision;
            final exitStarted = Stopwatch()..start();
            await editTempo(bpm: 124);
            await back();
            expect(exitStarted.elapsed, lessThan(const Duration(seconds: 60)));
            await waitFor(() => !ProjectManager.cloudProjectSyncInFlight.value.contains(frozenId) &&
                (jsonDecode(File('${draft.path}/project.json').readAsStringSync()) as Map)['cloudDocumentRevision'] == exitRevision + 1,
                attempts: 600, reason: 'Immediate Editor Auto exit did not acknowledge its publication');
            await localOpen(draft);
            expect((await memberCache(frozenId, 'editor')).path, draft.path);
            expect((await ProjectManager.readProjectJson(draft))['tempoBpm'], 124);
            initial = await SharedCloudCacheStore(library).readFor(draft, 'editor');
            expect(initial.verified.revision, exitRevision + 1);
            await record('acceptance-editor-immediate-auto-exit-same-cache', {'revision': initial.verified.revision});
            await action('Manual cloud saves');
          }
          await editTempo();
          final completed = Completer<void>(), release = Completer<void>();
          transport.afterCompletion = () async { completed.complete(); await release.future; };
          await action('Save to cloud');
          await waitFor(() => completed.isCompleted, attempts: 600,
              reason: 'Frozen publication did not reach completed receipt boundary');
          // Change the actual grant through the production Owner API, while the
          // Editor stays open. No authorization or DAW context is injected.
          final ownerAuth = _Auth((config['bearers'] as Map)['owner'] as String, account: 'owner');
          auths.add(ownerAuth);
          final ownerOperation = CloudDownloadOperation(ownerAuth);
          try {
            final ownerDescriptor = CloudProjectAccessItem.fromJson(await remote(frozenId));
            final people = await service.listProjectAccess(operation: ownerOperation, project: ownerDescriptor);
            final editorGrant = people.grants.singleWhere((row) => row.recipient.userId == 'editor');
            await service.changeProjectRole(operation: ownerOperation, project: ownerDescriptor,
                grant: editorGrant, role: 'viewer', operationId: 'corrections-frozen-downgrade');
          } finally { ownerOperation.dispose(); }
          await action('Refresh access');
          await waitFor(() => find.byKey(const Key('daw_view_only_banner')).evaluate().isNotEmpty);
          release.complete();
          await waitFor(() => !ProjectManager.cloudProjectSyncInFlight.value.contains(frozenId), attempts: 600);
          expect((await remote(frozenId))['document_revision'], initial.verified.revision + 1);
          // Recovery details live in the compact banner's action menu. Wait
          // for its current action model, then select the real visible action.
          bool recoveryReady() => tester.widget<SharedProjectActionsMenu>(
              find.byType(SharedProjectActionsMenu)).actions.any((a) => a.value == 'recover-cloud' && a.enabled);
          await waitFor(() =>
              (jsonDecode(File('${draft.path}/project.json').readAsStringSync()) as Map)['cloudDocumentRevision'] == initial.verified.revision + 1 || recoveryReady(),
              attempts: 600, reason: 'Committed receipt did not settle into acknowledgement or recovery');
          if (recoveryReady()) {
            await action('Recover cloud save');
          }
          await waitFor(() =>
              (jsonDecode(File('${draft.path}/project.json').readAsStringSync()) as Map)['cloudDocumentRevision'] == initial.verified.revision + 1 &&
              !ProjectManager.cloudProjectSyncInFlight.value.contains(frozenId),
              attempts: 600, reason: 'Winning receipt recovery did not advance the accepted base');
          final retained = await SharedCloudCacheStore(library).readFor(draft, 'editor');
          expect(retained.currentRole, 'viewer');
          expect(retained.verified.memberKind, 'frozen');
          expect(retained.verified.revision, initial.verified.revision + 1);
          expect(find.textContaining('A newer cloud revision is available'), findsNothing);
          expect((await ProjectManager.readProjectJson(draft))['tempoBpm'], 126);
          expect(find.byKey(const Key('daw_view_only_banner')), findsOneWidget);
          expect(await SharedCloudDraftRecovery.latest(retained), isNotNull);
          await playback('corrections-reduced-frozen-playback');
          await record('corrections-frozen-receipt-retains-viewer', {
            'kind': retained.verified.memberKind, 'revision': retained.verified.revision,
            'role': retained.currentRole, 'draft_tempo': 126,
          });
          final sourceBeforeCopy = await inventory(draft);
          await action('Save a copy'); await readyEditor();
          expect(find.byKey(const Key('daw_view_only_banner')), findsNothing);
          final copyDir = tester.widget<AudioEditorScreen>(find.byType(AudioEditorScreen)).projectDir;
          final copyId = (await ProjectManager.readProjectJson(copyDir))['projectId'];
          await rename('Independent Frozen draft'); await back();
          final renamedCopy = (await ProjectManager.listProjects()).singleWhere((row) => row.projectId == copyId).dir;
          await localOpen(renamedCopy);
          expect((await ProjectManager.readProjectJson(renamedCopy))['name'], 'Independent Frozen draft');
          expect(find.byKey(const Key('daw_view_only_banner')), findsNothing);
          expect(await inventory(draft), sourceBeforeCopy);
          await back();
          account('recipient'); await cloudMember(frozenId);
          expect((await ProjectManager.readProjectJson(await memberCache(frozenId, 'recipient')))['tempoBpm'], 126);
          await playback('corrections-viewer-frozen-delivery'); await back();
          account('owner'); await cloudMember(frozenId);
          expect((await ProjectManager.readProjectJson(ownerFrozen))['tempoBpm'], 126);
          await record('corrections-independent-copy-and-delivery', {'source_unchanged': true});
          await back();
          report['completed'] = true;
          await record('complete');
          return;
        }
        account('editor'); await cloudMember(groupId); await playback('family-editor-original-playback');
        final originalCloud = await remote(groupId);
        await action('Create Frozen mix in shared project');
        await record('family-frozen-creation-started');
        await openSharedActions();
        final creationError = find.textContaining('Frozen mix: ');
        if (creationError.evaluate().isNotEmpty) {
          await record('family-frozen-creation-failed');
          fail(tester.widget<Text>(creationError).data!);
        }
        await tester.tapAt(const Offset(10, 300), pointer: nativeGesturePointer++);
        await tester.pump(const Duration(milliseconds: 400));
        await waitFor(() => (Directory('${library.path}/.shared-cloud').existsSync() || ProjectManager.projectLibraryRevision.value > 0) &&
            service.verifiedDownloads.any((row) => row['account'] == 'editor' && row['project'] != groupId), attempts: 600);
        await waitFor(() {
          final screens = find.byType(AudioEditorScreen);
          if (screens.evaluate().length != 1) return false;
          final directory = tester.widget<AudioEditorScreen>(screens).projectDir;
          final file = File('${directory.path}/project.json');
          if (!file.existsSync()) return false;
          final json = jsonDecode(file.readAsStringSync()) as Map;
          return json['cloudAccountId'] == 'editor' && json['cloudProjectId'] != groupId;
        }, attempts: 1200);
        await readyEditor();
        final editorCreated = (await ProjectManager.listProjects()).singleWhere((row) => row.cloudAccountId == 'editor' &&
            row.cloudProjectId != groupId && SharedCloudCachePaths.isManaged(row.dir));
        final createdId = editorCreated.cloudProjectId!;
        final createdLocalId = editorCreated.projectId;
        await editTempo(); await rename('Editor Frozen 126');
        transport.loseCompletionResponse = true;
        await action('Save to cloud');
        await waitFor(() => !transport.loseCompletionResponse && !transport.failRecoveryStatus &&
            !ProjectManager.cloudProjectSyncInFlight.value.contains(createdId), attempts: 600);
        expect(await OwnerCloudPublication.hasIntent('editor', createdId), true);
        final receiptsBeforeRecovery = (await state())['cloud_facts']['completed_receipts'];
        await back(); await localOpen(editorCreated.dir); await action('Save to cloud');
        await waitFor(() => (jsonDecode(File('${editorCreated.dir.path}/project.json').readAsStringSync()) as Map)['cloudDocumentRevision'] == 2, attempts: 600);
        expect((await state())['cloud_facts']['completed_receipts'], receiptsBeforeRecovery);
        expect((await remote(createdId))['name'], 'Editor Frozen 126');
        expect(await remote(groupId), originalCloud);
        await playback('family-editor-created-frozen-playback'); await back();
        // Full Editor Auto timer, including a title-only save, on the Frozen member.
        await CloudSyncPreferences.saveMode(CloudSyncMode.auto); await localOpen(editorCreated.dir);
        await rename('Editor Frozen Auto');
        final editorTimer = Stopwatch()..start();
        while (editorTimer.elapsed < const Duration(seconds: 70)) { await tester.pump(const Duration(milliseconds: 100)); }
        await waitFor(() => (jsonDecode(File('${editorCreated.dir.path}/project.json').readAsStringSync()) as Map)['cloudDocumentRevision'] == 3, attempts: 600);
        await back(); await CloudSyncPreferences.saveMode(CloudSyncMode.manual);
        expect((await ProjectManager.listProjects()).singleWhere((row) => row.cloudProjectId == createdId && row.cloudAccountId == 'editor').projectId, createdLocalId);
        await record('family-editor-frozen-full-auto-title-save', {'revision': 3});
        account('recipient'); await cloudMember(createdId); final viewerCreated = await memberCache(createdId, 'recipient');
        expect((await ProjectManager.readProjectJson(viewerCreated))['name'], 'Editor Frozen Auto');
        expect((await ProjectManager.readProjectJson(viewerCreated))['tempoBpm'], 126);
        await playback('family-viewer-editor-frozen-delivery'); await back();
        account('owner'); await cloudMember(createdId); await playback('family-owner-editor-frozen-delivery'); await back();
        await CloudSyncPreferences.saveMode(CloudSyncMode.auto); await localOpen(ownerFrozen);
        await rename('Owner Frozen Auto');
        ownerFrozen = (await ProjectManager.listProjects()).singleWhere((row) => row.projectId == frozenJson['projectId']).dir;
        final ownerTimer = Stopwatch()..start();
        while (ownerTimer.elapsed < const Duration(seconds: 70)) { await tester.pump(const Duration(milliseconds: 100)); }
        await waitFor(() => (jsonDecode(File('${ownerFrozen.path}/project.json').readAsStringSync()) as Map)['cloudDocumentRevision'] == 2, attempts: 600);
        await back(); await CloudSyncPreferences.saveMode(CloudSyncMode.manual);
        expect(await remote(groupId), originalCloud);
        await record('family-owner-frozen-full-auto-title-save', {'revision': 2});
        // Delete the Original through the actual Owner group/member controls.
        await mount(); await tap(find.byKey(ValueKey('cloud_group_expand_$groupId')));
        final originalCard = find.byKey(ValueKey('shared_project_$groupId'));
        await waitFor(() => originalCard.evaluate().isNotEmpty);
        await tap(find.byKey(ValueKey('shared_project_menu_$groupId')));
        await tap(find.byKey(ValueKey('cloud_delete_member_$groupId')));
        await record('family-delete-original-confirmation');
        await tap(find.text('Delete'));
        await waitFor(() => (find.byKey(ValueKey('cloud_group_$groupId')).evaluate().isNotEmpty), attempts: 600);
        expect((await state())['cloud_facts']['group']['published_member_count'], 2);
        expect((await state())['cloud_facts']['owner_quota']['project_count'], 1);
        await record('family-original-deleted-survivors-retained');
        await panel();
        await tap(find.byKey(const Key('cloud_general_access'))); await tap(find.byKey(const Key('cloud_general_access_anyone')));
        await waitFor(() => find.text('Link settings confirmed.').evaluate().isNotEmpty);
        await closePanel();
        account('recipient'); await mount(cloud: false); await deliverNativeUrl('mixroom://projects/$groupId');
        await tester.pump(const Duration(milliseconds: 500)); await OpenMixroomService.init(); await readyEditor();
        await playback('family-group-destination-without-original'); await back();
        account('editor'); await localOpen(editorCreated.dir); await editTempo(bpm: 130);
        final transferResponse = await client.post(gateway.resolve('/v1/cloud-projects/groups/$groupId/members/$createdId/downloads'),
            headers: {'Authorization': 'Bearer ${(config['bearers'] as Map)['editor']}'});
        expect(transferResponse.statusCode, 200);
        final pinnedTransfer = jsonDecode(transferResponse.body)['transfer_token'] as String;
        final putEntered = Completer<void>(), continuePut = Completer<void>();
        transport.beforePut = () async { putEntered.complete(); await continuePut.future; };
        await action('Save to cloud'); await waitFor(() => putEntered.isCompleted, attempts: 600);
        await back(); final draft = await ProjectManager.readProjectJson(editorCreated.dir);
        account('owner'); await mount(); await tap(find.byKey(ValueKey('cloud_group_expand_$groupId')));
        await waitFor(() => find.byKey(ValueKey('shared_project_menu_$createdId')).evaluate().isNotEmpty);
        await tap(find.byKey(ValueKey('shared_project_menu_$createdId')));
        await tap(find.byKey(ValueKey('cloud_delete_member_$createdId')));
        await record('family-delete-uploading-member-confirmation');
        await tap(find.text('Delete'));
        await waitFor(() => find.byKey(ValueKey('cloud_delete_member_$createdId')).evaluate().isEmpty, attempts: 600);
        continuePut.complete();
        await waitFor(() => !ProjectManager.cloudProjectSyncInFlight.value.contains(createdId), attempts: 600);
        expect((await state())['cloud_facts']['owner_quota']['reserved_bytes'], 0);
        final objectsBeforeDenied = (await state())['counts']['objects'];
        final contentHeaders = {'Authorization': 'Bearer ${(config['bearers'] as Map)['editor']}',
            'X-Mixroom-Download-Token': pinnedTransfer};
        expect((await client.get(gateway.resolve('/v1/cloud-projects/downloads/content'), headers: contentHeaders)).statusCode, anyOf(403, 404));
        expect((await client.head(gateway.resolve('/v1/cloud-projects/downloads/content'), headers: contentHeaders)).statusCode, anyOf(403, 404));
        expect((await client.get(gateway.resolve('/v1/cloud-projects/downloads/content'),
            headers: {...contentHeaders, 'Range': 'bytes=1-'})).statusCode, anyOf(403, 404));
        expect((await state())['counts']['objects'], objectsBeforeDenied);
        await record('family-member-deletion-during-upload', {'reservation_released': true, 'denied_content_fetches': 0});
        // Whole-group deletion uses retained authoritative totals, not a GSI sum.
        account('owner'); await mount();
        await waitFor(() => find.byKey(ValueKey('cloud_group_$groupId')).evaluate().isNotEmpty);
        await tap(find.byKey(ValueKey('cloud_group_menu_$groupId')));
        await tap(find.text('Delete whole song'));
        await record('family-delete-group-confirmation');
        await tap(find.text('Delete'));
        await waitFor(() => find.byKey(ValueKey('cloud_group_$groupId')).evaluate().isEmpty, attempts: 600);
        expect((await state())['cloud_facts']['owner_quota']['project_count'], 0);
        expect((await state())['cloud_facts']['owner_quota']['published_bytes'], 0);
        account('editor'); await localOpen(editorCreated.dir);
        expect(find.text('View Only'), findsWidgets);
        final familyStore = SharedCloudCacheStore(await ProjectManager.libraryDirectory());
        for (final cached in (await ProjectManager.listProjects()).where((row) =>
            row.cloudAccountId == 'editor' && row.cloudGroupId == groupId)) {
          expect((await familyStore.readFor(cached.dir, 'editor')).currentRole, 'none',
              reason: 'Confirmed group deletion protects every retained member.');
        }
        expect((await ProjectManager.readProjectJson(editorCreated.dir))['tempoBpm'], draft['tempoBpm']);
        final retainedBeforeCopy = await inventory(editorCreated.dir);
        await action('Save a copy');
        final copiedEditor = find.byType(AudioEditorScreen);
        await waitFor(() => copiedEditor.evaluate().length == 1 &&
            !SharedCloudCachePaths.isManaged(tester.widget<AudioEditorScreen>(copiedEditor).projectDir));
        await readyEditor(); await editTempo(bpm: 132); await back();
        expect(await inventory(editorCreated.dir), retainedBeforeCopy);
        await File('${artifacts.path}/family-retained-draft-copy-comparison.json').writeAsString(jsonEncode({
          'before': retainedBeforeCopy, 'after': await inventory(editorCreated.dir), 'copy_source_unchanged': true}));
        final copy = (await ProjectManager.listProjects()).singleWhere((row) => !SharedCloudCachePaths.isManaged(row.dir) &&
            row.cloudProjectId == null && (jsonDecode(File('${row.dir.path}/project.json').readAsStringSync()) as Map)['tempoBpm'] == 132);
        await localOpen(copy.dir); await back();
        expect(await ownerOriginal.exists(), true); expect(await ownerFrozen.exists(), true);
        expect((await state())['cloud_facts']['owner_quota']['reserved_bytes'], 0);
        await control('disable-publication'); await control('disable-sharing'); await control('disable'); await control('restore-backend');
        await localOpen(editorCreated.dir); expect(find.text('View Only'), findsWidgets); await back();
        await control('enable'); await control('enable-sharing'); await control('enable-publication');
        expect((await state())['cloud_facts']['group']['status'], 'deleted');
        report['completed'] = true; await record('family-lifecycle-complete', {'group': groupId, 'editor_member': createdId,
            'owner_slot_count': 0, 'draft_preserved': true, 'independent_copy_editable': true}); return;
      }
      if (_deviceSharing) {
        report['journey']='device-only Original → first publication → final navigation → direct/link recipients';
        await CloudSyncPreferences.saveMode(CloudSyncMode.manual);
        expect((await state())['cloud_projects'],isEmpty);
        expect((await state())['cloud_facts']['owner_quota']['project_count'],0);
        await mount(cloud:false); // Bootstrap the empty device library before import.
        final initialBundle=await bundle('device-only-original',builtInEffect:true);
        final ownerDirectory=await ProjectBundleImport.importMixroomBundle(bundleFile:initialBundle,
          audioStrategy:ImportAudioStrategy.keepAsBundled);
        final ownerId=(await ProjectManager.readProjectJson(ownerDirectory))['projectId'] as String;
        final cloudId=personalCloudProjectId('owner',ownerId);
        final frozenDirectory=await frozen(ownerDirectory);
        final family=(await ProjectManager.readProjectJson(ownerDirectory))['familyId'];
        final history=ProjectRecentHistory(library);
        expect(await history.list('owner'),isEmpty,reason:'Import alone must not record an open');
        void account(String id){auth=_Auth((config['bearers'] as Map)[id] as String,account:id);auths.add(auth);}
        Future<void> deviceOpen(Directory directory,{bool takeCloud=false}) async {
          await mount(cloud:false);
          final id=(await ProjectManager.readProjectJson(directory))['projectId'];
          await tap(_semantic('device_project_$id'));
          if (directory.path == ownerDirectory.path) {
            await tap(find.text('Original'));
          }
          if(takeCloud){
            await waitFor(()=>_editor.evaluate().isNotEmpty || find.text('Project versions differ').evaluate().isNotEmpty);
            if(find.text('Project versions differ').evaluate().isNotEmpty)await tap(find.text('Take the cloud version'));
          }
          await readyEditor();
        }
        Future<void> ownerPanel() async {
          account('owner');await mount();
          final card=find.byKey(ValueKey('cloud_project_card_$cloudId'));
          await waitFor(()=>card.hitTestable().evaluate().isNotEmpty);
          await tap(find.descendant(of:card,matching:find.byType(IconButton)).first);
          await tap(find.text('Share project'));
          await waitFor(()=>find.byKey(const ValueKey('cloud_share_recipient')).evaluate().isNotEmpty || find.text('Manage access').evaluate().isNotEmpty);
          if(find.text('Manage access').evaluate().isNotEmpty)await tap(find.text('Manage access'));
        }
        Future<void> closeShare() async => tap(find.byKey(const ValueKey('cloud_share_close')));
        Future<void> invite(String id,{bool edit=false}) async {
          final field=find.byKey(const ValueKey('cloud_share_recipient'));
          await waitFor(()=>find.descendant(of:field,matching:find.byType(EditableText)).evaluate().isNotEmpty);
          tester.state<EditableTextState>(find.descendant(of:field,matching:find.byType(EditableText)))
            .userUpdateTextEditingValue(TextEditingValue(text:'@$id',selection:TextSelection.collapsed(offset:id.length+1)),SelectionChangedCause.keyboard);
          await tester.pump();
          if(edit){await tap(find.byKey(const ValueKey('cloud_share_role')));await tap(find.byKey(const ValueKey('cloud_share_role_editor')));}
          await tap(find.byKey(const ValueKey('cloud_share_send')));
          await waitFor(()=>find.text(edit?'Edit access granted.':'View access granted.').evaluate().isNotEmpty);
        }
        Future<Directory> recipientCache(String id) async => (await ProjectManager.listProjects())
          .singleWhere((p)=>p.cloudProjectId==cloudId && p.cloudAccountId==id && SharedCloudCachePaths.isManaged(p.dir)).dir;
        Future<void> sharedOpen() async {
          await mount(cloud:false);await tap(find.text('Shared with Me'));
          final card=find.byKey(ValueKey('shared_project_$cloudId'));
          await waitFor(()=>card.hitTestable().evaluate().isNotEmpty);await tap(card);await readyEditor();
        }
        Future<int> revision() async => (await state())['cloud_projects'][0]['document_revision'] as int;
        await deviceOpen(ownerDirectory);
        await playback('device-owner-before-publication-playback');
        await waitFor(()=>File('${library.path}/.project-library/recent-v1.json').existsSync());
        expect((await history.list('owner')).single.localProjectId,ownerId);
        expect((await state())['cloud_projects'],isEmpty);
        // Explicit Share starts preparation; inject loss before that action.
        // Retry must discover revision one even with publication disabled.
        transport.loseCompletionResponse=true;
        await tap(_semantic('daw.export'));await tap(find.byKey(const Key('daw_owner_share')));
        await waitFor(()=>find.byKey(const ValueKey('cloud_preparation_error')).evaluate().isNotEmpty,attempts:600);
        expect(await revision(),1);
        expect((await ProjectManager.readProjectJson(ownerDirectory))['cloudProjectId'],isNull);
        await control('disable-publication');
        await tap(find.byKey(const ValueKey('cloud_prepare_publish')));
        await waitFor(()=>find.byKey(const ValueKey('cloud_share_recipient')).evaluate().isNotEmpty,attempts:600);
        final accepted=await ProjectManager.readProjectJson(ownerDirectory);
        expect(accepted['cloudProjectId'],cloudId);expect(accepted['cloudDocumentRevision'],1);
        expect(accepted['projectId'],ownerId);expect(accepted['familyId'],family);
        expect(await frozenDirectory.exists(),true);
        final facts=(await state())['cloud_facts'];
        expect(facts['owner_quota']['project_count'],1);expect(facts['owner_quota']['reserved_bytes'],0);
        expect(facts['completed_receipts'],1);expect(facts['active_grants'],0);
        await record('device-first-publication-recovered',{'cloud_revision':1,'one_slot':true,'local_identity_preserved':true});
        await control('enable-publication');
        await tap(find.byKey(const Key('cloud_general_access')));await tap(find.byKey(const Key('cloud_general_access_anyone')));
        await waitFor(()=>find.text('Link settings confirmed.').evaluate().isNotEmpty);
        await tap(find.byKey(const Key('cloud_copy_invitation_link')));
        await waitFor(()=>find.text('Invitation link copied.').evaluate().isNotEmpty);
        final link=Uri.parse((await Clipboard.getData(Clipboard.kTextPlain))!.text!);
        await Clipboard.setData(const ClipboardData(text:''));
        final landing=await client.get(backend.replace(path:link.path,query:link.query));expect(landing.statusCode,200);
        final destination=RegExp(r'href="(mixroom:[^"]+)"').firstMatch(landing.body)!.group(1)!;
        await closeShare();await back();
        await tap(find.text('Recent'));
        await waitFor(()=>find.byKey(ValueKey('recent_project_$ownerId')).evaluate().isNotEmpty);
        await record('device-owner-recent-and-cloud-reference');
        await tap(find.byKey(ValueKey('recent_project_$ownerId')));await readyEditor();await back();
        account('recipient');await mount(cloud:false);await deliverNativeUrl(destination);
        await tester.pump(const Duration(milliseconds:500));await OpenMixroomService.init();await readyEditor();
        final viewerDirectory=await recipientCache('recipient');
        final viewerId=(await ProjectManager.readProjectJson(viewerDirectory))['projectId'];
        final viewerBefore=await inventory(viewerDirectory);
        await playback('device-link-viewer-native-playback');await back();
        expect(await inventory(viewerDirectory),viewerBefore);
        final query=CloudDownloadOperation(auth);
        expect((await service.listSharedProjects(operation:query)).projects,isEmpty);query.dispose();
        expect((await history.list('recipient')).where((r)=>r.cloudProjectId==cloudId),hasLength(1));
        await tap(find.text('Recent'));await waitFor(()=>find.byKey(ValueKey('recent_project_$viewerId')).evaluate().isNotEmpty);
        await tap(find.byKey(ValueKey('recent_project_$viewerId')));await readyEditor();
        expect(find.byKey(const Key('daw_view_only_banner')),findsOneWidget);await back();
        expect((await state())['cloud_facts']['active_grants'],0);
        await record('device-link-only-recent-protected-reopen',{'no_direct_grant':true,'same_cache':true});
        await ownerPanel();await invite('recipient');await closeShare();
        await ownerPanel();await invite('editor',edit:true);await closeShare();
        account('editor');await sharedOpen();
        final editorDirectory=await recipientCache('editor');
        await playback('device-direct-editor-native-playback');await editTempo();
        await openSharedActions();await tap(find.text('Save to cloud'));
        await waitFor(()=>find.text('Up to date in cloud').evaluate().isNotEmpty,attempts:600);
        expect(await revision(),2);await back();
        account('recipient');await sharedOpen();expect((await recipientCache('recipient')).path,viewerDirectory.path);
        expect((await ProjectManager.readProjectJson(viewerDirectory))['cloudDocumentRevision'],2);
        await playback('device-viewer-editor-publication-delivery');await back();
        account('owner');await deviceOpen(ownerDirectory,takeCloud:true);
        expect((await ProjectManager.readProjectJson(ownerDirectory))['cloudDocumentRevision'],2);
        expect((await ProjectManager.readProjectJson(ownerDirectory))['familyId'],family);
        await editTempo(bpm:128);await tap(_semantic('daw.export'));await tap(find.byKey(const Key('daw_owner_share')));
        await waitFor(()=>find.byKey(const ValueKey('cloud_share_recipient')).evaluate().isNotEmpty,attempts:600);
        expect(find.byKey(const ValueKey('cloud_prepare_publish')), findsNothing);
        expect(await revision(),2,reason:'Share manages the accepted snapshot without publishing the device draft');
        await closeShare();await back();
        final ownerCard=_semantic('device_project_$ownerId');
        await waitFor(()=>ownerCard.hitTestable().evaluate().isNotEmpty);
        await tap(find.descendant(of:ownerCard,matching:find.byType(IconButton)).first);
        await tap(find.text('Sync Now'));
        await waitFor(()=>!ProjectManager.cloudProjectSyncInFlight.value.contains(cloudId) &&
          (jsonDecode(File('${ownerDirectory.path}/project.json').readAsStringSync()) as Map)['cloudDocumentRevision']==3,attempts:600);
        expect(await revision(),3);
        account('recipient');await sharedOpen();expect((await ProjectManager.readProjectJson(viewerDirectory))['cloudDocumentRevision'],3);
        final protected=await inventory(viewerDirectory);
        final originalPicker=FilePicker.platform;
        final picker=_IsolatedSavePicker('${workspace.path}/downloads');
        FilePicker.platform=picker;addTearDown(()=>FilePicker.platform=originalPicker);
        await openSharedActions();await tap(find.text('Export project'));
        await waitFor(()=>picker.outputs.any((p)=>p.endsWith('.mixroom') && File(p).existsSync()));
        final exportedBundle=File(picker.outputs.firstWhere((p)=>p.endsWith('.mixroom')));
        final archive=ZipDecoder().decodeBytes(await exportedBundle.readAsBytes());
        final exported=jsonDecode(utf8.decode(archive.files.singleWhere((f)=>f.name=='project.json').content as List<int>)) as Map;
        expect(exported.keys.any((k)=>'$k'.startsWith('cloud')),false);
        await openSharedActions();await tap(find.text('Export audio'));await tap(find.text('Start export'));
        await waitFor(()=>picker.outputs.any((p)=>p.endsWith('.wav') && File(p).existsSync()),attempts:600);
        final exportedAudio=File(picker.outputs.firstWhere((p)=>p.endsWith('.wav')));
        expect(await exportedAudio.length(),greaterThan(1000));
        expect(await inventory(viewerDirectory),protected);
        await record('device-viewer-exports-source-unchanged',{'bundle_bytes':await exportedBundle.length(),'audio_bytes':await exportedAudio.length(),'source_unchanged':true});
        await deviceOpen(viewerDirectory);
        await openSharedActions();await tap(find.text('Save a copy'));
        await waitFor(()=>find.byKey(const Key('daw_view_only_banner')).evaluate().isEmpty && _editor.evaluate().isNotEmpty);
        await readyEditor();await editTempo(bpm:130);await back();
        final copy=(await ProjectManager.listProjects()).singleWhere((p)=>p.projectId!=ownerId &&
          p.mixKind!='frozen' && !SharedCloudCachePaths.isManaged(p.dir) && p.cloudProjectId==null).dir;
        await deviceOpen(copy);expect((await ProjectManager.readProjectJson(copy))['tempoBpm'],130);await back();
        expect(await inventory(viewerDirectory),protected);
        await record('device-recipient-independent-copy',{'copy_tempo':130,'source_unchanged':true});
        await File('${artifacts.path}/device-viewer-source-comparison.json').writeAsString(jsonEncode({'before':protected,'after':await inventory(viewerDirectory)}));
        // Exercise the actual full Owner Auto interval on the new association.
        await CloudSyncPreferences.saveMode(CloudSyncMode.auto);account('owner');await deviceOpen(ownerDirectory);
        final autoBase=await revision();
        await tester.drag(find.byKey(const ValueKey('timeline_tablet_row_gain_0')),const Offset(-30,0), pointer: nativeGesturePointer++);
        final timer=Stopwatch()..start();
        while(timer.elapsed<const Duration(seconds:55)) { await tester.pump(const Duration(milliseconds:100)); }
        expect(await revision(),autoBase);
        while(timer.elapsed<const Duration(seconds:70)) { await tester.pump(const Duration(milliseconds:100)); }
        await waitFor(()=>!ProjectManager.cloudProjectSyncInFlight.value.contains(cloudId),attempts:600);
        expect(await revision(),autoBase+1);await back();await CloudSyncPreferences.saveMode(CloudSyncMode.manual);
        await record('device-owner-full-auto-interval',{'cloud_revision':autoBase+1,'reserved_bytes':(await state())['cloud_facts']['owner_quota']['reserved_bytes']});
        await control('disable-publication');await control('disable-sharing');await control('disable');await control('restore-backend');
        account('recipient');await deviceOpen(viewerDirectory);expect(find.byKey(const Key('daw_view_only_banner')),findsOneWidget);await back();
        expect(await inventory(viewerDirectory),protected);
        await control('enable');await control('enable-sharing');await control('enable-publication');
        await sharedOpen();expect((await recipientCache('recipient')).path,viewerDirectory.path);await back();
        expect((await state())['cloud_facts']['owner_quota']['project_count'],1);
        expect((await ProjectManager.listProjects()).where((p)=>p.cloudProjectId==cloudId && p.cloudAccountId=='editor').single.dir.path,editorDirectory.path);
        report['completed']=true;await record('device-sharing-final-navigation-complete',{'cloud_id':cloudId,'local_owner_id':ownerId,'viewer_cache_id':viewerId});return;
      }
      if (_linkSharing) {
        report['journey']='Owner DAW Share → account-required View link → requests → direct grants → reset/restriction → protected draft';
        await CloudSyncPreferences.saveMode(CloudSyncMode.manual);
        final initialBundle=await bundle('link-sharing-existing',builtInEffect:true);
        await control('existing-original',{'bundle_path':initialBundle.path});
        final ownerDirectory=await ProjectBundleImport.importMixroomBundle(bundleFile:initialBundle,audioStrategy:ImportAudioStrategy.keepAsBundled);
        final ownerJson=await ProjectManager.readProjectJson(ownerDirectory);
        ownerJson['cloudProjectId']='cp-1';ownerJson['cloudDocumentRevision']=4;
        ownerJson['cloudChangeFingerprint']=ProjectCompatibilityService.cloudChangeFingerprint(ownerJson);
        await ProjectManager.writeProjectJson(ownerDirectory,ownerJson);
        void account(String id){auth=_Auth((config['bearers'] as Map)[id] as String,account:id);auths.add(auth);}
        Future<void> deviceOpen(Directory directory, {bool takeCloud=false}) async {
          await mount(cloud:false);
          final localId=(await ProjectManager.readProjectJson(directory))['projectId'];
          await tap(_semantic('device_project_$localId'));
          if(takeCloud){
            await waitFor(()=>_editor.evaluate().isNotEmpty || find.text('Project versions differ').evaluate().isNotEmpty);
            if(find.text('Project versions differ').evaluate().isNotEmpty)await tap(find.text('Take the cloud version'));
          }
          await readyEditor();
        }
        Future<void> ownerPanel() async {
          account('owner');await mount(cloud:false);await tap(find.text('Cloud'));
          final card=find.byKey(const ValueKey('cloud_project_card_cp-1'));
          await waitFor(()=>card.hitTestable().evaluate().isNotEmpty);
          final menu=find.descendant(of:card,matching:find.byType(IconButton)).first;
          await waitFor(()=>menu.evaluate().isNotEmpty && tester.widget<IconButton>(menu).onPressed!=null);
          await tap(menu);await tap(find.text('Share project'));
          await waitFor(()=>find.byKey(const ValueKey('cloud_share_recipient')).evaluate().isNotEmpty || find.text('Manage access').evaluate().isNotEmpty);
          if(find.text('Manage access').evaluate().isNotEmpty)await tap(find.text('Manage access'));
        }
        Future<void> closeShare() async {await tap(find.byKey(const ValueKey('cloud_share_close')));}
        Future<void> mode(String value) async {
          await tap(find.byKey(const Key('cloud_general_access')));await tap(find.byKey(ValueKey('cloud_general_access_$value')));
          await waitFor(()=>find.text('Link settings confirmed.').evaluate().isNotEmpty);
        }
        Future<Uri> copiedLink() async {
          await tap(find.byKey(const Key('cloud_copy_invitation_link')));
          await waitFor(()=>find.text('Invitation link copied.').evaluate().isNotEmpty);
          final clipboard=await Clipboard.getData(Clipboard.kTextPlain);
          final uri=Uri.parse(clipboard!.text!);expect(uri.origin,'https://api.test');
          await Clipboard.setData(const ClipboardData(text:''));return uri;
        }
        Future<String> nativeLink(Uri uri) async {
          final response=await client.get(backend.replace(path:uri.path,query:uri.query));expect(response.statusCode,200);
          expect(response.headers['referrer-policy'],'no-referrer');
          return RegExp(r'href="(mixroom:[^"]+)"').firstMatch(response.body)!.group(1)!;
        }
        Future<void> openLink(String url) async {
          await mount(cloud:false);await deliverNativeUrl(url);await tester.pump(const Duration(milliseconds:500));
          await OpenMixroomService.init();await readyEditor();
        }
        Future<void> request({bool edit=false}) async {
          if(edit){await openSharedActions();await tap(find.text('Request Edit Access'));}
          await waitFor(()=>find.byKey(const Key('cloud_request_edit')).evaluate().isNotEmpty);
          await tap(find.byKey(const Key('cloud_request_edit')));await waitFor(()=>find.text('Pending…').evaluate().isNotEmpty);
          await record(edit?'link-edit-request-pending':'link-access-request-pending');
          await tap(find.byKey(const Key('cloud_access_panel_close')));
        }
        Future<void> decide(String id,String decision) async {
          await ownerPanel();await tap(find.text('Review Requests'));
          await waitFor(()=>find.byKey(ValueKey('cloud_edit_request_$id')).evaluate().isNotEmpty);
          await tap(find.byKey(ValueKey('cloud_edit_${decision=='approve'?'approve':'decline'}_$id')));
          await record('link-request-$id-$decision-confirmation');
          await tap(find.byKey(const Key('cloud_edit_decision_confirm')));
          await waitFor(()=>find.text('Decision confirmed. The list reflects current requests.').evaluate().isNotEmpty);
          await tap(find.byKey(const Key('cloud_access_panel_close')));await closeShare();await deliveredEmails();
        }
        // The first preparation runs from the real DAW Share entry.
        await deviceOpen(ownerDirectory);
        expect((await state())['cloud_projects'][0]['document_revision'],4);
        await tap(_semantic('daw.export'));await tap(find.byKey(const Key('daw_owner_share')));
        await waitFor(()=>find.byKey(const ValueKey('cloud_share_recipient')).evaluate().isNotEmpty,attempts:600);
        expect((await state())['cloud_projects'][0]['document_revision'],5);
        final restricted=await copiedLink();
        await record('link-owner-restricted-created',{'publication_revision':5,'link_created_explicitly':true});
        await mode('anyone');final link=await copiedLink();expect(link,restricted);
        await record('link-anyone-enabled');
        final originalNative=await nativeLink(link);
        await closeShare();await back();
        // Cold, signed-out URL return uses the real native channel and AuthGate.
        account('recipient');await auth.signOut();
        await tester.pumpWidget(RepaintBoundary(key:captureKey,child:AppGlassQualityScope(child:Provider<CloudProjectService>.value(value:service,
          child:buildIntegrationTestApp(authServiceOverride:auth,entitlementServiceOverride:entitlement,home:const AuthGate(),theme:ThemeData.dark())))));
        await waitFor(()=>find.byType(LoginScreen).evaluate().isNotEmpty);
        await deliverNativeUrl(originalNative);await tester.pump(const Duration(milliseconds:500));await OpenMixroomService.init();
        expect(ProjectInvitationDestinations.instance.pending?.isShareLink,true);
        await record('link-retained-through-authentication');auth.restore(session:'recipient');await readyEditor();
        final viewerDirectory=await cache(),viewerId=(await cachedJson())['projectId'];
        expect(find.byKey(const Key('daw_view_only_banner')),findsOneWidget);
        final baseline=await inventory(viewerDirectory);await playback('link-viewer-native-playback');
        await tester.widget<AudioCanvasTimeline>(find.byType(AudioCanvasTimeline)).setRowGain(0,0.1);
        await back();expect(await inventory(viewerDirectory),baseline);
        // Exercise the real export/copy paths under link-derived authorization,
        // with only the OS save destination isolated to test-owned output.
        final originalPicker=FilePicker.platform;
        final picker=_IsolatedSavePicker('${workspace.path}/downloads');
        FilePicker.platform=picker;
        addTearDown(()=>FilePicker.platform=originalPicker);
        await deviceOpen(viewerDirectory);
        await openSharedActions();
        await tap(find.text('Export project'));
        await waitFor(()=>picker.outputs.any((p)=>p.endsWith('.mixroom') && File(p).existsSync()));
        final exportedBundle=File(picker.outputs.firstWhere((p)=>p.endsWith('.mixroom')));
        final archive=ZipDecoder().decodeBytes(await exportedBundle.readAsBytes());
        final exported=jsonDecode(utf8.decode(archive.files.singleWhere((e)=>e.name=='project.json').content as List<int>)) as Map;
        expect(exported.keys.any((k)=>'$k'.startsWith('cloud')),false);
        expect(exported.containsKey('undoHistory'),false);
        await openSharedActions();
        await tap(find.text('Export audio'));await tap(find.text('Start export'));
        await waitFor(()=>picker.outputs.any((p)=>p.endsWith('.wav') && File(p).existsSync()),attempts:600);
        final exportedAudio=File(picker.outputs.firstWhere((p)=>p.endsWith('.wav')));
        expect(await exportedAudio.length(),greaterThan(1000));
        expect(await inventory(viewerDirectory),baseline);
        await record('link-viewer-exports-source-unchanged',{'source_unchanged':true,'bundle_bytes':await exportedBundle.length(),'audio_bytes':await exportedAudio.length()});
        await deviceOpen(viewerDirectory);
        final previousPaths=(await ProjectManager.listProjects()).map((p)=>p.dir.path).toSet();
        await openSharedActions();await tap(find.text('Save a copy'));
        await waitFor(()=>find.byKey(const Key('daw_view_only_banner')).evaluate().isEmpty && _editor.evaluate().isNotEmpty);
        await readyEditor();
        final copies=(await ProjectManager.listProjects()).where((p)=>!previousPaths.contains(p.dir.path)).toList();
        expect(copies,hasLength(1));
        final independent=copies.single.dir;
        final independentJson=await ProjectManager.readProjectJson(independent);
        expect(independentJson['projectId'],isNot(viewerId));
        expect(independentJson.keys.any((k)=>k.startsWith('cloud')),false);
        await editTempo(bpm:124);await back();
        await deviceOpen(independent);
        expect(find.byKey(const Key('daw_view_only_banner')),findsNothing);
        expect((await ProjectManager.readProjectJson(independent))['tempoBpm'],124);
        await back();expect(await inventory(viewerDirectory),baseline);
        await File('${artifacts.path}/link-viewer-source-comparison.json').writeAsString(jsonEncode({'before':baseline,'after':await inventory(viewerDirectory)}));
        await record('link-viewer-independent-copy-edited',{'source_unchanged':true,'fresh_local_id':independentJson['projectId'],'copy_tempo':124});
        final listingOp=CloudDownloadOperation(auth);
        expect((await service.listSharedProjects(operation:listingOp)).projects,isEmpty);listingOp.dispose();
        await deviceOpen(viewerDirectory);expect((await cache()).path,viewerDirectory.path);await back();
        await record('link-only-cache-reopen-without-shared-row',{'same_local_id':viewerId,'source_unchanged':true});
        // Restriction reauthorizes future transfers, without downloading an object.
        await ownerPanel();await mode('restricted');await closeShare();
        account('recipient');final restrictedOp=CloudDownloadOperation(auth);
        final before=(await state())['counts']['objects'];
        await expectLater(service.authorizeDownload(project:CloudProjectAccessItem.fromJson((await state())['cloud_projects'][0]),operation:restrictedOp),throwsA(isA<CloudDownloadException>()));
        restrictedOp.dispose();expect((await state())['counts']['objects'],before);
        await mount(cloud:false);await deliverNativeUrl(originalNative);await tester.pump(const Duration(milliseconds:500));
        await request();await decide('recipient','decline');
        account('recipient');await mount(cloud:false);await deliverNativeUrl(originalNative);await tester.pump(const Duration(milliseconds:500));
        await request();await decide('recipient','approve');
        account('recipient');await openLink(originalNative);expect((await cache()).path,viewerDirectory.path);await playback('link-access-approved-viewer-playback');await back();
        await record('link-access-approved-as-view',{'same_cache':true,'revision':5});
        // A second link-only Viewer requests Edit; approval creates direct access.
        await ownerPanel();await mode('anyone');await closeShare();account('editor');await openLink(originalNative);
        final editorDirectory=await cache(),editorId=(await cachedJson())['projectId'];
        await request(edit:true);await back();await decide('editor','approve');
        account('editor');await openLink(originalNative);expect(find.text('Edit access'),findsWidgets);
        expect((await cache()).path,editorDirectory.path);await playback('link-edit-approved-native-playback');await editTempo();
        await openSharedActions();await tap(find.text('Save to cloud'));
        await waitFor(()=>(find.text('Up to date in cloud').evaluate().isNotEmpty),attempts:600);
        expect((await cachedJson())['cloudDocumentRevision'],6);expect((await cachedJson())['tempoBpm'],126);await back();
        account('recipient');await openLink(originalNative);expect((await cache()).path,viewerDirectory.path);expect((await cachedJson())['cloudDocumentRevision'],6);
        await playback('link-viewer-editor-publication-delivery');await back();
        account('owner');await deviceOpen(ownerDirectory,takeCloud:true);
        if(find.text('Project versions differ').evaluate().isNotEmpty)await tap(find.text('Take the cloud version'));
        await back();
        await record('link-editor-publication-delivered',{'revision':6,'editor_cache_id':editorId,'viewer_cache_id':viewerId});
        // Reset invalidates explicit old links while direct destinations remain usable.
        await ownerPanel();await tap(find.byKey(const Key('cloud_link_reset')));await record('link-reset-confirmation');
        await tap(find.byKey(const Key('cloud_link_confirm')));await waitFor(()=>find.text('Link settings confirmed.').evaluate().isNotEmpty);
        final reset=await copiedLink();expect(reset, isNot(link));final resetNative=await nativeLink(reset);await closeShare();
        account('recipient');final invalidOp=CloudDownloadOperation(auth);
        await expectLater(service.resolveShareLink(operation:invalidOp,token:link.queryParameters['token']!),throwsA(isA<CloudSharingException>()));invalidOp.dispose();
        await mount(cloud:false);await deliverNativeUrl('mixroom://projects/cp-1/members/cp-1');await tester.pump(const Duration(milliseconds:500));await readyEditor();await back();
        await record('link-reset-direct-grant-survives');
        // Removing direct Edit leaves View fallback until the Owner restricts.
        await ownerPanel();await tap(find.byKey(const ValueKey('cloud_person_menu_editor')));await tap(find.byKey(const ValueKey('cloud_remove_menu_editor')));
        await record('link-removal-anyone-explanation');await tap(find.byKey(const ValueKey('cloud_remove_confirm')));
        await waitFor(()=>find.byKey(const ValueKey('cloud_person_editor')).evaluate().isEmpty);await closeShare();
        account('editor');await openLink(resetNative);expect(find.byKey(const Key('daw_view_only_banner')),findsOneWidget);await back();
        // Private draft protection is exercised by a real Edit re-invitation,
        // followed by removal and link disable while that draft remains open.
        await ownerPanel();
        final field=find.byKey(const ValueKey('cloud_share_recipient'));
        await waitFor(()=>find.descendant(of:field,matching:find.byType(EditableText)).evaluate().isNotEmpty);
        tester.state<EditableTextState>(find.descendant(of:field,matching:find.byType(EditableText))).userUpdateTextEditingValue(
          const TextEditingValue(text:'@editor',selection:TextSelection.collapsed(offset:7)),SelectionChangedCause.keyboard);
        await tester.pump();await tap(find.byKey(const ValueKey('cloud_share_role')));await tap(find.byKey(const ValueKey('cloud_share_role_editor')));
        await tap(find.byKey(const ValueKey('cloud_share_send')));await waitFor(()=>find.text('Edit access granted.').evaluate().isNotEmpty);await closeShare();
        account('editor');await openLink(resetNative);await editTempo(bpm:128);
        // Production access-management consumer runs while the Editor stays open.
        final ownerAuth=_Auth((config['bearers'] as Map)['owner'] as String);auths.add(ownerAuth);final management=CloudDownloadOperation(ownerAuth);
        final descriptor=CloudProjectAccessItem.fromJson((await state())['cloud_projects'][0]);
        final people=await service.listProjectAccess(operation:management,project:descriptor);
        final editorGrant=people.grants.singleWhere((g)=>g.recipient.userId=='editor');
        await service.removeProjectAccess(operation:management,project:descriptor,recipientId:'editor',expectedGrantVersion:editorGrant.version,operationId:'link-open-editor-removal');
        final current=await service.projectLinkSettings(operation:management,project:descriptor);
        await service.changeProjectLink(operation:management,project:descriptor,expected:current,operationId:'link-open-editor-disable',generalAccess:'restricted',enabled:false);management.dispose();
        await openSharedActions();await tap(find.text('Refresh access'));
        await waitFor(()=>find.byKey(const Key('daw_view_only_banner')).evaluate().isNotEmpty && find.textContaining('Checking access…').evaluate().isEmpty);
        await record('link-disabled-draft-preserved',{'draft_tempo':128,'cloud_revision':6});
        final protected=await inventory(editorDirectory);
        await openSharedActions();await tap(find.text('Save a copy'));
        await waitFor(()=>find.byKey(const Key('daw_view_only_banner')).evaluate().isEmpty && _editor.evaluate().isNotEmpty);
        await readyEditor();await editTempo(bpm:130);await back();expect(await inventory(editorDirectory),protected);
        // Share manages the accepted snapshot while ordinary Owner Auto saving
        // continues independently, followed by the existing passive timer check.
        await CloudSyncPreferences.saveMode(CloudSyncMode.auto);
        account('owner');await deviceOpen(ownerDirectory,takeCloud:true);
        Future<void> elapseOwner(Duration duration)async {final clock=Stopwatch()..start();while(clock.elapsed<duration){await tester.pump(const Duration(milliseconds:100));}}
        int ownerInitializations()=>transport.outcomes.where((r)=>r['method']=='POST' && '${r['path']}'.endsWith('/upload-sessions')).length;
        var writesBefore=ownerInitializations();await elapseOwner(const Duration(seconds:61));
        expect(ownerInitializations(),writesBefore,reason:'Clean Owner startup must not publish');
        final explicitBase=(await state())['cloud_projects'][0]['document_revision'] as int;
        await editTempo(bpm:132);await tap(_semantic('daw.export'));await tap(find.byKey(const Key('daw_owner_share')));
        await waitFor(()=>find.byKey(const ValueKey('cloud_share_recipient')).evaluate().isNotEmpty,attempts:600);
        expect(find.byKey(const ValueKey('cloud_prepare_publish')),findsNothing);
        await waitFor(()=>!ProjectManager.cloudProjectSyncInFlight.value.contains('cp-1') &&
          (jsonDecode(File('${ownerDirectory.path}/project.json').readAsStringSync()) as Map)['cloudDocumentRevision']==explicitBase+1,attempts:600);
        expect(ownerInitializations(),writesBefore+1,reason:'Share must not add a second upload to the ordinary Auto save');
        await record('link-owner-share-during-auto-save');await closeShare();
        // Tempo Apply is an explicit device Save and preserves the established
        // immediate Owner Auto request. Test the passive timer with a real gain
        // gesture, which goes through autosave rather than explicit Save.
        writesBefore=ownerInitializations();
        final autoBase=(await state())['cloud_projects'][0]['document_revision'] as int;
        final oldGain=tester.widget<AudioCanvasTimeline>(find.byType(AudioCanvasTimeline)).rowGain.first;
        await tester.drag(find.byKey(const ValueKey('timeline_tablet_row_gain_0')),const Offset(-30,0), pointer: nativeGesturePointer++);
        await tester.pump(const Duration(milliseconds:300));
        expect(tester.widget<AudioCanvasTimeline>(find.byType(AudioCanvasTimeline)).rowGain.first,isNot(oldGain));
        await elapseOwner(const Duration(seconds:55));expect(ownerInitializations(),writesBefore,reason:'Owner passive Auto retains its sixty-second debounce');
        await elapseOwner(const Duration(seconds:15));
        await waitFor(()=>!ProjectManager.cloudProjectSyncInFlight.value.contains('cp-1') && ownerInitializations()>writesBefore,attempts:600);
        expect((await state())['cloud_projects'][0]['document_revision'],autoBase+1);
        expect((await ProjectManager.readProjectJson(ownerDirectory))['cloudDocumentRevision'],autoBase+1);
        expect(ownerInitializations(),writesBefore+1);
        await record('link-owner-full-auto-timer',{'cloud_revision':autoBase+1,'single_follow_up':true,'real_gain_gesture':true});
        await back();await CloudSyncPreferences.saveMode(CloudSyncMode.manual);
        await control('disable-sharing');await control('disable');await control('restore-backend');await control('enable');await control('enable-sharing');
        account('editor');await deviceOpen(editorDirectory);expect(find.byKey(const Key('daw_view_only_banner')),findsOneWidget);await back();
        expect(await inventory(editorDirectory),protected);
        await deliveredEmails();report['completed']=true;await record('link-sharing-complete');return;
      }
      if (_editorSharing) {
        report['journey'] = 'Owner UI preparation → Viewer/Editor invitations → Shared discovery → Editor publication → Owner UI removal';
        await CloudSyncPreferences.saveMode(CloudSyncMode.manual);
        final starting = await bundle('editor-sharing-existing', builtInEffect: true);
        // Setup an existing legacy Original, not a prepared group or grant.
        await control('existing-original', {'bundle_path': starting.path});
        final ownerDir = await ProjectBundleImport.importMixroomBundle(
          bundleFile: starting, audioStrategy: ImportAudioStrategy.keepAsBundled);
        final initial = await ProjectManager.readProjectJson(ownerDir);
        initial['cloudProjectId'] = 'cp-1'; initial['cloudDocumentRevision'] = 4;
        initial['cloudChangeFingerprint'] = ProjectCompatibilityService.cloudChangeFingerprint(initial);
        await ProjectManager.writeProjectJson(ownerDir, initial);
        void account(String user) {
          auth = _Auth((config['bearers'] as Map)[user] as String, account: user);
          auths.add(auth);
        }
        Future<void> ownerPanel() async {
          await mount(cloud: false); await tap(find.text('Cloud'));
          final card = find.byKey(const ValueKey('cloud_project_card_cp-1'));
          await waitFor(() => card.hitTestable().evaluate().isNotEmpty);
          await tap(find.descendant(of: card, matching: find.byType(IconButton)).first);
          await tap(find.text('Share project'));
          await waitFor(() => find.text('Manage access').evaluate().isNotEmpty ||
            find.text('Prepare for sharing').evaluate().isNotEmpty ||
            find.byKey(const ValueKey('cloud_share_recipient')).evaluate().isNotEmpty);
          if (find.text('Manage access').evaluate().isNotEmpty) await tap(find.text('Manage access'));
        }
        Future<void> invite(String user, String role) async {
          await waitFor(() => find.byKey(const ValueKey('cloud_share_recipient')).evaluate().isNotEmpty);
          final field = find.byKey(const ValueKey('cloud_share_recipient'));
          tester.state<EditableTextState>(find.descendant(of: field, matching: find.byType(EditableText)))
            .userUpdateTextEditingValue(TextEditingValue(text: '@$user', selection: TextSelection.collapsed(offset: user.length + 1)), SelectionChangedCause.keyboard);
          await tester.pump();
          await tap(find.byKey(const ValueKey('cloud_share_role')));
          await tap(find.byKey(ValueKey('cloud_share_role_$role')));
          await record('editor-sharing-invite-$role-ready');
          await tap(find.byKey(const ValueKey('cloud_share_send')));
          await waitFor(() => find.text('${role == 'editor' ? 'Edit' : 'View'} access granted.').evaluate().isNotEmpty);
          await waitFor(() => find.byKey(ValueKey('cloud_person_$user')).evaluate().isNotEmpty);
        }
        Future<void> removeEditor() async {
          await waitFor(() => find.byKey(const ValueKey('cloud_person_editor')).evaluate().isNotEmpty);
          await tap(find.byKey(const ValueKey('cloud_person_menu_editor')));
          await tap(find.byKey(const ValueKey('cloud_remove_menu_editor')));
          await record('editor-sharing-remove-confirmation');
          expect(find.text('Remove Edit access for @editor?'), findsOneWidget);
          await tap(find.byKey(const ValueKey('cloud_remove_confirm')));
          await waitFor(() => find.text('Removal confirmed.').evaluate().isNotEmpty &&
            find.byKey(const ValueKey('cloud_person_editor')).evaluate().isEmpty);
        }
        Future<void> action(String title) async {
          await openSharedActions(); await tap(find.text(title));
        }
        var discoveries = 0;
        Future<void> sharedOpen() async {
          await mount(); await record('editor-sharing-discovery-${auth.account}-${++discoveries}'); await openCloud();
        }
        Future<void> openDevice(Directory directory) async {
          await mount(cloud: false);
          final name = (await ProjectManager.readProjectJson(directory))['name'];
          await tap(find.byWidgetPredicate((w) => w is Semantics &&
            (w.properties.label ?? '').startsWith('Open project $name,')));
          await readyEditor();
        }
        Future<int> revision() async => (await state())['cloud_projects'][0]['document_revision'] as int;
        await ownerPanel();
        await waitFor(() => find.byKey(const ValueKey('cloud_share_recipient')).evaluate().isNotEmpty, attempts: 600);
        expect(await revision(), 5);
        await invite('recipient', 'viewer');
        await invite('editor', _directAccess ? 'viewer' : 'editor');
        final oldInvitation = Map<String, dynamic>.from(transport.invitationPayload!);
        if (_directAccess) {
          await tap(find.byKey(const ValueKey('cloud_share_close')));
          account('editor'); await sharedOpen();
          final initialViewer = await cache();
          final protectedBefore = await inventory(initialViewer);
          await playback('direct-access-viewer-before-request');
          await action('Request Edit Access');
          await waitFor(()=>find.byKey(const Key('cloud_request_edit')).evaluate().isNotEmpty);
          await tap(find.byKey(const Key('cloud_request_edit')));
          await waitFor(()=>find.text('Pending…').evaluate().isNotEmpty);
          await record('direct-access-request-pending');
          await deliveredEmails();
          await tap(find.byKey(const Key('cloud_access_panel_close'))); await back();
          expect(await inventory(initialViewer), protectedBefore);
          account('owner'); await ownerPanel(); await tap(find.byKey(const Key('cloud_review_requests')));
          await waitFor(()=>find.byKey(const ValueKey('cloud_edit_decline_editor')).evaluate().isNotEmpty);
          await tap(find.byKey(const ValueKey('cloud_edit_decline_editor')));
          await tap(find.byKey(const Key('cloud_edit_decision_confirm')));
          await waitFor(()=>find.text('No pending requests.').evaluate().isNotEmpty);
          await record('direct-access-owner-declined'); await deliveredEmails();
          await tap(find.byKey(const Key('cloud_access_panel_close'))); await tap(find.byKey(const ValueKey('cloud_share_close')));
          account('editor'); await sharedOpen();
          await action('Request Edit Access');
          await waitFor(()=>find.text('Request again').evaluate().isNotEmpty);
          await tap(find.byKey(const Key('cloud_request_edit')));
          await waitFor(()=>find.text('Pending…').evaluate().isNotEmpty);
          await deliveredEmails();await tap(find.byKey(const Key('cloud_access_panel_close')));await back();
          account('owner');await ownerPanel();await tap(find.byKey(const Key('cloud_review_requests')));
          await waitFor(()=>find.byKey(const ValueKey('cloud_edit_approve_editor')).evaluate().isNotEmpty);
          await tap(find.byKey(const ValueKey('cloud_edit_approve_editor')));
          await tap(find.byKey(const Key('cloud_edit_decision_confirm')));
          await waitFor(()=>find.text('No pending requests.').evaluate().isNotEmpty);
          await record('direct-access-owner-approved');await deliveredEmails();
          await tap(find.byKey(const Key('cloud_access_panel_close')));
          await waitFor(()=>find.byKey(const ValueKey('cloud_person_editor')).evaluate().isNotEmpty);
          expect(await inventory(initialViewer), protectedBefore);
        }
        await record('editor-sharing-owner-people-both-roles');
        await tap(find.byKey(const ValueKey('cloud_share_close')));
        final messages = await deliveredEmails();
        if(_directAccess) {
          expect(messages.length,greaterThanOrEqualTo(5));
        } else {
          expect(messages, hasLength(2));
        }
        expect(messages.last['TextBody'], contains('Edit access'));
        await File('${artifacts.path}/editor-invitation-email.html').writeAsString(messages.last['HtmlBody'] as String);
        account('editor'); await sharedOpen();
        expect(find.text('Edit access'), findsOneWidget);
        final editorDir = await cache(), editorId = (await cachedJson())['projectId'];
        await playback('editor-sharing-editor-native-playback');
        await editTempo(); await action('Save to cloud');
        await waitFor(() => find.textContaining('Up to date in cloud').evaluate().isNotEmpty, attempts: 600);
        expect(await revision(), 6); expect((await cachedJson())['cloudDocumentRevision'], 6);
        expect((await cachedJson())['tempoBpm'], 126);
        await record('editor-sharing-manual-publication', {'revision': 6, 'local_id': editorId});
        await back();
        account('recipient'); await sharedOpen();
        final viewerDir = await cache();
        expect(find.byKey(const Key('daw_view_only_banner')), findsOneWidget);
        expect((await cachedJson())['tempoBpm'], 126); expect((await cachedJson())['cloudDocumentRevision'], 6);
        await playback('editor-sharing-viewer-delivery'); await back();
        account('owner'); await mount(cloud: false); await tap(find.text('Cloud'));
        await tap(find.byKey(const ValueKey('cloud_project_card_cp-1'))); await readyEditor();
        expect((await ProjectManager.readProjectJson(ownerDir))['tempoBpm'], 126);
        expect((await ProjectManager.readProjectJson(ownerDir))['cloudDocumentRevision'], 6);
        await playback('editor-sharing-owner-delivery'); await back();
        if(_directAccess){
          await ownerPanel();
          await tap(find.byKey(const ValueKey('cloud_person_menu_editor')));
          await record('direct-access-owner-role-menu');
          await tap(find.byKey(const ValueKey('cloud_change_viewer_editor')));
          await record('direct-access-owner-downgrade-confirmation');
          await tap(find.byKey(const Key('cloud_role_confirm')));
          await waitFor(()=>find.text('Access change confirmed. Refreshing current access.').evaluate().isNotEmpty);
          await tap(find.byKey(const ValueKey('cloud_person_menu_editor')));
          await tap(find.byKey(const ValueKey('cloud_change_editor_editor')));
          await tap(find.byKey(const Key('cloud_role_confirm')));
          await waitFor(()=>find.text('Access change confirmed. Refreshing current access.').evaluate().isNotEmpty &&
            find.byKey(const ValueKey('cloud_person_menu_editor')).evaluate().isNotEmpty);
          await record('direct-access-owner-role-cycle');
          await tap(find.byKey(const ValueKey('cloud_share_close')));
        }
        account('editor'); await sharedOpen();
        expect((await cache()).path, editorDir.path); expect((await cachedJson())['projectId'], editorId);
        await editTempo(bpm: 132); await back();
        expect((await ProjectManager.readProjectJson(editorDir))['tempoBpm'], 132);
        expect(await revision(), 6);
        await waitFor(() => find.text('Saved on this device').evaluate().isNotEmpty);
        await record('editor-sharing-shared-device-draft');
        // Obtain a pinned token before removal to prove content resumes reauthorize.
        final manifestPath = gateway.resolve('/v1/cloud-projects/groups/cp-1/members/cp-1/downloads');
        final editorBearer = (config['bearers'] as Map)['editor'] as String;
        final manifest = await client.post(manifestPath, headers: {'Authorization': 'Bearer $editorBearer', 'Content-Type': 'application/json'}, body: '{}');
        expect(manifest.statusCode, 200);
        final token = jsonDecode(manifest.body)['transfer_token'] as String;
        account('owner'); await ownerPanel(); await removeEditor();
        final oldRemoval = Map<String, dynamic>.from(transport.removalPayload!);
        final removalMessages = await deliveredEmails();
        if(_directAccess) {
          expect(removalMessages.length,greaterThanOrEqualTo(7));
        } else {
          expect(removalMessages, hasLength(3));
        }
        expect(removalMessages.last['TextBody'], contains('Previously downloaded content'));
        await File('${artifacts.path}/editor-removal-email.html').writeAsString(removalMessages.last['HtmlBody'] as String);
        await record('editor-sharing-owner-ui-removed-editor');
        await tap(find.byKey(const ValueKey('cloud_share_close')));
        final objects = (await state())['counts']['objects'];
        expect((await client.post(manifestPath, headers: {'Authorization': 'Bearer $editorBearer', 'Content-Type': 'application/json'}, body: '{}')).statusCode, 403);
        for (final method in ['GET', 'HEAD']) {
          final request = http.Request(method, gateway.resolve('/v1/cloud-projects/downloads/content'))
            ..headers.addAll({'Authorization': 'Bearer $editorBearer', 'X-Mixroom-Download-Token': token, 'Range': 'bytes=0-15'});
          final denied = await client.send(request); expect(denied.statusCode, 403); await denied.stream.drain<void>();
        }
        expect((await state())['counts']['objects'], objects);
        account('editor'); await mount(cloud: false); await tap(find.text('Shared with Me'));
        await waitFor(() => find.text('No projects shared with you yet.').evaluate().isNotEmpty);
        await openDevice(editorDir);
        expect(find.byKey(const Key('daw_view_only_banner')), findsOneWidget);
        expect((await cachedJson())['tempoBpm'], 132);
        final protected = await inventory(editorDir);
        await playback('editor-sharing-revoked-device-playback');
        await action('Save a copy'); await readyEditor(); await editTempo(); await back();
        final copy = (await ProjectManager.listProjects()).singleWhere((p) => p.cloudProjectId == null && !SharedCloudCachePaths.isManaged(p.dir));
        await openDevice(copy.dir); expect(find.byKey(const Key('daw_view_only_banner')), findsNothing);
        expect((await ProjectManager.readProjectJson(copy.dir))['tempoBpm'], 126); await back();
        final protectedAfterCopy = await inventory(editorDir);
        expect(protectedAfterCopy, protected);
        await record('editor-sharing-revoked-draft-independent-copy', {'copy_id': copy.projectId, 'draft_tempo': 132, 'source_unchanged': true});
        account('owner'); await ownerPanel(); await invite('editor', 'editor');
        final ownerOperation = CloudDownloadOperation(auth);
        try {
          final project = service.snapshot!.cloudProjects.single;
          final before = await service.listProjectAccess(operation: ownerOperation, project: project);
          final current = before.grants.singleWhere((g) => g.recipient.userId == 'editor');
          await service.inviteProjectUser(operation: ownerOperation, project: project, recipient: '@editor', role: oldInvitation['role'] as String, operationId: oldInvitation['operation_id'] as String);
          await service.removeProjectAccess(operation: ownerOperation, project: project, recipientId: 'editor', operationId: oldRemoval['operation_id'] as String, expectedGrantVersion: oldRemoval['expected_grant_version'] as String);
          final after = await service.listProjectAccess(operation: ownerOperation, project: project);
          expect(after.grants.singleWhere((g) => g.recipient.userId == 'editor').version, current.version);
        } finally { ownerOperation.dispose(); }
        final reinvitationMessages = await deliveredEmails();
        if(_directAccess) {
          expect(reinvitationMessages.length,greaterThanOrEqualTo(7));
        } else {
          expect(reinvitationMessages, hasLength(4));
        }
        expect(reinvitationMessages.last['TextBody'], contains('Edit access'));
        await record('editor-sharing-old-retries-do-not-change-reinvitation');
        await tap(find.byKey(const ValueKey('cloud_share_close')));
        account('editor'); await mount();
        await tap(_cloudCard);
        await waitFor(() => _editor.evaluate().isNotEmpty || find.text('Project versions differ').evaluate().isNotEmpty);
        if (find.text('Project versions differ').evaluate().isNotEmpty) await tap(find.text('Take the cloud version'));
        await readyEditor(); await editTempo(bpm: 138);
        // Use the production Owner API consumer while the Editor stays open.
        // This only orchestrates the race; the earlier removal used actual UI.
        final ownerAuth = _Auth((config['bearers'] as Map)['owner'] as String); auths.add(ownerAuth);
        final removeOperation = CloudDownloadOperation(ownerAuth);
        try {
          final project = CloudProjectAccessItem.fromJson((await state())['cloud_projects'][0]);
          final people = await service.listProjectAccess(operation: removeOperation, project: project);
          final grant = people.grants.singleWhere((g) => g.recipient.userId == 'editor');
          if(_directAccess) {
            await service.changeProjectRole(operation:removeOperation,project:project,grant:grant,role:'viewer',operationId:const Uuid().v4());
          } else {
            await service.removeProjectAccess(operation: removeOperation, project: project, recipientId: 'editor', operationId: const Uuid().v4(), expectedGrantVersion: grant.version);
          }
        } finally { removeOperation.dispose(); }
        await action('Refresh access');
        await waitFor(() => find.text('View Only').evaluate().isNotEmpty);
        final recordAfterLoss = await SharedCloudCacheStore(library).readFor(editorDir, 'editor');
        expect(recordAfterLoss.currentRole, _directAccess?'viewer':'none');
        final recovery = await SharedCloudDraftRecovery.latest(recordAfterLoss);
        expect(recovery, isNotNull);
        expect((await ProjectManager.readProjectJson(recovery!))['tempoBpm'], 138);
        expect((await cachedJson())['cloudDocumentRevision'], 6);
        final settled = await inventory(editorDir);
        await playback('editor-sharing-live-removal-playback');
        final priorIds = (await ProjectManager.listProjects()).map((p) => p.projectId).toSet();
        await action('Save a copy'); await readyEditor();
        final liveCopy = (await ProjectManager.listProjects()).singleWhere((p) => !priorIds.contains(p.projectId));
        expect((await ProjectManager.readProjectJson(liveCopy.dir))['tempoBpm'], 138);
        expect(liveCopy.cloudProjectId, isNull);
        await back();
        expect(await inventory(editorDir), settled);
        await File('${artifacts.path}/editor-sharing-source-comparisons.json').writeAsString(jsonEncode({'removed_draft_before': protected, 'removed_draft_after_copy': protectedAfterCopy, 'live_reduction_before': settled, 'live_reduction_after_copy': await inventory(editorDir), 'viewer_cache': viewerDir.path.split('/').last}));
        final finalMessages = await deliveredEmails();
        if(_directAccess){
          expect(finalMessages.where((m) => (m['TextBody'] as String).contains('Edit access')).length, greaterThanOrEqualTo(4));
          expect(finalMessages.where((m) => (m['TextBody'] as String).contains('Previously downloaded content')).length, 1);
        }else{
          expect(finalMessages.where((m) => (m['TextBody'] as String).contains('Edit access')).length, 2);
          expect(finalMessages.where((m) => (m['TextBody'] as String).contains('Previously downloaded content')).length, 2);
        }
        if(_directAccess){
          final ownerOp=CloudDownloadOperation(ownerAuth);
          final project=CloudProjectAccessItem.fromJson((await state())['cloud_projects'][0]);
          try{
            final people=await service.listProjectAccess(operation:ownerOp,project:project);
            await service.changeProjectRole(operation:ownerOp,project:project,grant:people.grants.singleWhere((g)=>g.recipient.userId=='editor'),
              role:'editor',operationId:const Uuid().v4());
          }finally{ownerOp.dispose();}
          await mount();await tap(_cloudCard);
          await waitFor(()=>_editor.evaluate().isNotEmpty || find.text('Project versions differ').evaluate().isNotEmpty);
          if(find.text('Project versions differ').evaluate().isNotEmpty)await tap(find.text('Take the cloud version'));
          await readyEditor();await editTempo(bpm:146);
          final before=(await state())['cloud_facts'];
          transport.beforePut=()async{
            final op=CloudDownloadOperation(ownerAuth);
            try{final people=await service.listProjectAccess(operation:op,project:project);
              await service.changeProjectRole(operation:op,project:project,grant:people.grants.singleWhere((g)=>g.recipient.userId=='editor'),
                role:'viewer',operationId:const Uuid().v4());
            }finally{op.dispose();}
          };
          await action('Save to cloud');await waitFor(()=>find.text('View Only').evaluate().isNotEmpty,attempts:600);
          final retained=await SharedCloudCacheStore(library).readFor(editorDir,'editor');
          final saved=await SharedCloudDraftRecovery.latest(retained);
          expect((await ProjectManager.readProjectJson(saved!))['tempoBpm'],146);
          expect(await revision(),6);
          final after=(await state())['cloud_facts'];expect(after['completed_receipts'],before['completed_receipts']);
          expect(after['owner_quota']['reserved_bytes'],0);
          await record('direct-access-pending-upload-downgrade',{'private_tempo':146,'revision':6,'reservation_released':true});
          final frozen=await inventory(editorDir);
          await control('disable-sharing');await control('disable');
          await back();await openDevice(editorDir);expect(find.text('View Only'),findsOneWidget);
          await playback('direct-access-disabled-protected-cache');await back();expect(await inventory(editorDir),frozen);
          await control('enable');await control('enable-sharing');
          await openDevice(editorDir);expect(find.text('View Only'),findsOneWidget);await back();
          await record('direct-access-disable-restore-protection');
        }
        report['completed'] = true; await record('editor-sharing-complete'); return;
      }
      if (_accessRefresh) {
        report['journey'] = 'Editor foreground/explicit access refresh → private preservation → protected copy';
        var revision = await publish(await bundle('refresh-first', builtInEffect: true));
        await control('grant-editor');
        auth = _Auth((config['bearers'] as Map)['editor'] as String, account: 'editor'); auths.add(auth);
        Future<void> openDestination() async {
          await mount(cloud: false);
          await deliverNativeUrl('mixroom://projects/cp-1/members/cp-1');
          await tester.pump(const Duration(milliseconds: 500));
          await OpenMixroomService.init();
          await waitFor(() => _editor.evaluate().isNotEmpty);
          await readyEditor();
        }
        Future<void> action(String text) async {
          await openSharedActions();
          await tap(find.text(text));
        }
        Future<void> refresh() async {
          await action('Refresh access');
          await waitFor(() => find.textContaining('Checking access…').evaluate().isEmpty);
        }
        await openDestination();
        final source = await cache();
        final initial = await cachedJson();
        await playback('refresh-editor-native-playback');
        final firstInventory = await inventory(source);
        final gets = transport.contentRequests;
        final firstCheckStarted = Completer<void>(), releaseFirstCheck = Completer<void>();
        transport.beforeManifest = () async { firstCheckStarted.complete(); await releaseFirstCheck.future; };
        await action('Refresh access');
        await waitFor(() => firstCheckStarted.isCompleted);
        await record('refresh-checking-status');
        releaseFirstCheck.complete();
        await waitFor(() => find.textContaining('Checking access…').evaluate().isEmpty);
        transport.beforeManifest = null;
        expect(transport.contentRequests, gets);
        expect(await inventory(source), firstInventory);
        await record('refresh-same-role-no-source-write');
        await editTempo();
        revision = await publish(await bundle('refresh-newer', frequency: 330));
        await refresh();
        expect(find.textContaining('A newer cloud revision is available'), findsOneWidget);
        expect((await cachedJson())['cloudDocumentRevision'], initial['cloudDocumentRevision']);
        expect((await cachedJson())['tempoBpm'], 126);
        await record('refresh-new-publication-keeps-draft-base', {'cloud_revision': revision, 'cached_revision': initial['cloudDocumentRevision']});
        await control('disable');
        await refresh();
        expect(find.text('Edit access'), findsOneWidget);
        expect(find.textContaining('Access check unavailable'), findsOneWidget);
        await editTempo(bpm: 128);
        await control('restore-backend'); await control('enable');
        await refresh();
        // A retained-file failure must freeze immediately and expose recovery.
        final store = SharedCloudCacheStore(await ProjectManager.libraryDirectory());
        final savedRegistry = await store.file.readAsString();
        await store.file.writeAsString('{invalid test-owned registry');
        await control('downgrade-editor');
        binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await tester.pump();
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await waitFor(() => find.text('View Only').evaluate().isNotEmpty);
        await waitFor(() => find.textContaining('Draft recovery failed').evaluate().isNotEmpty);
        await record('refresh-foreground-loss-recovery-required');
        await store.file.writeAsString(savedRegistry);
        await action('Retry draft recovery');
        await waitFor(() => find.textContaining('Draft recovery failed').evaluate().isEmpty);
        expect(find.descendant(of: find.byKey(const Key('daw_view_only_banner')), matching: find.textContaining('Retry draft recovery')), findsNothing, reason: 'Successful preservation clears only the settled recovery warning');
        final retained = await store.readFor(source, 'editor');
        expect(retained.currentRole, 'viewer');
        expect(retained.verified.revision, initial['cloudDocumentRevision']);
        final recovery = await SharedCloudDraftRecovery.latest(retained);
        expect(recovery, isNotNull);
        final recoveredDraft = await ProjectManager.readProjectJson(recovery!);
        expect(recoveredDraft['tempoBpm'], 128);
        expect((((recoveredDraft['master'] as Map)['effects'] as Map)['effects'] as List).any((effect) => (effect as Map)['effectId'] == 'EQ Parametric'), true,
          reason: 'Private recovery retains the fixture’s real native master effect without writing source content');
        final protectedSource = await inventory(source);
        await File('${artifacts.path}/refresh-source-before.json').writeAsString(jsonEncode(protectedSource));
        await playback('refresh-downgraded-native-playback');
        await tester.tap(_semantic('daw.tempo_settings'), warnIfMissed: false, pointer: nativeGesturePointer++); await tester.pump();
        final tempoEntry = find.ancestor(of: find.byIcon(Icons.dialpad_rounded), matching: find.byType(IconButton));
        expect(tester.widget<IconButton>(tempoEntry).onPressed, isNull);
        await tester.tap(find.byIcon(Icons.dialpad_rounded), warnIfMissed: false, pointer: nativeGesturePointer++); await tester.pump();
        expect(find.byType(Dialog), findsNothing);
        expect(await inventory(source), protectedSource);
        await tester.tap(_semantic('daw.tempo_settings'), warnIfMissed: false, pointer: nativeGesturePointer++); await tester.pump();
        await control('grant-editor');
        await refresh();
        expect(find.text('View Only'), findsOneWidget);
        expect((await store.readFor(source, 'editor')).currentRole, 'viewer');
        await record('refresh-does-not-live-upgrade');
        await control('revoke-editor');
        await refresh();
        expect((await store.readFor(source, 'editor')).currentRole, 'none');
        expect(transport.contentRequests, gets);
        await record('refresh-explicit-revocation');
        await action('Save a copy'); await readyEditor();
        expect(find.byKey(const Key('daw_view_only_banner')), findsNothing);
        await editTempo(); await back();
        final copy = (await ProjectManager.listProjects()).where((p) => !SharedCloudCachePaths.isManaged(p.dir) && p.cloudProjectId == null).single;
        expect((await ProjectManager.readProjectJson(copy.dir))['tempoBpm'], 126);
        expect(await inventory(source), protectedSource);
        await File('${artifacts.path}/refresh-source-after.json').writeAsString(jsonEncode(await inventory(source)));
        await record('refresh-independent-copy', {'copy_id': copy.projectId, 'source_unchanged': true});
        for (final committed in [false, true]) {
          await resetLibrary();
          revision = await publish(await bundle(committed ? 'refresh-committed-race' : 'refresh-upload-race'));
          await control('grant-editor');
          await openDestination();
          await editTempo();
          final raceSource = await cache();
          final paused = Completer<void>(), release = Completer<void>();
          if (committed) {
            transport.afterCompletion = () async { paused.complete(); await release.future; };
          } else {
            transport.beforePut = () async { paused.complete(); await release.future; };
          }
          await action('Save to cloud');
          await waitFor(() => paused.isCompleted, reason: 'Publication race did not reach its requested boundary');
          final raceStore = SharedCloudCacheStore(await ProjectManager.libraryDirectory());
          final raceRegistry = await raceStore.file.readAsString();
          if (committed) await raceStore.file.writeAsString('{invalid test-owned registry');
          await control('downgrade-editor');
          await refresh();
          expect(find.text('View Only'), findsOneWidget);
          if (committed) expect(find.textContaining('Draft recovery failed'), findsOneWidget);
          release.complete();
          await waitFor(() => !ProjectManager.cloudProjectSyncInFlight.value.contains('cp-1'));
          await tester.pump(const Duration(seconds: 2));
          if (committed) {
            await waitFor(() => find.textContaining('Published;').evaluate().isNotEmpty);
            await raceStore.file.writeAsString(raceRegistry);
            await action('Retry draft recovery');
            await waitFor(() => find.textContaining('Draft recovery failed').evaluate().isEmpty);
            await action('Recover cloud save');
            await waitFor(() => find.textContaining('Published;').evaluate().isEmpty);
          }
          final raceRecord = await raceStore.readFor(raceSource, 'editor');
          expect(raceRecord.currentRole, 'viewer');
          expect(raceRecord.verified.revision, revision + (committed ? 1 : 0));
          expect((await state())['cloud_projects'][0]['document_revision'], revision + (committed ? 1 : 0));
          expect((await ProjectManager.readProjectJson(raceSource))['tempoBpm'], 126);
          expect(await SharedCloudDraftRecovery.latest(raceRecord), isNotNull);
          await record(committed ? 'refresh-committed-receipt-remains-viewer' : 'refresh-active-upload-aborted-draft-kept', {'revision': raceRecord.verified.revision});
          await back();
        }
        await resetLibrary();
        await publish(await bundle('refresh-back-race'));
        await control('grant-editor');
        await openDestination(); await editTempo();
        final backSource = await cache();
        final backStore = SharedCloudCacheStore(await ProjectManager.libraryDirectory());
        final backRecord = await backStore.readFor(backSource, 'editor');
        // Exercise the actual native live-input target, including beta builds
        // whose DAW MIDI editing is disabled. No audio or permission is mocked.
        final nativeRowId = ((await JuceAudioEngine.getRows()).first['rowId'] as num).toInt();
        expect(await JuceAudioEngine.armLiveMidiInstrumentRow(rowId: nativeRowId,
          instrumentId: 'mixroom.basic_synth', instrumentName: 'Basic Synth'), true);
        expect(await JuceAudioEngine.sendLiveMidiInputEvent(noteOn: true, channel: 1, pitch: 60, velocity: 0.001), true);
        await JuceAudioEngine.sendLiveMidiInputEvent(noteOn: false, channel: 1, pitch: 60, velocity: 0);
        final registryHeld = Completer<void>(), releaseRegistry = Completer<void>();
        final heldWrite = ProjectFileOperations.exclusive(backStore.root, () async {
          registryHeld.complete(); await releaseRegistry.future;
        });
        await registryHeld.future;
        await control('downgrade-editor');
        await action('Refresh access');
        await waitFor(() => find.text('View Only').evaluate().isNotEmpty);
        await tester.pump(const Duration(milliseconds: 300));
        final liveInputStillArmed = await JuceAudioEngine.sendLiveMidiInputEvent(
          noteOn: true, channel: 1, pitch: 60, velocity: 0.001);
        await JuceAudioEngine.sendLiveMidiInputEvent(noteOn: false, channel: 1, pitch: 60, velocity: 0);
        if (liveInputStillArmed) {
          // Release only this test-owned lock even when reproducing the defect.
          releaseRegistry.complete(); await heldWrite;
          await JuceAudioEngine.disarmLiveMidiInstrumentRow();
        }
        expect(liveInputStillArmed, false,
          reason: 'Access loss quiesces native live input before waiting for registry retention');
        await record('refresh-native-input-quiesced-before-registry', {'native_input_rejected': true});
        await tester.tap(find.byKey(const Key('audio_editor_back_button')), pointer: nativeGesturePointer++);
        await tester.pump(const Duration(milliseconds: 500));
        expect(_editor, findsOneWidget, reason: 'Back waits while access retention has not settled');
        await record('refresh-back-waits-for-access-retention');
        releaseRegistry.complete(); await heldWrite;
        await waitFor(() => _editor.evaluate().isEmpty);
        final backRecovery = await SharedCloudDraftRecovery.latest(backRecord);
        expect(backRecovery, isNotNull);
        expect((await ProjectManager.readProjectJson(backRecovery!))['tempoBpm'], 126);
        await record('refresh-back-preserves-unsaved-draft');
        await resetLibrary();
        await publish(await bundle('refresh-session-race'));
        await control('grant-editor');
        await openDestination(); await editTempo();
        final sessionSource = await cache();
        final sessionRecord = await SharedCloudCacheStore(await ProjectManager.libraryDirectory()).readFor(sessionSource, 'editor');
        final waiting = Completer<void>(), late = Completer<void>();
        transport.beforeManifest = () async { waiting.complete(); await late.future; };
        await action('Refresh access');
        await waitFor(() => waiting.isCompleted);
        auth.restore(session: 'replacement');
        late.complete();
        await waitFor(() => find.textContaining('Checking access…').evaluate().isEmpty);
        await waitFor(() => find.textContaining('Your session changed').evaluate().isNotEmpty);
        expect(await SharedCloudDraftRecovery.latest(sessionRecord), isNotNull);
        await record('refresh-session-replacement-private-work-kept');
        report['completed'] = true;
        return;
      }
      if (_editorAutoPublication) {
        report['journey'] = 'Editor real Auto scheduling → publication → Owner/Viewer delivery';
        final first = await bundle('editor-auto-first', builtInEffect: true,
          missingMidiRender: _editorTimerPublication);
        var revision = await publish(first);
        await control('grant-editor');
        auth = _Auth((config['bearers'] as Map)['editor'] as String, account: 'editor');
        auths.add(auth);
        entitlement.enforce = true; // A Free recipient still publishes against Owner quota.
        Future<void> openDestination() async {
          await mount(cloud: false);
          await deliverNativeUrl('mixroom://projects/cp-1/members/cp-1');
          await tester.pump(const Duration(milliseconds: 500));
          await OpenMixroomService.init();
          await waitFor(() => _editor.evaluate().isNotEmpty || find.text('Project versions differ').evaluate().isNotEmpty);
          if (find.text('Project versions differ').evaluate().isNotEmpty) await tap(find.text('Keep this device'));
          await readyEditor();
        }
        Future<void> action(String text) async {
          await openSharedActions();
          await tap(find.text(text));
        }
        Future<void> elapse(Duration duration) async {
          final elapsed = Stopwatch()..start();
          while (elapsed.elapsed < duration) { await tester.pump(const Duration(milliseconds: 100)); }
        }
        int writes() => transport.outcomes.where((r) => r['method'] == 'POST' && '${r['path']}'.endsWith('/upload-sessions')).length;
        await openDestination();
        final source = await cache();
        final localId = (await cachedJson())['projectId'];
        int localRevision() => (jsonDecode(File('${source.path}/project.json').readAsStringSync()) as Map)['cloudDocumentRevision'] as int;
        Future<void> accepted(int expected) async {
          await waitFor(() => localRevision() == expected && !ProjectManager.cloudProjectSyncInFlight.value.contains('cp-1'),
            attempts: 1200, reason: 'Auto publication did not acknowledge revision $expected');
          expect((await state())['cloud_projects'][0]['document_revision'], expected);
        }
        final startupJson = await cachedJson();
        await playback('editor-auto-native-playback');
        final initialWrites = writes();
        if (!_editorExitPublication) {
        await elapse(const Duration(seconds: 61));
        await File('${artifacts.path}/editor-auto-startup-before.json').writeAsString(jsonEncode(startupJson));
        await File('${artifacts.path}/editor-auto-startup-after.json').writeAsString(jsonEncode(await cachedJson()));
        expect(writes(), initialWrites, reason: 'Clean startup/listening cannot initiate an upload');
        if (!_editorTimerPublication) {
          await back();
          await openDestination();
          await elapse(const Duration(seconds: 61));
          expect(writes(), initialWrites, reason: 'Clean Back/reopening cannot create an upload');
          expect(localRevision(), revision);
        }
        await record('editor-auto-clean-startup-no-upload');
        }
        if (_editorTimerPublication) {
          await action('Auto cloud saves');
          final started = Stopwatch()..start();
          final beforeWrites = writes();
          var postCommitAccessFailed = false;
          transport.afterCompletion = () async {
            transport.beforeManifest = () async {
              postCommitAccessFailed = true;
              throw http.ClientException('Test-owned post-commit access outage');
            };
          };
          await editTempo();
          await accepted(++revision);
          expect(postCommitAccessFailed, true);
          expect(started.elapsed, greaterThanOrEqualTo(const Duration(seconds: 59)));
          expect(writes(), beforeWrites + 1);
          expect((await cachedJson())['tempoBpm'], 126);
          await record('editor-normal-auto-interval', {
            'elapsed_milliseconds': started.elapsedMilliseconds,
            'revision': revision, 'initializations': writes() - beforeWrites,
            'post_commit_access_outage_acknowledged': postCommitAccessFailed,
          });
          await back();
          final writesAfterSave = writes();
          await mount(cloud: false);
          await tap(find.byWidgetPredicate((widget) => widget is Semantics &&
            (widget.properties.label ?? '').startsWith('Open project Owner Original,')));
          await readyEditor();
          expect((await cache()).path, source.path);
          expect((await cachedJson())['projectId'], localId);
          expect(localRevision(), revision);
          expect((await cachedJson())['tempoBpm'], 126);
          final reopened = await SharedCloudCacheStore(library).readFor(source, 'editor');
          expect(await reopened.hasLocalChanges(), false,
            reason: 'Reopening saved MIDI must not manufacture an unpublished draft');
          expect(((await cachedJson())['tracks'] as List).singleWhere(
            (track) => track['clipId'] == 'saved-midi-1')['fileName'],
            'saved-midi-placeholder.wav');
          await back();
          expect(writes(), writesAfterSave,
            reason: 'Clean Editor Back/reopen must not publish again');
          await record('editor-auto-saved-device-reopen', {'revision': revision, 'local_id': localId});
          for (final account in ['owner', 'recipient']) {
            auth = _Auth((config['bearers'] as Map)[account] as String, account: account);
            auths.add(auth);
            await openDestination();
            expect((await cachedJson())['tempoBpm'], 126);
            expect((await cachedJson())['cloudDocumentRevision'], revision);
            await playback('editor-timer-delivered-$account');
            if (account == 'owner') {
              final beforeShare = writes();
              await tap(_semantic('daw.export'));
              await tap(find.byKey(const Key('daw_owner_share')));
              await waitFor(() => find.byKey(const ValueKey('cloud_share_recipient')).evaluate().isNotEmpty ||
                  find.byKey(const ValueKey('cloud_prepare_publish')).evaluate().isNotEmpty);
              expect(find.byKey(const ValueKey('cloud_prepare_publish')), findsNothing,
                reason: 'Unchanged Owner reopening must manage the published snapshot without another upload');
              expect(find.byKey(const ValueKey('cloud_share_recipient')), findsOneWidget);
              expect(writes(), beforeShare);
              await record('owner-unchanged-reopening-shares-without-publication', {'revision': revision});
              await tap(find.byKey(const ValueKey('cloud_share_close')));
            }
            await back();
          }
          report['completed'] = true;
          return;
        }
        // Back must flush a dirty Auto draft even before the quiet timer fires.
        // Network work may finish after the route closes, using immutable bytes.
        await action('Auto cloud saves');
        final exitPut = Completer<void>(), releaseExitPut = Completer<void>();
        transport.beforePut = () async { exitPut.complete(); await releaseExitPut.future; };
        final exitWrites = writes();
        final immediateExit = Stopwatch()..start();
        await editTempo(bpm: 124);
        await back();
        expect(immediateExit.elapsed, lessThan(const Duration(seconds: 60)));
        await waitFor(() => exitPut.isCompleted, attempts: 200,
          reason: 'Back did not prepare the dirty Editor Auto save');
        expect(writes(), exitWrites + 1);
        releaseExitPut.complete();
        await accepted(++revision);
        await openDestination();
        expect((await cache()).path, source.path);
        expect((await cachedJson())['projectId'], localId);
        expect((await cachedJson())['tempoBpm'], 124);
        expect(localRevision(), revision);
        await record('editor-auto-immediate-back-publication-and-reopening', {'revision': revision, 'local_id': localId});
        if (_editorExitPublication) {
          await action('Manual cloud saves');
          await back();
          final acknowledgedSource = await inventory(source);
          for (final account in ['owner', 'recipient']) {
            auth = _Auth((config['bearers'] as Map)[account] as String, account: account);
            auths.add(auth);
            await openDestination();
            expect((await cachedJson())['tempoBpm'], 124);
            expect((await cachedJson())['cloudDocumentRevision'], revision);
            await playback('editor-exit-delivered-$account');
            await back();
          }
          expect(await inventory(source), acknowledgedSource,
            reason: 'Recipient delivery must not change the acknowledged Editor draft');
          await record('editor-exit-delivery-preserves-draft', {'revision': revision, 'local_id': localId});
          report['completed'] = true;
          return;
        }
        await action('Manual cloud saves');
        await editTempo();
        await elapse(const Duration(seconds: 61));
        expect(writes(), exitWrites + 1);
        expect(localRevision(), revision);
        expect((await cachedJson())['tempoBpm'], 126);
        await record('editor-manual-local-save-no-auto-upload');
        await action('Auto cloud saves');
        await accepted(++revision);
        // The draft has already been quiet for a minute in Manual mode. A fresh
        // actual edit must nevertheless observe the production sixty seconds.
        await editTempo(bpm: 128);
        final quietStart = Stopwatch()..start();
        final deferredWrites = writes();
        Finder loopControl(String label) => find.byWidgetPredicate((widget) =>
          widget is Semantics && widget.properties.label == label);
        await tap(loopControl('Enable loop'));
        await tap(_semantic('daw.transport.restart'));
        await tap(_semantic('daw.transport.play_pause'));
        final activeCallbacks = (await JuceAudioEngine.getEngineDiagnostics()).realtimeCallbackCount;
        await elapse(const Duration(seconds: 61));
        expect(writes(), deferredWrites, reason: 'Playback must defer Auto initialization');
        expect((await JuceAudioEngine.getEngineDiagnostics()).realtimeCallbackCount, greaterThan(activeCallbacks));
        await record('editor-auto-playback-deferred');
        binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await tap(_semantic('daw.transport.play_pause'));
        await tap(loopControl('Disable loop'));
        await elapse(const Duration(seconds: 61));
        expect(writes(), deferredWrites, reason: 'Background cannot initiate Auto publication');
        await record('editor-auto-background-deferred');
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await accepted(++revision);
        expect(quietStart.elapsed, greaterThanOrEqualTo(const Duration(seconds: 59)));
        await record('editor-auto-sixty-second-publication', {'revision': revision, 'quiet_milliseconds': quietStart.elapsedMilliseconds, 'local_id': localId});
        final putStarted = Completer<void>(), releasePut = Completer<void>();
        transport.beforePut = () async { throw const SocketException('Isolated transfer disconnect'); };
        await editTempo(bpm: 130);
        await waitFor(() => find.textContaining('Cloud save unavailable').evaluate().isNotEmpty &&
          !ProjectManager.cloudProjectSyncInFlight.value.contains('cp-1'),
          attempts: 1200, reason: 'Transient Auto transfer did not enter retry status');
        expect(await OwnerCloudPublication.hasIntent('editor', 'cp-1'), true);
        await record('editor-auto-retry-scheduled');
        final retriedOperation = transport.outcomes.lastWhere((r) => r['operation_id'] != null)['operation_id'];
        final retryStart = Stopwatch()..start();
        transport.beforePut = () async { putStarted.complete(); await releasePut.future; };
        await waitFor(() => putStarted.isCompleted, attempts: 2400, reason: 'Auto retry PUT did not begin');
        expect(retryStart.elapsed, greaterThanOrEqualTo(const Duration(seconds: 119)));
        expect(transport.outcomes.lastWhere((r) => r['operation_id'] != null)['operation_id'], retriedOperation);
        await record('editor-auto-two-minute-same-intent-retry', {'retry_milliseconds': retryStart.elapsedMilliseconds, 'operation_id': retriedOperation});
        await editTempo(bpm: 132);
        await record('editor-auto-edit-during-upload');
        releasePut.complete();
        await accepted(++revision);
        expect((await cachedJson())['tempoBpm'], 132);
        expect((await cachedJson())['cloudChangeFingerprint'], isNot(ProjectCompatibilityService.cloudChangeFingerprint(await cachedJson())));
        await accepted(++revision);
        expect((await cachedJson())['tempoBpm'], 132);
        final settledWrites = writes();
        await elapse(const Duration(seconds: 61));
        expect(writes(), settledWrites, reason: 'Only one follow-up is allowed for the newer draft');
        await record('editor-auto-coalesced-follow-up', {'revision': revision, 'local_id': localId});
        await action('Manual cloud saves');
        await back();
        for (final account in ['owner', 'recipient']) {
          auth = _Auth((config['bearers'] as Map)[account] as String, account: account);
          auths.add(auth);
          await openDestination();
          expect((await cachedJson())['tempoBpm'], 132);
          expect((await cachedJson())['cloudDocumentRevision'], revision);
          await playback('editor-auto-delivered-$account');
          await back();
        }
        auth = _Auth((config['bearers'] as Map)['editor'] as String, account: 'editor'); auths.add(auth);
        await openDestination();
        await action('Auto cloud saves');
        await control('disable-publication');
        await editTempo(bpm: 134);
        await waitFor(() => find.textContaining('Auto paused').evaluate().isNotEmpty, attempts: 1200);
        expect(localRevision(), revision);
        final disabledWrites = writes();
        await control('enable-publication');
        await elapse(const Duration(seconds: 61));
        expect(writes(), disabledWrites, reason: 'Server restore cannot silently unpause a terminal save');
        await record('editor-auto-server-disable-pause');
        await action('Save to cloud');
        await accepted(++revision);
        await record('editor-auto-explicit-retry-after-restore');
        // A prepared save can finish after Back, but cannot start its follow-up.
        final leavingPut = Completer<void>(), finishLeavingPut = Completer<void>();
        transport.beforePut = () async { leavingPut.complete(); await finishLeavingPut.future; };
        await editTempo(bpm: 136);
        await waitFor(() => leavingPut.isCompleted, attempts: 1200);
        await editTempo(bpm: 138);
        await back();
        final leavingWrites = writes();
        finishLeavingPut.complete();
        await accepted(++revision);
        await elapse(const Duration(seconds: 61));
        expect(writes(), leavingWrites);
        expect((await ProjectManager.readProjectJson(source))['tempoBpm'], 138);
        await record('editor-auto-prepared-back-no-follow-up', {'revision': revision});
        await openDestination();
        await accepted(++revision);
        // Lost success and a failed immediate status read retain the same intent.
        transport.loseCompletionResponse = true;
        await editTempo(bpm: 140);
        await waitFor(() => transport.loseCompletionResponse == false && !ProjectManager.cloudProjectSyncInFlight.value.contains('cp-1'), attempts: 1200);
        expect(await OwnerCloudPublication.hasIntent('editor', 'cp-1'), true);
        final uncertainWrites = writes();
        await action('Manual cloud saves');
        await back();
        await openDestination();
        await action('Auto cloud saves');
        await accepted(++revision);
        expect(writes(), uncertainWrites, reason: 'Restart recovery must not initialize another operation');
        await record('editor-auto-uncertain-restart-winning-receipt', {'revision': revision});
        // A competing Owner revision produces a persistent, non-modal conflict.
        await publish(first);
        await editTempo(bpm: 142);
        await waitFor(() => find.textContaining('Auto paused').evaluate().isNotEmpty, attempts: 1200);
        expect(find.text('Cloud project changed'), findsNothing);
        expect(localRevision(), revision);
        await record('editor-auto-nonmodal-conflict');
        await action('Resolve cloud conflict');
        await tap(find.text('Cancel'));
        expect(localRevision(), revision);
        await action('Resolve cloud conflict');
        await tap(find.text('Open latest'));
        await readyEditor(); revision++;
        expect(localRevision(), revision);
        expect((await cachedJson())['tempoBpm'], 120);
        expect((await cache()).path, source.path);
        await playback('editor-auto-conflict-latest-playback');
        // Permission loss observed by Auto keeps the draft privately and freezes.
        await control('downgrade-editor');
        await editTempo();
        await waitFor(() => find.text('View Only').evaluate().isNotEmpty, attempts: 1200);
        final protectedSource = await inventory(source);
        await record('editor-auto-permission-loss', {'base_revision': revision});
        await playback('editor-auto-downgraded-playback');
        await action('Save a copy');
        await readyEditor(); await editTempo(); await back();
        final copy = (await ProjectManager.listProjects()).where((p) => !SharedCloudCachePaths.isManaged(p.dir) && p.cloudProjectId == null).single;
        expect((await ProjectManager.readProjectJson(copy.dir))['tempoBpm'], 126);
        expect(await inventory(source), protectedSource);
        await File('${artifacts.path}/editor-auto-source-comparison.json').writeAsString(jsonEncode({'before': protectedSource, 'after': await inventory(source), 'equal': true}));
        await record('editor-auto-independent-copy', {'copy_id': copy.projectId, 'source_files_unchanged': true});
        expect(offline.rejectedHosts.where((host) => !{'api.test', 'worker.test', 'objects.example'}.contains(host)), isEmpty);
        report['completed'] = true;
        await record('editor-auto-complete');
        return;
      }
      if (_editorPublication) {
        report['journey'] = 'Editor verified opening → actual manual Save to cloud → Owner/Viewer delivery';
        final first = await bundle('editor-manual-first', builtInEffect: true);
        var revision = await publish(first);
        auth = _Auth((config['bearers'] as Map)['owner'] as String);
        auths.add(auth);
        final ownerOperation = CloudDownloadOperation(auth);
        try {
          await service.inviteViewer(
            operation: ownerOperation,
            project: CloudProjectAccessItem.fromJson(
              ((await state())['cloud_projects'] as List).single,
            ),
            recipient: '@recipient',
            operationId: const Uuid().v4(),
          );
        } finally {
          ownerOperation.dispose();
        }
        await control('grant-editor');
        auth = _Auth(
          (config['bearers'] as Map)['editor'] as String,
          account: 'editor',
        );
        auths.add(auth);
        Future<void> openDestination() async {
          await mount(cloud: false);
          await deliverNativeUrl('mixroom://projects/cp-1/members/cp-1');
          await tester.pump(const Duration(milliseconds: 500));
          await OpenMixroomService.init();
          await waitFor(
            () =>
                _editor.evaluate().isNotEmpty ||
                find.text('Project versions differ').evaluate().isNotEmpty,
          );
          if (find.text('Project versions differ').evaluate().isNotEmpty) {
            await tap(find.text('Keep this device'));
          }
          await readyEditor();
        }

        Future<void> cloudSave() async {
          await openSharedActions();
          await tap(find.text('Save to cloud'));
        }

        Future<void> waitSaved(int accepted, {bool requireClean = true}) async {
          await waitFor(
            () =>
                find.text('Up to date in cloud').evaluate().isNotEmpty ||
                (!requireClean &&
                    find.text('Saved on this device').evaluate().isNotEmpty),
            reason: 'Editor manual publication was not acknowledged',
          );
          expect((await cachedJson())['cloudDocumentRevision'], accepted);
        }

        await openDestination();
        final source = await cache();
        final localId = (await cachedJson())['projectId'];
        await playback('editor-manual-playback');
        await editTempo();
        await cloudSave();
        await waitSaved(++revision);
        expect((await cachedJson())['tempoBpm'], 126);
        final firstFacts = await state();
        expect(firstFacts['cloud_projects'][0]['user_id'], 'owner');
        await record('editor-first-manual-publication', {
          'revision': revision,
          'tempo': 126,
          'local_id': localId,
        });
        final backgroundPut = Completer<void>();
        final finishBackgroundPut = Completer<void>();
        transport.beforePut = () async {
          backgroundPut.complete();
          await finishBackgroundPut.future;
        };
        await cloudSave();
        await backgroundPut.future.timeout(const Duration(seconds: 20));
        await record('editor-manual-uploading-paused');
        await back();
        finishBackgroundPut.complete();
        await waitFor(
          () => !ProjectManager.cloudProjectSyncInFlight.value.contains('cp-1'),
        );
        expect((await cachedJson())['cloudDocumentRevision'], ++revision);
        expect(await OwnerCloudPublication.hasIntent('editor', 'cp-1'), false);
        await record('editor-prepared-save-completed-after-back', {
          'revision': revision,
        });
        await openDestination();
        // A durable manual save survives normal Back. Disable publication with
        // the PUT paused, retain its pending intent, then restore and recover it.
        final leavingPut = Completer<void>();
        final resumeLeavingPut = Completer<void>();
        transport.beforePut = () async {
          leavingPut.complete();
          await resumeLeavingPut.future;
        };
        await cloudSave();
        await leavingPut.future.timeout(const Duration(seconds: 20));
        await back();
        await control('disable-publication');
        resumeLeavingPut.complete();
        await waitFor(
          () => !ProjectManager.cloudProjectSyncInFlight.value.contains('cp-1'),
        );
        expect((await cachedJson())['cloudDocumentRevision'], revision);
        expect(await OwnerCloudPublication.hasIntent('editor', 'cp-1'), true);
        await record('editor-back-disabled-pending-save-retained', {
          'revision': revision,
        });
        await control('restore-backend');
        await control('enable-publication');
        await openDestination();
        await cloudSave();
        await waitSaved(++revision, requireClean: false);
        await tester.pump(const Duration(seconds: 2));
        final resumedRecord = await SharedCloudCacheStore(
          await ProjectManager.libraryDirectory(),
        ).readFor(source, 'editor');
        expect(
          find.text('Saved on this device').evaluate().isNotEmpty,
          await resumedRecord.hasLocalChanges(),
        );
        await record('editor-back-save-compatible-restore-recovered', {
          'revision': revision,
        });
        // No Auto/exit publication; already-started manual saves are distinct.
        final requests = (await state())['counts']['app_upload_requests'];
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump(const Duration(seconds: 4));
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await back();
        expect((await state())['counts']['app_upload_requests'], requests);
        await openDestination();
        expect((await cache()).path, source.path);
        // A committed cloud save with failed local binding acknowledgement is
        // visible and recoverable; it must never publish again on recovery.
        final ackPut = Completer<void>();
        final finishAckPut = Completer<void>();
        transport.beforePut = () async {
          ackPut.complete();
          await finishAckPut.future;
        };
        await cloudSave();
        await ackPut.future.timeout(const Duration(seconds: 20));
        final changedBinding = await cachedJson();
        changedBinding['projectId'] = 'interrupted-local-binding';
        // Simulate external corruption only in this test-owned cache. Normal
        // persistence correctly rejects changing a published association.
        await ProjectFileOperations.exclusive(source, () async {
          await File('${source.path}/project.json').writeAsString(
            jsonEncode(changedBinding), flush: true,
          );
        });
        finishAckPut.complete();
        await waitFor(
          () => find
              .textContaining('Published; local sync metadata needs recovery')
              .evaluate()
              .isNotEmpty,
        );
        await waitFor(() => find.textContaining('Draft recovery failed').evaluate().isNotEmpty);
        expect(find.textContaining('Your session changed'), findsNothing);
        await record('editor-published-acknowledgement-recovery-required');
        changedBinding['projectId'] = localId;
        await ProjectFileOperations.exclusive(source, () async {
          await File('${source.path}/project.json').writeAsString(
            jsonEncode(changedBinding), flush: true,
          );
        });
        await openSharedActions();
        await record('editor-recover-cloud-save-menu');
        await tap(find.text('Recover cloud save'));
        await waitSaved(++revision, requireClean: false);
        await record('editor-published-acknowledgement-recovered', {
          'revision': revision,
        });
        // Consecutive saves update the live accepted base without a native reload.
        await cloudSave();
        await waitSaved(++revision);
        await record('editor-second-manual-publication', {
          'revision': revision,
        });
        final putStarted = Completer<void>();
        final releasePut = Completer<void>();
        transport.beforePut = () async {
          putStarted.complete();
          await releasePut.future;
        };
        await cloudSave();
        await putStarted.future.timeout(const Duration(seconds: 20));
        await editTempo(bpm: 132);
        releasePut.complete();
        await waitFor(
          () => find.text('Saved on this device').evaluate().isNotEmpty,
        );
        ++revision;
        expect((await cachedJson())['cloudDocumentRevision'], revision);
        await back();
        expect((await cachedJson())['tempoBpm'], 132);
        await record('editor-edit-during-upload-preserved', {
          'revision': revision,
          'draft_tempo': 132,
        });
        // Owner and Viewer consume the actual Editor publication through the
        // production manifest, Worker stream, Dart verifier and native opener.
        await CloudSyncPreferences.saveMode(CloudSyncMode.manual);
        for (final account in ['owner', 'recipient']) {
          auth = _Auth(
            (config['bearers'] as Map)[account] as String,
            account: account,
          );
          auths.add(auth);
          await openDestination();
          expect((await cachedJson())['cloudDocumentRevision'], revision);
          expect((await cachedJson())['tempoBpm'], 126);
          await playback('editor-publication-delivered-$account');
          await back();
        }
        await CloudSyncPreferences.saveMode(CloudSyncMode.auto);
        auth = _Auth(
          (config['bearers'] as Map)['editor'] as String,
          account: 'editor',
        );
        auths.add(auth);
        await openDestination();
        // The next manual intent publishes the retained 132 BPM draft.
        transport.loseCompletionResponse = true;
        await cloudSave();
        await waitFor(
          () =>
              find
                  .textContaining('could not be confirmed')
                  .evaluate()
                  .isNotEmpty ||
              find.textContaining('unavailable').evaluate().isNotEmpty,
        );
        ++revision;
        await record('editor-uncertain-completion-retained', {
          'revision': revision,
        });
        await back();
        // Application restart reads status before sending any bytes again.
        await mount(cloud: false);
        final name = (await ProjectManager.readProjectJson(source))['name'];
        await tap(
          find.byWidgetPredicate(
            (w) =>
                w is Semantics &&
                (w.properties.label ?? '').startsWith('Open project $name,'),
          ),
        );
        await waitFor(
          () =>
              _editor.evaluate().isNotEmpty ||
              find.text('Project versions differ').evaluate().isNotEmpty,
        );
        if (find.text('Project versions differ').evaluate().isNotEmpty) {
          await tap(find.text('Keep this device'));
        }
        await readyEditor();
        await cloudSave();
        await waitSaved(revision, requireClean: false);
        await tester.pump(const Duration(seconds: 2));
        final recoveredRecord = await SharedCloudCacheStore(
          await ProjectManager.libraryDirectory(),
        ).readFor(source, 'editor');
        expect(
          find.text('Saved on this device').evaluate().isNotEmpty,
          await recoveredRecord.hasLocalChanges(),
        );
        await record('editor-restart-receipt-recovery', {'revision': revision});
        // Competing Owner save keeps this draft/base and offers safe choices.
        await publish(first);
        await cloudSave();
        await waitFor(
          () => find.text('Cloud project changed').evaluate().isNotEmpty,
        );
        await record('editor-manual-conflict');
        await tap(find.text('Cancel'));
        expect((await cachedJson())['cloudDocumentRevision'], revision);
        await cloudSave();
        await waitFor(
          () => find.text('Cloud project changed').evaluate().isNotEmpty,
        );
        await tap(find.text('Open latest'));
        await readyEditor();
        revision++;
        expect((await cachedJson())['cloudDocumentRevision'], revision);
        expect((await cachedJson())['tempoBpm'], 120);
        expect((await cache()).path, source.path);
        await playback('editor-conflict-latest-native-playback');
        await record('editor-conflict-open-latest-private-recovery', {
          'revision': revision,
        });
        // Downgrade observed by the save freezes edits and preserves private work.
        await control('downgrade-editor');
        await cloudSave();
        await waitFor(() => find.text('View Only').evaluate().isNotEmpty);
        expect(find.text('Edit access'), findsNothing);
        await record('editor-manual-downgrade', {'base_revision': revision});
        final protectedSource = await inventory(source);
        await File('${artifacts.path}/editor-downgraded-source-before.json')
            .writeAsString(jsonEncode(protectedSource));
        await playback('editor-downgraded-listening');
        await openSharedActions();
        await tap(find.text('Save a copy'));
        await readyEditor();
        expect(find.byKey(const Key('daw_view_only_banner')), findsNothing);
        await editTempo();
        await back();
        final copy = (await ProjectManager.listProjects())
            .where(
              (p) =>
                  !SharedCloudCachePaths.isManaged(p.dir) &&
                  p.cloudProjectId == null,
            )
            .single;
        expect(
          (await ProjectManager.readProjectJson(copy.dir))['tempoBpm'],
          126,
        );
        expect(
          (await ProjectManager.readProjectJson(
            source,
          ))['cloudDocumentRevision'],
          revision,
        );
        final sourceAfter = await inventory(source);
        await File('${artifacts.path}/editor-downgraded-source-after.json')
            .writeAsString(jsonEncode(sourceAfter));
        expect(
          sourceAfter,
          protectedSource,
          reason: 'Downgraded listening/copy must preserve every source file and modification time',
        );
        await record('editor-manual-permission-loss-independent-copy', {
          'copy_id': copy.projectId,
          'source_files_unchanged': true,
        });
        expect(
          offline.rejectedHosts.where(
            (host) =>
                !{'api.test', 'worker.test', 'objects.example'}.contains(host),
          ),
          isEmpty,
        );
        report['completed'] = true;
        return;
      }
      if (_editorOpening) {
        report['journey'] =
            'Editor project URL → verified download → local draft';
        final first = await bundle('editor-first', builtInEffect: true);
        var revision = await publish(first);
        await control('grant-editor');
        auth = _Auth(
          (config['bearers'] as Map)['editor'] as String,
          account: 'editor',
        );
        auths.add(auth);
        await mount(cloud: false);
        var firstDestination = true;
        Future<void> openDestination() async {
          await deliverNativeUrl('mixroom://projects/cp-1/members/cp-1');
          if (firstDestination) {
            firstDestination = false;
            await tester.pump(const Duration(milliseconds: 500));
            await OpenMixroomService.init();
          }
          await readyEditor();
        }

        Future<void> openDevice(Directory directory) async {
          await mount(cloud: false);
          final name = (await ProjectManager.readProjectJson(
            directory,
          ))['name'];
          await tap(
            find.byWidgetPredicate(
              (w) =>
                  w is Semantics &&
                  (w.properties.label ?? '').startsWith('Open project $name,'),
            ),
          );
          await readyEditor();
        }

        await openDestination();
        final source = await cache();
        final sourceId = (await cachedJson())['projectId'];
        expect(SharedCloudCachePaths.isManaged(source), true);
        expect((await cachedJson())['cloudAccountId'], 'editor');
        expect((await cachedJson())['cloudDocumentRevision'], revision);
        expect(find.text('Edit access'), findsOneWidget);
        await playback('editor-verified-native-playback');
        await tap(_semantic('daw.project_settings'));
        expect(
          tester
              .widget<TextFormField>(
                find.byKey(const Key('project_settings_name_field')),
              )
              .enabled,
          false,
        );
        await tap(_semantic('daw.project_settings'));
        await record('editor-verified-destination', {
          'revision': revision,
          'local_project_id': sourceId,
        });
        final cloudBefore = (await state())['cloud_projects'];
        final cloudFactsBefore = (await state())['cloud_facts'];
        await editTempo();
        expect(
          tester
              .widget<AudioCanvasTimeline>(find.byType(AudioCanvasTimeline))
              .bpm,
          126,
        );
        await tap(_semantic('daw.transport.undo'));
        expect(
          tester
              .widget<AudioCanvasTimeline>(find.byType(AudioCanvasTimeline))
              .bpm,
          120,
        );
        await tap(_semantic('daw.transport.redo'));
        expect(
          tester
              .widget<AudioCanvasTimeline>(find.byType(AudioCanvasTimeline))
              .bpm,
          126,
        );
        await tester.longPress(_semantic('daw.transport.undo'), pointer: nativeGesturePointer++);
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('Version History'), findsNothing);
        // Without a history long-press handler, this gesture is a normal Undo.
        if (tester
                .widget<AudioCanvasTimeline>(find.byType(AudioCanvasTimeline))
                .bpm ==
            120) {
          await tap(_semantic('daw.transport.redo'));
        }
        await tester.tapAt(const Offset(20, 20), pointer: nativeGesturePointer++);
        await tester.pump(const Duration(milliseconds: 300));
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump(const Duration(seconds: 4));
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await back();
        expect((await cachedJson())['tempoBpm'], 126);
        expect((await cachedJson())['cloudDocumentRevision'], revision);
        await openDevice(source);
        expect((await cache()).path, source.path);
        expect((await cachedJson())['projectId'], sourceId);
        expect(find.text('Edit access'), findsOneWidget);
        await back();
        expect((await state())['cloud_projects'], cloudBefore);
        expect((await state())['cloud_facts'], cloudFactsBefore);
        expect((await state())['counts']['app_upload_requests'], 0);
        expect(
          await Directory('${source.path}/.mixroom_versions').exists(),
          false,
        );
        await record('editor-local-draft-reopened', {
          'tempo': 126,
          'base_revision': revision,
          'cloud_unchanged': true,
          'upload_requests': 0,
        });

        // A new publication remains separate from the draft's working base.
        final second = await bundle('editor-second', frequency: 440);
        for (final choice in [
          'Keep this device',
          'Cancel',
          'Take the cloud version',
          'Keep both',
        ]) {
          revision = await publish(second);
          await mount(cloud: false);
          await deliverNativeUrl('mixroom://projects/cp-1/members/cp-1');
          await waitFor(
            () => find.text('Project versions differ').evaluate().isNotEmpty,
          );
          await record(
            'editor-draft-${choice.replaceAll(' ', '-').toLowerCase()}',
          );
          await tap(find.text(choice));
          if (choice == 'Cancel') {
            expect(_editor, findsNothing);
            expect((await cachedJson())['tempoBpm'], 126);
            if (ProjectInvitationDestinations.instance.pending
                case final target?) {
              await ProjectInvitationDestinations.instance.clear(target);
            }
          } else {
            await readyEditor();
            if (choice == 'Keep this device') {
              expect((await cachedJson())['tempoBpm'], 126);
              expect(
                (await cachedJson())['cloudDocumentRevision'],
                lessThan(revision),
              );
            } else {
              expect((await cachedJson())['tempoBpm'], 120);
              expect((await cachedJson())['cloudDocumentRevision'], revision);
              expect((await cache()).path, source.path);
              expect((await cachedJson())['projectId'], sourceId);
              final privateRoot = Directory(
                '${source.parent.path}/.draft_recovery_v1',
              );
              expect(await privateRoot.exists(), true);
              expect(await privateRoot.list().length, greaterThan(0));
              if (choice == 'Keep both') {
                final independent = (await ProjectManager.listProjects()).where(
                  (p) => !SharedCloudCachePaths.isManaged(p.dir),
                );
                expect(independent.length, 1);
                expect(
                  (await ProjectManager.readProjectJson(
                    independent.single.dir,
                  ))['tempoBpm'],
                  126,
                );
              }
            }
            await editTempo();
            await back();
          }
        }
        // Definite loss of access persists before any offline fallback.
        await control('downgrade-editor');
        await openDevice(source);
        expect(find.text('View Only'), findsOneWidget);
        final protectedBefore = await inventory(source);
        await playback('editor-downgraded-viewer-playback');
        await back();
        expect(await inventory(source), protectedBefore);
        await control('disable');
        await openDevice(source);
        expect(find.text('View Only'), findsOneWidget);
        await back();
        expect(await inventory(source), protectedBefore);
        await control('enable');
        await control('revoke-editor');
        final fetchedBefore = transport.contentRequests;
        await deliverNativeUrl('mixroom://projects/cp-1/members/cp-1');
        await tester.pump(const Duration(seconds: 2));
        expect(_editor, findsNothing);
        expect(transport.contentRequests, fetchedBefore);
        if (ProjectInvitationDestinations.instance.pending case final target?) {
          await ProjectInvitationDestinations.instance.clear(target);
        }
        await openDevice(source);
        expect(find.text('View Only'), findsOneWidget);
        await back();
        await record('editor-downgrade-revocation-protected', {
          'base_preserved': true,
          'denied_request_objects': 0,
        });

        // A role upgrade must fetch a fresh verified publication before editing.
        await control('grant-editor');
        await mount(cloud: false);
        await deliverNativeUrl('mixroom://projects/cp-1/members/cp-1');
        await waitFor(
          () => find.text('Project versions differ').evaluate().isNotEmpty,
        );
        await tap(find.text('Take the cloud version'));
        await readyEditor();
        expect(find.text('Edit access'), findsOneWidget);
        await editTempo();
        await back();
        await control('disable');
        await openDevice(source);
        expect(find.text('Edit access'), findsOneWidget);
        expect((await cachedJson())['tempoBpm'], 126);
        await back();
        await control('restore-backend');
        await control('enable');
        await record('editor-upgrade-offline-disable-restore', {
          'last_verified_editor_retained': true,
          'draft_tempo': 126,
        });

        // Destination denial must persist even when delivery is then disabled.
        await control('revoke-editor');
        await deliverNativeUrl('mixroom://projects/cp-1/members/cp-1');
        await waitFor(
          () =>
              find.text('Could not open shared project').evaluate().isNotEmpty,
        );
        await tap(find.text('Cancel'));
        expect(
          (await SharedCloudCacheStore(
            library,
          ).readFor(source, 'editor')).currentRole,
          'none',
        );
        await control('disable');
        await openDevice(source);
        expect(find.text('View Only'), findsOneWidget);
        expect((await cachedJson())['tempoBpm'], 126);
        await back();
        await record('editor-destination-denial-offline-protected', {
          'draft_tempo': 126,
        });
        await control('enable');
        await control('grant-editor');
        await mount(cloud: false);
        await deliverNativeUrl('mixroom://projects/cp-1/members/cp-1');
        await waitFor(
          () => find.text('Project versions differ').evaluate().isNotEmpty,
        );
        await tap(find.text('Take the cloud version'));
        await readyEditor();
        await editTempo();
        await back();

        Future<void> replaceEditorEntry(bool enabled) async {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(seconds: 1));
          service.close();
          entitlement.dispose();
          transport = _Transport(
            gateway,
            IOClient(offline.createHttpClient(null)),
            backend: backend,
          );
          service = _Service(serviceListing, transport, editorEnabled: enabled);
          transports.add(transport);
          services.add(service);
          entitlement = _Entitlement(service);
        }

        await replaceEditorEntry(false);
        await openDevice(source);
        expect(find.text('Edit access'), findsOneWidget);
        expect((await cachedJson())['tempoBpm'], 126);
        await back();
        await replaceEditorEntry(true);
        await mount(cloud: false);
        await record('editor-client-disable-compatible-restore', {
          'managed_protection_retained': true,
          'draft_tempo': 126,
        });

        await openDevice(source);
        final originalPicker = FilePicker.platform;
        final picker = _IsolatedSavePicker('${workspace.path}/downloads');
        FilePicker.platform = picker;
        addTearDown(() => FilePicker.platform = originalPicker);
        await openSharedActions();
        await tap(find.text('Export project'));
        await waitFor(
          () => picker.outputs.any(
            (p) => p.endsWith('.mixroom') && File(p).existsSync(),
          ),
        );
        final archive = ZipDecoder().decodeBytes(
          await File(picker.outputs.firstWhere((p) => p.endsWith('.mixroom')))
              .readAsBytes(),
        );
        final exported = jsonDecode(
          utf8.decode(
            archive.files.singleWhere((e) => e.name == 'project.json').content
                as List<int>,
          ),
        ) as Map;
        expect(exported['tempoBpm'], 126);
        expect(exported.keys.any((k) => '$k'.startsWith('cloud')), false);
        expect(exported.containsKey('undoHistory'), false);
        final cloudBeforeExport = (await state())['cloud_facts'];
        await openSharedActions();
        await tap(find.text('Export audio'));
        await tap(find.text('Start export'));
        await waitFor(
          () => picker.outputs.any(
            (p) => p.endsWith('.wav') && File(p).existsSync(),
          ),
          attempts: 600,
        );
        expect(
          await File(picker.outputs.firstWhere((p) => p.endsWith('.wav')))
              .length(),
          greaterThan(1000),
        );
        expect((await cachedJson())['tempoBpm'], 126);
        expect((await state())['cloud_facts'], cloudBeforeExport);
        await record('editor-audio-export-local-work', {
          'cloud_records_unchanged': true,
        });
        await mount(cloud: false);
        await openDevice(source);
        await openSharedActions();
        await tap(find.text('Save a copy'));
        await waitFor(
          () =>
              _editor.evaluate().isNotEmpty &&
              find.byKey(const Key('daw_view_only_banner')).evaluate().isEmpty,
        );
        await readyEditor();
        final copy = tester
            .widget<AudioEditorScreen>(find.byType(AudioEditorScreen))
            .projectDir;
        await editTempo(bpm: 128);
        await back();
        await openDevice(copy);
        expect(find.byKey(const Key('daw_view_only_banner')), findsNothing);
        expect((await ProjectManager.readProjectJson(copy))['tempoBpm'], 128);
        await back();
        expect((await cachedJson())['tempoBpm'], 126);
        expect((await state())['counts']['app_upload_requests'], 0);
        await record('editor-independent-copy-export', {
          'copy_tempo': 128,
          'source_tempo': 126,
          'upload_requests': 0,
        });

        // Account invalidation preserves unsaved work outside source caches.
        await openDevice(source);
        await editTempo(bpm: 130);
        final beforeInvalidation = await cachedJson();
        await auth.signOut();
        await tester.pump(const Duration(seconds: 1));
        await back();
        final privateRoot = Directory(
          '${source.parent.path}/.draft_recovery_v1',
        );
        final recovered = <Map>[];
        await for (final entry in privateRoot.list()) {
          if (entry is Directory &&
              await File('${entry.path}/.draft.json').exists()) {
            recovered.add(await ProjectManager.readProjectJson(entry));
          }
        }
        expect(recovered.any((json) => json['tempoBpm'] == 130), true);
        expect(
          (await cachedJson())['cloudDocumentRevision'],
          beforeInvalidation['cloudDocumentRevision'],
        );
        await record('editor-session-invalidation-private-recovery', {
          'private_unsaved_tempo': 130,
        });
        auth.restore(session: 'editor');
        while ((await ProjectManager.listProjects()).length <
            SubscriptionLimits.freeLocalProjects) {
          await ProjectManager.createNewProjectDir(
            name: 'Editor recovery capacity',
          );
        }
        entitlement.enforce = true;
        await mount(cloud: false);
        final sourceName = (await cachedJson())['name'];
        final sourceTile = find.byWidgetPredicate(
          (w) =>
              w is Semantics &&
              (w.properties.label ?? '').startsWith(
                'Open project $sourceName,',
              ),
        );
        await tap(
          find
              .descendant(of: sourceTile, matching: find.byType(IconButton))
              .first,
        );
        await tap(find.text('Recover device draft'));
        await tap(find.text('Recover instead of cache'));
        await readyEditor();
        expect(find.byKey(const Key('daw_view_only_banner')), findsNothing);
        final recoveredCopy = tester
            .widget<AudioEditorScreen>(find.byType(AudioEditorScreen))
            .projectDir;
        expect(
          (await ProjectManager.readProjectJson(recoveredCopy))['tempoBpm'],
          130,
        );
        await back();
        expect(await source.exists(), false);
        expect(
          (await ProjectManager.listProjects()).length,
          SubscriptionLimits.freeLocalProjects,
        );
        expect(
          (await ProjectManager.readProjectJson(recoveredCopy))['cloudGroupId'],
          isNull,
        );
        await record('editor-private-recovery-opened-through-ui-at-capacity', {
          'recovered_tempo': 130,
          'physical_projects': SubscriptionLimits.freeLocalProjects,
          'selected_cache_removed': true,
        });
        nativeTemplate = await ProjectManager.readProjectJson(recoveredCopy);
        ProjectManager.stripCloudSyncMetadata(nativeTemplate);
        ProjectManager.stripFamilyMetadata(nativeTemplate);
        nativeTemplate.remove('undoHistory');
        await resetLibrary();
        final cleanFirst = await bundle('editor-clean-first');
        await publish(cleanFirst);
        await mount(cloud: false);
        await openDestination();
        final cleanSource = await cache();
        final cleanId = (await cachedJson())['projectId'];
        await back();
        final cleanRecord = await SharedCloudCacheStore(library)
            .readFor(cleanSource, 'editor');
        expect(
          await cleanRecord.hasLocalChanges(),
          false,
          reason: 'An unchanged native Editor must remain a clean cache',
        );
        final cleanLatest = await publish(
          await bundle('editor-clean-latest', frequency: 330),
        );
        await openDevice(cleanSource);
        expect((await cachedJson())['cloudDocumentRevision'], cleanLatest);
        expect((await cachedJson())['projectId'], cleanId);
        expect((await cache()).path, cleanSource.path);
        await back();
        await record('editor-clean-native-update', {
          'same_local_id': true,
          'revision': cleanLatest,
        });
        await resetLibrary();
        final rendered = await bundle(
          'editor-compatible',
          plugin: true,
          compatible: true,
        );
        await publish(rendered);
        await mount(cloud: false);
        await openDestination();
        final renderedSource = await cache();
        final renderedBefore = await inventory(renderedSource);
        await waitFor(() => find.text('Listen only').evaluate().isNotEmpty);
        expect(
          find.text(
            'You can play this mix. Use Save a copy to edit a rendered copy on this device.',
          ),
          findsOneWidget,
        );
        await tap(find.text('OK'));
        await playback('editor-missing-plugin-rendered-playback');
        final renderedTimeline = tester.widget<AudioCanvasTimeline>(
          find.byType(AudioCanvasTimeline),
        );
        await renderedTimeline.setRowGain(0, 0.1);
        await renderedTimeline.onDeleteClip(0);
        await back();
        expect(await inventory(renderedSource), renderedBefore);
        await openDevice(renderedSource);
        await waitFor(() => find.text('Listen only').evaluate().isNotEmpty);
        await tap(find.text('OK'));
        await openSharedActions();
        await tap(find.text('Save a copy'));
        await waitFor(
          () =>
              _editor.evaluate().isNotEmpty &&
              find.byKey(const Key('daw_view_only_banner')).evaluate().isEmpty,
        );
        await readyEditor();
        await editTempo();
        await back();
        expect(await inventory(renderedSource), renderedBefore);
        for (final stale in [true, false]) {
          await publish(
            await bundle(
              stale ? 'editor-stale' : 'editor-missing',
              plugin: true,
              compatible: stale,
              stale: stale,
            ),
          );
          await mount(cloud: false);
          await deliverNativeUrl('mixroom://projects/cp-1/members/cp-1');
          await tester.pump(const Duration(seconds: 3));
          expect(_editor, findsNothing);
          if (ProjectInvitationDestinations.instance.pending
              case final target?) {
            await ProjectInvitationDestinations.instance.clear(target);
          }
        }
        expect((await state())['counts']['app_upload_requests'], 0);
        await record('editor-compatibility-protection', {
          'canonical_source_unchanged': true,
          'stale_missing_blocked': true,
        });
        report['completed'] = true;
        return;
      }

      if (_retainedViewerDisabled) {
        report['journey'] =
            'retained verified Viewer cache in disabled app build';
        expect(cloudProjectViewModeEnabled, false);
        expect(AppApiConfig.cloudProjectSharingEnabled, false);
        final first = await bundle('disabled-viewer-cache');
        final revision = await publish(first);
        final invitation = await client.post(
          backend.resolve('/v1/cloud-projects/groups/cp-1/grants'),
          headers: {
            'Authorization': 'Bearer ${(config['bearers'] as Map)['owner']}',
          },
          body: jsonEncode({
            'operation_id': 'disabled-cache-setup',
            'recipient': '@recipient',
            'role': 'viewer',
          }),
        );
        expect(invitation.statusCode, 200);
        // Setup an already-downloaded cache through production verification.
        // The subsequent actual Projects/DAW journey uses every entry gate off.
        final setup = _Service(state, transport, viewerEnabled: true);
        services.add(setup);
        final download = CloudDownloadOperation(auth);
        late Directory source;
        try {
          source = await VerifiedCloudProjectCache(setup).downloadAndCommit(
            auth: auth,
            cloud: CloudProjectAccessItem.fromJson(
              ((await state())['cloud_projects'] as List).single,
            ),
            operation: download,
            audioStrategy: ImportAudioStrategy.keepAsBundled,
          );
        } finally {
          download.dispose();
        }
        final sourceId = (await ProjectManager.readProjectJson(
          source,
        ))['projectId'];
        Future<Map<String, Object>> inventory() async => {
          await for (final entity in source.list(
            recursive: true,
            followLinks: false,
          ))
            entity.path.substring(source.path.length): {
              'modified_us':
                  (await entity.stat()).modified.microsecondsSinceEpoch,
              'sha256': entity is File
                  ? (await sha256.bind(entity.openRead()).first).toString()
                  : 'directory',
            },
        };
        final baseline = await inventory();
        await File('${artifacts.path}/disabled-viewer-source-before.json')
            .writeAsString(jsonEncode(baseline));
        entitlement.dispose();
        service = _Service(
          state,
          transport,
          enabled: false,
          viewerEnabled: false,
        );
        services.add(service);
        entitlement = _Entitlement(service)..cachedListing = false;
        final requests = transport.contentRequests;
        await control('disable-sharing');
        await control('disable');
        Future<void> openDevice(Directory directory) async {
          await mount(cloud: false);
          expect(find.text('Shared with Me'), findsNothing);
          final name = (await ProjectManager.readProjectJson(
            directory,
          ))['name'];
          await tap(
            find.byWidgetPredicate(
              (w) =>
                  w is Semantics &&
                  (w.properties.label ?? '').startsWith('Open project $name,'),
            ),
          );
          await readyEditor();
        }

        await openDevice(source);
        expect(find.byKey(const Key('daw_view_only_banner')), findsOneWidget);
        await playback('disabled-build-viewer-native-playback');
        await tester
            .widget<AudioCanvasTimeline>(find.byType(AudioCanvasTimeline))
            .setClipGain(0, 0.2);
        await tap(_semantic('daw.transport.record'));
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump(const Duration(seconds: 4));
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        final originalPicker = FilePicker.platform;
        final picker = _IsolatedSavePicker('${workspace.path}/downloads');
        FilePicker.platform = picker;
        addTearDown(() => FilePicker.platform = originalPicker);
        await openSharedActions();
        await tap(find.text('Export project'));
        await waitFor(
          () => picker.outputs.any(
            (p) => p.endsWith('.mixroom') && File(p).existsSync(),
          ),
        );
        await openSharedActions();
        await tap(find.text('Export audio'));
        await tap(find.text('Start export'));
        await waitFor(
          () => picker.outputs.any(
            (p) => p.endsWith('.wav') && File(p).existsSync(),
          ),
          attempts: 600,
        );
        await back();
        expect(await inventory(), baseline);
        await openDevice(source);
        expect(find.byKey(const Key('daw_view_only_banner')), findsOneWidget);
        expect(
          (await ProjectManager.readProjectJson(
            source,
          ))['cloudDocumentRevision'],
          revision,
        );
        expect(
          (await ProjectManager.readProjectJson(source))['projectId'],
          sourceId,
        );
        await openSharedActions();
        await tap(find.text('Save a copy'));
        await waitFor(
          () =>
              find
                  .byKey(const Key('daw_view_only_banner'))
                  .evaluate()
                  .isEmpty &&
              _editor.evaluate().isNotEmpty,
        );
        await readyEditor();
        final copy = (await ProjectManager.listProjects())
            .singleWhere((p) => !SharedCloudCachePaths.isManaged(p.dir))
            .dir;
        expect(
          (await ProjectManager.readProjectJson(copy)).keys
              .any((k) => k.startsWith('cloud')),
          false,
        );
        await editTempo();
        await back();
        await openDevice(copy);
        expect(find.byKey(const Key('daw_view_only_banner')), findsNothing);
        expect((await ProjectManager.readProjectJson(copy))['tempoBpm'], 126);
        await playback('disabled-build-independent-copy-playback');
        await back();
        expect(await inventory(), baseline);
        expect(transport.contentRequests, requests);
        await File('${artifacts.path}/disabled-viewer-source-after.json')
            .writeAsString(jsonEncode(await inventory()));
        await record('disabled-build-cache-reopen-copy-export', {
          'view_mode_build_flag': false,
          'all_entry_gates_disabled': true,
          'source_unchanged': true,
          'additional_content_fetches': 0,
          'cached_revision': revision,
          'local_project_id': sourceId,
          'copy_tempo': 126,
        });
        report['completed'] = true;
        return;
      }

      if (const bool.fromEnvironment(
        'DAW_OWNER_PUBLICATION_NATIVE_VERIFICATION',
      )) {
        report['journey'] =
            'normal app Owner preparation/publication → Viewer update';
        await CloudSyncPreferences.saveMode(CloudSyncMode.manual);
        final startingBundle = await bundle('app-publication-initial');
        // Setup only: seed the existing legacy revision with this valid bundle
        // and explicitly reconcile its owner. Every subsequent publication is
        // driven by the app UI and production protocol.
        await control('existing-original', {
          'bundle_path': startingBundle.path,
        });
        final ownerDir = await ProjectBundleImport.importMixroomBundle(
          bundleFile: startingBundle,
          audioStrategy: ImportAudioStrategy.keepAsBundled,
        );
        final source = await ProjectManager.readProjectJson(ownerDir);
        // Initial state is an existing legacy cloud Original with a known
        // saved working base. No fixture prepares or publishes it.
        source['cloudProjectId'] = 'cp-1';
        source['cloudDocumentRevision'] = 4;
        source['cloudChangeFingerprint'] =
            ProjectCompatibilityService.cloudChangeFingerprint(source);
        await ProjectManager.writeProjectJson(ownerDir, source);
        final ownerLocalId = source['projectId'];
        Future<void> deviceOpen(Directory directory) async {
          await mount(cloud: false);
          final name = (await ProjectManager.readProjectJson(
            directory,
          ))['name'];
          await tap(
            find.byWidgetPredicate(
              (w) =>
                  w is Semantics &&
                  (w.properties.label ?? '').startsWith('Open project $name,'),
            ),
          );
          await readyEditor();
        }

        Future<void> ownerMenu(String action) async {
          await mount(cloud: false);
          await tap(find.text('Cloud'));
          final familyCard = find.byKey(const ValueKey('cloud_group_cp-1'));
          final legacyCard = find.byKey(const ValueKey('cloud_project_card_cp-1'));
          await waitFor(() => familyCard.hitTestable().evaluate().isNotEmpty ||
              legacyCard.hitTestable().evaluate().isNotEmpty);
          final card = familyCard.hitTestable().evaluate().isNotEmpty
              ? familyCard : legacyCard;
          if (action == 'Share project') {
            await tap(
              find
                  .descendant(of: card, matching: find.byType(IconButton))
                  .first,
            );
            await tap(find.text(action));
            return;
          }
          await tap(find.text('On Device'));
          final name = (await ProjectManager.readProjectJson(ownerDir))['name'];
          final tile = find.byWidgetPredicate(
            (w) =>
                w is Semantics &&
                (w.properties.label ?? '').startsWith('Open project $name,'),
          );
          await waitFor(() => tile.evaluate().isNotEmpty, attempts: 600);
          await tap(
            find.descendant(of: tile, matching: find.byType(IconButton)).first,
          );
          await tap(find.text(action));
        }

        void account(String user) {
          auth = _Auth(
            (config['bearers'] as Map)[user] as String,
            account: user,
          );
          auths.add(auth);
        }

        Future<Directory> recipientCache() async =>
            (await ProjectManager.listProjects())
                .singleWhere(
                  (m) =>
                      SharedCloudCachePaths.isManaged(m.dir) &&
                      m.cloudAccountId == 'recipient',
                )
                .dir;
        Future<int> currentRevision() async =>
            ((await state())['cloud_projects'] as List)
                    .single['document_revision']
                as int;
        expect(await currentRevision(), 4);
        await ownerMenu('Share project');
        await waitFor(
          () => find
              .byKey(const ValueKey('cloud_share_recipient'))
              .evaluate()
              .isNotEmpty,
          attempts: 600,
        );
        final initialRevision = await currentRevision();
        expect(initialRevision, 5);
        final prepared = await ProjectManager.readProjectJson(ownerDir);
        expect(prepared['cloudGroupId'], 'cp-1');
        expect(prepared['cloudDocumentRevision'], initialRevision);
        expect(prepared['projectId'], ownerLocalId);
        final field = find.byKey(const ValueKey('cloud_share_recipient'));
        tester
            .state<EditableTextState>(
              find.descendant(of: field, matching: find.byType(EditableText)),
            )
            .userUpdateTextEditingValue(
              const TextEditingValue(
                text: '@Recipient',
                selection: TextSelection.collapsed(offset: 10),
              ),
              SelectionChangedCause.keyboard,
            );
        await tester.pump();
        await tap(find.byKey(const ValueKey('cloud_share_send')));
        await waitFor(
          () => find.text('View access granted.').evaluate().isNotEmpty,
        );
        await record('app-owner-publication-and-invitation');
        await tap(find.byKey(const ValueKey('cloud_share_close')));
        account('recipient');
        await mount();
        await openCloud();
        final recipientDir = await recipientCache(),
            recipientId = (await ProjectManager.readProjectJson(
              await recipientCache(),
            ))['projectId'];
        expect(find.byKey(const Key('daw_view_only_banner')), findsOneWidget);
        expect(
          (await ProjectManager.readProjectJson(
            recipientDir,
          ))['cloudDocumentRevision'],
          initialRevision,
        );
        await playback('app-published-viewer-native-playback');
        await back();
        account('owner');
        await deviceOpen(ownerDir);
        await editTempo();
        await back();
        expect(
          (await ProjectManager.readProjectJson(ownerDir))['tempoBpm'],
          126,
        );
        expect(await currentRevision(), initialRevision);
        await ownerMenu('Sync Now');
        await waitFor(
          () =>
              File('${ownerDir.path}/project.json')
                  .readAsStringSync()
                  .contains('"cloudDocumentRevision":6'),
          attempts: 600,
        );
        expect(await currentRevision(), 6);
        await record('app-owner-manual-publication');
        account('recipient');
        await mount();
        await openCloud();
        expect((await recipientCache()).path, recipientDir.path);
        final updated = await ProjectManager.readProjectJson(recipientDir);
        expect(updated['projectId'], recipientId);
        expect(updated['tempoBpm'], 126);
        expect(updated['cloudDocumentRevision'], 6);
        await playback('app-owner-updated-viewer-playback');
        await back();
        account('owner');
        await mount(cloud: false);
        // Existing Auto preference UI, followed by actual editing/save-on-exit.
        await tap(find.text('Cloud'));
        await tap(find.text('Auto').hitTestable());
        await deviceOpen(ownerDir);
        await editTempo(bpm: 128);
        await back();
        await waitFor(
          () =>
              File('${ownerDir.path}/project.json')
                  .readAsStringSync()
                  .contains('"cloudDocumentRevision":7'),
          attempts: 600,
        );
        expect(await currentRevision(), 7);
        await record('app-owner-auto-exit-publication');
        account('recipient');
        await mount();
        await openCloud();
        expect(
          (await ProjectManager.readProjectJson(recipientDir))['tempoBpm'],
          128,
        );
        expect((await recipientCache()).path, recipientDir.path);
        final beforeCopy = await File('${recipientDir.path}/project.json')
            .readAsString();
        await openSharedActions();
        await tap(find.text('Save a copy'));
        await waitFor(
          () =>
              find
                  .byKey(const Key('daw_view_only_banner'))
                  .evaluate()
                  .isEmpty &&
              _editor.evaluate().isNotEmpty,
          attempts: 600,
        );
        await readyEditor();
        await editTempo();
        await back();
        final copies = (await ProjectManager.listProjects())
            .where(
              (m) =>
                  !SharedCloudCachePaths.isManaged(m.dir) &&
                  m.dir.path != ownerDir.path,
            )
            .toList();
        expect(copies.length, 1);
        final copy = copies.single;
        expect(
          (await ProjectManager.readProjectJson(copy.dir))['tempoBpm'],
          126,
        );
        expect(
          (await ProjectManager.readProjectJson(copy.dir)).keys
              .any((k) => k.startsWith('cloud')),
          false,
        );
        expect(
          await File('${recipientDir.path}/project.json').readAsString(),
          beforeCopy,
        );
        await record('app-publication-viewer-independent-copy');
        await control('disable-publication');
        account('owner');
        await CloudSyncPreferences.saveMode(CloudSyncMode.manual);
        await ownerMenu('Sync Now');
        await tester.pump(const Duration(seconds: 2));
        expect(await currentRevision(), 7);
        await control('restore-backend');
        await control('enable-publication');
        await ownerMenu('Sync Now');
        await waitFor(
          () =>
              File('${ownerDir.path}/project.json')
                  .readAsStringSync()
                  .contains('"cloudDocumentRevision":8'),
          attempts: 600,
        );
        expect(await currentRevision(), 8);
        final raceTransport = transports.last;
        raceTransport.beforePut = () async {
          final changed = await ProjectManager.readProjectJson(ownerDir);
          changed['tempoBpm'] = 130;
          await ProjectManager.writeProjectJson(ownerDir, changed);
        };
        await ownerMenu('Sync Now');
        await waitFor(
          () =>
              File('${ownerDir.path}/project.json')
                  .readAsStringSync()
                  .contains('"cloudDocumentRevision":9'),
          attempts: 600,
        );
        final dirtyAfterUpload = await ProjectManager.readProjectJson(ownerDir);
        expect(dirtyAfterUpload['tempoBpm'], 130);
        expect(
          dirtyAfterUpload['cloudChangeFingerprint'] ==
              ProjectCompatibilityService.cloudChangeFingerprint(
                dirtyAfterUpload,
              ),
          false,
        );
        await record('app-publication-edit-during-upload-preserved');
        // A provider-accepted completion and failed status leave durable intent.
        // Recreating Projects and its coordinator must recover the receipt with
        // no second PUT or publication.
        transports.last.loseCompletionResponse = true;
        await ownerMenu('Sync Now');
        await waitFor(
          () =>
              transports.last.loseCompletionResponse == false &&
              transports.last.failRecoveryStatus == false &&
              File('${ownerDir.path}/project.json')
                  .readAsStringSync()
                  .contains('"cloudDocumentRevision":9'),
          attempts: 600,
        );
        expect(await currentRevision(), 10);
        expect(await OwnerCloudPublication.hasIntent('owner', 'cp-1'), true);
        final putsBeforeRecovery = transports
            .expand((t) => t.outcomes)
            .where((o) => o['method'] == 'PUT')
            .length;
        await ownerMenu('Sync Now');
        await waitFor(
          () =>
              File('${ownerDir.path}/project.json')
                  .readAsStringSync()
                  .contains('"cloudDocumentRevision":10'),
          attempts: 600,
        );
        expect(await currentRevision(), 10);
        expect(
          transports
              .expand((t) => t.outcomes)
              .where((o) => o['method'] == 'PUT')
              .length,
          putsBeforeRecovery,
        );
        expect(await OwnerCloudPublication.hasIntent('owner', 'cp-1'), false);
        await record('app-publication-uncertain-restart-receipt-recovery');
        final staleDir = await ProjectManager.duplicateProject(ownerDir);
        final stale = await ProjectManager.readProjectJson(staleDir);
        stale.addAll({
          'cloudProjectId': 'cp-1',
          'cloudAccountId': 'owner',
          'cloudGroupId': 'cp-1',
          'cloudDocumentRevision': 9,
          'tempoBpm': 134,
        });
        await ProjectManager.writeProjectJson(staleDir, stale);
        await mount(cloud: false);
        final staleTile = find.byWidgetPredicate(
          (w) =>
              w is Semantics &&
              (w.properties.label ?? '').startsWith(
                'Open project ${stale['name']},',
              ),
        );
        await tap(
          find
              .descendant(of: staleTile, matching: find.byType(IconButton))
              .first,
        );
        await tap(find.text('Sync Now'));
        await waitFor(
          () => find.text('A newer cloud version exists').evaluate().isNotEmpty,
          attempts: 600,
        );
        expect(find.text('Open latest'), findsOneWidget);
        expect(find.text('Save a copy'), findsOneWidget);
        await tap(find.text('Cancel'));
        expect(await currentRevision(), 10);
        expect(await ProjectManager.readProjectJson(staleDir), stale);
        await record('app-publication-stale-base-preserved');
        report['completed'] = true;
        report['verified_downloads'] = service.verifiedDownloads;
        await record('app-publication-disable-restore-recovery', {
          'publication_count': 6,
          'duplicate_recipient_caches': false,
        });
        return;
      }

      if (const bool.fromEnvironment('DAW_RECIPIENT_NATIVE_VERIFICATION')) {
        report['journey'] = 'authenticated recipient Projects opening';
        final first = await bundle('recipient-first', builtInEffect: true);
        final revision = await publish(first);
        Map<String, dynamic>? originalInvitation;
        Future<void> ownerPanel() async {
          await mount(cloud: false);
          await tap(find.text('Cloud'));
          final card = find.byKey(const ValueKey('cloud_project_card_cp-1'));
          await waitFor(() => card.hitTestable().evaluate().isNotEmpty);
          await tap(
            find.descendant(of: card, matching: find.byType(IconButton)).first,
          );
          await tap(find.text('Share project'));
          await waitFor(
            () => find
                .byKey(const ValueKey('cloud_share_recipient'))
                .evaluate()
                .isNotEmpty,
          );
        }

        void switchAccount(String account) {
          auth = _Auth(
            (config['bearers'] as Map)[account] as String,
            account: account,
          );
          auths.add(auth);
        }

        Future<void> enterRecipient() async {
          final input = find.byKey(const ValueKey('cloud_share_recipient'));
          tester
              .state<EditableTextState>(
                find.descendant(of: input, matching: find.byType(EditableText)),
              )
              .userUpdateTextEditingValue(
                const TextEditingValue(
                  text: '@Recipient',
                  selection: TextSelection.collapsed(offset: 10),
                ),
                SelectionChangedCause.keyboard,
              );
          await tester.pump();
        }

        if (_sharingUi) {
          // This prelude uses the actual Owner menu, readiness authorization,
          // input field and production invitation method.
          await mount(cloud: false);
          await tap(find.text('Cloud'));
          final ownerCard = find.byKey(
            const ValueKey('cloud_project_card_cp-1'),
          );
          await waitFor(() => ownerCard.hitTestable().evaluate().isNotEmpty);
          await tap(
            find
                .descendant(of: ownerCard, matching: find.byType(IconButton))
                .first,
          );
          await tap(find.text('Share project'));
          await waitFor(
            () => find
                .byKey(const ValueKey('cloud_share_recipient'))
                .evaluate()
                .isNotEmpty,
          );
          final input = find.byKey(const ValueKey('cloud_share_recipient'));
          tester
              .state<EditableTextState>(
                find.descendant(of: input, matching: find.byType(EditableText)),
              )
              .userUpdateTextEditingValue(
                const TextEditingValue(
                  text: '@Recipient',
                  selection: TextSelection.collapsed(offset: 10),
                ),
                SelectionChangedCause.keyboard,
              );
          await tester.pump();
          await record('owner-invitation-panel-ready');
          final noContent = transport.contentRequests;
          await tap(find.byKey(const ValueKey('cloud_share_send')));
          await waitFor(
            () => find.text('View access granted.').evaluate().isNotEmpty,
          );
          expect(transport.contentRequests, noContent);
          originalInvitation = Map<String, dynamic>.from(
            transport.invitationPayload!,
          );
          await record('owner-ui-viewer-invitation-granted');
          await tap(find.byKey(const ValueKey('cloud_share_close')));
          await tester.pumpWidget(const SizedBox.shrink());
          auth = _Auth(
            (config['bearers'] as Map)['recipient'] as String,
            account: 'recipient',
          );
          auths.add(auth);
          report['real_invitation'] = {
            'outcome': 'granted',
            'actual_owner_ui_and_production_method': true,
            'production_shared_listing': true,
            'manual_group_activation_or_grant': false,
          };
        } else {
          final invitationBody = jsonEncode({
            'operation_id': 'native-recipient-invite',
            'recipient': '@Recipient',
            'role': 'viewer',
          });
          Future<http.Response> inviteRecipient() => client.post(
            backend.resolve('/v1/cloud-projects/groups/cp-1/grants'),
            headers: {
              'Authorization': 'Bearer ${(config['bearers'] as Map)['owner']}',
              'Content-Type': 'application/json',
            },
            body: invitationBody,
          );
          final invitation = await inviteRecipient();
          expect(invitation.statusCode, 200, reason: 'Real invitation failed');
          expect(jsonDecode(invitation.body)['outcome'], 'granted');
          final repeatedInvitation = await inviteRecipient();
          expect(repeatedInvitation.statusCode, 200);
          expect(
            jsonDecode(repeatedInvitation.body),
            jsonDecode(invitation.body),
          );
          expect((await serviceListing())['cloud_projects'], hasLength(1));
          report['real_invitation'] = {
            'outcome': 'granted',
            'identical_retry': true,
            'shared_listing_count': 1,
            'email_event_status': jsonDecode(
              invitation.body,
            )['email_event']['status'],
            'manual_group_activation_or_grant': false,
          };
        }
        if (_invitationEmail) {
          final messages = await deliveredEmails();
          expect(messages, hasLength(1));
          final html = messages.single['HtmlBody'] as String;
          final encoded = RegExp(r'href="([^"]+)"').firstMatch(html)!.group(1)!;
          final destination = Uri.parse(encoded.replaceAll('&amp;', '&'));
          expect(destination.origin, 'https://api.test');
          final landing = await client.get(
            backend.replace(path: destination.path, query: destination.query),
          );
          expect(landing.statusCode, 200);
          final nativeUrl = RegExp(r'href="(mixroom:[^"]+)"')
              .firstMatch(landing.body)!
              .group(1)!;
          await File('${artifacts.path}/invitation-email.html')
              .writeAsString(html);
          await auth.signOut();
          await tester.pumpWidget(
            RepaintBoundary(
              key: captureKey,
              child: AppGlassQualityScope(
                child: Provider<CloudProjectService>.value(
                  value: service,
                  child: buildIntegrationTestApp(
                    authServiceOverride: auth,
                    entitlementServiceOverride: entitlement,
                    home: const AuthGate(),
                    theme: ThemeData(
                      brightness: Brightness.dark,
                      fontFamily: 'Pretendard',
                    ),
                  ),
                ),
              ),
            ),
          );
          await waitFor(() => find.byType(LoginScreen).evaluate().isNotEmpty);
          // Native stores the cold URL before Dart installs the channel handler.
          await deliverNativeUrl(nativeUrl);
          await tester.pump(const Duration(milliseconds: 500));
          await OpenMixroomService.init();
          expect(
            ProjectInvitationDestinations.instance.pending!.projectId,
            'cp-1',
          );
          await record('invitation-destination-retained-through-sign-in');
          auth.restore(session: 'recipient');
          await waitFor(() => _editor.evaluate().isNotEmpty);
          await readyEditor();
          expect(find.byKey(const Key('daw_view_only_banner')), findsOneWidget);
          expect(ProjectInvitationDestinations.instance.pending, isNull);
          await playback('email-destination-native-playback');
          await record('email-destination-authenticated-viewer-open');
          final requestsBeforeRepeatedLinks = transport.outcomes.length;
          await deliverNativeUrl(nativeUrl);
          await deliverNativeUrl(nativeUrl);
          await tester.pump(const Duration(milliseconds: 500));
          expect(_editor, findsOneWidget);
          expect(ProjectInvitationDestinations.instance.pending, isNull);
          expect(transport.outcomes.length, requestsBeforeRepeatedLinks);
          await record('email-destination-repeated-links-deduplicated');
          await back();
          await deliverNativeUrl(nativeUrl);
          await waitFor(() => _editor.evaluate().isNotEmpty);
          await readyEditor();
          await record('email-destination-warm-reopening');
          await back();
          report['email_destination'] = {
            'production_sender_and_http_fixture': true,
            'cold_native_channel': true,
            'signed_out_auth_gate_return': true,
            'warm_native_channel': true,
            'repeated_links_deduplicated_while_open': true,
            'identifier_only_destination': true,
          };
        }
        await mount();
        entitlement.enforce =
            true; // Free recipients do not require upload rights.
        await openCloud();
        final source = await cache();
        final sourceId = (await cachedJson())['projectId'];
        expect(SharedCloudCachePaths.isManaged(source), true);
        expect((await cachedJson())['cloudAccountId'], 'recipient');
        expect((await cachedJson())['cloudDocumentRevision'], revision);
        expect(find.byKey(const Key('daw_view_only_banner')), findsOneWidget);
        // Real discovery includes the public username; existing UI labels prefer
        // that unique handle over the display-name-only legacy fixture.
        expect(find.text('Project Owned by @owner'), findsOneWidget);
        final store = SharedCloudCacheStore(library);
        expect(
          (await store.readFor(source, 'recipient')).verified.role,
          'viewer',
        );
        Future<Map<String, Object>> inventory(Directory directory) async => {
          await for (final entity in directory.list(
            recursive: true,
            followLinks: false,
          ))
            entity.path.substring(directory.path.length): {
              'modified_us':
                  (await entity.stat()).modified.microsecondsSinceEpoch,
              'sha256': entity is File
                  ? sha256.convert(await entity.readAsBytes()).toString()
                  : 'directory',
            },
        };
        var baseline = await inventory(source);
        await File('${artifacts.path}/recipient-source-before.json')
            .writeAsString(jsonEncode(baseline));
        await playback('recipient-verified-native-playback');
        var timeline = tester.widget<AudioCanvasTimeline>(
          find.byType(AudioCanvasTimeline),
        );
        await timeline.setRowGain(0, 0.1);
        await timeline.setClipGain(0, 0.2);
        await timeline.onDeleteClip(0);
        await timeline.onRenameRow(0, 'Forbidden');
        await tap(_semantic('daw.transport.record'));
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.longPress(_semantic('daw.transport.undo'), pointer: nativeGesturePointer++);
        await tester.pump();
        expect(find.byType(BottomSheet), findsNothing);
        timeline.onScrubRequested(0);
        await timeline.muteRow(0, true);
        await tap(_semantic('daw.transport.play_pause'));
        await tester.pump(const Duration(milliseconds: 500));
        final muted = (await JuceAudioEngine.getMasterMeterValues())
            .fold<double>(0, (p, v) => math.max(p, v.abs()));
        expect(muted, lessThan(0.0001));
        await tap(_semantic('daw.transport.play_pause'));
        await timeline.muteRow(0, false);
        await timeline.soloRow(0, true);
        timeline.onScrubRequested(0);
        await playback('recipient-solo-playback');
        await tap(find.text('FX').hitTestable());
        await tap(
          find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.label == 'Expand Master Rack',
          ),
        );
        await tap(find.text('EQ Parametric').hitTestable());
        expect(
          find.descendant(
            of: find.byType(MasterEffectsPanel),
            matching: find.byType(Slider),
          ),
          findsNothing,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump(const Duration(seconds: 4));
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await back();
        expect(await inventory(source), baseline);
        await record('recipient-listening-inspection-denied-edits', {
          'muted_peak': muted,
          'source_unchanged': true,
        });
        Future<void> openDevice(Directory directory) async {
          await mount(cloud: false);
          final name = (await ProjectManager.readProjectJson(
            directory,
          ))['name'];
          await tap(
            find.byWidgetPredicate(
              (w) =>
                  w is Semantics &&
                  (w.properties.label ?? '').startsWith('Open project $name,'),
            ),
          );
          await readyEditor();
        }

        final downloadsBefore = transport.contentRequests;
        await openDevice(source);
        expect(find.byKey(const Key('daw_view_only_banner')), findsOneWidget);
        timeline = tester.widget<AudioCanvasTimeline>(
          find.byType(AudioCanvasTimeline),
        );
        expect(timeline.rowSoloed[0], false);
        expect(timeline.rowMuted[0], false);
        expect(transport.contentRequests, downloadsBefore);
        expect((await cache()).path, source.path);
        expect((await cachedJson())['projectId'], sourceId);
        final originalPicker = FilePicker.platform;
        final picker = _IsolatedSavePicker('${workspace.path}/downloads');
        FilePicker.platform = picker;
        addTearDown(() => FilePicker.platform = originalPicker);
        await openSharedActions();
        await tap(find.text('Export project'));
        await waitFor(
          () => picker.outputs.any(
            (p) => p.endsWith('.mixroom') && File(p).existsSync(),
          ),
        );
        final archive = ZipDecoder().decodeBytes(
          await File(picker.outputs.firstWhere((p) => p.endsWith('.mixroom')))
              .readAsBytes(),
        );
        final exported = jsonDecode(
          utf8.decode(
            archive.files.singleWhere((e) => e.name == 'project.json').content
                as List<int>,
          ),
        ) as Map;
        expect(exported.keys.any((k) => '$k'.startsWith('cloud')), false);
        await openSharedActions();
        await tap(find.text('Export audio'));
        await tap(find.text('Start export'));
        await waitFor(
          () => picker.outputs.any(
            (p) => p.endsWith('.wav') && File(p).existsSync(),
          ),
          attempts: 600,
        );
        expect(await inventory(source), baseline);
        await record('recipient-exports-source-unchanged', {
          'source_unchanged': true,
        });
        await File('${artifacts.path}/recipient-source-listening-after.json')
            .writeAsString(jsonEncode(await inventory(source)));
        await mount(cloud: false);
        final sourceName = (await cachedJson())['name'];
        final deviceTile = find.byWidgetPredicate(
          (w) =>
              w is Semantics &&
              (w.properties.label ?? '').startsWith(
                'Open project $sourceName,',
              ),
        );
        Future<void> openDeviceMenu() => tap(
          find
              .descendant(of: deviceTile, matching: find.byType(IconButton))
              .first,
        );
        await openDeviceMenu();
        expect(find.text('Version History'), findsNothing);
        expect(find.text('Rename'), findsNothing);
        final exportsBefore = picker.outputs.length;
        await tap(find.text('Save (.mixroom)'));
        await tap(find.text('Original files'));
        await waitFor(
          () =>
              picker.outputs.length > exportsBefore &&
              File(picker.outputs.last).existsSync(),
        );
        expect(await inventory(source), baseline);
        await record('recipient-library-export-source-unchanged', {
          'source_unchanged': true,
        });
        if (_sharingUi) {
          await tap(find.text('Shared with Me'));
          await waitFor(() => _cloudCard.hitTestable().evaluate().isNotEmpty);
          await record('recipient-shared-discovery-cached');
          await tap(
            find
                .descendant(of: _cloudCard, matching: find.byType(IconButton))
                .first,
          );
          expect(find.text('Rename'), findsNothing);
          expect(find.text('Version History'), findsNothing);
        } else {
          await openDeviceMenu();
        }
        await tap(find.text('Save a copy'));
        await waitFor(
          () =>
              find
                  .byKey(const Key('daw_view_only_banner'))
                  .evaluate()
                  .isEmpty &&
              _editor.evaluate().isNotEmpty,
        );
        await readyEditor();
        final copy = (await ProjectManager.listProjects())
            .singleWhere((p) => !SharedCloudCachePaths.isManaged(p.dir))
            .dir;
        expect(
          (await ProjectManager.readProjectJson(copy)).keys
              .any((k) => k.startsWith('cloud')),
          false,
        );
        await editTempo();
        await back();
        await openDevice(copy);
        expect(find.byKey(const Key('daw_view_only_banner')), findsNothing);
        expect((await ProjectManager.readProjectJson(copy))['tempoBpm'], 126);
        await playback('recipient-independent-copy-playback');
        await back();
        expect(await inventory(source), baseline);
        await record('recipient-copy-edited-and-reopened', {
          'source_unchanged': true,
          'copy_tempo': 126,
        });
        if (_sharingUi) {
          await tap(find.text('Shared with Me'));
          await waitFor(() => _cloudCard.hitTestable().evaluate().isNotEmpty);
          await tap(
            find
                .descendant(of: _cloudCard, matching: find.byType(IconButton))
                .first,
          );
          final beforeExport = picker.outputs.length;
          await tap(find.text('Export to Audio'));
          await waitFor(
            () =>
                picker.outputs.length > beforeExport &&
                File(picker.outputs.last).existsSync() &&
                find.text('Successfully Exported!').evaluate().isNotEmpty,
            reason: 'Shared initial-action audio export did not finish',
          );
          await back();
          expect(await inventory(source), baseline);
          await record('recipient-shared-menu-audio-export-source-unchanged', {
            'source_unchanged': true,
          });
        }
        final second = await bundle(
          'recipient-second',
          builtInEffect: true,
          frequency: 440,
        );
        final next = await publish(second);
        if (_sharingUi) {
          await tap(find.text('Shared with Me'));
          await tap(find.byKey(const ValueKey('shared_projects_refresh')));
          await waitFor(
            () => find
                .text('On device · Cloud update available')
                .evaluate()
                .isNotEmpty,
          );
          expect(
            (await cachedJson())['cloudDocumentRevision'],
            revision,
            reason: 'Listing must not stamp the downloaded revision',
          );
          await openCloud();
        } else {
          await openDevice(source);
        }
        expect((await cachedJson())['cloudDocumentRevision'], next);
        expect((await cachedJson())['projectId'], sourceId);
        expect((await cache()).path, source.path);
        expect((await ProjectManager.listProjects()).length, 2);
        expect(await Directory('${source.path}/versions').exists(), false);
        baseline = await inventory(source);
        await File('${artifacts.path}/recipient-updated-source-before.json')
            .writeAsString(jsonEncode(baseline));
        await record('recipient-clean-update-in-place', {
          'verified_replacement': true,
        });
        await back();
        final noFetch = transport.contentRequests;
        if (_sharingUi) {
          final recipientBearer =
              (config['bearers'] as Map)['recipient'] as String;
          final manifestPath = gateway.resolve(
            '/v1/cloud-projects/groups/cp-1/members/cp-1/downloads',
          );
          final manifest = await client.post(
            manifestPath,
            headers: {
              'Authorization': 'Bearer $recipientBearer',
              'Content-Type': 'application/json',
            },
            body: '{}',
          );
          expect(manifest.statusCode, 200);
          // Keep the token in memory only, to prove old transfers reauthorize.
          final transferToken =
              jsonDecode(manifest.body)['transfer_token'] as String;
          switchAccount('owner');
          await ownerPanel();
          final row = find.byKey(const ValueKey('cloud_person_recipient'));
          await waitFor(() => row.evaluate().isNotEmpty);
          await record('owner-people-current-viewer');
          await tap(find.byKey(const ValueKey('cloud_person_menu_recipient')));
          await tap(find.byKey(const ValueKey('cloud_remove_menu_recipient')));
          await tester.ensureVisible(
            find.byKey(const ValueKey('cloud_remove_confirm')),
          );
          await record('owner-remove-viewer-confirmation');
          await tap(find.byKey(const ValueKey('cloud_remove_confirm')));
          await waitFor(
            () =>
                find.text('Removal confirmed.').evaluate().isNotEmpty &&
                row.evaluate().isEmpty,
          );
          final oldRemoval = Map<String, dynamic>.from(
            transport.removalPayload!,
          );
          await record('owner-ui-viewer-removed', {'source_unchanged': true});
          if (_invitationEmail) {
            final messages = await deliveredEmails();
            expect(messages, hasLength(2));
            expect(
              messages.last['TextBody'],
              contains('Previously downloaded content'),
            );
            await File('${artifacts.path}/removal-email.html')
                .writeAsString(messages.last['HtmlBody'] as String);
          }
          expect(await inventory(source), baseline);
          await tap(find.byKey(const ValueKey('cloud_share_close')));
          switchAccount('recipient');
          await mount(cloud: false);
          if (_invitationEmail) {
            final noContent = transport.contentRequests;
            await deliverNativeUrl('mixroom://projects/cp-1/members/cp-1');
            await waitFor(
              () => find
                  .text('Could not open shared project')
                  .evaluate()
                  .isNotEmpty,
            );
            expect(transport.contentRequests, noContent);
            await record('revoked-email-destination-denied');
            await tap(find.text('Cancel'));
          }
          await tap(find.text('Shared with Me'));
          await waitFor(
            () => find
                .text('No projects shared with you yet.')
                .evaluate()
                .isNotEmpty,
          );
          expect(_cloudCard, findsNothing);
          final objectCount = (await state())['counts']['objects'];
          final deniedManifest = await client.post(
            manifestPath,
            headers: {
              'Authorization': 'Bearer $recipientBearer',
              'Content-Type': 'application/json',
            },
            body: '{}',
          );
          expect(deniedManifest.statusCode, 403);
          for (final mode in ['GET', 'HEAD', 'resume']) {
            final method = mode == 'resume' ? 'GET' : mode;
            final request =
                http.Request(
                    method,
                    gateway.resolve('/v1/cloud-projects/downloads/content'),
                  )
                  ..headers.addAll({
                    'Authorization': 'Bearer $recipientBearer',
                    'X-Mixroom-Download-Token': transferToken,
                    if (mode == 'resume') 'Range': 'bytes=0-15',
                  });
            final denied = await client.send(request);
            expect(denied.statusCode, 403);
            await denied.stream.drain<void>();
          }
          expect((await state())['counts']['objects'], objectCount);
          expect(transport.contentRequests, noFetch);
          await record('recipient-shared-removal-cloud-denied', {
            'shared_rows': 0,
            'manifest_get_head_resume_denied': true,
            'objects_fetched': 0,
          });
          await openDevice(source);
          expect(find.byKey(const Key('daw_view_only_banner')), findsOneWidget);
          await back();
          expect(await inventory(source), baseline);
          await openDevice(copy);
          expect(find.byKey(const Key('daw_view_only_banner')), findsNothing);
          expect((await ProjectManager.readProjectJson(copy))['tempoBpm'], 126);
          await back();
          switchAccount('owner');
          await ownerPanel();
          await enterRecipient();
          await tap(find.byKey(const ValueKey('cloud_share_send')));
          await waitFor(
            () =>
                find.text('View access granted.').evaluate().isNotEmpty &&
                row.evaluate().isNotEmpty,
          );
          final operation = CloudDownloadOperation(auth);
          try {
            final project = service.snapshot!.cloudProjects.single;
            final before = await service.listProjectAccess(
              operation: operation,
              project: project,
            );
            expect(
              before.grants.single.version,
              isNot(oldRemoval['expected_grant_version']),
            );
            final receipt = await service.removeViewer(
              operation: operation,
              project: project,
              recipientId: 'recipient',
              operationId: oldRemoval['operation_id'] as String,
              expectedGrantVersion:
                  oldRemoval['expected_grant_version'] as String,
            );
            expect(receipt.outcome, 'removed');
            await service.inviteViewer(
              operation: operation,
              project: project,
              recipient: originalInvitation!['recipient'] as String,
              operationId: originalInvitation['operation_id'] as String,
            );
            final after = await service.listProjectAccess(
              operation: operation,
              project: project,
            );
            expect(after.grants.single.version, before.grants.single.version);
          } finally {
            operation.dispose();
          }
          await record('owner-ui-reinvitation-old-retries-preserved', {
            'new_grant_unchanged': true,
            'actual_owner_ui_removal': true,
            'manual_revocation': false,
          });
          await tap(find.byKey(const ValueKey('cloud_share_close')));
          switchAccount('recipient');
          final restored = await client.post(
            manifestPath,
            headers: {
              'Authorization': 'Bearer $recipientBearer',
              'Content-Type': 'application/json',
            },
            body: '{}',
          );
          expect(restored.statusCode, 200);
          report['people_removal'] = {
            'actual_owner_ui': true,
            'production_methods': true,
            'denied_manifest_get_head_resume': true,
            'cached_source_read_only': true,
            'independent_copy_editable': true,
            'reinvitation_and_old_retries_preserved': true,
          };
        } else {
          await control('revoke');
          await mount();
          await tap(_cloudCard);
          await tester.pump(const Duration(seconds: 3));
          expect(_editor, findsNothing);
          expect(transport.contentRequests, noFetch);
          await openDevice(source);
          expect(find.byKey(const Key('daw_view_only_banner')), findsOneWidget);
          await back();
          await control('restore-grant');
        }
        await control('disable-sharing');
        await control('disable');
        await openDevice(source);
        expect(find.byKey(const Key('daw_view_only_banner')), findsOneWidget);
        await back();
        expect(await inventory(source), baseline);
        await control('restore-backend');
        await control('enable-sharing');
        await control('enable');
        await openDevice(source);
        await playback('recipient-restored-cache-playback');
        await back();
        await File('${artifacts.path}/recipient-source-after.json')
            .writeAsString(jsonEncode(await inventory(source)));
        await record('recipient-revoke-disable-restore', {
          'source_unchanged': true,
          'denied_requests_fetched_no_object': true,
          'sharing_and_delivery_disabled_and_restored': true,
        });
        final populatedLibrary = library;
        await resetLibrary();
        final pinned = await bundle('recipient-pinned', frequency: 330);
        final newer = await bundle('recipient-pinned-newer', frequency: 550);
        final pinnedRevision = await publish(pinned);
        transport.beforeGet = () async {
          await publish(newer);
        };
        await mount();
        await openCloud();
        expect((await cachedJson())['cloudDocumentRevision'], pinnedRevision);
        expect(
          ((await cachedJson())['tracks'] as List).single['label'],
          'recipient-pinned',
        );
        await playback('recipient-publication-pinned-playback');
        await record('recipient-publication-during-transfer', {
          'revision': pinnedRevision,
        });
        await back();
        await openDevice(await cache());
        expect(
          (await cachedJson())['cloudDocumentRevision'],
          pinnedRevision + 1,
        );
        expect((await ProjectManager.listProjects()).length, 1);
        await back();
        await resetLibrary();
        final rendered = await bundle(
          'recipient-rendered',
          plugin: true,
          compatible: true,
        );
        await publish(rendered);
        await mount();
        await openCloud();
        final renderedSource = await cache();
        final renderedBefore = await inventory(renderedSource);
        final pluginState = jsonEncode((await cachedJson())['master']);
        await playback('recipient-missing-plugin-render-playback');
        await openSharedActions();
        await tap(find.text('Save a copy'));
        await waitFor(
          () =>
              find
                  .byKey(const Key('daw_view_only_banner'))
                  .evaluate()
                  .isEmpty &&
              _editor.evaluate().isNotEmpty,
        );
        await readyEditor();
        final renderedCopy = (await ProjectManager.listProjects())
            .singleWhere((p) => !SharedCloudCachePaths.isManaged(p.dir))
            .dir;
        await editTempo();
        await back();
        await openDevice(renderedCopy);
        expect(
          (await ProjectManager.readProjectJson(renderedCopy))['tempoBpm'],
          126,
        );
        await playback('recipient-rendered-copy-playback');
        await back();
        expect(await inventory(renderedSource), renderedBefore);
        expect(
          jsonEncode(
            (await ProjectManager.readProjectJson(renderedSource))['master'],
          ),
          pluginState,
        );
        await record('recipient-rendered-copy-preserves-source', {
          'source_unchanged': true,
        });
        for (final stale in [true, false]) {
          await resetLibrary();
          await publish(
            await bundle(
              stale ? 'recipient-stale' : 'recipient-missing',
              plugin: true,
              compatible: stale,
              stale: stale,
            ),
          );
          await mount();
          await tap(_cloudCard);
          await waitFor(
            () =>
                find.text('Mix not ready on this device').evaluate().isNotEmpty,
          );
          await record(
            stale
                ? 'recipient-stale-render-blocked'
                : 'recipient-missing-render-blocked',
          );
          await tap(find.text('Back').hitTestable());
          await waitFor(() => _editor.evaluate().isEmpty);
        }
        await resetLibrary();
        await publish(await bundle('recipient-cancelled'));
        await mount();
        transport.beforeGet = () async {
          auth.debugPrimeSession(
            user: downloadUser('another-account'),
            tokens: downloadTokens(session: 'another-account'),
          );
        };
        await tap(_cloudCard);
        await tester.pump(const Duration(seconds: 3));
        expect(_editor, findsNothing);
        expect(await ProjectManager.listProjects(), isEmpty);
        Future<List<FileSystemEntity>> downloadTemporaries() async =>
            (await Directory('${workspace.path}/tmp').list().toList())
                .where(
                  (entry) => entry.path
                      .split('/')
                      .last
                      .startsWith('mixroom_verified_cloud_'),
                )
                .toList();
        expect(await downloadTemporaries(), isEmpty);
        await record('recipient-transfer-account-change-cancelled');
        auth.restore();
        await mount();
        final began = Completer<void>(), release = Completer<void>();
        transport.beforeGet = () async {
          began.complete();
          await release.future;
        };
        await tap(_cloudCard);
        await began.future;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 300));
        release.complete();
        await tester.pump(const Duration(seconds: 2));
        expect(_editor, findsNothing);
        expect(await ProjectManager.listProjects(), isEmpty);
        expect(await downloadTemporaries(), isEmpty);
        await mount(cloud: false);
        await record('recipient-transfer-screen-disposal-cancelled');
        library = populatedLibrary;
        ProjectManager.setRootDirectoryForTesting(library);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 1));
        service.close();
        entitlement.dispose();
        transport = _Transport(
          gateway,
          IOClient(offline.createHttpClient(null)),
          backend: backend,
        );
        service = _Service(
          state,
          transport,
          enabled: false,
          viewerEnabled: false,
        );
        transports.add(transport);
        services.add(service);
        entitlement = _Entitlement(service)..cachedListing = false;
        await openDevice(source);
        expect(find.byKey(const Key('daw_view_only_banner')), findsOneWidget);
        expect(transport.contentRequests, 0);
        auth.debugPrimeSession();
        await tester.pump();
        await tester
            .widget<AudioCanvasTimeline>(find.byType(AudioCanvasTimeline))
            .setClipGain(0, .5);
        await openSharedActions();
        await tap(find.text('Save a copy'));
        await tester.pump(const Duration(seconds: 3));
        expect(find.byKey(const Key('daw_view_only_banner')), findsOneWidget);
        expect(await inventory(source), baseline);
        await record('recipient-disabled-entry-session-invalidated', {
          'source_unchanged': true,
        });
        report['completed'] = true;
        return;
      }

      if (cloudProjectViewModeEnabled) {
        final first = await bundle('viewer-first', builtInEffect: true);
        final revision = await publish(first);
        final response = await client.post(
          gateway.resolve(
            '/v1/cloud-projects/groups/cp-1/members/cp-1/downloads',
          ),
          headers: {'Authorization': 'Bearer ${auth.bearer}'},
        );
        expect(response.statusCode, 200);
        final manifest = jsonDecode(response.body) as Map<String, dynamic>;
        expect(manifest['role'], 'viewer');
        expect(manifest['revision'], revision);
        expect(
          manifest['content_md5'],
          base64Encode(md5.convert(await first.readAsBytes()).bytes),
        );
        final source = await ProjectBundleImport.importMixroomBundle(
          bundleFile: first,
          audioStrategy: ImportAudioStrategy.keepAsBundled,
        );
        final sourceJson = await ProjectManager.readProjectJson(source);
        sourceJson.addAll({
          'cloudAccountId': auth.account,
          'cloudGroupId': manifest['group_id'],
          'cloudProjectId': manifest['project_id'],
          'cloudDocumentRevision': manifest['revision'],
        });
        await ProjectManager.writeProjectJson(source, sourceJson);
        final familyMember = await frozen(source);
        final retainedFamily = await ProjectManager.readProjectJson(
          familyMember,
        );
        // Prepare real retained records before entering Viewer mode, so the
        // recursive comparison proves protection of existing history/recovery
        // as well as absence of new writes. All records belong to this fixture.
        final retainedSource = await ProjectManager.readProjectJson(source);
        await JsonAudioProjectPersistence().saveProjectState(
          projectDir: source,
          projectState: retainedSource,
          mode: AudioProjectSaveMode.checkpoint,
        );
        await const ProjectVersionStore().maybeCreateSnapshot(
          projectDir: source,
          reason: ProjectVersionReason.manualSave,
        );
        await const ProjectUndoHistoryStore().save(
          projectDir: source,
          undo: [
            ProjectUndoSnapshotRecord(
              id: 'fixture-tempo-edit',
              description: 'Change tempo',
              timestampMs: DateTime.now().millisecondsSinceEpoch,
              before: {...retainedSource, 'tempoBpm': 119},
              after: retainedSource,
            ),
          ],
          redo: [],
        );
        final initialPaths = {source.path, familyMember.path};
        final evaluation = AudioEditorEvaluationController();
        final originalPicker = FilePicker.platform;
        final picker = _IsolatedSavePicker('${workspace.path}/downloads');
        FilePicker.platform = picker;
        addTearDown(() {
          FilePicker.platform = originalPicker;
        });
        Future<Map<String, Object>> sourceInventory() async => {
          await for (final entity in source.list(
            recursive: true,
            followLinks: false,
          ))
            entity.path.substring(source.path.length): {
              'modified_us':
                  (await entity.stat()).modified.microsecondsSinceEpoch,
              'sha256': entity is File
                  ? sha256.convert(await entity.readAsBytes()).toString()
                  : 'directory',
            },
        };
        final baseline = await sourceInventory();
        await File('${artifacts.path}/viewer-source-before.json')
            .writeAsString(jsonEncode(baseline));
        Future<void> mountViewer({
          Directory? localCopy,
          Directory? sharedSource,
          Map<String, dynamic>? verifiedAuthorization,
          bool waitForAudio = true,
        }) async {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(seconds: 1));
          final access = localCopy == null
              ? DawProjectAccessContext.fromAuthorization(
                  auth: auth,
                  authorization: verifiedAuthorization ?? manifest,
                  ownerDisplayName: 'Samuel',
                )
              : null;
          await tester.pumpWidget(
            RepaintBoundary(
              key: captureKey,
              child: AppGlassQualityScope(
                child: buildIntegrationTestApp(
                  authServiceOverride: auth,
                  entitlementServiceOverride: entitlement,
                  theme: ThemeData(
                    brightness: Brightness.dark,
                    fontFamily: 'Pretendard',
                  ),
                  home: Builder(
                    builder: (context) => Scaffold(
                      body: Center(
                        child: TextButton(
                          key: const Key('open_verified_viewer'),
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => AudioEditorScreen(
                                  mode: 'pro',
                                  projectDir:
                                      localCopy ?? sharedSource ?? source,
                                  projectAccess: access,
                                  requiresSharedAccess: localCopy == null,
                                  evaluationController: evaluation,
                                ),
                              ),
                            );
                          },
                          child: const Text('Open verification project'),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tap(find.byKey(const Key('open_verified_viewer')));
          if (waitForAudio) {
            await readyEditor();
          }
        }

        await mountViewer();
        expect(find.byKey(const Key('daw_view_only_banner')), findsOneWidget);
        expect(find.text('Project Owned by Samuel'), findsOneWidget);
        await record('viewer-banner');
        await playback('viewer-native-playback');
        var timeline = tester.widget<AudioCanvasTimeline>(
          find.byType(AudioCanvasTimeline),
        );
        String canonicalState() {
          final snapshot = evaluation.snapshot();
          snapshot.remove('selected_row_id');
          final transport = Map<String, dynamic>.from(
            snapshot['transport'] as Map,
          );
          transport.remove('playhead_ms');
          transport.remove('playing');
          snapshot['transport'] = transport;
          return jsonEncode(snapshot);
        }

        final canonical = canonicalState();
        await timeline.setRowGain(0, 0.1);
        await timeline.setRowPan(0, 0.0);
        await timeline.setClipGain(0, 0.2);
        await timeline.setClipPitch(0, 4);
        await timeline.onMoveClipCommit(0, 1000, 0);
        await timeline.onDeleteClip(0);
        await timeline.onRenameRow(0, 'Forbidden rename');
        await timeline.onInsertRowAbove(0);
        await timeline.onAddRow();
        await timeline.setRowEffectParam(0, 0, 'gain', 0.1);
        expect(
          await timeline.openTrackPluginEditor?.call(0, 0),
          anyOf(false, isNull),
        );
        await evaluation.undo();
        await evaluation.redo();
        await evaluation.submit('Set tempo to 140');
        await tap(_semantic('daw.transport.record'));
        await tester.longPress(_semantic('daw.transport.undo'), pointer: nativeGesturePointer++);
        await tester.pump();
        expect(find.byType(BottomSheet), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await DesktopFileIngressService.init();
        final dropReply = Completer<void>();
        tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'mixroom/finder_drop',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('deliverFinderDrop', {
              'items': [
                {'path': '${source.path}/audio/tone.wav', 'name': 'tone.wav'},
              ],
              'x': 400.0,
              'y': 220.0,
            }),
          ),
          (_) {
            dropReply.complete();
          },
        );
        await dropReply.future;
        final gainPosition = tester.getCenter(
          find.byKey(const ValueKey('timeline_tablet_row_gain_0')),
        );
        await tester.dragFrom(gainPosition, const Offset(-40, 0), pointer: nativeGesturePointer++);
        await tester.dragFrom(const Offset(340, 215), const Offset(80, 0), pointer: nativeGesturePointer++);
        await tester.pump(const Duration(seconds: 4));
        expect(canonicalState(), canonical);
        await record('viewer-denied-mutations');
        await control('disable');
        await timeline.setClipGain(0, 0.3);
        expect(canonicalState(), canonical);
        await record('viewer-protected-while-delivery-disabled');
        await control('restore-backend');
        await control('enable');
        // Invoke the actual listening callbacks, then verify native signal.
        timeline.onScrubRequested(0);
        await timeline.muteRow(0, true);
        await tap(_semantic('daw.transport.play_pause'));
        await tester.pump(const Duration(milliseconds: 500));
        final mutedPeak = (await JuceAudioEngine.getMasterMeterValues())
            .fold<double>(0, (peak, value) => math.max(peak, value.abs()));
        expect(mutedPeak, lessThan(0.0001));
        await tap(_semantic('daw.transport.play_pause'));
        await timeline.muteRow(0, false);
        await timeline.soloRow(0, true);
        timeline.onScrubRequested(0);
        await playback('viewer-solo-playback');
        expect(canonicalState(), canonical);
        await record('viewer-listening-overlay', {'muted_peak': mutedPeak});
        // Open the real Master rack; parameter-only inspection is exercised by
        // the effect widget suite, including third-party editor suppression.
        await tap(find.text('FX').hitTestable());
        await tap(
          find.byWidgetPredicate(
            (widget) =>
                widget is Semantics &&
                widget.properties.label == 'Expand Master Rack',
          ),
        );
        await tap(find.text('EQ Parametric').hitTestable());
        expect(find.byType(MasterEffectsPanel), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(MasterEffectsPanel),
            matching: find.byType(Slider),
          ),
          findsNothing,
        );
        await record('viewer-effect-inspection');
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump(const Duration(seconds: 4));
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await back();
        expect(await sourceInventory(), baseline);
        await tap(find.byKey(const Key('open_verified_viewer')));
        await readyEditor();
        timeline = tester.widget<AudioCanvasTimeline>(
          find.byType(AudioCanvasTimeline),
        );
        expect(timeline.rowSoloed[0], false);
        expect(timeline.rowMuted[0], false);
        await record('viewer-reopened-no-source-writes');
        await openSharedActions();
        await tap(find.text('Export project'));
        await waitFor(
          () => picker.outputs.any(
            (path) => path.endsWith('.mixroom') && File(path).existsSync(),
          ),
        );
        final bundleOutput = picker.outputs.firstWhere(
          (path) => path.endsWith('.mixroom'),
        );
        final archive = ZipDecoder().decodeBytes(
          await File(bundleOutput).readAsBytes(),
        );
        final exported = jsonDecode(
          utf8.decode(
            archive.files
                    .singleWhere((entry) => entry.name == 'project.json')
                    .content
                as List<int>,
          ),
        ) as Map;
        expect(exported.keys.any((key) => '$key'.startsWith('cloud')), false);
        await record('viewer-bundle-export');
        await openSharedActions();
        await tap(find.text('Export audio'));
        await tap(find.text('Start export'));
        await waitFor(
          () => picker.outputs.any(
            (path) => path.endsWith('.wav') && File(path).existsSync(),
          ),
          attempts: 600,
        );
        expect(
          await File(picker.outputs.firstWhere((path) => path.endsWith('.wav')))
              .length(),
          greaterThan(1000),
        );
        expect(await sourceInventory(), baseline);
        await record('viewer-audio-export');
        // Close any export success UI using a remount; source stays untouched.
        await mountViewer();
        await openSharedActions();
        await tap(find.text('Save a copy'));
        await waitFor(
          () =>
              find
                  .byKey(const Key('daw_view_only_banner'))
                  .evaluate()
                  .isEmpty &&
              _editor.evaluate().isNotEmpty,
        );
        await readyEditor();
        final copies = (await ProjectManager.listProjects())
            .where((project) => !initialPaths.contains(project.dir.path))
            .toList();
        expect(copies, hasLength(1));
        final copy = copies.single.dir;
        final copiedJson = await ProjectManager.readProjectJson(copy);
        expect(copiedJson['projectId'], isNot(sourceJson['projectId']));
        expect(copiedJson.keys.any((key) => key.startsWith('cloud')), false);
        await editTempo();
        await back();
        expect((await ProjectManager.readProjectJson(copy))['tempoBpm'], 126);
        await mountViewer(localCopy: copy);
        expect(find.byKey(const Key('daw_view_only_banner')), findsNothing);
        await playback('viewer-independent-copy-playback');
        await back();
        expect(await sourceInventory(), baseline);
        expect(
          await ProjectManager.readProjectJson(familyMember),
          retainedFamily,
        );
        await File('${artifacts.path}/viewer-source-after.json')
            .writeAsString(jsonEncode(await sourceInventory()));
        await record('viewer-independent-copy-edited', {
          'source_unchanged': true,
          'copy_id': copiedJson['projectId'],
          'copy_tempo': 126,
        });
        Future<(Directory, Map<String, dynamic>)> prepareViewer(
          String name, {
          bool compatible = false,
          bool stale = false,
        }) async {
          final bytes = await bundle(
            name,
            plugin: true,
            compatible: compatible,
            stale: stale,
          );
          await publish(bytes);
          final response = await client.post(
            gateway.resolve(
              '/v1/cloud-projects/groups/cp-1/members/cp-1/downloads',
            ),
            headers: {'Authorization': 'Bearer ${auth.bearer}'},
          );
          expect(response.statusCode, 200);
          final authorization =
              jsonDecode(response.body) as Map<String, dynamic>;
          expect(authorization['role'], 'viewer');
          expect(
            authorization['content_md5'],
            base64Encode(md5.convert(await bytes.readAsBytes()).bytes),
          );
          final directory = await ProjectBundleImport.importMixroomBundle(
            bundleFile: bytes,
            audioStrategy: ImportAudioStrategy.keepAsBundled,
          );
          final json = await ProjectManager.readProjectJson(directory);
          json.addAll({
            'cloudAccountId': auth.account,
            'cloudGroupId': authorization['group_id'],
            'cloudProjectId': authorization['project_id'],
            'cloudDocumentRevision': authorization['revision'],
          });
          if (stale) json['tempoBpm'] = 134.0;
          await ProjectManager.writeProjectJson(directory, json);
          return (directory, authorization);
        }

        Future<String> recursiveState(Directory directory) async => jsonEncode({
          await for (final entity in directory.list(
            recursive: true,
            followLinks: false,
          ))
            entity.path.substring(directory.path.length): {
              'modified_us':
                  (await entity.stat()).modified.microsecondsSinceEpoch,
              'sha256': entity is File
                  ? sha256.convert(await entity.readAsBytes()).toString()
                  : 'directory',
            },
        });
        final originalLibrary = library;
        await resetLibrary();
        final (renderedSource, renderedAuthorization) = await prepareViewer(
          'viewer-rendered',
          compatible: true,
        );
        final renderedBefore = await recursiveState(renderedSource);
        final canonicalPlugins = jsonEncode(
          (await ProjectManager.readProjectJson(renderedSource))['master'],
        );
        await mountViewer(
          sharedSource: renderedSource,
          verifiedAuthorization: renderedAuthorization,
        );
        expect(find.byKey(const Key('daw_view_only_banner')), findsOneWidget);
        await playback('viewer-missing-plugin-render-playback');
        final pathsBeforeCopy = {
          for (final project in await ProjectManager.listProjects())
            project.dir.path,
        };
        await openSharedActions();
        await tap(find.text('Save a copy'));
        await waitFor(
          () =>
              find
                  .byKey(const Key('daw_view_only_banner'))
                  .evaluate()
                  .isEmpty &&
              _editor.evaluate().isNotEmpty,
        );
        await readyEditor();
        final renderedCopy = (await ProjectManager.listProjects())
            .singleWhere(
              (project) => !pathsBeforeCopy.contains(project.dir.path),
            )
            .dir;
        await editTempo();
        await back();
        expect(
          (await ProjectManager.readProjectJson(renderedCopy))['tempoBpm'],
          126,
        );
        await mountViewer(localCopy: renderedCopy);
        await playback('viewer-rendered-copy-playback');
        await back();
        expect(await recursiveState(renderedSource), renderedBefore);
        expect(
          jsonEncode(
            (await ProjectManager.readProjectJson(renderedSource))['master'],
          ),
          canonicalPlugins,
        );
        await record('viewer-rendered-copy-edited', {'source_unchanged': true});
        for (final stale in [true, false]) {
          await resetLibrary();
          final (blockedSource, authorization) = await prepareViewer(
            stale ? 'viewer-stale' : 'viewer-missing',
            compatible: stale,
            stale: stale,
          );
          final before = await recursiveState(blockedSource);
          await mountViewer(
            sharedSource: blockedSource,
            verifiedAuthorization: authorization,
            waitForAudio: false,
          );
          await waitFor(
            () =>
                find.text('Mix not ready on this device').evaluate().isNotEmpty,
          );
          await record(
            stale
                ? 'viewer-stale-render-blocked'
                : 'viewer-missing-render-blocked',
          );
          await tap(find.text('Back').hitTestable());
          await waitFor(() => _editor.evaluate().isEmpty);
          expect(await recursiveState(blockedSource), before);
        }
        library = originalLibrary;
        ProjectManager.setRootDirectoryForTesting(library);
        await mountViewer();
        auth.debugPrimeSession();
        await tester.pump();
        await evaluation.submit('Change the tempo');
        await tester
            .widget<AudioCanvasTimeline>(find.byType(AudioCanvasTimeline))
            .setClipGain(0, 0.5);
        await openSharedActions();
        await tap(find.text('Save a copy'));
        await tester.pump(const Duration(seconds: 4));
        expect(find.byKey(const Key('daw_view_only_banner')), findsOneWidget);
        expect(await sourceInventory(), baseline);
        await record('viewer-session-invalidated', {'source_unchanged': true});
        report['completed'] = true;
        return;
      }

      var first = await bundle('native-first');
      var second = await bundle('native-second', frequency: 440);
      final firstRevision = await publish(first);
      await mount();
      await record('cloud-project');
      expect(find.text('Cloud updates paused'), findsOneWidget);
      await openCloud();
      final firstDir = await cache();
      final firstJson = await cachedJson();
      await assertIdentity(firstJson, firstRevision);
      final firstId = firstJson['projectId'];
      final tone = File('${firstDir.path}/audio/tone.wav');
      expect(
        md5.convert(await tone.readAsBytes()),
        md5.convert(
          cloudToneWav(
            duration: const Duration(seconds: 3),
            frequencyHz: 220,
            amplitude: 0.02,
          ),
        ),
      );
      await playback('native-playback');
      await back();
      await openCloud();
      expect((await cache()).path, firstDir.path);
      expect((await cachedJson())['projectId'], firstId);
      expect((await ProjectManager.listProjects()).length, 1);
      await editTempo();
      await back();
      expect(
        (await cachedJson())['tempoBpm'],
        126,
        reason: 'Back must persist the local tempo edit',
      );
      await openCloud();
      expect((await cachedJson())['tempoBpm'], 126);
      await assertIdentity(await cachedJson(), firstRevision);
      expect(
        ((await state())['cloud_projects'] as List).single['document_revision'],
        firstRevision,
      );
      await record('local-edit-reopened');
      await back();
      nativeTemplate = await cachedJson();
      ProjectManager.stripCloudSyncMetadata(nativeTemplate);
      nativeTemplate.remove('undoHistory');
      first = await bundle('native-first');
      second = await bundle('native-second', frequency: 440);

      // Start clean for publication pinning, then update the same cache at capacity.
      await resetLibrary();
      await publish(first);
      final pinnedRevision =
          ((await state())['cloud_projects'] as List)
                  .single['document_revision']
              as int;
      transport.beforeGet = () async {
        await publish(second);
      };
      await mount();
      await openCloud();
      final pinnedDir = await cache();
      final pinnedId = (await cachedJson())['projectId'];
      await assertIdentity(await cachedJson(), pinnedRevision);
      expect(
        ((await cachedJson())['tracks'] as List).single['label'],
        'native-first',
      );
      await record('pinned-publication', {'revision': pinnedRevision});
      await back();
      for (var i = 0; i < SubscriptionLimits.freeLocalProjects - 1; i++) {
        await ProjectManager.createNewProjectDir(name: 'Local capacity $i');
      }
      entitlement.enforce = true;
      await mount();
      await openCloud();
      expect((await cache()).path, pinnedDir.path);
      expect((await cachedJson())['projectId'], pinnedId);
      await assertIdentity(await cachedJson(), pinnedRevision + 1);
      expect(
        (await ProjectManager.listProjects()).length,
        SubscriptionLimits.freeLocalProjects,
      );
      await record('clean-update-at-capacity');
      await back();

      await resetLibrary();
      await publish(first);
      await mount();
      await openCloud();
      await back();
      final familyDir = await cache();
      final familyId = (await cachedJson())['projectId'];
      final frozenDir = await frozen(familyDir);
      await publish(second);
      await mount();
      await openCloud();
      await back();
      expect((await cachedJson())['familyId'], familyId);
      expect(
        (await ProjectManager.readProjectJson(
          frozenDir,
        ))['forkedFromProjectId'],
        familyId,
      );
      await record('family-preserved');

      for (final choice in [
        'Keep this device',
        'Take the cloud version',
        'Keep both',
        'Cancel',
      ]) {
        await resetLibrary();
        final base = await publish(first);
        await mount();
        await openCloud();
        await editTempo();
        await back();
        final originalDir = await cache();
        final originalId = (await cachedJson())['projectId'];
        final family = await frozen(originalDir);
        final newRevision = await publish(second);
        await mount();
        await tap(_cloudCard);
        await waitFor(
          () => find.text('Project versions differ').evaluate().isNotEmpty,
        );
        await record('conflict-${choice.replaceAll(' ', '-').toLowerCase()}');
        await tap(find.text(choice));
        if (choice == 'Cancel') {
          expect(_editor, findsNothing);
          expect((await cachedJson())['tempoBpm'], 126);
          await assertIdentity(await cachedJson(), base);
        } else {
          await readyEditor();
          if (choice == 'Keep this device') {
            expect((await cachedJson())['tempoBpm'], 126);
            await assertIdentity(await cachedJson(), base);
          } else {
            await assertIdentity(await cachedJson(), newRevision);
            expect((await cachedJson())['tempoBpm'], 120);
            if (choice == 'Take the cloud version') {
              expect((await cache()).path, originalDir.path);
              expect((await cachedJson())['projectId'], originalId);
              final versions = await const ProjectVersionStore().listVersions(
                originalDir,
              );
              var retainedEdit = false;
              for (final entry in versions) {
                final snapshot = jsonDecode(
                  await File(
                    '${originalDir.path}/.mixroom_versions/snapshots/${entry.snapshotFileName}',
                  ).readAsString(),
                ) as Map;
                retainedEdit = retainedEdit || snapshot['tempoBpm'] == 126;
              }
              expect(
                retainedEdit,
                true,
                reason: 'Take Cloud must retain the edited version',
              );
            } else {
              final projects = await ProjectManager.listProjects();
              expect(projects.length, 3);
              final draft = projects.singleWhere(
                (p) => p.name.contains('(this device)'),
              );
              final draftJson = await ProjectManager.readProjectJson(draft.dir);
              expect(draftJson['tempoBpm'], 126);
              expect(draftJson['projectId'], isNot(originalId));
              expect(draftJson.containsKey('cloudGroupId'), false);
              expect(draftJson.containsKey('cloudProjectId'), false);
              expect(
                (await ProjectManager.readProjectJson(
                  family,
                ))['forkedFromProjectId'],
                draftJson['projectId'],
              );
            }
          }
          await back();
        }
      }

      await resetLibrary();
      await publish(first);
      await mount();
      await openCloud();
      await back();
      final changedDir = await cache();
      final base = (await cachedJson())['cloudDocumentRevision'];
      await publish(second);
      transport.beforeGet = () async {
        final json = await ProjectManager.readProjectJson(changedDir);
        json['tempoBpm'] = 133;
        await ProjectManager.writeProjectJson(changedDir, json);
      };
      await mount();
      await tap(_cloudCard);
      await waitFor(() => find.byType(Dialog).evaluate().isEmpty);
      await tester.pump(const Duration(seconds: 1));
      expect(_editor, findsNothing);
      expect((await cachedJson())['tempoBpm'], 133);
      expect((await cachedJson())['cloudDocumentRevision'], base);
      await record('intervening-local-edit-preserved');

      // Cancellation uses the real operation generation guard, not a fake result.
      for (final cancellation in ['logout', 'session-replacement', 'dispose']) {
        await resetLibrary();
        await publish(first);
        await mount();
        final entered = Completer<void>();
        final release = Completer<void>();
        transport.beforeGet = () async {
          entered.complete();
          await release.future;
        };
        await tap(_cloudCard);
        await waitFor(
          () => entered.isCompleted,
          reason:
              'Cancellation fixture did not reach its paused content request',
        );
        if (cancellation == 'logout') {
          auth.debugPrimeSession();
        } else if (cancellation == 'session-replacement') {
          auth.restore(session: 'replacement');
        } else {
          await tester.pumpWidget(const SizedBox.shrink());
        }
        release.complete();
        await tester.pump(const Duration(seconds: 1));
        expect(await ProjectManager.listProjects(), isEmpty);
        expect(_editor, findsNothing);
        expect(
          await Directory('${workspace.path}/tmp').list().toList(),
          isEmpty,
        );
        auth.restore();
        await mount();
        await record('cancel-$cancellation');
      }

      final compatible = await bundle(
        'native-compatible',
        plugin: true,
        compatible: true,
      );
      await resetLibrary();
      final pluginRevision = await publish(compatible);
      await mount();
      await openCloud();
      final pluginDir = await cache();
      final canonical = await cachedJson();
      final pluginState = jsonEncode(canonical['master']);
      await waitFor(() => find.text('Listen only').evaluate().isNotEmpty);
      await record('missing-plugin-listen-only-notice');
      await tap(find.text('OK'));
      await playback('missing-plugin-render-playback');
      await back();
      expect(jsonEncode((await cachedJson())['master']), pluginState);
      await assertIdentity(await cachedJson(), pluginRevision);
      expect(await ProjectCompatibilityService.isCurrent(pluginDir), true);
      for (final stale in [true, false]) {
        await resetLibrary();
        final invalid = await bundle(
          stale ? 'native-stale' : 'native-missing',
          plugin: true,
          compatible: stale,
          stale: stale,
        );
        await publish(invalid);
        await mount();
        await tap(_cloudCard);
        await waitFor(
          () => find.text('Mix not ready on this device').evaluate().isNotEmpty,
        );
        await record(stale ? 'stale-render-blocked' : 'missing-render-blocked');
        expect(
          ((await cachedJson())['master']
              as Map)['effects']['effects'][0]['pluginState'],
          'canonical-plugin-state',
        );
        await tap(find.text('Back').hitTestable());
        await waitFor(() => _editor.evaluate().isEmpty);
      }

      await resetLibrary();
      await publish(first);
      await mount();
      await openCloud();
      await back();
      final retainedDir = await cache();
      final retainedId = (await cachedJson())['projectId'];
      await publish(second);
      await control('disable');
      final objectsBefore = ((await state())['counts'] as Map)['objects'];
      await mount();
      await openCloud();
      expect(((await state())['counts'] as Map)['objects'], objectsBefore);
      expect((await cache()).path, retainedDir.path);
      await editTempo();
      await back();
      expect((await cachedJson())['tempoBpm'], 126);
      await record('server-disabled-local-edit');
      await control('restore-backend');
      await control('enable');
      await mount();
      await tap(_cloudCard);
      await waitFor(
        () => find.text('Project versions differ').evaluate().isNotEmpty,
      );
      await tap(find.text('Take the cloud version'));
      await readyEditor();
      expect((await cachedJson())['projectId'], retainedId);
      await record('server-restored-reenabled');
      await back();

      // With client delivery disabled and no entitlement cache, local editing must
      // remain available while grouped legacy publication remains guarded.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
      service.close();
      entitlement.dispose();
      transport = _Transport(gateway, IOClient(offline.createHttpClient(null)));
      service = _Service(state, transport, enabled: false);
      transports.add(transport);
      services.add(service);
      entitlement = _Entitlement(service)..cachedListing = false;
      await mount(cloud: false);
      final localName = (await cachedJson())['name'] as String;
      final local = find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            (widget.properties.label ?? '').startsWith(
              'Open project $localName,',
            ),
      );
      await tap(local);
      await readyEditor();
      await editTempo(bpm: 128);
      await back();
      expect(transport.contentRequests, 0);
      expect((await cachedJson())['tempoBpm'], 128);
      expect((await cachedJson())['cloudGroupId'], 'cp-1');
      await record('client-disabled-local-cache');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
      service.close();
      entitlement.dispose();
      transport = _Transport(gateway, IOClient(offline.createHttpClient(null)));
      service = _Service(state, transport);
      transports.add(transport);
      services.add(service);
      entitlement = _Entitlement(service);
      await resetLibrary();
      await mount();
      await control('revoke-owner-session');
      final deniedBefore = ((await state())['counts'] as Map)['objects'];
      await tap(_cloudCard);
      await waitFor(() => find.byType(Dialog).evaluate().isEmpty);
      await tester.pump(const Duration(seconds: 1));
      expect(await ProjectManager.listProjects(), isEmpty);
      expect(transport.contentRequests, 0);
      expect(((await state())['counts'] as Map)['objects'], deniedBefore);
      await record('revoked-session-denied');
      expect(await Directory('${workspace.path}/tmp').list().toList(), isEmpty);
      report['completed'] = true;
      await record('complete');
    },
    skip: !enabled,
    timeout: const Timeout(Duration(minutes: _editorAutoPublication ? 30 : 20)),
  );
}
