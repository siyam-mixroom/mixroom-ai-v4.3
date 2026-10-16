// Run unchanged against the ticket base and fixed production coordinator.
// Only hardware responses are simulated; coordinator behavior is not replaced.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../juce_audio_engine/lib/audio_route_coordinator_v2.dart';
import '../../juce_audio_engine/lib/audio_route_v2.dart';

AudioRouteSnapshotV2 snapshot(int generation) => AudioRouteSnapshotV2.fromMap({
  'implementation': 'v2',
  'generation': generation,
  'intent': 'playbackOnly',
  'captureConsistency': 'stable',
  'outputs': [
    {
      'direction': 'output',
      'normalizedKind': 'builtIn',
      'nativePortType': 'Speaker',
      'uid': 'test-speaker',
      'name': 'Test speaker',
      'channelCount': 2,
    },
  ],
  'juce': {
    'deviceOpen': true,
    'audioCallbackAttached': true,
    'activeInputChannels': 0,
    'activeOutputChannels': 2,
    'sampleRateHz': 48000.0,
    'bufferFrames': 256,
  },
});

AudioRouteTransitionResultV2 result(int generation, {bool success = true}) =>
    AudioRouteTransitionResultV2(
      status: success
          ? AudioRouteTransitionStatusV2.success
          : AudioRouteTransitionStatusV2.failure,
      generation: generation,
      transitionId: generation + 100,
      diagnosticCode: success ? 'ok' : 'actual_state_unavailable',
      elapsedMs: 1,
      transportWasPlaying: true,
      snapshot: snapshot(generation),
    );

class Adapter implements AudioRouteAdapterV2 {
  final controller = StreamController<AudioRouteChangeEventV2>.broadcast(
    sync: true,
  );
  final routeStarted = Completer<void>();
  Completer<AudioRouteTransitionResultV2>? routeCompletion;
  bool failIntent = false;
  int intentCalls = 0;
  int routeCalls = 0;

  @override
  Stream<AudioRouteChangeEventV2> get events => controller.stream;
  @override
  Future<AudioRouteSnapshotV2> startMonitoring() async => snapshot(0);
  @override
  Future<void> stopMonitoring() async {}

  @override
  Future<AudioRouteTransitionResultV2> applyPlaybackRoute(
    int generation, {
    String? outputDeviceName,
    String? inputDeviceName,
    String? inputDeviceUID,
    bool updateInputPreference = false,
    int? preferredSampleRateHz,
    int? preferredBufferFrames,
    bool updateHardwarePreferences = false,
  }) async {
    routeCalls++;
    if (!routeStarted.isCompleted) routeStarted.complete();
    return routeCompletion == null
        ? result(generation)
        : await routeCompletion!.future;
  }

  @override
  Future<AudioRouteTransitionResultV2> applyIntent(
    AudioRouteIntentV2 intent,
    int generation, {
    AudioRouteIntentOperationV2 operation =
        AudioRouteIntentOperationV2.standard,
    int? recordingChannelStart,
    int? recordingChannelCount,
    int? monitoringTargetRow,
  }) async {
    intentCalls++;
    return result(generation, success: !failIntent);
  }

  void emit(int generation, String cause) => controller.add(
    AudioRouteChangeEventV2(
      generation: generation,
      cause: cause,
      fingerprint: 'speaker-$generation',
      transportWasPlaying: true,
      snapshot: snapshot(generation),
    ),
  );
}

Future<void> flush() => Future<void>.delayed(Duration.zero);

typedef Scenario = Future<Map<String, Object?>> Function(
  Adapter adapter,
  AudioRouteCoordinatorV2 coordinator,
  List<AudioRouteTransitionResultV2> published,
);

Future<Map<String, Object?>> run(String name, Scenario scenario) async {
  final adapter = Adapter();
  final published = <AudioRouteTransitionResultV2>[];
  final coordinator = AudioRouteCoordinatorV2(
    adapter: adapter,
    settlingDelay: Duration.zero,
    onTransition: published.add,
  );
  await coordinator.start();
  try {
    return {
      'scenario': name,
      ...await scenario(adapter, coordinator, published),
    };
  } finally {
    // Release a deliberately missing interruption-end wait on the base too.
    coordinator.cancelPendingRecoveryForShutdown();
    await coordinator.dispose();
    await adapter.controller.close();
  }
}

