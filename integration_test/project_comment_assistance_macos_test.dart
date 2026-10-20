import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:integration_test/integration_test.dart';
import 'package:juce_audio_engine/juce_audio_engine.dart';
import 'package:mixroom/ai/v3/ai_v3_planner_service.dart';
import 'package:mixroom/config/app_api_config.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/helpers/platform_capabilities.dart';
import 'package:mixroom/helpers/cognito_auth_client.dart';
import 'package:mixroom/helpers/project_comment_assistance_service.dart';
import 'package:mixroom/helpers/project_comment_capture_delivery.dart';
import 'package:mixroom/models/app_user_models.dart';
import 'package:mixroom/core/privacy/comment_training_consent.dart';
import 'package:mixroom/widgets/project_comments_ui.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/screens/audio_editor.dart';
import 'package:mixroom/screens/audio_timeline_pro.dart';
import 'package:mixroom/widgets/project_comment_assistance_view.dart';
// Existing native harness seam; all files are outside the user's library.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/support/cloud_bundle_fixture.dart';
import '../test/support/cloud_download_fixture.dart';
import '../test/support/control_finders.dart';
import 'test_harness.dart';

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

class _LoopbackOnly extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..findProxy = (uri) {
          if (uri.host == '127.0.0.1' &&
              const {49366, 49367}.contains(uri.port)) {
            return 'DIRECT';
          }
          throw const SocketException(
            'Acceptance permits only its loopback handler',
          );
        };
}

class _Client extends http.BaseClient {
  _Client(this.inner);
  final http.Client inner;
  final requests = <Map<String, dynamic>>[];
  bool offline = false, hold = false;
  Completer<void>? gate, entered;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request is http.Request && request.body.isNotEmpty) {
      requests.add(jsonDecode(request.body) as Map<String, dynamic>);
    }
    if (offline) throw const SocketException('Synthetic offline attempt');
    final response = await inner.send(request);
    if (hold) {
      entered?.complete();
      await gate!.future;
    }
    return response;
  }

  @override
  void close() => inner.close();
}

// Dedicated planners release their per-attempt wrapper; the fixture owns the socket client.
class _BorrowedClient extends http.BaseClient {
  _BorrowedClient(this.inner);
  final http.Client inner;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      inner.send(request);
  @override
  void close() {}
}

