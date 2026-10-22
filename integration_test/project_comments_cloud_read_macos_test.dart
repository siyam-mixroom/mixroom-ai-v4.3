import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:juce_audio_engine/juce_audio_engine.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/platform_capabilities.dart';
import 'package:mixroom/helpers/project_comments_service.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';
import 'package:mixroom/helpers/shared_cloud_cache_store.dart';
import 'package:mixroom/models/auth_user_profile.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:mixroom/screens/audio_editor.dart';
import 'package:mixroom/screens/audio_timeline_pro.dart';
import 'package:mixroom/widgets/audio_startup_recovery_card.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/support/cloud_bundle_fixture.dart';
import '../test/support/cloud_download_fixture.dart' show downloadUser;
import '../test/support/control_finders.dart';
import 'test_harness.dart';

class _ReadAuth extends IntegrationTestAuthService {
  String account = 'recipient';
  @override
  AuthUserProfile? get signedInUser => downloadUser(account);
  @override
  AuthUserProfile? get currentUser => signedInUser;
  @override
  Future<http.Response> authorizedRequest(
    Future<http.Response> Function(String) send, {
    bool expireSessionOnAuthFailure = false,
  }) => send('isolated-comment-read');
  void switchAccount() {
    account = 'another';
    notifyListeners();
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

class _LocalOnly extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.findProxy = (uri) {
      if (uri.host == '127.0.0.1') return 'DIRECT';
      throw const SocketException('Isolated cloud-comment acceptance');
    };
    return client;
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // AppKit owns focus/resize frames; do not wait for an artificial pumped frame.
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.benchmarkLive;
  testWidgets(
    'shared Viewer reads real snapshot data, refreshes only on reopen and keeps cache on failure',
    (tester) async {
      const snapshotPath = String.fromEnvironment('PRO11_CLOUD_READ_SNAPSHOT');
      expect(
        snapshotPath,
        isNotEmpty,
        reason: 'Use the actual exported DynamoDB/HTTP snapshot.',
      );
      final snapshot = jsonDecode(
        await File(snapshotPath).readAsString(),
      ) as Map<String, dynamic>;
      expect(snapshot['project_binding']['account_user_id'], 'recipient');
      final root = await Directory.systemTemp.createTemp('pro11_cloud_native_');
      final oldPaths = PathProviderPlatform.instance,
          oldHttp = HttpOverrides.current;
      PathProviderPlatform.instance = _Paths(root.path);
      HttpOverrides.global = _LocalOnly();
      SharedPreferences.setMockInitialValues({
        'mixroom.daw_onboarding.seen.v1.recipient': true,
      });
      for (final name in [
        'tmp',
        'documents',
        'support',
        'downloads',
        'projects',
      ]) {
        await Directory('${root.path}/$name').create(recursive: true);
      }
      final library = Directory('${root.path}/projects');
      ProjectManager.setRootDirectoryForTesting(library);
      PlatformCapabilities.debugResetForCurrentPlatform();
      await LiquidGlassWidgets.initialize();
      final source = await ProjectManager.createNewProjectDir(
        name: 'Shared comment review',
      );
      await File('${source.path}/audio/drums.wav').writeAsBytes(
        cloudToneWav(duration: const Duration(seconds: 8), amplitude: .01),
      );
      final json = await ProjectManager.readProjectJson(source);
      json.addAll({
        'cloudAccountId': 'recipient',
        'cloudGroupId': 'cp-1',
        'cloudProjectId': 'cp-1',
        'cloudMemberKind': 'original',
        'cloudDocumentRevision': 5,
      });
      json['tracks'] = [
        {
          if (!const bool.fromEnvironment('PRO11_LEGACY_CLIP_IDENTITIES'))
            'clipId': 'drums-1',
          'fileName': 'drums.wav',
          'clipType': 'audio',
          'rowIndex': 0,
          'label': 'Drums',
          'offset': 0.0,
          'trimStartMs': 0,
          'trimEndMs': 8000,
        },
      ];
      await ProjectManager.writeProjectJson(source, json);
      final parent = SharedCloudCachePaths.accountRoot(library, 'recipient');
      await parent.create(recursive: true);
      final directory = await source.rename('${parent.path}/shared-review');
      final cacheStore = SharedCloudCacheStore(library);
      final record = SharedCloudCacheRecord.incoming(
        VerifiedCloudDownload(
          accountId: 'recipient',
          groupId: 'cp-1',
          projectId: 'cp-1',
          ownerId: 'owner',
          role: 'viewer',
          revision: 5,
          sizeBytes: 1,
          contentMd5: base64Encode(List<int>.filled(16, 0)),
          etag: 'isolated-test',
        ),
        directory,
        json,
        'Owner',
      );
      await cacheStore.prepare(record);
      await cacheStore.complete(record);
      final musicBefore = await File('${directory.path}/project.json')
          .readAsBytes();
      await File('${directory.path}/comments.json')
          .writeAsString('untrusted downloaded sidecar');
      final auth = _ReadAuth();
      final access = DawProjectAccessContext.fromAuthorization(
        auth: auth,
        ownerDisplayName: 'Owner',
        cacheDirectory: directory,
        localProjectId: json['projectId'] as String,
        authorization: {
          'owner_user_id': 'owner',
          'project_id': 'cp-1',
          'group_id': 'cp-1',
          'member_kind': 'original',
          'role': 'viewer',
          'revision': 5,
        },
      );
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var requests = 0, unavailable = false, changed = false;
      server.listen((request) async {
        expectSync(request.method, 'GET');
        expectSync(request.uri.path, '/v1/cloud-projects/cp-1/comments');
        expectSync(
          request.headers.value('authorization'),
          'Bearer isolated-comment-read',
        );
        requests++;
        final page = jsonDecode(jsonEncode(snapshot)) as Map<String, dynamic>;
        if (changed) {
          page['revision'] = (page['revision'] as int) + 1;
          final entry = (page['entries'] as List).firstWhere(
            (entry) => entry['kind'] == 'message',
          );
          entry['message']['originalText'] = 'Changed on another device';
          entry['message']['version'] = 2;
        }
        request.response.headers.contentType = ContentType.json;
        request.response.statusCode = unavailable ? 503 : 200;
        request.response.write(
          jsonEncode(unavailable ? {'code': 'COMMENTS_UNAVAILABLE'} : page),
        );
        await request.response.close();
      });
      final commentsService = ProjectCommentsService(
        baseUrl: 'http://127.0.0.1:${server.port}',
        allowLoopbackForTesting: true,
        // This isolated fixture exercises the original read-only milestone.
        createThreadsEnabled: false, repliesEnabled: false,
        resolutionEnabled: false, messageChangesEnabled: false,
        historyImportsEnabled: false,
      );
      final musicService = CloudProjectService(
        accessRefreshEnabled: false,
        sharingEnabled: true,
      );
      final captureKey = GlobalKey();
      AudioCanvasTimeline timeline() =>
          tester.widget<AudioCanvasTimeline>(find.byType(AudioCanvasTimeline));
      Future<void> waitFor(bool Function() ready, String reason) async {
        for (var i = 0; i < 300; i++) {
          if (ready()) return;
          await tester.pump(const Duration(milliseconds: 100));
        }
        fail(reason);
      }

      Future<void> tap(Finder finder) async {
        await waitFor(
          () => finder.hitTestable().evaluate().isNotEmpty,
          'Control is unavailable: $finder',
        );
        await tester.pump(const Duration(milliseconds: 200));
        await tester.tap(finder);
        await tester.pump(const Duration(milliseconds: 200));
      }

      Future<void> open() async {
        await tester.pumpWidget(
          RepaintBoundary(
            key: captureKey,
            child: buildIntegrationTestApp(
              authServiceOverride: auth,
              home: AudioEditorScreen(
                mode: 'Pro',
                projectDir: directory,
                projectAccess: access,
                requiresSharedAccess: true,
                cloudProjectService: musicService,
                projectCommentsService: commentsService,
              ),
            ),
          ),
        );
        await waitFor(
          () =>
              find.byType(AudioCanvasTimeline).evaluate().isNotEmpty &&
              timeline().comments?.ready == true &&
              !timeline().comments!.cloudFetching &&
              find.byKey(const Key('daw_view_only_banner')).evaluate().isNotEmpty,
          'Cloud comments did not finish opening',
        );
        expect(find.byType(AudioStartupRecoveryCard), findsNothing);
        expect(
          (await JuceAudioEngine.getEngineDiagnostics()).clipCount,
          greaterThan(0),
        );
      }

      Future<void> showList() async {
        if (!timeline().comments!.enabled) {
          await tap(controlWithLabel('Project Settings'));
          if (PlatformCapabilities.current.isDesktop) {
            await tap(find.byKey(const ValueKey('project_settings_sharing')));
          }
          await tap(find.byKey(const Key('project_comments_toggle')));
          await tap(controlWithLabel('Project Settings'));
        }
        if (timeline().controller!.topControlsState.toolLabel != 'Comment') {
          await tap(controlWithLabel('Timeline tool'));
          await tap(find.byKey(const ValueKey('timeline_tool_menu_comment')));
        }
        await tap(find.byTooltip('All Comments'));
        await tester.pump(const Duration(milliseconds: 500));
        expect(timeline().controller!.topControlsState.toolLabel, 'Comment');
      }

      Future<void> capture(String name) async {
        const output = String.fromEnvironment('PRO11_VISUAL_EVIDENCE');
        if (output.isEmpty) return;
        final boundary =
            captureKey.currentContext!.findRenderObject()
                as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        await Directory(output).create(recursive: true);
        await File('$output/$name.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
      }

      Future<void> close() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 400));
      }

      void verifyViewerDock() {
        final banner = find.byKey(const Key('daw_view_only_banner'));
        final composer = find.byKey(const Key('project_comment_composer'));
        expect(banner, findsOneWidget);
        expect(composer, findsOneWidget);
        final accessRect = tester.getRect(banner);
        final commentRect = tester.getRect(composer);
        expect(accessRect.bottom, lessThanOrEqualTo(commentRect.top - 7.5));
        expect(accessRect.center.dx, closeTo(commentRect.center.dx, .5));
        expect(commentRect.bottom, lessThanOrEqualTo(tester.view.physicalSize.height));
        expect(find.byKey(const Key('daw_viewer_actions')).hitTestable(), findsOneWidget);
      }

      try {
        await binding.setSurfaceSize(const Size(1387, 969));
        await open();
        final initialClipId = timeline().clips.single.clipId;
        final originalAnchor = timeline().commentGeometry!(timeline().clips.single).anchorAt(1500000)!;
        if (const bool.fromEnvironment('PRO11_LEGACY_CLIP_IDENTITIES')) {
          expect(initialClipId, matches(RegExp(r'^[0-9a-f-]{36}$')));
          expect((await ProjectManager.readProjectJson(directory))['tracks'][0]['clipId'], isNull);
        }
        expect(requests, 1);
        expect(timeline().comments!.threads, hasLength(3));
        expect(timeline().comments!.canPost, isFalse);
        expect(find.byKey(const Key('daw_view_only_banner')), findsOneWidget);
        expect(find.byKey(const Key('project_comment_composer')), findsNothing);
        await showList();
        for (final size in [const Size(1100, 760), const Size(1387, 969), const Size(1728, 1117)]) {
          await binding.setSurfaceSize(size);
          await tester.pump(const Duration(milliseconds: 300));
          verifyViewerDock();
          await capture('viewer-comment-dock-${size.width.toInt()}');
        }
        await binding.setSurfaceSize(const Size(1387, 969));
        await tester.pump(const Duration(milliseconds: 300));
        await tap(find.byKey(const Key('daw_viewer_actions')));
        await waitFor(() => find.byKey(const ValueKey('shared_action_copy')).evaluate().isNotEmpty,
          'The Viewer actions menu did not open');
        expect(find.byKey(const ValueKey('shared_action_copy')), findsOneWidget);
        expect(find.byKey(const ValueKey('shared_action_request-edit')), findsOneWidget);
        await capture('viewer-comment-actions');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await waitFor(() => find.byKey(const Key('daw_viewer_actions')).hitTestable().evaluate().isNotEmpty,
          'The Viewer menu did not finish closing');
        verifyViewerDock();
        timeline().comments!.setEnabled(false);
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byKey(const Key('daw_view_only_banner')), findsOneWidget);
        expect(find.byKey(const Key('project_comment_composer')), findsNothing);
        timeline().comments!.setEnabled(true);
        await showList();
        await waitFor(() => find.byKey(const Key('project_comment_composer')).evaluate().isNotEmpty,
          'The comment composer did not return');
        verifyViewerDock();
        await showList();
        expect(timeline().controller!.topControlsState.toolLabel, 'Comment');
        // Read-only messages still offer translation and reporting in the
        // current compact menu; they must not gain music/comment mutation.
        expect(find.byTooltip('Comment actions'), findsWidgets);
        expect(find.byTooltip('Delete comment'), findsNothing);
        expect(find.byTooltip('Resolve comment'), findsNothing);
        await capture('native-shared-read');
        changed = true;
        timeline().comments!.setEnabled(false);
        timeline().comments!.setEnabled(true);
        timeline().comments!.showList();
        await tester.pump(const Duration(milliseconds: 300));
        expect(requests, 1);
        expect(find.text('Changed on another device'), findsNothing);
        await close();
        await open();
        expect(timeline().clips.single.clipId, initialClipId);
        expect(timeline().commentGeometry!(timeline().clips.single).resolve(originalAnchor as ClipCommentAnchor), 1500000);
        await showList();
        expect(requests, 2);
        expect(find.text('Changed on another device'), findsOneWidget);
        await close();
        unavailable = true;
        await open();
        await showList();
        expect(requests, 3);
        expect(timeline().comments!.lastError, isNotNull);
        expect(find.text('Changed on another device'), findsOneWidget);
        await capture('native-cached-read');
        verifyViewerDock();
        expect(
          await File('${directory.path}/comments.json').readAsString(),
          'untrusted downloaded sidecar',
        );
        expect(
          await File('${directory.path}/project.json').readAsBytes(),
          musicBefore,
        );
        auth.switchAccount();
        await tester.pump();
        expect(timeline().comments!.threads, isEmpty);
        await waitFor(() => find.text('Changed on another device').evaluate().isEmpty,
          'The previous account discussion did not leave the rendered view');
        expect(find.text('Changed on another device'), findsNothing);
        await close();
      } finally {
        await close();
        commentsService.close();
        musicService.close();
        await server.close(force: true);
        auth.dispose();
        ProjectManager.setRootDirectoryForTesting(null);
        PathProviderPlatform.instance = oldPaths;
        HttpOverrides.global = oldHttp;
        await binding.setSurfaceSize(null);
        await root.delete(recursive: true);
      }
    },
  );
}
