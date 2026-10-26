// Local-only, opt-in physical macOS acceptance. No account or existing project.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:juce_audio_engine/juce_audio_engine.dart';
import 'package:mixroom/config/analytics_config.dart';
import 'package:mixroom/helpers/audio_test_signal.dart';
import 'package:mixroom/helpers/platform_capabilities.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/screens/audio_editor.dart';
import 'package:mixroom/screens/audio_timeline_pro.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ai_v3_eval_fixture.dart';
import 'test_harness.dart';

class _OfflineOnly extends HttpOverrides {
  int blockedConnections = 0;
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.connectionFactory = (_, _, _) {
      blockedConnections++;
      return Future<ConnectionTask<Socket>>.error(
        const SocketException('PRO39 local test blocks network access'),
      );
    };
    return client;
  }
}

Finder _control(String id) => find.byWidgetPredicate(
  (widget) => widget is Semantics && widget.properties.identifier == id,
);

Map<String, Object> _wavFacts(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  expect(ascii.decode(bytes.sublist(0, 4)), 'RIFF');
  expect(ascii.decode(bytes.sublist(8, 12)), 'WAVE');
  int rate = 0, channels = 0, bits = 0, frames = 0;
  double firstBlockPeak = 0;
  for (var at = 12; at + 8 <= bytes.length;) {
    final name = ascii.decode(bytes.sublist(at, at + 4));
    final size = data.getUint32(at + 4, Endian.little);
    if (name == 'fmt ') {
      channels = data.getUint16(at + 10, Endian.little);
      rate = data.getUint32(at + 12, Endian.little);
      bits = data.getUint16(at + 22, Endian.little);
    }
    if (name == 'data') {
      expect(bits, 24);
      expect(channels, 1);
      expect(at + 8 + size, lessThanOrEqualTo(bytes.length));
      frames = size ~/ (channels * 3);
      for (var frame = 0; frame < math.min(frames, 512); frame++) {
        final offset = at + 8 + frame * channels * 3;
        var sample =
            bytes[offset] |
            (bytes[offset + 1] << 8) |
            (bytes[offset + 2] << 16);
        if (sample >= 0x800000) sample -= 0x1000000;
        firstBlockPeak = math.max(firstBlockPeak, sample.abs() / 0x800000);
      }
      break;
    }
    at += 8 + size + size % 2;
  }
  expect(frames, greaterThan(0));
  expect(rate, greaterThan(1000));
  return {
    'frames': frames,
    'sampleRate': rate,
    'channels': channels,
    'bits': bits,
    'firstBlockPeak': firstBlockPeak,
  };
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  testWidgets(
    'PRO39 real editor recording on the permitted macOS route',
    (tester) async {
      expect(AnalyticsConfig.hasPostHog, isFalse);
      expect(AnalyticsConfig.hasSentry, isFalse);
      final offline = _OfflineOnly();
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = offline;
      final output = Directory(
        const String.fromEnvironment(
          'PRO39_EDITOR_RESULTS',
          defaultValue: '/private/tmp/pro39-macos-editor',
        ),
      );
      await output.create(recursive: true);
      final report = <String, Object?>{
        'status': 'failed',
        'startedAt': DateTime.now().toUtc().toIso8601String(),
        'scope':
            'real editor UI, local disposable project, physical native input',
      };
      final controller = AudioEditorEvaluationController();
      final root = GlobalKey();
      const channel = MethodChannel('juce_audio_engine');
      final nativeCalls = <String>[];
      final prepared = <String, Map<String, dynamic>>{};
      final trials = <Map<String, Object?>>[];
      Stopwatch? pressClock;
      Map<String, Object?>? trial;
      Map<String, dynamic>? stopResult;
      Completer<void>? holdActivationReply;
      var nativeStarted = false;
      var replyHeld = false;
      bool attached = false;
      final monitorTransitions = <Map<String, dynamic>>[];
      Map transport() => controller.snapshot()['transport'] as Map;
      List<Map<String, dynamic>> clips() =>
          (controller.snapshot()['clips'] as List).cast<Map<String, dynamic>>();
      Future<void> until(
        bool Function() condition, {
        String phase = 'editor state',
      }) async {
        report['lastPhase'] = phase;
        final deadline = DateTime.now().add(const Duration(seconds: 40));
        while (!condition()) {
          if (DateTime.now().isAfter(deadline)) {
            fail(
              'Timed out: $phase; transport=${controller.isAttached ? transport() : 'unattached'}',
            );
          }
          await tester.pump(const Duration(milliseconds: 8));
        }
      }

      Future<void> image(String name) async {
        await tester.pump();
        final boundary =
            root.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final frame = await boundary.toImage(pixelRatio: 1);
        final bytes = await frame.toByteData(format: ui.ImageByteFormat.png);
        await File('${output.path}/$name.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
        frame.dispose();
      }

      Future<void> ready() => until(
        () =>
            controller.isAttached &&
            controller.snapshot()['project_ready'] == true &&
            transport()['recording_ready'] == true,
        phase: 'automatic input and writer preparation',
      );
      Future<void> loop(bool enabled) async {
        if (transport()['loop_enabled'] == enabled) return;
        await tester.tap(
          find
              .byWidgetPredicate(
                (w) =>
                    w is Semantics &&
                    w.properties.label ==
                        (enabled ? 'Enable loop' : 'Disable loop'),
              )
              .first,
        );
        await tester.pump(const Duration(milliseconds: 30));
      }

      try {
        final recorder = AudioRecorder();
        final permitted = await recorder.hasPermission(request: false);
        await recorder.dispose();
        expect(
          permitted,
          isTrue,
          reason: 'Grant permission manually before this opt-in test; the test never prompts.',
        );
        PlatformCapabilities.debugResetForCurrentPlatform();
        SharedPreferences.setMockInitialValues({
          'mixroom.daw_onboarding.seen.v1.integration-user': true,
          'mixroom.daw_onboarding.seen.v1.guest': true,
        });
        binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
          call,
        ) async {
          if (pressClock != null && trial != null) nativeCalls.add(call.method);
          final raw = await binding.defaultBinaryMessenger.delegate.send(
            channel.name,
            channel.codec.encodeMethodCall(call),
          );
          final response = raw == null
              ? null
              : channel.codec.decodeEnvelope(raw);
          if (call.method == 'prepareRecordingSession' &&
              response is Map &&
              response['success'] == true) {
            prepared[response['token'] as String] = {
              ...Map<String, dynamic>.from(response),
              'path': (call.arguments as Map)['path'],
            };
          }
          if (call.method == 'setAudioRouteIntentV2' &&
              response is Map &&
              response['status'] == 'success' &&
              (call.arguments as Map)['intent'] == 'monitoring') {
            monitorTransitions.add(
              Map<String, dynamic>.from(call.arguments as Map),
            );
          }
          if (call.method == 'stopRecording' && response is Map) {
            stopResult = Map<String, dynamic>.from(response);
          }
          if (call.method == 'activatePreparedRecording' &&
              response is Map &&
              response['success'] == true) {
            nativeStarted = true;
            if (trial != null && pressClock != null) {
              trial['takeId'] = (call.arguments as Map)['takeId'];
              trial['transportMode'] = (call.arguments as Map)['transportMode'];
              trial['activationReplyUs'] = pressClock.elapsedMicroseconds;
              binding.addPostFrameCallback((_) {
                if (trial != null && controller.isAttached) {
                  trial['firstFrameUs'] = pressClock!.elapsedMicroseconds;
                  trial['recordingOnFirstFrame'] = transport()['recording'];
                }
              });
            }
            if (holdActivationReply != null) {
              replyHeld = true;
              await holdActivationReply.future;
            }
          }
          return response;
        });
        await deleteAllProjects();
        final fixture = await createDevelopmentEvalFixture('audio_small');
        // A quiet, long guide signal keeps playback eligible throughout punch-in.
        await AudioTestSignal.writePcm16WavFile(
          File(
            '${ProjectManager.audioDir(fixture.directory).path}/synth_audio.wav',
          ),
          const AudioTestSignalSpec(
            sampleRate: 44100,
            channels: 1,
            duration: Duration(seconds: 60),
            frequencyHz: 220,
            amplitude: 0.003,
          ),
        );
        final json = await ProjectManager.readProjectJson(fixture.directory);
        for (final track in json['tracks'] as List) {
          if (track['clipId'] == 'synth_audio') {
            track['trimEndMs'] = 60000;
          }
        }
        await ProjectManager.writeProjectJson(fixture.directory, json);
        // A macOS integration host can launch inactive behind another app.
        // Exercise an eligible foreground editor without touching other windows.
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        report['foregroundLifecycleProvidedByHarness'] = true;
        await tester.pumpWidget(
          buildIntegrationTestApp(
            home: ExcludeSemantics(
              child: RepaintBoundary(
                key: root,
                child: AudioEditorScreen(
                  mode: 'edit',
                  projectDir: fixture.directory,
                  isProEntitled: true,
                  evaluationController: controller,
                ),
              ),
            ),
          ),
        );
        attached = true;
        await until(
          () =>
              controller.isAttached &&
              controller.snapshot()['project_ready'] == true,
          phase: 'project startup',
        );
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump(const Duration(milliseconds: 30));
        await ready();
        expect(clips(), hasLength(2));
        final route = await JuceAudioEngine.getAudioRouteSnapshotV2();
        report['route'] = route.toRawMap();
        expect(await JuceAudioEngine.isNonBluetoothRecordingRoute(), isTrue);
        expect(
          (await JuceAudioEngine.getPreparedRecordingTiming())['acceptedSamples'],
          0,
        );
        expect(
          await ProjectManager.audioDir(fixture.directory)
              .list()
              .where((f) => f.path.endsWith('.wav'))
              .length,
          2,
        );
        expect(
          prepared.values.last['path'].toString().startsWith(
            fixture.directory.path,
          ),
          isFalse,
        );
        await image('ready');
        int? epoch;
        int? callbacks;
        await JuceAudioEngine.setMasterMeterEnabled(true);
        for (var index = 0; index < 30; index++) {
          await ready();
          final punch = index % 3 == 1;
          final loopStart = index % 3 == 2;
          await loop(loopStart || (punch && index == 28));
          if (punch) {
            await tester.tap(_control('daw.transport.play_pause'));
            await until(
              () => transport()['playing'] == true,
              phase: 'playback before punch-in',
            );
            await tester.pump(const Duration(milliseconds: 75));
          }
          final targetRow = controller.snapshot()['selected_row_id'];
          final before = await JuceAudioEngine.getTransportSeconds();
          final count = clips().length;
          trial = {
            'index': index,
            'mode': punch
                ? 'punchIn'
                : loopStart
                ? 'loopStart'
                : 'stopped',
            'clipsBefore': count,
            'playheadBefore': before,
          };
          nativeCalls.clear();
          pressClock = Stopwatch()..start();
          await tester.tap(_control('daw.transport.record'));
          await until(
            () => trial!['firstFrameUs'] != null,
            phase: 'native recording confirmation frame',
          );
          expect(trial['recordingOnFirstFrame'], isTrue);
          expect(
            tester
                .widget<Semantics>(_control('daw.transport.record'))
                .properties
                .label,
            'Stop recording',
          );
          expect(
            trial['transportMode'],
            punch
                ? 0
                : loopStart
                ? 2
                : 1,
          );
          expect(nativeCalls, isNot(contains('prepareRecordingSession')));
          expect(nativeCalls, isNot(contains('setAudioRouteIntentV2')));
          expect(nativeCalls, isNot(contains('getInputDeviceInfos')));
          expect(nativeCalls, isNot(contains('startRecording')));
          trial['nativeCallsBeforeConfirmation'] = List<String>.from(
            nativeCalls,
          );
          if (punch) {
            expect(
              await JuceAudioEngine.getTransportSeconds(),
              greaterThanOrEqualTo(before),
              reason:
                  'Punch-in, including inside a loop, must not seek backward.',
            );
          }
          await tester.pump(const Duration(milliseconds: 180));
          final timing = await JuceAudioEngine.getPreparedRecordingTiming();
          final after = await JuceAudioEngine.getTransportSeconds();
          if (punch) expect(after, greaterThan(before));
          expect(timing['takeId'], trial['takeId']);
          final firstDelay =
              (timing['firstAcceptedMs'] as num) -
              (timing['activationMs'] as num);
          trial['pressToFirstSampleUpperBoundMs'] =
              (trial['activationReplyUs'] as int) / 1000 + firstDelay;
          trial['nativeFirstSampleDelayMs'] = firstDelay;
          final nextEpoch = (timing['deviceEpoch'] as num).toInt();
          final nextCallbacks = (timing['inputCallbackCount'] as num).toInt();
          epoch ??= nextEpoch;
          expect(nextEpoch, epoch);
          if (callbacks != null) expect(nextCallbacks, greaterThan(callbacks));
          callbacks = nextCallbacks;
          if (index == 0) await image('recording');
          // Select another compatible row during the first take. Publication must retain its original row.
          if (index == 0) {
            tester
                .widget<AudioCanvasTimeline>(find.byType(AudioCanvasTimeline))
                .onSelectRow(1);
            await tester.pump(const Duration(milliseconds: 20));
          }
          await tester.tap(_control('daw.transport.record'));
          await until(
            () =>
                transport()['recording'] == false &&
                clips().length == count + 1,
            phase: 'WAV publication',
          );
          final clip = clips().last;
          expect(clip['row_id'], targetRow);
          expect(stopResult!['success'], isTrue);
          final file = File(clip['file'] as String);
          expect(
            file.path.startsWith(
              ProjectManager.audioDir(fixture.directory).path,
            ),
            isTrue,
          );
          final wav = _wavFacts(await file.readAsBytes());
          expect(wav['frames'], stopResult!['acceptedSamples']);
          expect(
            (clip['start_ms'] as num).toDouble(),
            closeTo(
              math.max(0, (stopResult!['timelineStartMs'] as num).toDouble()),
              0.001,
            ),
          );
          trial.addAll({
            'wav': wav,
            'clipStartMs': clip['start_ms'],
            'nativeStartMs': stopResult!['timelineStartMs'],
            'deviceEpoch': nextEpoch,
            'inputCallbacks': nextCallbacks,
          });
          trials.add(Map.from(trial));
          trial = null;
          pressClock = null;
        }
        await ready();
        await loop(false);
        final cancellationActions = <String, String>{};
        for (final operation in [
          'button',
          'stop_recording',
          'stop',
          'pause',
          'toggle_play_pause',
        ]) {
          await ready();
          final count = clips().length;
          final idlePath = prepared.values.last['path'] as String;
          holdActivationReply = Completer<void>();
          nativeStarted = false;
          replyHeld = false;
          await tester.tap(_control('daw.transport.record'));
          await until(
            () => replyHeld && nativeStarted,
            phase: 'held native activation success: $operation',
          );
          await tester.pump();
          expect(await JuceAudioEngine.isRecording(), isTrue);
          expect(transport()['recording'], isFalse);
          expect(transport()['preparing_recording'], isTrue);
          expect(
            tester
                .widget<Semantics>(_control('daw.transport.record'))
                .properties
                .label,
            'Cancel recording start',
          );
          if (operation == 'button') {
            await image('preparing_cancel');
            await tester.tap(_control('daw.transport.record'));
          } else {
            // The same dispatcher used by AI transport actions, without a network request.
            await controller.transportControl(operation);
          }
          expect(transport()['preparing_recording'], isFalse);
          holdActivationReply.complete();
          await ready();
          expect(await JuceAudioEngine.isRecording(), isFalse);
          expect(clips(), hasLength(count));
          expect(await File(idlePath).exists(), isFalse);
          cancellationActions[operation] = 'passed';
        }
        report['cancelAfterNativeActivation'] = 'passed';
        report['pendingStartCancellationActions'] = cancellationActions;
        holdActivationReply = null;
        // Mute the monitored lane to avoid acoustic feedback through built-in speakers.
        var timeline = tester.widget<AudioCanvasTimeline>(
          find.byType(AudioCanvasTimeline),
        );
        timeline.onSelectRow(0);
        await timeline.muteRow(0, true);
        await tester.pump(const Duration(milliseconds: 50));
        Future<void> routingSheet() async {
          await tester.tap(_control('daw.project_settings'));
          await tester.pump(const Duration(milliseconds: 180));
          await tester.tap(
            find.byKey(const ValueKey('project_settings_audio')),
          );
          await until(
            () => _control('daw.audio_routing').evaluate().isNotEmpty,
            phase: 'audio settings controls',
          );
          await tester.ensureVisible(_control('daw.audio_routing'));
          await tester.pump(const Duration(milliseconds: 100));
          await tester.tap(_control('daw.audio_routing'));
          await until(
            () => find.text('Input monitoring').evaluate().isNotEmpty,
            phase: 'audio routing sheet',
          );
          await tester.ensureVisible(find.text('Input monitoring'));
          await tester.pump(const Duration(milliseconds: 100));
        }

        await routingSheet();
        await tester.tap(find.text('Input monitoring'));
        await until(
          () => monitorTransitions.isNotEmpty,
          phase: 'native monitoring ownership',
        );
        Navigator.of(tester.element(find.text('Input monitoring'))).pop();
        await tester.pump(const Duration(milliseconds: 250));
        await ready();
        final monitoredTarget = monitorTransitions.last['monitoringTargetRow'];
        final monitoredRowId = controller.snapshot()['selected_row_id'];
        final monitorClipCount = clips().length;
        await tester.tap(_control('daw.transport.record'));
        await until(
          () => transport()['recording'] == true,
          phase: 'record with monitoring',
        );
        await tester.pump(const Duration(milliseconds: 100));
        timeline = tester.widget<AudioCanvasTimeline>(
          find.byType(AudioCanvasTimeline),
        );
        timeline.onSelectRow(1);
        await tester.pump(const Duration(milliseconds: 80));
        await tester.tap(_control('daw.transport.record'));
        await until(
          () => clips().length == monitorClipCount + 1,
          phase: 'monitoring take publication',
        );
        expect(clips().last['row_id'], monitoredRowId);
        expect(monitorTransitions.last['monitoringTargetRow'], monitoredTarget);
        expect(
          (await JuceAudioEngine.getAudioRouteSnapshotV2()).intent.name,
          'monitoring',
        );
        await ready();
        await routingSheet();
        await tester.tap(find.text('Input monitoring'));
        await tester.pump(const Duration(milliseconds: 250));
        Navigator.of(tester.element(find.text('Input monitoring'))).pop();
        await tester.pump(const Duration(milliseconds: 200));
        await ready();
        final afterMonitor = clips().length;
        await tester.tap(_control('daw.transport.record'));
        await until(
          () => transport()['recording'] == true,
          phase: 'first take after disabling monitoring',
        );
        await tester.pump(const Duration(milliseconds: 160));
        await tester.tap(_control('daw.transport.record'));
        await until(
          () => clips().length == afterMonitor + 1,
          phase: 'post-monitoring publication',
        );
        report['monitoringEnableRecordRestoreDisableRecord'] = 'passed';

        // A fresh editor lifetime must prepare without Record and stop audio at loop end.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 1));
        final fresh = await createDevelopmentEvalFixture('empty_one_row');
        final freshJson = await ProjectManager.readProjectJson(fresh.directory);
        (freshJson['ui'] as Map).addAll(<String, dynamic>{
          'loopEnabled': true,
          'loopStartMs': 0,
          'loopEndMs': 600,
        });
        await ProjectManager.writeProjectJson(fresh.directory, freshJson);
        final freshController = AudioEditorEvaluationController();
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpWidget(
          buildIntegrationTestApp(
            home: ExcludeSemantics(
              child: AudioEditorScreen(
                mode: 'edit',
                projectDir: fresh.directory,
                isProEntitled: true,
                evaluationController: freshController,
              ),
            ),
          ),
        );
        Map freshTransport() => freshController.snapshot()['transport'] as Map;
        await until(
          () =>
              freshController.isAttached &&
              freshController.snapshot()['project_ready'] == true &&
              freshTransport()['recording_ready'] == true,
          phase: 'fresh editor automatic preparation',
        );
        await tester.tap(_control('daw.transport.record'));
        await until(
          () => freshTransport()['recording'] == true,
          phase: 'fresh loop take',
        );
        binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await tester.pump(const Duration(milliseconds: 50));
        expect(await JuceAudioEngine.isRecording(), isTrue);
        expect(freshTransport()['recording'], isTrue);
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await until(
          () =>
              freshTransport()['recording'] == false &&
              (freshController.snapshot()['clips'] as List).length == 1,
          phase: 'automatic stop at loop end',
        );
        expect(freshTransport()['playing'], isFalse);
        expect(stopResult!['success'], isTrue);
        expect(
          (stopResult!['acceptedSamples'] as num) /
              (stopResult!['actualSampleRate'] as num),
          inInclusiveRange(0.4, 1.5),
        );
        report['freshEditorLoopEndAndDesktopInactiveNotification'] = 'passed';

        final sorted =
            trials
                .map((r) => r['pressToFirstSampleUpperBoundMs'] as double)
                .toList()
              ..sort();
        final p95 = sorted[(sorted.length * 0.95).ceil() - 1];
        final rate = (prepared.values.last['sampleRate'] as num).toDouble();
        final frames = (prepared.values.last['bufferFrames'] as num).toInt();
        final budget = math.max(50.0, 2000 * frames / rate);
        report.addAll({
          'trials': trials,
          'p95PressToFirstSampleUpperBoundMs': p95,
          'budgetMs': budget,
          'retainedDeviceEpoch': epoch,
          'status': p95 <= budget ? 'passed' : 'failed',
        });
        expect(
          p95,
          lessThanOrEqualTo(budget),
          reason: 'Full editor gesture timing, including the first take.',
        );
      } finally {
        if (report['status'] != 'passed' && root.currentContext != null) {
          try {
            await image('failure');
          } catch (_) {}
        }
        report['trials'] = trials;
        report['monitoringTransitions'] = monitorTransitions;
        report['blockedNetworkConnections'] = offline.blockedConnections;
        if (holdActivationReply != null && !holdActivationReply.isCompleted) {
          holdActivationReply.complete();
        }
        if (attached) {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(seconds: 1));
        }
        binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
        await deleteAllProjects();
        HttpOverrides.global = previousOverrides;
        await File('${output.path}/result.json')
            .writeAsString(const JsonEncoder.withIndent('  ').convert(report));
        debugPrint(
          '[PRO39-EDITOR] ${report['status']} report=${output.path}/result.json',
        );
      }
    },
    timeout: const Timeout(Duration(minutes: 8)),
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    skip: !Platform.isMacOS || !const bool.fromEnvironment('PRO39_LOCAL_PROBE'),
  );
}
