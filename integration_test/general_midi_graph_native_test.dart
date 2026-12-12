import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:juce_audio_engine/audio_route_v2.dart';
import 'package:juce_audio_engine/juce_audio_engine.dart';

const _encodedBank = String.fromEnvironment('MIXROOM_TEST_GM_GRAPH_BANK');
const _legacyIosRoute = bool.fromEnvironment('MIXROOM_TEST_GM_IOS_LEGACY');
const _iosProofName = String.fromEnvironment('MIXROOM_TEST_GM_IOS_PROOF_NAME');
final _events = Uint8List.fromList([
  0x4d,
  0x54,
  0x68,
  0x64,
  0,
  0,
  0,
  6,
  0,
  0,
  0,
  1,
  0x5d,
  0xc0,
  0x4d,
  0x54,
  0x72,
  0x6b,
  0,
  0,
  0,
  24,
  0,
  0xff,
  0x51,
  3,
  0x07,
  0xa1,
  0x20,
  0,
  0xc0,
  9,
  0,
  0x90,
  81,
  100,
  0x84,
  0xb2,
  0x40,
  0x80,
  81,
  0,
  0,
  0xff,
  0x2f,
  0,
]);

Future<double> _maxPeak(Duration duration) async {
  var peak = 0.0;
  final clock = Stopwatch()..start();
  while (clock.elapsed < duration) {
    for (final amplitude in (await JuceAudioEngine.getMasterMeterValues()).take(
      2,
    )) {
      _check(
        amplitude.isFinite,
        'The native meter returned a non-finite value',
      );
      if (amplitude > peak) peak = amplitude;
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  return peak;
}

void _check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

bool _hasAudiblePcm(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  const dataTag = 0x64617461;
  var offset = 12; // RIFF size and WAVE identifier precede the chunks.
  while (offset + 8 <= bytes.length) {
    final tag = data.getUint32(offset);
    final size = data.getUint32(offset + 4, Endian.little);
    final start = offset + 8;
    final end = start + size;
    if (end > bytes.length) return false;
    if (tag == dataTag) {
      for (var i = start; i + 1 < end; i += 2) {
        if (data.getInt16(i, Endian.little).abs() > 32) return true;
      }
      return false;
    }
    offset = end + size % 2;
  }
  return false;
}

Future<void> _exerciseNativeGraph({void Function(String)? progress}) async {
  final bankFile = Platform.environment['MIXROOM_MIDI_GRAPH_BANK_FILE'];
  _check(
    bankFile != null || _encodedBank.isNotEmpty,
    'The synthetic SF2 fixture is required',
  );
  final scratch = await Directory.systemTemp.createTemp('mixroom-gm-graph');
  final bank = File('${scratch.path}/realtime.sf2');
  try {
    final bytes = bankFile == null
        ? base64Decode(_encodedBank)
        : await File(bankFile).readAsBytes();
    await bank.writeAsBytes(bytes, flush: true);
    final digest = sha256.convert(bytes).toString();
    final v2 = Platform.isAndroid || (Platform.isIOS && !_legacyIosRoute);
    progress?.call('initialising the native engine');
    final ready = await JuceAudioEngine.initialiseForImplementation(
      v2 ? BluetoothImplementationV2.v2 : BluetoothImplementationV2.legacy,
    );
    final startup = JuceAudioEngine.lastPlaybackStartupResultV2;
    final routeCode = startup?.diagnosticCode ?? 'legacy_initialisation';
    _check(
      ready && startup?.playbackDeferred != true,
      'The native audio route did not start ($routeCode)',
    );
    if (!v2 && (Platform.isWindows || Platform.isIOS)) {
      final route = await JuceAudioEngine.getEngineDiagnostics();
      final platform = Platform.operatingSystem;
      _check(
        route.outputChannelCount > 0 && route.sampleRate > 1000,
        '$platform has no usable JUCE playback route '
        '(${route.outputChannelCount} output channels, ${route.sampleRate} Hz)',
      );
      debugPrint(
        '$platform output ${route.outputDeviceName}, ${route.sampleRate} Hz, '
        '${route.bufferSize} frames',
      );
    }
    final row = await JuceAudioEngine.addRow('General MIDI QA');
    _check(row >= 0, 'The native graph did not create a row');
    Future<bool> load(Uint8List events) => JuceAudioEngine.loadMidiClip(
      0,
      row,
      instrumentId: 'mixroom.basic_synth',
      instrumentName: 'Basic Synth',
      // The fallback has no notes. Audibility requires the native schedule.
      notes: const [],
      params: const {},
      sourceTempoBpm: 120,
      lengthSec: 2,
      generalMidi: (events: events, bankPath: bank.path, bankKey: digest),
    );

    progress?.call('loading the native General MIDI clip');
    _check(!await load(Uint8List.fromList([0xff])), 'Accepted invalid MIDI');
    _check(await load(_events), 'The native General MIDI clip did not load');
    if (v2) {
      _check(
        await JuceAudioEngine.validatePlaybackV2(),
        'Invalid v2 audio route',
      );
      _check(
        await JuceAudioEngine.preparePlaybackGraph(reason: 'nativeMidiQa'),
        'The v2 audio graph did not prepare',
      );
    }
    await JuceAudioEngine.setMasterMeterEnabled(true);
    _check(
      await _maxPeak(const Duration(milliseconds: 150)) < .001,
      'The native graph sounded before playback',
    );
    progress?.call('starting playback on the native output device');
    for (final start in [.02, .18, .34]) {
      await JuceAudioEngine.pause();
      await JuceAudioEngine.seekTransport(start);
      final paused = await JuceAudioEngine.getTransportSeconds();
      _check((paused - start).abs() < .011, 'A paused seek was not applied');
      _check(await JuceAudioEngine.play(), 'No usable native playback route');
      await Future<void>.delayed(const Duration(milliseconds: 120));
      final playing = await JuceAudioEngine.getTransportSeconds();
      _check(playing > start + .02, 'Playback stopped after a pause and seek');
    }
    await JuceAudioEngine.setLoopRegion(
      enabled: true,
      startSeconds: .2,
      endSeconds: .8,
    );
    await JuceAudioEngine.seekTransport(.35);
    final playback = await _maxPeak(const Duration(milliseconds: 900));
    _check(playback > .001, 'The General MIDI clip was silent during playback');
    final position = await JuceAudioEngine.getTransportSeconds();
    _check(position >= .17 && position <= .83, 'Transport escaped the loop');
    await JuceAudioEngine.pause();
    await Future<void>.delayed(const Duration(milliseconds: 450));
    _check(
      await _maxPeak(const Duration(milliseconds: 120)) < .001,
      'The clip continued sounding after pause',
    );

    progress?.call('auditioning and releasing a General MIDI note');
    _check(
      await JuceAudioEngine.playPreviewMidiNote(
        0,
        pitch: 76,
        velocity: .8,
        durationMs: 200,
      ),
      'The plugin rejected General MIDI audition',
    );
    final audition = await _maxPeak(const Duration(milliseconds: 300));
    _check(audition > .001, 'General MIDI audition was silent');
    await Future<void>.delayed(const Duration(milliseconds: 450));
    _check(
      await _maxPeak(const Duration(milliseconds: 120)) < .001,
      'The audition note remained audible after release',
    );

    progress?.call('exporting and inspecting the native WAV');
    final output = File('${scratch.path}/mix.wav');
    _check(
      await JuceAudioEngine.exportMix(
            output.path,
            wavBitDepth: 16,
            wavDithering: false,
          ) ==
          output.path,
      'The native graph did not export the mix',
    );
    _check(
      _hasAudiblePcm(await output.readAsBytes()),
      'The native WAV did not contain audible PCM',
    );
    debugPrint(
      'Native GM graph ${Platform.operatingSystem} (${v2 ? 'v2' : 'legacy'}): '
      'playback=$playback audition=$audition',
    );
  } finally {
    await JuceAudioEngine.shutdown();
    await scratch.delete(recursive: true);
  }
}

Future<void> main() async {
  File? proof;
  if (Platform.isWindows) {
    final path = Platform.environment['MIXROOM_MIDI_GRAPH_PROOF'];
    if (path != null) proof = File(path);
  } else if (Platform.isIOS && _iosProofName.isNotEmpty) {
    proof = File('${Directory.systemTemp.path}/$_iosProofName');
  }
  if (proof != null) {
    // Both process launchers run the same native assertions as the test host.
    WidgetsFlutterBinding.ensureInitialized();
    runApp(const SizedBox.shrink());
    var status = 0;
    var message = 'native-midi-graph:${Platform.operatingSystem}';
    try {
      final stage = File('${proof.path}.stage');
      stage.writeAsStringSync('Flutter entrypoint started', flush: true);
      await WidgetsBinding.instance.endOfFrame;
      await _exerciseNativeGraph(
        progress: (step) => stage.writeAsStringSync(step, flush: true),
      );
    } catch (error, stack) {
      stderr.writeln('$error\n$stack');
      status = 1;
      message = 'Native MIDI failed: $error';
    }
    if (status == 0 || Platform.isIOS) {
      final pending = File('${proof.path}.tmp');
      await pending.writeAsString(message, flush: true);
      await pending.rename(proof.path);
    }
    if (Platform.isWindows) exit(status);
    return;
  }
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('the native JUCE graph plays, seeks and auditions a GM clip', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(_exerciseNativeGraph);
  });
}
