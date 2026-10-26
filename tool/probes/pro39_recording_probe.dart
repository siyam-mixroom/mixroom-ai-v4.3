// Local hardware acceptance probe. Run only with PRO39_LOCAL_PROBE=true.
// It never requests permission, opens a project, authenticates, or uploads data.
// Recordings are temporary and deleted; the report contains counters/timings.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:juce_audio_engine/audio_route_coordinator_v2.dart';
import 'package:juce_audio_engine/audio_route_v2.dart';
import 'package:juce_audio_engine/juce_audio_engine.dart';
import 'package:juce_audio_engine/prepared_recording_session.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    const MaterialApp(
      home: Scaffold(
        body: Center(
          child: Text(
            'PRO-39 local recording verification\nTemporary audio is deleted. No project is opened.',
            textAlign: TextAlign.center,
          ),
        ),
      ),
    ),
  );
  if (!const bool.fromEnvironment('PRO39_LOCAL_PROBE')) exit(2);
  final report = <String, Object?>{
    'platform': Platform.operatingSystem,
    'status': 'unverified',
    'scope': 'native prepared capture; not editor gesture latency',
    'createdAt': DateTime.now().toUtc().toIso8601String(),
  };
  Directory? directory;
  AudioRouteCoordinatorV2? coordinator;
  final recorder = AudioRecorder();
  var initialized = false;
  try {
    final granted = Platform.isMacOS
        ? await recorder.hasPermission(request: false)
        : Platform.isWindows
        ? await JuceAudioEngine.isWindowsMicrophoneAccessAllowed()
        : await Permission.microphone.isGranted;
    if (!granted) {
      throw StateError(
        'Microphone permission is not already granted. No permission was requested.',
      );
    }
    initialized = await JuceAudioEngine.initialiseForImplementation(
      Platform.isWindows
          ? BluetoothImplementationV2.legacy
          : BluetoothImplementationV2.v2,
    );
    if (!initialized) throw StateError('Native initialization failed.');
    if (!await JuceAudioEngine.isNonBluetoothRecordingRoute()) {
      throw StateError(
        'Current route is not eligible for non-Bluetooth preparation. No route was changed.',
      );
    }
    if (!Platform.isWindows) {
      coordinator = AudioRouteCoordinatorV2(
        adapter: const MethodChannelAudioRouteAdapterV2(),
      );
      await coordinator.start();
      final prepared = await coordinator.transitionIntent(
        AudioRouteIntentV2.recordingReady,
        operation: AudioRouteIntentOperationV2.systemSelectedRecording,
        recordingChannelStart: 0,
        recordingChannelCount: 1,
      );
      if (!prepared.succeeded) {
        throw StateError(
          'Input preparation failed: ${prepared.diagnosticCode}',
        );
      }
      JuceAudioEngine.acceptVerifiedAudioRouteTransitionV2(prepared);
    }
    directory = await Directory.systemTemp.createTemp(
      'mixroom-pro39-hardware-',
    );
    final route = await JuceAudioEngine.getAudioRouteSnapshotV2();
    report['route'] = route.toRawMap();
    final trials = <Map<String, Object?>>[];
    int? deviceEpoch;
    int previousInputCallbacks = 0;
    for (var index = 0; index < 30; index++) {
      final path = '${directory.path}/take-$index.wav';
      final session = await JuceAudioEngine.prepareRecordingSession(
        path: path,
        generation: coordinator?.generation ?? 0,
        channelStart: 0,
        channelCount: 1,
      );
      if (session == null) {
        throw StateError('Writer preparation failed for take $index.');
      }
      final punchIn = index % 3 == 1;
      if (punchIn && !await JuceAudioEngine.play()) {
        throw StateError('Ready-input playback rejected.');
      }
      if (!punchIn) await JuceAudioEngine.pause();
      final transport = punchIn
          ? PreparedRecordingTransport.punchIn
          : index % 3 == 2
          ? PreparedRecordingTransport.startAtLoopStart
          : PreparedRecordingTransport.startAtPlayhead;
      final watch = Stopwatch()..start();
      Future<PreparedRecordingStartResult> activate() =>
          JuceAudioEngine.activatePreparedRecording(
            session,
            takeId: 'local-probe-$index',
            transport: transport,
            positionSeconds: index % 3 == 2 ? 0.5 : 0,
          );
      final started = coordinator == null
          ? await activate()
          : await coordinator.activatePreparedRecording(session, activate);
      watch.stop();
      if (!started.success) {
        throw StateError(
          'Activation rejected for take $index: ${started.diagnosticCode}',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final timing = await JuceAudioEngine.getPreparedRecordingTiming();
      final capture = await JuceAudioEngine.stopRecording();
      if (!capture.success ||
          capture.acceptedSamples <= 0 ||
          capture.droppedSamples != 0 ||
          capture.invalidBlockCount != 0 ||
          capture.timelineStartMs == null) {
        throw StateError(
          'Unreliable capture $index: ${capture.diagnosticCode}',
        );
      }
      final activated = (timing['activationMs'] as num?)?.toDouble() ?? 0;
      final first = (timing['firstAcceptedMs'] as num?)?.toDouble() ?? 0;
      if (first < activated || first <= 0) {
        throw StateError('Missing first-sample timing.');
      }
      final upperBound = watch.elapsedMicroseconds / 1000 + first - activated;
      final epoch = timing['deviceEpoch'] as int?;
      if (epoch == null || (deviceEpoch != null && epoch != deviceEpoch)) {
        throw StateError('Input/output device reopened between takes.');
      }
      deviceEpoch = epoch;
      final callbacks = (timing['inputCallbackCount'] as num?)?.toInt();
      if (callbacks != null && callbacks <= previousInputCallbacks) {
        throw StateError('Independent input was restarted between takes.');
      }
      if (callbacks != null) previousInputCallbacks = callbacks;
      trials.add({
        'take': index,
        'takeId': timing['takeId'],
        'nativeRequestMs': timing['nativeRequestMs'],
        'activationMs': activated,
        'firstAcceptedMs': first,
        'mode': transport.name,
        'activationRoundTripMs': watch.elapsedMicroseconds / 1000,
        'nativeFirstBlockDelayMs': first - activated,
        'activationToFirstSampleUpperBoundMs': upperBound,
        'sampleRate': session.sampleRate,
        'bufferFrames': session.bufferFrames,
        'acceptedSamples': capture.acceptedSamples,
        'timelineStartMs': capture.timelineStartMs,
        'deviceEpoch': epoch,
        if (callbacks != null) 'inputCallbackCount': callbacks,
      });
      await File(path).delete();
      if (coordinator != null) {
        final ready = await coordinator.transitionIntent(
          AudioRouteIntentV2.recordingReady,
          operation: AudioRouteIntentOperationV2.systemSelectedRecording,
          recordingChannelStart: 0,
          recordingChannelCount: 1,
        );
        if (!ready.succeeded) {
          throw StateError('Input retention failed after take $index.');
        }
        JuceAudioEngine.acceptVerifiedAudioRouteTransitionV2(ready);
      }
    }
    final times =
        trials
            .map((t) => t['activationToFirstSampleUpperBoundMs']! as double)
            .toList()
          ..sort();
    final p95 = times[(times.length * 0.95).ceil() - 1];
    final rate = trials.first['sampleRate']! as double;
    final frames = trials.first['bufferFrames']! as int;
    final budget = math.max(50.0, 2000 * frames / rate);
    report.addAll({
      'status': p95 <= budget ? 'passed' : 'failed',
      'trials': trials,
      'p95Ms': p95,
      'budgetMs': budget,
      'retainedDeviceEpoch': deviceEpoch,
    });
  } catch (error, stack) {
    report['reason'] = '$error';
    debugPrint('[PRO39-PROBE] $error\n$stack');
  } finally {
    try {
      if (initialized) {
        await JuceAudioEngine.abortRecordingV2(restorePlayback: false);
      }
    } catch (_) {}
    await coordinator?.dispose();
    if (initialized) await JuceAudioEngine.shutdown();
    await recorder.dispose();
    if (directory != null && await directory.exists()) {
      await directory.delete(recursive: true);
    }
    final resultPath = const String.fromEnvironment('PRO39_PROBE_RESULT');
    final output = File(
      resultPath.isEmpty
          ? '${Directory.systemTemp.path}/mixroom-pro39-hardware.json'
          : resultPath,
    );
    await output.parent.create(recursive: true);
    await output.writeAsString(
      const JsonEncoder.withIndent('  ').convert(report),
    );
    debugPrint('[PRO39-PROBE] ${report['status']} report=$resultPath');
    exit(report['status'] == 'passed' ? 0 : 2);
  }
}
