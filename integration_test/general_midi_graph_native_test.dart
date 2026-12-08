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
      expect(amplitude.isFinite, isTrue);
      if (amplitude > peak) peak = amplitude;
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  return peak;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('the native JUCE graph plays, seeks and auditions a GM clip', (
    tester,
  ) async {
    expect(
      _encodedBank,
      isNotEmpty,
      reason: 'Pass the synthetic SF2 as base64',
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      final scratch = await Directory.systemTemp.createTemp('mixroom-gm-graph');
      final bank = File('${scratch.path}/realtime.sf2');
      final bytes = base64Decode(_encodedBank);
      await bank.writeAsBytes(bytes, flush: true);
      final digest = sha256.convert(bytes).toString();
      try {
        final v2 = Platform.isAndroid || Platform.isIOS;
        expect(
          await JuceAudioEngine.initialiseForImplementation(
            v2
                ? BluetoothImplementationV2.v2
                : BluetoothImplementationV2.legacy,
          ),
          isTrue,
        );
        final row = await JuceAudioEngine.addRow('General MIDI QA');
        expect(row, greaterThanOrEqualTo(0));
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

        expect(await load(Uint8List.fromList([0xff])), isFalse);
        expect(await load(_events), isTrue);
        if (v2) {
          expect(await JuceAudioEngine.validatePlaybackV2(), isTrue);
          expect(
            await JuceAudioEngine.preparePlaybackGraph(reason: 'nativeMidiQa'),
            isTrue,
          );
        }
        await JuceAudioEngine.setMasterMeterEnabled(true);
        expect(
          await _maxPeak(const Duration(milliseconds: 150)),
          lessThan(.001),
        );
        expect(await JuceAudioEngine.play(), isTrue);
        await JuceAudioEngine.setLoopRegion(
          enabled: true,
          startSeconds: .2,
          endSeconds: .8,
        );
        await JuceAudioEngine.seekTransport(.35);
        final playback = await _maxPeak(const Duration(milliseconds: 900));
        expect(playback, greaterThan(.001));
        expect(
          await JuceAudioEngine.getTransportSeconds(),
          inInclusiveRange(.17, .83),
        );
        await JuceAudioEngine.pause();
        await Future<void>.delayed(const Duration(milliseconds: 450));
        expect(
          await _maxPeak(const Duration(milliseconds: 120)),
          lessThan(.001),
        );

        expect(
          await JuceAudioEngine.playPreviewMidiNote(
            0,
            pitch: 76,
            velocity: .8,
            durationMs: 200,
          ),
          isTrue,
        );
        final audition = await _maxPeak(const Duration(milliseconds: 300));
        expect(audition, greaterThan(.001));
        await Future<void>.delayed(const Duration(milliseconds: 450));
        expect(
          await _maxPeak(const Duration(milliseconds: 120)),
          lessThan(.001),
        );

        final output = File('${scratch.path}/mix.wav');
        expect(
          await JuceAudioEngine.exportMix(output.path, wavBitDepth: 16),
          output.path,
        );
        // Confirm nonzero PCM beyond the container header.
        expect(
          (await output.readAsBytes()).skip(128).any((byte) => byte != 0),
          isTrue,
        );
        debugPrint(
          'Native GM graph ${Platform.operatingSystem}: playback=$playback audition=$audition',
        );
      } finally {
        await JuceAudioEngine.shutdown();
        await scratch.delete(recursive: true);
      }
    });
  });
}
