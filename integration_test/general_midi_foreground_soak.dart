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
  final meter = await JuceAudioEngine.getMasterMeterValues();
  _require(
    meter.length == 4 && meter.every((v) => v.isFinite),
    'Invalid meter',
  );
  return math.max(meter[0], meter[1]);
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
  await JuceAudioEngine.setLoopRegion(
    enabled: true,
    startSeconds: 0,
    endSeconds: 7.94,
  );
  await JuceAudioEngine.pause();
  await JuceAudioEngine.seekTransport(0);
  await JuceAudioEngine.resetRealtimePerformanceStats();
  final initial = await _diagnostics();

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
  });
  await evidence.flush();
  var edits = 0;
  var quietFailures = 0;
  var gmAuditionCount = 0;
  var nextEdit = const Duration(seconds: 10);
  var nextReport = const Duration(seconds: 30);
  var peakRowRms = 0.0;
  var peakOrdinaryRowRms = 0.0;
  final restartLatencies = <double?>[];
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
        nextEdit += const Duration(seconds: 10);
        await JuceAudioEngine.seekTransport((edits % 7) + .437);
        if (edits % 3 == 0) {
          // Pause isolates the changed GM clip from already sounding material.
          await editor.transportControl('pause');
          await JuceAudioEngine.setRowMetersEnabled(true);
          await Future<void>.delayed(const Duration(milliseconds: 250));
          if (await _rowRms(row) > _threshold) quietFailures++;
          final latency = Stopwatch()..start();
          await editor.repitchMidiNote(id, pitch + 1);
          await JuceAudioEngine.seekTransport(0);
          restartLatencies.add(await playToMeter(latency, gmOnly: true));
        } else {
          await editor.repitchMidiNote(id, pitch + 1);
        }
        final afterEdit = editor.snapshot()['realtime_midi_clips'] as Map;
        _require(afterEdit.containsKey(id), 'An edit fell back from live GM');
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
    await editor.transportControl('pause');
  }

  await JuceAudioEngine.setRowMetersEnabled(true);
  await Future<void>.delayed(const Duration(milliseconds: 250));
  if (await _rowRms(row) > _threshold) quietFailures++;
  final data = await _diagnostics();
  emit({
    'event': 'finished',
    'elapsedMs': wall.elapsedMilliseconds,
    'edits': edits,
    'auditions': gmAuditionCount,
    'quietFailures': quietFailures,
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
  _require(quietFailures == 0, 'GM lane failed to fall silent after pause');
}
