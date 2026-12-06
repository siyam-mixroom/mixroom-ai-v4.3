import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:juce_audio_engine/audio_route_v2.dart';
import 'package:juce_audio_engine/juce_audio_engine.dart';
import 'package:mixroom/helpers/midi_performance.dart';
import 'package:mixroom/helpers/midi_performance_import.dart';
import 'package:mixroom/helpers/midi_performance_timeline.dart';
import 'package:mixroom/models/models.dart';

const _bankPath = String.fromEnvironment('MIXROOM_DEV_GM_BANK');
const _bankKey =
    '5b85b6c2c61d10b2b91cddd41efcce7b25cd31c8271d511c73afafbef20b6fa3';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('General MIDI native timeline, audition and WAV snapshots', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      final bank = File(_bankPath);
      expect((await sha256.bind(bank.openRead()).single).toString(), _bankKey);
      final root = await Directory.systemTemp.createTemp('mixroom-gm-runtime-');
      addTearDown(() => root.delete(recursive: true));
      final source = MidiPerformance.tryRead({
        'version': 1,
        'limited': false,
        'format': 1,
        'ppq': 480,
        'endTick': 1920,
        'events': [
          [0, 0, 0, 0xc0, 16, 0],
          [0, 0, 0, 0xb0, 64, 127],
          [120, 1, 0, 0x90, 60, 100],
          [720, 1, 0, 0x80, 60, 0],
          [960, 0, 0, 0xb0, 64, 0],
        ],
        'tempos': [
          [0, 500000],
        ],
        'meters': [
          [0, 4, 4],
        ],
        'markers': [],
        'unsupportedDeviceMessages': 0,
        'conflictingMetadata': false,
        'unmatchedNotes': 0,
      })!;
      const binding = (
        clipId: 'clip',
        track: 1,
        channel: 1,
        program: 16,
        originalNoteIds: ['note'],
        fallbackInstrumentId: 'mixroom.basic_synth',
        rowOwnsVolume: false,
        rowOwnsPan: false,
      );
      final archive = MidiPerformanceImport(
        id: 'fixture',
        bankSha256: _bankKey,
        keepFileTiming: true,
        projectionBpm: 120,
        performance: source,
        clips: [binding],
      );
      expect(
        await JuceAudioEngine.initialiseForImplementation(
          BluetoothImplementationV2.legacy,
        ),
        isTrue,
      );
      try {
        final row = await JuceAudioEngine.addRow('General MIDI');
        expect(row, greaterThanOrEqualTo(0));

        Future<bool> load(
          int pitch,
          int request, {
          String? alternateBank,
        }) async {
          final notes = [
            MidiNote(
              id: 'note',
              pitch: pitch,
              startBeat: .25,
              lengthBeats: 1.25,
              velocity: .8,
            ),
          ];
          final sequence = buildMidiPerformanceTimelineSource(
            archive: archive,
            binding: binding,
            notes: notes,
            sourceTempoBpm: 120,
            realtime: true,
          )!;
          return JuceAudioEngine.loadMidiClip(
            0,
            row,
            instrumentId: 'mixroom.basic_synth',
            instrumentName: 'Basic Synth',
            notes: [
              {
                'id': 1,
                'pitch': pitch,
                'startBeat': .25,
                'lengthBeats': 1.25,
                'velocity': .8,
              },
            ],
            params: const {},
            sourceTempoBpm: 120,
            lengthSec: 2,
            loadRequestId: request,
            generalMidi: (
              events: sequence,
              bankPath: alternateBank ?? bank.path,
              bankKey: alternateBank == null ? _bankKey : '0' * 64,
            ),
          );
        }

        Future<Digest> export(String name) async {
          final output = File('${root.path}/$name.wav');
          expect(
            await JuceAudioEngine.exportMix(
              output.path,
              sampleRate: 48000,
              wavBitDepth: 24,
              wavDithering: false,
            ),
            output.path,
          );
          final wav = await output.readAsBytes();
          expect(wav, isA<Uint8List>());
          expect(wav.length, greaterThan(10000));
          expect(wav.skip(4096).any((value) => value != 0), isTrue);
          return sha256.convert(wav);
        }

        expect(await load(60, 1), isTrue);
        expect(
          await JuceAudioEngine.preparePlaybackRoute(
            reason: 'generalMidiFixture',
          ),
          isTrue,
        );
        expect(await JuceAudioEngine.setLiveMidiInputTargetClip(0), isTrue);
        await JuceAudioEngine.setMasterMeterEnabled(true);
        final firstSound = Stopwatch()..start();
        expect(
          await JuceAudioEngine.playPreviewMidiNote(
            0,
            pitch: 65,
            velocity: .8,
            durationMs: 700,
          ),
          isTrue,
        );
        var peak = 0.0;
        while (peak < .001 && firstSound.elapsed < const Duration(seconds: 2)) {
          final meter = await JuceAudioEngine.getMasterMeterValues();
          peak = meter.take(2).fold(0.0, math.max);
          if (peak < .001)
            await Future<void>.delayed(const Duration(milliseconds: 15));
        }
        expect(peak, greaterThanOrEqualTo(.001));
        debugPrint(
          'GM native audition first meter signal in ${firstSound.elapsedMilliseconds} ms',
        );
        final before = await export('before');
        expect(await load(72, 2), isTrue);
        final after = await export('after');
        expect(after, isNot(before));
        expect(
          await load(48, 3, alternateBank: '${root.path}/absent.sf3'),
          isFalse,
        );
        expect(await export('retained'), after);
      } finally {
        await JuceAudioEngine.shutdown();
      }
    });
  }, skip: !Platform.isMacOS || _bankPath.isEmpty);
}
