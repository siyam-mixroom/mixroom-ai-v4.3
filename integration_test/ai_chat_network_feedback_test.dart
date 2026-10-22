import 'dart:async';
import 'dart:io';

// Exercise the real editor with deterministic platform connectivity events.
// ignore: depend_on_referenced_packages
import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mixroom/ai/v3/ai_v3_context.dart';
import 'package:mixroom/ai/v3/ai_v3_contract.dart';
import 'package:mixroom/ai/v3/ai_v3_planner_service.dart';
import 'package:mixroom/helpers/daw_onboarding_prefs.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/screens/audio_editor.dart';
import 'package:mixroom/widgets/ai_chat_request_feedback.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ai_v3_eval_fixture.dart';
import 'test_harness.dart';

class _Connectivity extends ConnectivityPlatform {
  final events = StreamController<List<ConnectivityResult>>.broadcast(
    sync: true,
  );
  List<ConnectivityResult> routes = [ConnectivityResult.none];
  void setOnline(bool online) {
    routes = [online ? ConnectivityResult.wifi : ConnectivityResult.none];
    events.add(routes);
  }

  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => routes;
  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => events.stream;
}

class _Planner implements AiV3Planner {
  String mode = 'success';
  final requests = <String>[];
  Completer<AiV3PlannerResult>? pending;
  @override
  Future<AiV3PlannerResult> plan({
    required AiV3CoreContext context,
    required String originalRequest,
    String? promptTraceId,
    String? conversationSessionId,
  }) async {
    requests.add(originalRequest);
    if (mode == 'timeout') {
      throw const AiV3PlannerException('v3_planner_timeout');
    }
    if (mode == 'service') {
      throw const AiV3PlannerException('v3_planner_http_error', '', {
        'http_status': 503,
      });
    }
    if (mode == 'held') {
      return (pending = Completer<AiV3PlannerResult>()).future;
    }
    return const AiV3PlannerResult(
      plan: AiV3Plan(
        outcome: 'respond',
        userMessage: 'Request completed successfully.',
        commands: [],
      ),
      meta: {},
    );
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets(
    'offline retry, service timeout, draft safety and stop use the normal editor chat',
    (tester) async {
      final root = await Directory.systemTemp.createTemp('pro165_native_');
      final previousConnectivity = ConnectivityPlatform.instance;
      final connectivity = _Connectivity();
      ConnectivityPlatform.instance = connectivity;
      ProjectManager.setRootDirectoryForTesting(root);
      SharedPreferences.setMockInitialValues({});
      await DawOnboardingPrefs.markSeen('integration-user');
      final fixture = await createDevelopmentEvalFixture('empty_one_row');
      final planner = _Planner();
      final editor = AudioEditorEvaluationController(aiV3Planner: planner);
      final auth = IntegrationTestAuthService();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 500));
        ConnectivityPlatform.instance = previousConnectivity;
        await connectivity.events.close();
        ProjectManager.setRootDirectoryForTesting(null);
        auth.dispose();
        await root.delete(recursive: true);
      });

      Future<void> wait(bool Function() done, String reason) async {
        for (var i = 0; i < 600; i++) {
          if (done()) return;
          await tester.pump(const Duration(milliseconds: 100));
        }
        fail(reason);
      }

      Future<void> submit(String text) async {
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        var done = false;
        final request = editor.submit(text).whenComplete(() => done = true);
        await wait(() => done, 'Chat did not finish: $text');
        await request;
        await tester.pump(const Duration(milliseconds: 300));
      }

      Future<void> tap(Finder finder) async {
        await wait(
          () => finder.hitTestable().evaluate().isNotEmpty,
          'Control unavailable: $finder',
        );
        await tester.tap(finder.hitTestable().last);
        await tester.pump(const Duration(milliseconds: 250));
      }

      Finder feedback(String title) => find.text(title).hitTestable();

      await tester.pumpWidget(
        buildIntegrationTestApp(
          authServiceOverride: auth,
          home: AudioEditorScreen(
            mode: 'edit',
            projectDir: fixture.directory,
            isProEntitled: true,
            evaluationController: editor,
          ),
        ),
      );
      await wait(
        () => editor.isAttached && editor.snapshot()['project_ready'] == true,
        'Editor not ready',
      );
      await tester.pump(const Duration(milliseconds: 500));
      final digest = editor.stateDigest;
      await submit('Explain this project.');
      await wait(
        () => feedback('No internet connection').evaluate().isNotEmpty,
        'Offline request did not show feedback',
      );
      expect(planner.requests, isEmpty);
      final originalRetry = tester
          .widget<AiChatRequestFeedback>(
            find.byType(AiChatRequestFeedback).last,
          )
          .onRetry!;
      expect(editor.stateDigest, digest);
      expect(
        find.text(
          'You’re offline. AI features require an internet connection.',
        ),
        findsOneWidget,
      );

      connectivity.setOnline(true);
      await tester.pump();
      expect(
        find.text('Connection restored. Try again when you’re ready.'),
        findsOneWidget,
      );
      final composer = find.byType(TextField).hitTestable().last;
      final draftController = tester.widget<TextField>(composer).controller!;
      await tester.enterText(composer, 'Unsent next request');
      await tap(find.text('Try Again'));
      await wait(
        () =>
            planner.requests.length == 1 &&
            feedback('Request completed successfully.').evaluate().isNotEmpty,
        'Retry did not complete',
      );
      expect(planner.requests.single, 'Explain this project.');
      expect(draftController.text, 'Unsent next request');
      await tester.pump(const Duration(seconds: 4));
      expect(
        find.text('Connection restored. Try again when you’re ready.'),
        findsNothing,
      );

      planner.mode = 'service';
      await submit('Explain the master.');
      expect(
        feedback('The AI service is temporarily unavailable'),
        findsOneWidget,
      );
      expect(editor.stateDigest, digest);
      planner.mode = 'timeout';
      await submit('Explain the drums.');
      expect(feedback('We couldn’t complete your request'), findsOneWidget);
      expect(editor.stateDigest, digest);
      expect(
        find.textContaining('No changes were made to your project.'),
        findsWidgets,
      );
      // A retry from an older conversation cannot turn a failed confirmation into
      // confirmation of a newer plan. The latest failure remains directly retryable.
      final beforeStaleRetry = planner.requests.length;
      originalRetry();
      await tester.pump(const Duration(milliseconds: 100));
      expect(planner.requests.length, beforeStaleRetry);
      expect(
        find.text(
          'The project or conversation changed. Review your request before submitting it again.',
        ),
        findsOneWidget,
      );
      planner.mode = 'success';
      await tap(find.text('Try Again'));
      await wait(
        () => planner.requests.length == beforeStaleRetry + 1,
        'Timeout retry did not dispatch',
      );
      expect(planner.requests.last, 'Explain the drums.');
      await tester.pump(const Duration(milliseconds: 500));

      planner.mode = 'held';
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final held = editor.submit('Wait for my request.');
      await wait(() => planner.pending != null, 'Held request did not start');
      await tester.pump(const Duration(seconds: 16));
      expect(feedback('Your connection may be unstable…'), findsOneWidget);
      await tap(find.text('Keep Waiting'));
      expect(planner.pending!.isCompleted, isFalse);
      expect(feedback('Your connection may be unstable…'), findsNothing);
      final calls = planner.requests.length;
      expect(feedback('Working on your request…'), findsOneWidget);
      await tap(find.text('Stop Request'));
      planner.pending!.complete(
        AiV3PlannerResult(
          plan: AiV3Plan(
            outcome: 'plan',
            userMessage: 'STALE RESPONSE MUST NOT APPEAR',
            commands: [
              AiV3Command(
                commandId: 'stale-gain',
                type: 'row.adjust_gain_db',
                arguments: {
                  'row_id': (editor.snapshot()['rows'] as List).first['row_id'],
                  'delta_db': -2,
                },
              ),
            ],
          ),
          meta: {},
        ),
      );
      await held;
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('STALE RESPONSE MUST NOT APPEAR'), findsNothing);
      expect(planner.requests.length, calls);
      expect(editor.stateDigest, digest);
      expect(draftController.text, 'Unsent next request');

      planner.pending = null;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final disconnected = editor.submit('Request interrupted by offline.');
      await wait(
        () => planner.pending != null,
        'Offline-drop request did not start',
      );
      connectivity.setOnline(false);
      await tester.pump(const Duration(milliseconds: 500));
      await wait(
        () => feedback('No internet connection').evaluate().isNotEmpty,
        'Losing connectivity did not replace Thinking with offline feedback',
      );
      expect(editor.stateDigest, digest);
      planner.pending!.complete(
        const AiV3PlannerResult(
          plan: AiV3Plan(
            outcome: 'respond',
            userMessage: 'DISCONNECTED RESPONSE MUST NOT APPEAR',
            commands: [],
          ),
          meta: {},
        ),
      );
      await disconnected;
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('DISCONNECTED RESPONSE MUST NOT APPEAR'), findsNothing);
      expect(editor.stateDigest, digest);
      expect(draftController.text, 'Unsent next request');
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
