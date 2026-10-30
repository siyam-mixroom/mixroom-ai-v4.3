import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:juce_audio_engine/juce_audio_engine.dart';
import 'package:mixroom/helpers/audio_file_analysis.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'silent missing-instrument entries export, delete and replace normally',
    (tester) async {
      await tester.runAsync(() async {
        final directory = await Directory.systemTemp.createTemp(
          'pro224-native-',
        );
        await JuceAudioEngine.initialise();
        try {
          final rowId = await JuceAudioEngine.addRow(
            'Silent instrument',
            iconId: 0,
          );
          expect(
            await JuceAudioEngine.loadMidiClip(
              0,
              rowId,
              instrumentId: 'mixroom.basic_synth',
              instrumentName: '',
              notes: const [],
              params: const {},
              sourceTempoBpm: 120,
              startSec: 0,
              lengthSec: 1,
            ),
            true,
          );
          // Editing retained notes updates timing without sending those notes
          // to the silent placeholder processor.
          expect(
            await JuceAudioEngine.updateMidiClipEvents(
              0,
              instrumentId: 'mixroom.basic_synth',
              instrumentName: '',
              notes: const [],
              params: const {},
              sourceTempoBpm: 120,
            ),
            true,
          );
          final silentPath = await JuceAudioEngine.exportMix(
            '${directory.path}/silent.wav',
            sampleRate: 48000,
            wavDithering: false,
          );
          expect(silentPath, isNotEmpty);
          final silent = await AudioFileAnalysis.parseWavFile(silentPath);
          expect(
            AudioFileAnalysis.measureSamples(silent.decodeNormalizedMono())
                .peakAbsolute,
            0,
          );
          expect(
            (await JuceAudioEngine.unloadClipsDetailed([0])).succeeded,
            true,
          );
          // Choosing an available instrument must admit notes normally after removal.
          expect(
            await JuceAudioEngine.loadMidiClip(
              0,
              rowId,
              instrumentId: 'mixroom.basic_synth',
              instrumentName: 'Basic Synth',
              notes: const [
                {
                  'id': 'n1',
                  'pitch': 60,
                  'startBeat': 0.0,
                  'lengthBeats': 1.0,
                  'velocity': .8,
                },
              ],
              params: const {},
              sourceTempoBpm: 120,
              startSec: 0,
              lengthSec: 1,
            ),
            true,
          );
          final audiblePath = await JuceAudioEngine.exportMix(
            '${directory.path}/audible.wav',
            sampleRate: 48000,
            wavDithering: false,
          );
          final audible = await AudioFileAnalysis.parseWavFile(audiblePath);
          expect(
            AudioFileAnalysis.measureSamples(audible.decodeNormalizedMono())
                .peakAbsolute,
            greaterThan(.001),
          );
        } finally {
          await JuceAudioEngine.shutdown();
          await directory.delete(recursive: true);
        }
      });
    },
  );
}
