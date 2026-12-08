import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:juce_audio_engine/juce_audio_engine.dart';
import 'package:mixroom/screens/audio_editor.dart';

const _engine = MethodChannel('juce_audio_engine');
const _threshold = 0.0001;

void _require(bool condition, String message) {
  if (!condition) throw StateError(message);
}

Future<void> _until(FutureOr<bool> Function() condition) async {
  final limit = Stopwatch()..start();
  while (!await condition()) {
    _require(limit.elapsed < const Duration(seconds: 120), 'Fixture timeout');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Future<double> _rowRms(int row) async {
  final meter = await JuceAudioEngine.getRowMeterValues(row);
  _require(
    meter.length == 4 && meter.every((v) => v.isFinite),
    'Invalid meter',
  );
  return math.max(meter[2], meter[3]);
}

Future<double> _masterPeak() async {
  // Read the callback's recent waveform without depending on the UI meter
  // being enabled or waiting for its smoothing envelope to decay.
  final samples = await JuceAudioEngine.getRecentMasterStereoWaveform(
    sampleCount: 1536,
  );
  _require(
    samples.isNotEmpty && samples.every((v) => v.isFinite),
    'Invalid master waveform',
  );
  return samples.fold<double>(
    0,
    (peak, sample) => math.max(peak, sample.abs()),
  );
}

Future<Map<String, Object?>> _diagnostics() async {
  final data = await _engine.invokeMapMethod<String, Object?>(
    'getEngineDiagnostics',
  );
  _require(
    data?['callbackProfileBuckets'] is List,
    'Callback profile disabled',
  );
  return data!;
}

double _percentile(Map<String, Object?> data, double quantile) {
  // The Apple diagnostics bridge returns JUCE array elements as strings.
  final buckets = (data['callbackProfileBuckets'] as List)
      .map((value) => int.parse(value.toString()))
      .toList(growable: false);
  final count = buckets.fold<int>(0, (a, b) => a + b);
  final rank = (count * quantile).ceil();
  var total = 0;
  for (var i = 0; i < buckets.length; i++) {
    total += buckets[i];
    if (total >= rank && i < buckets.length - 1) {
      return (i + 1) * (data['callbackProfileBucketWidthMs'] as double);
    }
  }
  return data['callbackProfileLongestMs'] as double;
}

/// Runs against the real editor, JUCE output device and window. This opt-in
/// fixture drives editor actions directly; native gesture acceptance is separate.
Future<void> runGeneralMidiForegroundSoak(
  AudioEditorEvaluationController editor, {
  required String midiPath,
  required IOSink evidence,
  required Duration duration,
}) async {
  void emit(Map<String, Object?> data) => evidence.writeln(jsonEncode(data));

  await _until(
    () => editor.isAttached && editor.snapshot()['project_ready'] == true,
  );
  _require((editor.snapshot()['clips'] as List).isEmpty, 'Use a fresh project');
  await editor.midiFixture('import_midi_for_verification', path: midiPath);
  final snapshot = editor.snapshot();
  final gm = snapshot['realtime_midi_clips'] as Map<String, int>;
  _require(gm.length >= 4, 'Expected at least four live GM lanes');
  final clips = (snapshot['clips'] as List).cast<Map<String, dynamic>>();
  final clip = clips.firstWhere((item) => gm.containsKey(item['clip_id']));
  final id = clip['clip_id'] as String;
  final row = clip['row_index'] as int;
  final pitch = (clip['midi_notes'] as List).first['pitch'] as int;
  final gmRows = clips
      .where((item) => gm.containsKey(item['clip_id']))
      .map((item) => item['row_index'] as int)
      .toSet();
  final ordinaryClip = gm.values.reduce(math.max) + 1;

  final ordinary = await JuceAudioEngine.addRow('QA Basic Synth');
  final ordinaryIndex = (await JuceAudioEngine.getRows()).indexWhere(
    (item) => item['rowId'] == ordinary,
  );
  _require(ordinary >= 0 && ordinaryIndex >= 0, 'Missing ordinary synth row');
  _require(
    await JuceAudioEngine.loadMidiClip(
      ordinaryClip,
      ordinary,
      instrumentId: 'mixroom.basic_synth',
      instrumentName: 'Basic Synth',
      notes: [
        for (var i = 0; i < 32; i++)
          {
            'id': i,
            'pitch': 43 + i % 4,
            'startBeat': i * .5,
            'lengthBeats': .4,
            'velocity': .33,
          },
      ],
      params: {},
      sourceTempoBpm: 120,
      lengthSec: 8,
    ),
    'Failed to start ordinary synth',
  );
  _require(await JuceAudioEngine.insertTrackEffect(row, 'EQ 3-Band'), 'Row EQ');
  _require(
    await JuceAudioEngine.insertTrackEffect(ordinaryIndex, 'Compressor'),
    'Row compressor',
  );
  _require(
    await JuceAudioEngine.insertMasterEffect('Limiter'),
    'Master limiter',
  );
  await JuceAudioEngine.setMasterMeterEnabled(true);
  await JuceAudioEngine.setRowMetersEnabled(true);
  await editor.transportControl('restart');
  await editor.transportControl('enable_loop');
  final loop = editor.snapshot()['transport'] as Map;
  _require(
    loop['loop_enabled'] == true &&
        loop['loop_start_ms'] == 0 &&
        (loop['loop_end_ms'] as int) >= 8000,
    'Unexpected editor loop for the four-bar fixture',
  );
  await JuceAudioEngine.resetRealtimePerformanceStats();
  final initial = await _diagnostics();

  Future<void> pauseEditor() async {
    if (editor.snapshot()['transport']['playing'] == true) {
      await editor.transportControl('toggle_play_pause');
    }
    _require(
      editor.snapshot()['transport']['playing'] == false,
      'The editor did not pause',
    );
  }

  var largestPausedRowRms = 0.0;
  var largestPausedOutputPeak = 0.0;
  Future<bool> outputIsQuiet() async {
    final before =
        (await JuceAudioEngine.getEngineDiagnostics()).realtimeCallbackCount;
    await JuceAudioEngine.setRowMetersEnabled(true);
    await Future<void>.delayed(const Duration(milliseconds: 250));
    var outputPeak = 0.0;
    final silenceWindow = Stopwatch()..start();
    do {
      outputPeak = math.max(outputPeak, await _masterPeak());
      await Future<void>.delayed(const Duration(milliseconds: 20));
    } while (silenceWindow.elapsed < const Duration(milliseconds: 250));
    final after =
        (await JuceAudioEngine.getEngineDiagnostics()).realtimeCallbackCount;
    _require(after > before, 'The output waveform did not receive callbacks');
    // A stopped row can retain a smoothed reading while the output is silent.
    // Keep the row readings as diagnostics and assert against the live waveform.
    for (final index in gmRows) {
      largestPausedRowRms = math.max(largestPausedRowRms, await _rowRms(index));
    }
    largestPausedOutputPeak = math.max(largestPausedOutputPeak, outputPeak);
    if (outputPeak > _threshold) {
      emit({'event': 'outputAfterPause', 'peakFrom250To500Ms': outputPeak});
    }
    return outputPeak <= _threshold;
  }

  Future<double?> playToMeter(Stopwatch clock, {required bool gmOnly}) async {
    await editor.transportControl('play');
    _require(
      editor.snapshot()['transport']['playing'] == true,
      'Editor did not play',
    );
    final poll = Stopwatch()..start();
    while (poll.elapsed < const Duration(seconds: 5)) {
      // Transport transitions recompute UI meter demand. Keep the probe on
      // while the mixer is closed so an inactive meter cannot look like silence.
      if (gmOnly) await JuceAudioEngine.setRowMetersEnabled(true);
      final signal = gmOnly ? await _rowRms(row) : await _masterPeak();
      if (signal > _threshold) return clock.elapsedMicroseconds / 1000.0;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    emit({
      'event': 'meterTimeout',
      'gmRow': gmOnly ? row : null,
      'transportSeconds': await JuceAudioEngine.getTransportSeconds(),
      'editorTransport': editor.snapshot()['transport'],
      'rowRms': await _rowRms(row),
      'masterWaveformPeak': await _masterPeak(),
    });
    return null;
  }

  final wall = Stopwatch()..start();
  final firstSound = await playToMeter(Stopwatch()..start(), gmOnly: false);
  emit({
    'event': 'started',
    'gmClips': gm.length,
    'ordinaryRow': ordinaryIndex,
    'firstSoundMs': firstSound,
    'pollIntervalMs': 20,
    'initialDeviceXruns': initial['callbackProfileDeviceXruns'],
    'bufferFrames': initial['bufferSize'],
    'sampleRate': initial['sampleRate'],
    'outputDeviceName': initial['outputDeviceName'],
    'editorLoopEndMs': loop['loop_end_ms'],
  });
  await evidence.flush();
  var edits = 0;
  var quietFailures = 0;
  var unexpectedStops = 0;
  var gmAuditionCount = 0;
  var nextEdit = const Duration(seconds: 10);
  var nextReport = const Duration(seconds: 30);
  var peakRowRms = 0.0;
  var peakOrdinaryRowRms = 0.0;
  final restartLatencies = <double?>[];
  final routeEvents = JuceAudioEngine.audioRouteChangeEventsV2.listen((event) {
    emit({
      'event': 'audioRouteChanged',
      'elapsedMs': wall.elapsedMilliseconds,
      'generation': event.generation,
      'cause': event.cause,
      'transportWasPlaying': event.transportWasPlaying,
      'requiresReconfiguration': event.requiresReconfiguration,
    });
  });
  try {
    while (wall.elapsed < duration) {
      final elapsed = wall.elapsed;
      await JuceAudioEngine.setRowMetersEnabled(true);
      peakRowRms = math.max(peakRowRms, await _rowRms(row));
      peakOrdinaryRowRms = math.max(
        peakOrdinaryRowRms,
        await _rowRms(ordinaryIndex),
      );
      if (elapsed >= nextEdit) {
        final transport = editor.snapshot()['transport'] as Map;
        if (transport['playing'] != true) {
          unexpectedStops++;
          emit({
            'event': 'transportStopped',
            'elapsedMs': elapsed.inMilliseconds,
            'transportSeconds': await JuceAudioEngine.getTransportSeconds(),
            'editorTransport': transport,
            'masterWaveformPeak': await _masterPeak(),
          });
          // Capture the rest of the workload when the normal Play control
          // can recover the route. Any unexpected stop still fails the soak.
          await evidence.flush();
          await editor.transportControl('play');
          _require(
            editor.snapshot()['transport']['playing'] == true,
            'The editor could not recover the output route',
          );
        }
        nextEdit += const Duration(seconds: 10);
        await JuceAudioEngine.seekTransport((edits % 7) + .437);
        if (edits % 3 == 0) {
          // Pause isolates the changed GM clip from already sounding material.
          await pauseEditor();
          if (!await outputIsQuiet()) quietFailures++;
          // Resume uses the editor clock and would overwrite a native-only seek.
          await editor.transportControl('restart');
          _require(
            editor.snapshot()['transport']['playhead_ms'] == 0,
            'The editor did not rewind to the changed note',
          );
          final latency = Stopwatch()..start();
          await editor.repitchMidiNote(id, pitch + 1);
          restartLatencies.add(await playToMeter(latency, gmOnly: true));
        } else {
          await editor.repitchMidiNote(id, pitch + 1);
        }
        final afterEdit = editor.snapshot();
        _require(
          (afterEdit['realtime_midi_clips'] as Map).containsKey(id),
          'An edit fell back from live GM',
        );
        final editedClip = (afterEdit['clips'] as List).cast<Map>().firstWhere(
          (item) => item['clip_id'] == id,
        );
        _require(
          (editedClip['midi_notes'] as List).first['pitch'] == pitch + 1,
          'The edited note did not change pitch',
        );
        await editor.undo();
        if (edits % 6 == 2) {
          _require(
            await JuceAudioEngine.playPreviewMidiNote(
              gm[id]!,
              pitch: pitch + 5,
              velocity: .65,
              durationMs: 160,
            ),
            'GM audition failed',
          );
          gmAuditionCount++;
        }
        edits++;
      }
      if (elapsed >= nextReport) {
        nextReport += const Duration(seconds: 30);
        final data = await _diagnostics();
        emit({
          'event': 'checkpoint',
          'elapsedMs': elapsed.inMilliseconds,
          'edits': edits,
          'p99MsUpper': _percentile(data, .99),
          'deviceCpuRatio': data['cpuUsage'],
          for (final key in [
            'realtimeCallbackCount',
            'realtimeCallbackOverBudgetCount',
            'callbackProfileLongestMs',
            'callbackProfileLongestGraphMs',
            'callbackProfileLongestDeadlineMs',
            'callbackProfileDeviceXruns',
            'callbackProfileInvalidShape',
            'callbackProfileLateStarts',
          ])
            key: data[key],
        });
        await evidence.flush();
      }
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
  } finally {
    await routeEvents.cancel();
    await pauseEditor();
  }

  if (!await outputIsQuiet()) quietFailures++;
  final data = await _diagnostics();
  emit({
    'event': 'finished',
    'elapsedMs': wall.elapsedMilliseconds,
    'edits': edits,
    'auditions': gmAuditionCount,
    'quietFailures': quietFailures,
    'unexpectedStops': unexpectedStops,
    'largestPausedOutputPeak': largestPausedOutputPeak,
    'largestPausedRowRms': largestPausedRowRms,
    'peakGmRowRms': peakRowRms,
    'peakOrdinaryRowRms': peakOrdinaryRowRms,
    'editRestartToSoundMs': restartLatencies,
    'p50MsUpper': _percentile(data, .5),
    'p95MsUpper': _percentile(data, .95),
    'p99MsUpper': _percentile(data, .99),
    ...data,
  });
  await evidence.flush();
  _require(firstSound != null, 'Missing master output after playback start');
  _require(peakOrdinaryRowRms > _threshold, 'Ordinary synth remained silent');
  _require(peakRowRms > _threshold, 'General MIDI remained silent');
  _require(
    !restartLatencies.contains(null),
    'An edited restart remained silent',
  );
  _require(edits >= 1 && gmAuditionCount >= 1, 'No edit or audition verified');
  _require(quietFailures == 0, 'Device output continued after pause');
  _require(unexpectedStops == 0, 'The editor stopped during the loop');
  _require(
    data['realtimeCallbackOverBudgetCount'] == 0,
    'An audio callback exceeded its device deadline',
  );
  final initialXruns = initial['callbackProfileDeviceXruns'] as int;
  _require(
    initialXruns >= 0 && data['callbackProfileDeviceXruns'] == initialXruns,
    'An underrun occurred or the device did not report its underrun counter',
  );
}