class _CommentProfiles extends IntegrationTestAppUserService {
  final AppUserSnapshot _profile = AppUserSnapshot.fromJson({
    ...AppUserSnapshot.fromAuthUser(downloadUser('owner')).toJson(),
    'comment_training_enabled': true,
    'display_name': 'Fixture owner',
    'username': 'fixture-owner',
    'avatar_url': 'http://127.0.0.1:49367/photo.png',
  });
  @override
  AppUserSnapshot get current => _profile;
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Follow native frames, including AppKit focus/dialog transitions. Explicit
  // disposal boundaries below must reach a frame before mounting another host.
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.benchmarkLive;
  const endpoint = String.fromEnvironment('PRO11_ASSISTANCE_URL');
  const restoreRoot = String.fromEnvironment('PRO11_ASSISTANCE_RESTORE_ROOT');
  const completionAcceptance = bool.fromEnvironment(
    'PRO11_COMPLETION_ACCEPTANCE',
  );
  testWidgets(
    'native waveform assistance preserves the editor and uses its actual source',
    (tester) async {
      final root = restoreRoot.isEmpty
          ? await Directory.systemTemp.createTemp('pro11_assistance_native_')
          : Directory(restoreRoot);
      if (restoreRoot.isNotEmpty) {
        expect(
          root.path
              .split(Platform.pathSeparator)
              .last
              .startsWith('pro11_assistance_native_'),
          isTrue,
        );
        expect(
          await root.parent.resolveSymbolicLinks(),
          await Directory.systemTemp.resolveSymbolicLinks(),
        );
        expect(
          await FileSystemEntity.type(root.path, followLinks: false),
          FileSystemEntityType.directory,
        );
      }
      final oldPaths = PathProviderPlatform.instance,
          oldHttp = HttpOverrides.current;
      PathProviderPlatform.instance = _Paths(root.path);
      HttpOverrides.global = _LoopbackOnly();
      for (final name in [
        'tmp',
        'documents',
        'support',
        'downloads',
        'projects',
      ]) {
        await Directory('${root.path}/$name').create(recursive: true);
      }
      ProjectManager.setRootDirectoryForTesting(
        Directory('${root.path}/projects'),
      );
      SharedPreferences.setMockInitialValues({
        'mixroom.daw_onboarding.seen.v1.guest': true,
        'mixroom.daw_onboarding.seen.v1.owner': true,
      });
      if (completionAcceptance) {
        expect(
          AppApiConfig.enableProjectSnapshotTelemetry,
          isTrue,
          reason: 'Completion acceptance exercises consent-enabled capture.',
        );
        await CommentTrainingConsent.setEnabled(true, accountId: 'owner');
      }
      PlatformCapabilities.debugResetForCurrentPlatform();
      await LiquidGlassWidgets.initialize();
      await binding.setSurfaceSize(const Size(1387, 969));
      final auth = downloadAuth()
        ..debugPrimeSession(
          user: downloadUser('owner'),
          tokens: CognitoTokens.fromJson({
            ...downloadTokens(access: 'owner').toJson(),
            'idToken': 'owner',
          }),
        );
      final client = _Client(IOClient());
      final profiles = _CommentProfiles();
      final v3Client = _Client(IOClient());
      final service = ProjectCommentAssistanceService(
        baseUrl: endpoint,
        httpClient: client,
        allowLoopbackForTesting: true,
      );
      final editor = AudioEditorEvaluationController();
      final captureKey = GlobalKey();
      Completer<void>? stemsEntered, stemsRelease;
      final directory = restoreRoot.isEmpty
          ? await ProjectManager.createNewProjectDir(
              name: 'Private comment assistance',
            )
          : Directory('${root.path}/projects/Private comment assistance');
      if (restoreRoot.isEmpty) {
        await File('${directory.path}/audio/drums.wav').writeAsBytes(
          cloudToneWav(duration: const Duration(seconds: 8), amplitude: .01),
        );
        final project = await ProjectManager.readProjectJson(directory);
        project['tracks'] = [
          {
            'clipId': 'drums-1',
            'fileName': 'drums.wav',
            'clipType': 'audio',
            'rowIndex': 0,
            'label': 'Drums',
            'offset': 0.0,
            'trimStartMs': 0,
            'trimEndMs': 8000,
          },
          {
            'clipId': 'midi-1',
            'fileName': 'drums.wav',
            'clipType': 'midi',
            'rowIndex': 1,
            'label': 'Synth',
            'offset': 0.0,
            'trimStartMs': 0,
            'trimEndMs': 8000,
            'sourceTempoBpm': 120.0,
            'instrumentId': 'mixroom.basic_synth',
            'instrumentName': 'Basic Synth',
            'midiNotes': [
              {
                'id': 'note',
                'pitch': 60,
                'startBeat': 0.0,
                'lengthBeats': 16.0,
                'velocity': .5,
              },
            ],
          },
        ];
        project['master']['gain'] = 0.0;
        await ProjectManager.writeProjectJson(directory, project);
      }

      Future<Map<String, dynamic>> discussionState() async {
        final state = jsonDecode(
          await File('${directory.path}/comments.json').readAsString(),
        ) as Map<String, dynamic>;
        if (state['_device'] case final Map device) {
          device.remove('commentCaptureEvents');
          device.remove('commentCaptureUndoLinks');
        }
        return state;
      }

      AudioCanvasTimeline timeline() =>
          tester.widget<AudioCanvasTimeline>(find.byType(AudioCanvasTimeline));
      Future<void> wait(bool Function() done, String reason) async {
        for (var i = 0; i < 250; i++) {
          if (done()) return;
          await tester.pump(const Duration(milliseconds: 100));
        }
        fail(reason);
      }

      Future<void> tap(Finder finder) async {
        await wait(
          () => finder.hitTestable().evaluate().isNotEmpty,
          'Control unavailable: $finder',
        );
        await tester.pump(const Duration(milliseconds: 250));
        await tester.tap(finder);
        await tester.pump(const Duration(milliseconds: 50));
      }

      Future<void> shot(String name) async {
        const output = String.fromEnvironment('PRO11_VISUAL_EVIDENCE');
        if (output.isEmpty) return;
        await tester.pump(const Duration(milliseconds: 300));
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

      Widget editorHost() => RepaintBoundary(
        key: captureKey,
        child: buildIntegrationTestApp(
          authServiceOverride: auth,
          appUserServiceOverride: completionAcceptance ? profiles : null,
          home: AudioEditorScreen(
            mode: 'edit',
            projectDir: directory,
            evaluationController: editor,
            commentAssistanceService: service,
            commentCaptureDeliveryFactory: !completionAcceptance
                ? null
                : (auth, directory, current) => ProjectCommentCaptureDelivery(
                    auth: auth,
                    directory: directory,
                    isCurrent: current,
                    baseUrl: 'http://127.0.0.1:49367',
                    allowLoopbackForTesting: true,
                    client: IOClient(),
                  ),
            stemSeparatorOverride:
                ({
                  required String inputPath,
                  required String vocalsOutputPath,
                  required String instrumentalOutputPath,
                }) async {
                  if (stemsEntered != null) {
                    stemsEntered.complete();
                    await stemsRelease!.future;
                  }
                  throw StateError('v3_fixture_stem_failure');
                },
            commentSuggestionPlanner: (operation) => AiV3PlannerService(
              proxyApiBaseUrl: endpoint,
              authTokenProvider: auth.getIdTokenOrNull,
              refreshAuthTokenProvider: auth.refreshIdTokenOrNull,
              requireCurrent: operation.check,
              abortTrigger: operation.aborted,
              httpClient: _BorrowedClient(v3Client),
            ),
          ),
        ),
      );

      Future<void> open() async {
        await tester.pumpWidget(editorHost());
        await wait(
          () =>
              find.byType(AudioCanvasTimeline).evaluate().isNotEmpty &&
              timeline().comments?.ready == true,
          'Editor/comments did not become ready',
        );
        await wait(
          () => find.byType(CircularProgressIndicator).evaluate().isEmpty,
          'Music restoration pending',
        );
      }

      try {
        await open();
        if (restoreRoot.isNotEmpty) {
          client.offline = true;
          final comments = timeline().comments!;
          comments.setEnabled(true);
          final thread = comments.threads.single;
          comments.openThread(thread.id);
          timeline().controller!.revealComment(2500, 0);
          if (completionAcceptance) {
            final translated = comments.translations!.request(thread.id, thread.messages.first.id, 'en');
            await wait(() => comments.translations!.entry(translated).text != null,
              'Translation did not survive a separate native app process');
            expect(comments.translations!.entry(translated).text, contains('Translated comment'));
            await shot('native-cold-translation-restored');
          }
          await tap(
            find.byKey(ValueKey('comment_ask_ai_${thread.messages.first.id}')),
          );
          await wait(
            () => find
                .byKey(const Key('comment_assistance_suggestion'))
                .evaluate()
                .isNotEmpty,
            'Saved answer did not survive a separate native app process',
          );
          expect(client.requests, isEmpty);
          expect(comments.composer.text, 'PRIVATE MAIN DRAFT');
          expect(comments.replyComposer.text, 'PRIVATE REPLY DRAFT');
          await shot('native-cold-process-restored');
          debugPrint(
            '[CommentAssistanceColdAcceptance] coldProcess=true offline=true requests=0 drafts=true translation=$completionAcceptance',
          );
          expect(tester.takeException(), isNull);
          return;
        }
        final dynamic chatBar = tester.widget(
          find.byWidgetPredicate(
            (widget) => widget.runtimeType.toString() == '_ChatBar',
          ),
        );
        final aiDraft = chatBar.controller as TextEditingController;
        aiDraft.text = 'PRIVATE AI DRAFT';
        await tap(controlWithLabel('Project Settings'));
        if (PlatformCapabilities.current.isDesktop) {
          await tap(find.byKey(const ValueKey('project_settings_sharing')));
        }
        await tap(find.byKey(const Key('project_comments_toggle')));
        await tap(controlWithLabel('Project Settings'));
        final comments = timeline().comments!;
        final audio = timeline().clips.indexWhere(
          (clip) => clip.clipId == 'drums-1',
        );
        timeline().onCommentPlacement!(
          2500000,
          audio,
          timeline().clips[audio].rowIndex,
        );
        comments.composer.text = 'Make these drums clearer. 한국어 🎵';
        expect(await comments.post(), isTrue);
        final thread = comments.threads.single;
        comments.openThread(thread.id);
        comments.replyComposer.text = 'Try a lighter kick';
        expect(await comments.post(reply: true), isTrue);
        final reply = comments.selectedThread!.messages.last;
        comments.composer.text = 'PRIVATE MAIN DRAFT';
        comments.replyComposer.text = 'PRIVATE REPLY DRAFT';
        await comments.flushDrafts();
        editor.selectClipForInspector('midi-1');
        timeline().controller!.revealComment(
          2500,
          timeline().clips[audio].rowIndex,
        );
        await tester.pump(const Duration(milliseconds: 300));
        final digest = editor.stateDigest;
        final tool = timeline().controller!.topControlsState.toolLabel;
        final before = await discussionState();
        await shot('native-thread-waveform');
        await tap(
          find.byKey(ValueKey('comment_ask_ai_${thread.messages.first.id}')),
        );
        await wait(
          () => find
              .byKey(const Key('comment_assistance_suggestion'))
              .evaluate()
              .isNotEmpty,
          'Suggestion missing',
        );
        expect(client.requests, hasLength(1));
        expect(find.text('Private chat'), findsOneWidget);
        expect(find.byKey(const Key('comment_assistance_context')), findsOneWidget);
        expect(find.byKey(const Key('comment_assistance_reply')), findsOneWidget);
        expect(find.text('Drums · Track 1 · 0:02.500'), findsOneWidget);
        expect(
          client.requests.first['current_context']['target']['clipRef'],
          'drums-1',
        );
        expect(
          client.requests.first['source']['message_id'],
          thread.messages.first.id,
        );
        expect(
          client.requests.first['source']['creation_context']['facts']['clip'],
          isNot(contains('sourceTempo')),
        );
        expect(jsonEncode(client.requests), isNot(contains('PRIVATE')));
        expect(editor.stateDigest, digest);
        expect(await discussionState(), before);
        await shot('native-private-assistance');
        // The ordinary opening save must not invalidate this musical context.
        await tester.pump(const Duration(seconds: 4));
        expect(
          find.byKey(const Key('comment_assistance_suggestion')),
          findsOneWidget,
        );
        expect(client.requests, hasLength(1));
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        expect(editor.stateDigest, digest);
        await tap(find.byTooltip('Back to comments'));
        expect(comments.enabled, isTrue);
        expect(comments.selectedThreadId, thread.id);
        expect(comments.composer.text, 'PRIVATE MAIN DRAFT');
        expect(comments.replyComposer.text, 'PRIVATE REPLY DRAFT');
        expect(aiDraft.text, 'PRIVATE AI DRAFT');
        expect(timeline().controller!.topControlsState.toolLabel, tool);
        await tap(
          find.byKey(ValueKey('comment_ask_ai_${thread.messages.first.id}')),
        );
        await wait(
          () => find
              .byKey(const Key('comment_assistance_suggestion'))
              .evaluate()
              .isNotEmpty,
          'Cached answer missing',
        );
        expect(client.requests, hasLength(1));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await wait(
          () => find.byType(ProjectCommentAssistanceView).evaluate().isEmpty,
          'Escape did not close private assistance',
        );
        expect(find.byType(ProjectCommentAssistanceView), findsNothing);

        await tap(find.byTooltip('All Comments'));
        await shot('native-list-waveform');
        final listSurface = comments.surface;
        await tap(
          find.byKey(ValueKey('comment_ask_ai_${thread.messages.first.id}')),
        );
        await wait(
          () => find
              .byKey(const Key('comment_assistance_suggestion'))
              .evaluate()
              .isNotEmpty,
          'List assistance did not open',
        );
        expect(client.requests, hasLength(1));
        await binding.handlePopRoute();
        await wait(
          () => find.byType(ProjectCommentAssistanceView).evaluate().isEmpty,
          'Back did not close private assistance',
        );
        expect(find.byType(ProjectCommentAssistanceView), findsNothing);
        expect(find.byType(AudioCanvasTimeline), findsOneWidget);
        expect(comments.surface, listSurface);
        expect(comments.selectedThreadId, thread.id);
        comments.openThread(thread.id);

        client.hold = true;
        client.gate = Completer<void>();
        client.entered = Completer<void>();
        await tap(find.byKey(ValueKey('comment_ask_ai_${reply.id}')));
        await wait(
          () => client.entered!.isCompleted,
          'Held request did not reach the actual handler',
        );
        comments.setEnabled(false);
        await wait(
          () => find.byType(ProjectCommentAssistanceView).evaluate().isEmpty,
          'Disabling comments did not close private assistance',
        );
        expect(find.byType(ProjectCommentAssistanceView), findsNothing);
        client.hold = false;
        client.gate!.complete();
        await tester.pump(const Duration(milliseconds: 300));
        comments.setEnabled(true);
        await tester.pump();
        expect(find.byType(ProjectCommentAssistanceView), findsNothing);
        expect(client.requests, hasLength(2));
        comments.openThread(thread.id);
        client.offline = true;
        await tap(find.byKey(ValueKey('comment_ask_ai_${reply.id}')));
        await wait(
          () => find
              .text(
                'AI assistance is unavailable. Check your connection and try again.',
              )
              .evaluate()
              .isNotEmpty,
          'Offline status missing',
        );
        final failedId = client.requests.last['request_id'];
        await shot('native-offline-assistance');
        client.offline = false;
        await tap(find.text('Try again'));
        await wait(
          () => find
              .byKey(const Key('comment_assistance_suggestion'))
              .evaluate()
              .isNotEmpty,
          'Retry answer missing',
        );
        expect(client.requests, hasLength(4));
        expect(client.requests.last['request_id'], isNot(failedId));
        expect(
          client.requests.last['source']['root']['message_id'],
          thread.messages.first.id,
        );
        expect(editor.stateDigest, digest);
        expect(comments.composer.text, 'PRIVATE MAIN DRAFT');
        expect(comments.replyComposer.text, 'PRIVATE REPLY DRAFT');
        expect(aiDraft.text, 'PRIVATE AI DRAFT');
        await tap(find.byTooltip('Back to comments'));
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 500));
        await open();
        final reopened = timeline().comments!;
        expect(reopened.threads.single.messages, hasLength(2));
        expect(reopened.composer.text, 'PRIVATE MAIN DRAFT');
        reopened.openThread(thread.id);
        expect(reopened.replyComposer.text, 'PRIVATE REPLY DRAFT');
        final requestCount = client.requests.length;
        client.offline = true;
        await tap(
          find.byKey(ValueKey('comment_ask_ai_${thread.messages.first.id}')),
        );
        await wait(
          () => find
              .byKey(const Key('comment_assistance_suggestion'))
              .evaluate()
              .isNotEmpty,
          'Saved root suggestion did not restore offline after reopening',
        );
        expect(client.requests, hasLength(requestCount));
        await shot('native-restored-assistance');
        await tap(find.byTooltip('Back to comments'));
        await tap(find.byKey(ValueKey('comment_ask_ai_${reply.id}')));
        await wait(
          () => find
              .byKey(const Key('comment_assistance_suggestion'))
              .evaluate()
              .isNotEmpty,
          'Saved reply suggestion did not restore offline',
        );
        expect(client.requests, hasLength(requestCount));
        await tap(find.byTooltip('Back to comments'));
        expect(
          await reopened.editMessage(
            thread.id,
            thread.messages.first.id,
            'Make the kick gentler. 한국어 🎵',
          ),
          isTrue,
        );
        await tap(
          find.byKey(ValueKey('comment_ask_ai_${thread.messages.first.id}')),
        );
        await wait(
          () => find.text('Ask again').evaluate().isNotEmpty,
          'Changed source did not require explicit regeneration',
        );
        expect(
          find.byKey(const Key('comment_assistance_suggestion')),
          findsNothing,
        );
        expect(client.requests, hasLength(requestCount));
        await shot('native-stale-assistance');
        client.offline = false;
        await tap(find.text('Ask again'));
        await wait(
          () => find
              .byKey(const Key('comment_assistance_suggestion'))
              .evaluate()
              .isNotEmpty,
          'Explicit regeneration failed',
        );
        expect(client.requests, hasLength(requestCount + 1));
        expect(
          client.requests.last['source']['text'],
          'Make the kick gentler. 한국어 🎵',
        );
        expect(reopened.composer.text, 'PRIVATE MAIN DRAFT');
        expect(reopened.replyComposer.text, 'PRIVATE REPLY DRAFT');
        // An actual V3 request must use the comment, even with another clip selected.
        editor.selectClipForInspector('midi-1');
        final beforeUse = editor.snapshot();
        final beforeUseDigest = editor.stateDigest;
        final beforeChat = jsonEncode(
          (await ProjectManager.readProjectJson(directory))['assistantChat'],
        );
        final beforeComments = await discussionState();
        await tester.ensureVisible(
          find.byKey(const Key('comment_suggestion_use')),
        );
        await tap(find.byKey(const Key('comment_suggestion_use')));
        try {
          await wait(
            () => find
                .byKey(const Key('comment_suggestion_preview'))
                .evaluate()
                .isNotEmpty,
            'V3 did not prepare a private preview',
          );
        } catch (_) {
          await shot('native-preview-unavailable');
          debugPrint(
            '[CommentSuggestionFixture] v3Requests=${v3Client.requests.length}',
          );
          rethrow;
        }
        expect(v3Client.requests, hasLength(1));
        final context = v3Client.requests.single['core_context'];
        expect(context['selection']['primary_selected_clip_id'], 'drums-1');
        expect(
          context['comment_assistance']['execution_target']['clip_id'],
          'drums-1',
        );
        expect(
          context['comment_assistance']['execution_target']['time_ms'],
          2500,
        );
        expect(context['project']['playhead_ms'], isNot(2500));
        expect(v3Client.requests.single['conversation'], isEmpty);
        expect(jsonEncode(v3Client.requests), isNot(contains('PRIVATE')));
        expect(
          editor.stateDigest,
          beforeUseDigest,
          reason: 'Preview changes no music or real selection',
        );
        await shot('native-suggestion-preview');
        await tester.ensureVisible(
          find.byKey(const Key('comment_suggestion_apply')),
        );
        await tap(find.byKey(const Key('comment_suggestion_apply')));
        await wait(
          () => find
              .byKey(const Key('comment_suggestion_undo'))
              .evaluate()
              .isNotEmpty,
          'Verified private application did not finish',
        );
        expect(
          v3Client.requests,
          hasLength(1),
          reason: 'Apply must not ask the provider again',
        );
        final applied = editor.snapshot();
        final rowsBefore = beforeUse['rows'] as List,
            rowsAfter = applied['rows'] as List;
        expect(
          rowsAfter[0]['gain_ui'],
          lessThan(rowsBefore[0]['gain_ui'] as num),
        );
        expect(rowsAfter[1]['gain_ui'], rowsBefore[1]['gain_ui']);
        expect(applied['undo_depth'], (beforeUse['undo_depth'] as int) + 1);
        expect(
          find.text('The comment or project changed. Ask AI again.'),
          findsNothing,
        );
        await shot('native-suggestion-applied');
        await tester.ensureVisible(
          find.byKey(const Key('comment_suggestion_undo')),
        );
        await tap(find.byKey(const Key('comment_suggestion_undo')));
        await wait(
          () =>
              (editor.snapshot()['rows'] as List)[0]['gain_ui'] ==
              rowsBefore[0]['gain_ui'],
          'Private Undo failed',
        );
        expect(editor.snapshot()['undo_depth'], beforeUse['undo_depth']);
        await tap(find.byTooltip('Back to comments'));
        await editor.redo();
        expect(
          (editor.snapshot()['rows'] as List)[0]['gain_ui'],
          rowsAfter[0]['gain_ui'],
        );
        await tester.pump(const Duration(seconds: 4));
        expect(
          jsonEncode(
            (await ProjectManager.readProjectJson(directory))['assistantChat'],
          ),
          beforeChat,
        );
        expect(await discussionState(), beforeComments);
        expect(reopened.composer.text, 'PRIVATE MAIN DRAFT');
        expect(reopened.replyComposer.text, 'PRIVATE REPLY DRAFT');
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 500));
        await open();
        expect(
          (editor.snapshot()['rows'] as List)[0]['gain_ui'],
          rowsAfter[0]['gain_ui'],
        );
        expect(timeline().comments!.threads.single.messages, hasLength(2));
        debugPrint(
          '[CommentSuggestionV3Acceptance] native=true realV3Handler=true previewReadOnly=true '
          'correctTarget=true private=true confirmed=true requests=1 compoundUndo=true redo=true restart=true',
        );
        // Fail a real second action after gain changes; the shared transaction must restore it.
        final failureComments = timeline().comments!;
        failureComments.openThread(thread.id);
        await tester.pump();
        await tap(
          find.byKey(ValueKey('comment_ask_ai_${thread.messages.first.id}')),
        );
        await wait(
          () => find
              .byKey(const Key('comment_assistance_suggestion'))
              .evaluate()
              .isNotEmpty,
          'Saved source missing before rollback check',
        );
        final failureBefore = editor.snapshot();
        final configured = await http.post(
          Uri.parse('$endpoint/control'),
          headers: {'content-type': 'application/json'},
          body: jsonEncode({'v3_mode': 'fail_execution'}),
        );
        expect(configured.statusCode, 200);
        await tester.ensureVisible(
          find.byKey(const Key('comment_suggestion_use')),
        );
        await tap(find.byKey(const Key('comment_suggestion_use')));
        await wait(
          () => find
              .byKey(const Key('comment_suggestion_preview'))
              .evaluate()
              .isNotEmpty,
          'Rollback plan preview missing',
        );
        await tester.ensureVisible(
          find.byKey(const Key('comment_suggestion_apply')),
        );
        await tap(find.byKey(const Key('comment_suggestion_apply')));
        await wait(
          () => find
              .byKey(const Key('comment_suggestion_result'))
              .evaluate()
              .isNotEmpty,
          'Private rollback did not settle',
        );
        final failureAfter = editor.snapshot();
        expect(failureAfter['rows'], failureBefore['rows']);
        expect(failureAfter['clips'], failureBefore['clips']);
        expect(failureAfter['undo_depth'], failureBefore['undo_depth']);
        expect(find.byKey(const Key('comment_suggestion_undo')), findsNothing);
        expect(v3Client.requests, hasLength(2));
        await shot('native-suggestion-rolled-back');
        await tap(find.byTooltip('Back to comments'));
        debugPrint(
          '[CommentSuggestionRollbackAcceptance] realHandler=true partialExecution=true rollback=true '
          'private=true undoUnchanged=true commentsUnchanged=true',
        );
        await http.post(
          Uri.parse('$endpoint/control'),
          headers: {'content-type': 'application/json'},
          body: jsonEncode({'v3_mode': 'normal'}),
        );
        // Force disposal while the second native action is held. The next
        // opening must wait for the outgoing transaction and engine shutdown.
        final transitionComments = timeline().comments!;
        transitionComments.openThread(thread.id);
        await tester.pump();
        await tap(
          find.byKey(ValueKey('comment_ask_ai_${thread.messages.first.id}')),
        );
        await wait(
          () => find
              .byKey(const Key('comment_assistance_suggestion'))
              .evaluate()
              .isNotEmpty,
          'Saved source missing before opening transition check',
        );
        final transitionBefore = editor.snapshot();
        stemsEntered = Completer<void>();
        stemsRelease = Completer<void>();
        await http.post(
          Uri.parse('$endpoint/control'),
          headers: {'content-type': 'application/json'},
          body: jsonEncode({'v3_mode': 'fail_execution'}),
        );
        await tester.ensureVisible(
          find.byKey(const Key('comment_suggestion_use')),
        );
        await tap(find.byKey(const Key('comment_suggestion_use')));
        await wait(
          () => find
              .byKey(const Key('comment_suggestion_preview'))
              .evaluate()
              .isNotEmpty,
          'Opening transition preview missing',
        );
        await tester.ensureVisible(
          find.byKey(const Key('comment_suggestion_apply')),
        );
        await tap(find.byKey(const Key('comment_suggestion_apply')));
        await wait(
          () => stemsEntered!.isCompleted,
          'Native second action was not held',
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpWidget(editorHost());
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(
          editor.snapshot()['project_ready'],
          isFalse,
          reason: 'A new opening must not replace the outgoing native graph before settlement',
        );
        stemsRelease.complete();
        await wait(
          () =>
              editor.snapshot()['project_ready'] == true &&
              timeline().comments?.ready == true,
          'The replacement opening did not resume after settlement',
        );
        expect(
          (editor.snapshot()['rows'] as List)[0]['gain_ui'],
          (transitionBefore['rows'] as List)[0]['gain_ui'],
        );
        expect(timeline().comments!.threads.single.messages, hasLength(2));
        expect(find.byType(ProjectCommentAssistanceView), findsNothing);
        await http.post(
          Uri.parse('$endpoint/control'),
          headers: {'content-type': 'application/json'},
          body: jsonEncode({'v3_mode': 'normal'}),
        );
        debugPrint(
          '[CommentSuggestionOpeningAcceptance] forcedTeardown=true heldNativeAction=true '
          'newOpeningWaits=true musicPreserved=true noLatePrivateOutput=true',
        );
        if (completionAcceptance) {
          final comments = timeline().comments!;
          comments.setEnabled(true);
          final thread = comments.threads.single,
              message = comments.threads.single.messages.first;
          comments.openThread(thread.id);
          timeline().controller!.revealComment(2500, 0);
          await tester.pump();
          Future<void> translationAction(String key) async {
            final row = find.byKey(
              ValueKey('comment_translation_text_${message.id}'),
            );
            final actions = find.descendant(
              of: row,
              matching: find.byTooltip('Comment actions'),
            );
            await wait(
              () => actions.hitTestable().evaluate().isNotEmpty,
              'Comment actions did not become available',
            );
            await tap(actions.first);
            await tap(find.byKey(ValueKey(key)));
          }
          Future<void> language(String label) async {
            await translationAction('comment_translation_options_${message.id}');
            await shot('native-translation-settings');
            final choice = {
              'Korean': 'ko',
              'Japanese': 'ja',
              'English': 'en',
            }[label];
            final item = find.byKey(
              ValueKey(
                choice == null
                    ? 'comment_translation_auto'
                    : 'comment_translation_language_$choice',
              ),
            );
            await tester.ensureVisible(item);
            await tap(item);
          }

          final translations = comments.translations!;
          await translationAction('comment_translate_${message.id}');
          await wait(
            () =>
                translations
                    .entry(translations.request(thread.id, message.id, 'en'))
                    .text !=
                null,
            'Manual translation did not complete',
          );
          expect(client.requests.last['task'], 'translate');
          await shot('native-translation-manual');
          await language('Korean');
          await translationAction('comment_translate_${message.id}');
          await wait(
            () =>
                translations
                    .entry(translations.request(thread.id, message.id, 'en'))
                    .text
                    ?.contains('번역된 댓글') ==
                true,
            'Korean override did not complete',
          );
          await shot('native-translation-korean');
          final translatedRequests = client.requests.length;
          await tester.pumpWidget(
            buildIntegrationTestApp(
              home: const Scaffold(),
              authServiceOverride: auth,
            ),
          );
          for (var i = 0; i < 5; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          client.offline = true;
          await open();
          final reopened = timeline().comments!;
          reopened.setEnabled(true);
          reopened.openThread(thread.id);
          timeline().controller!.revealComment(2500, 0);
          await wait(
            () =>
                reopened.translations!
                    .entry(
                      reopened.translations!.request(
                        thread.id,
                        message.id,
                        'en',
                      ),
                    )
                    .text !=
                null,
            'Offline translation did not restore',
          );
          expect(client.requests.length, translatedRequests);
          expect(reopened.composer.text, 'PRIVATE MAIN DRAFT');
          expect(reopened.replyComposer.text, 'PRIVATE REPLY DRAFT');
          await shot('native-translation-offline-restored');
          await translationAction('comment_translate_${message.id}');
          await shot('native-translation-original');
          client.offline = false;
          await language('Automatically translate comments');
          await tap(find.text('Turn on').last);
          final reply = reopened.threads.single.messages.last;
          await wait(
            () =>
                reopened.translations!
                    .entry(
                      reopened.translations!.request(thread.id, reply.id, 'en'),
                    )
                    .text !=
                null,
            'Visible reply did not automatically translate',
          );
          await shot('native-translation-automatic');
          client.offline = true;
          await language('Japanese');
          await wait(
            () =>
                reopened.translations!
                    .entry(
                      reopened.translations!.request(
                        thread.id,
                        message.id,
                        'en',
                      ),
                    )
                    .notice !=
                null,
            'Offline translation failure did not preserve source',
          );
          await shot('native-translation-offline-unavailable');
          await tap(
            find
                .byWidgetPredicate(
                  (w) => w is ProjectCommentAvatar && w.size == 28,
                )
                .first,
          );
          await wait(
            () => find.text('Local author').evaluate().isNotEmpty,
            'Read-only profile access label missing',
          );
          expect(find.text('Fixture owner'), findsWidgets);
          expect(find.text('@fixture-owner'), findsOneWidget);
          await shot('native-author-profile');
          await tap(find.text('Close').last);
          client.offline = false;
          await language('Automatically translate comments'); // off, no dialog
          await language('Korean');
          await reopened.flushDrafts();
          await reopened.localCaptureDelivery?.drain();
          final control = await v3Client.get(
            Uri.parse('http://127.0.0.1:49367/control'),
          );
          final capture = jsonDecode(control.body) as Map;
          final events = (capture['events'] as List)
              .map((e) => (e as Map)['event'] as Map)
              .toList();
          final types = events.map((e) => e['event_type']).toSet();
          expect(
            types,
            containsAll([
              'created',
              'replied',
              'ai_suggested',
              'ai_prepared',
              'ai_applied',
              'ai_undone',
              'ai_redone',
            ]),
          );
          expect(capture['failures'], 0);
          expect(capture['photo_requests'], greaterThan(0));
          final applied = events.firstWhere(
            (e) => e['event_type'] == 'ai_applied',
          );
          final undone = events.firstWhere(
            (e) => e['event_type'] == 'ai_undone',
          );
          expect(undone['application_id'], applied['application_id']);
          expect(undone['transaction_id'], applied['transaction_id']);
          debugPrint(
            '[CommentCompletionAcceptance] translation=true override=true autoOptIn=true offlineCacheZeroRequests=true profilePhoto=true readOnlyPreview=true captureRealHandler=true undoJoin=true events=${events.length}',
          );
        }
        await JuceAudioEngine.seekTransport(2.2);
        final engineBefore = await JuceAudioEngine.getEngineDiagnostics();
        expect(await JuceAudioEngine.play(), isTrue);
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        final position = await JuceAudioEngine.getTransportSeconds();
        final engineAfter = await JuceAudioEngine.getEngineDiagnostics();
        expect(position, greaterThan(2.4));
        expect(
          engineAfter.realtimeCallbackCount,
          greaterThan(engineBefore.realtimeCallbackCount),
        );
        await JuceAudioEngine.pause();
        debugPrint(
          '[CommentAssistanceUiAcceptance] native=true realHandler=true exactSource=true private=true '
          'cache=true savedOfflineRoot=true savedOfflineReply=true explicitStaleRegeneration=true '
          'autosave=true list=true systemBack=true modeOffCancels=true noReplay=true explicitRetry=true composers=true reopen=true playback=$position requests=${client.requests.length}',
        );
        debugPrint('[SavedAssistanceFixture] root=${root.path}');
        expect(tester.takeException(), isNull);
      } finally {
        if (stemsRelease != null && !stemsRelease.isCompleted) {
          stemsRelease.complete();
        }
        if (client.gate != null && !client.gate!.isCompleted) {
          client.gate!.complete();
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 300));
        await JuceAudioEngine.shutdown();
        await binding.setSurfaceSize(null);
        service.close();
        v3Client.close();
        auth.dispose();
        ProjectManager.setRootDirectoryForTesting(null);
        PathProviderPlatform.instance = oldPaths;
        HttpOverrides.global = oldHttp;
      }
    },
    skip: endpoint.isEmpty,
  );
}