Future<void> main() async {
  final observations = <Map<String, Object?>>[];
  observations.add(
    await run('missing_interruption_end', (a, c, _) async {
      a.emit(1, 'audioInterruptionBegan');
      c.beginLocalInvalidationEpisode();
      final pending = c.recoverPlaybackAfterIntentInvalidation();
      // Observation deadline only: the fake adapter has no native open/callback
      // wait. The original operation is explicitly cancelled and awaited below.
      final observed = await pending
          .then<AudioRouteTransitionResultV2?>((r) => r)
          .timeout(const Duration(milliseconds: 250), onTimeout: () => null);
      final callsBeforeCancellation = a.intentCalls;
      c.cancelPendingRecoveryForShutdown();
      await pending;
      return {
        'passed':
            observed != null &&
            !observed.succeeded &&
            callsBeforeCancellation == 0,
        'completed_without_end_event': observed != null,
        'code': observed?.diagnosticCode ?? 'still_pending',
        'native_intent_calls': callsBeforeCancellation,
      };
    }),
  );
  observations.add(
    await run('transient_failure_same_generation', (a, c, _) async {
      a.failIntent = true;
      final first = await c.recoverPlaybackAfterIntentInvalidation();
      a.failIntent = false;
      final second = await c.recoverPlaybackAfterIntentInvalidation();
      return {
        'passed': !first.succeeded && second.succeeded && a.intentCalls == 2,
        'first_code': first.diagnosticCode,
        'second_code': second.diagnosticCode,
        'native_intent_calls': a.intentCalls,
      };
    }),
  );
  observations.add(
    await run('recovery_during_route_apply', (a, c, _) async {
      a.routeCompletion = Completer<AudioRouteTransitionResultV2>();
      a.emit(1, 'defaultOutputChanged');
      await a.routeStarted.future;
      c.beginLocalInvalidationEpisode();
      var completedBeforeRoute = false;
      var routeReleased = false;
      final recovery = c.recoverPlaybackAfterIntentInvalidation().then((r) {
        completedBeforeRoute = !routeReleased;
        return r;
      });
      await flush();
      final callsWhileRouteActive = a.intentCalls;
      routeReleased = true;
      a.routeCompletion!.complete(result(1));
      final recovered = await recovery;
      return {
        'passed':
            !completedBeforeRoute &&
            callsWhileRouteActive == 0 &&
            recovered.succeeded &&
            a.intentCalls == 1,
        'completed_before_route_apply': completedBeforeRoute,
        'native_intent_calls_while_route_active': callsWhileRouteActive,
        'code': recovered.diagnosticCode,
        'native_intent_calls': a.intentCalls,
      };
    }),
  );
  observations.add(
    await run('route_completion_after_interruption', (a, c, published) async {
      a.routeCompletion = Completer<AudioRouteTransitionResultV2>();
      a.emit(1, 'defaultOutputChanged');
      await a.routeStarted.future;
      a.emit(2, 'audioInterruptionBegan');
      a.routeCompletion!.complete(result(1));
      await flush();
      return {
        'passed':
            published.isEmpty && c.state != AudioRouteCoordinatorStateV2.stable,
        'published_stale_transitions': published.length,
        'state': c.state.name,
        'latest_generation': c.generation,
      };
    }),
  );
  observations.add(
    await run('cached_success_after_shutdown', (a, c, _) async {
      await c.recoverPlaybackAfterIntentInvalidation();
      c.cancelPendingRecoveryForShutdown();
      final afterShutdown = await c.recoverPlaybackAfterIntentInvalidation();
      return {
        'passed':
            !afterShutdown.succeeded &&
            afterShutdown.diagnosticCode == 'coordinator_disposed' &&
            a.intentCalls == 1,
        'code': afterShutdown.diagnosticCode,
        'native_intent_calls': a.intentCalls,
      };
    }),
  );
  observations.add(
    await run('control_healthy_recovery', (a, c, _) async {
      final first = await c.recoverPlaybackAfterIntentInvalidation();
      final second = await c.recoverPlaybackAfterIntentInvalidation();
      return {
        'passed': first.succeeded && second.succeeded && a.intentCalls == 1,
        'native_intent_calls': a.intentCalls,
      };
    }),
  );
  observations.add(
    await run('control_delivered_interruption_end', (a, c, _) async {
      a.emit(1, 'audioInterruptionBegan');
      a.emit(2, 'audioInterruptionEnded');
      final recovered = await c.recoverPlaybackAfterIntentInvalidation();
      return {
        'passed': recovered.succeeded && a.intentCalls == 1,
        'code': recovered.diagnosticCode,
        'native_intent_calls': a.intentCalls,
      };
    }),
  );
  stdout.writeln(jsonEncode(observations));
  exitCode = observations.every((r) => r['passed'] == true) ? 0 : 1;
}
