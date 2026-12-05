import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:juce_audio_engine/juce_audio_engine.dart';
import 'package:mixroom/helpers/standard_midi_file.dart';
import 'package:mixroom/models/models.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const bankPath = String.fromEnvironment('MIXROOM_DEV_GM_BANK');

  testWidgets('auditions the original MIDI in the native preparation worker', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox.shrink());
    final directory = await Directory.systemTemp.createTemp(
      'mixroom-gm-native',
    );
    addTearDown(() => directory.delete(recursive: true));
    await tester.runAsync(() async {
      final bank = File(bankPath);
      expect(
        (await sha256.bind(bank.openRead()).single).toString(),
        '5b85b6c2c61d10b2b91cddd41efcce7b25cd31c8271d511c73afafbef20b6fa3',
      );
      final input = File('${directory.path}/source.mid');
      const tracks = [(1, 9, 76), (2, 45, 79), (3, 32, 42), (10, 0, 38)];
      await input.writeAsBytes(
        await buildStandardMidiFile(
          [
            for (final (channel, program, pitch) in tracks)
              MidiExportTrack(
                name: 'Channel $channel',
                defaultChannel: channel,
                clips: [
                  MidiExportClip(
                    offsetBeat: 0,
                    trimStartBeat: 0,
                    trimEndBeat: 4,
                    notes: [
                      MidiNote(
                        id: '$channel',
                        pitch: pitch,
                        startBeat: .5,
                        lengthBeats: .5,
                        velocity: 100 / 127,
                        midiChannel: channel,
                        midiProgram: program,
                        midiFilePpq: 480,
                      ),
                    ],
                  ),
                ],
              ),
          ],
          bpm: 120,
          numerator: 4,
          denominator: 4,
        ),
      );
      final original = await input.readAsBytes();
      final preview = await readStandardMidiFile(
        input.path,
        includePerformance: true,
      );
      expect(preview.performance?.events, isNotEmpty);
      for (final bpm in [0.0, 60.0]) {
        final output = File('${directory.path}/take-$bpm.wav');
        final result = await JuceAudioEngine.renderGeneralMidiPreview(
          input: input.path,
          bank: bank.path,
          output: output.path,
          projectBpm: bpm,
        );
        final details = jsonDecode(utf8.decode(result!)) as Map;
        expect(details['error'], isNull);
        expect(details['skipped'], 0);
        expect(details['peak'], inExclusiveRange(0, 1));
        expect(details['seconds'], 4 * 60 / (bpm == 0 ? 120 : bpm));
        expect(await output.length(), greaterThan(48));
        expect(await input.readAsBytes(), original);
      }
    });
  }, skip: !Platform.isMacOS || bankPath.isEmpty);
}
