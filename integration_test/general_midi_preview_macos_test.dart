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
      final staged = await bank.copy('${directory.path}/bank.sf3');
      Future<Digest> render(
        String take,
        double bpm, {
        required bool reuse,
        required bool reused,
      }) async {
        final output = File('${directory.path}/$take.wav');
        final result = await JuceAudioEngine.renderGeneralMidiPreview(
          input: input.path,
          bank: staged.path,
          output: output.path,
          projectBpm: bpm,
          reuseBank: reuse,
        );
        final details = jsonDecode(utf8.decode(result!)) as Map;
        expect(details['error'], isNull);
        expect(details['bankReused'], reused);
        expect(details['skipped'], 0);
        expect(details['peak'], inExclusiveRange(0, 1));
        expect(details['seconds'], 4 * 60 / (bpm == 0 ? 120 : bpm));
        expect(await output.length(), greaterThan(48));
        expect(await input.readAsBytes(), original);
        return sha256.bind(output.openRead()).single;
      }

      final reference = await render('preview', 0, reuse: false, reused: false);
      try {
        expect(await render('first', 0, reuse: true, reused: false), reference);
        expect(
          await render('fit', 60, reuse: true, reused: true),
          isNot(reference),
        );
        await JuceAudioEngine.releaseGeneralMidiPreviewBank(
          '${directory.path}/another-batch.sf3',
        );
        expect(await render('second', 0, reuse: true, reused: true), reference);
        await JuceAudioEngine.releaseGeneralMidiPreviewBank(staged.path);
        expect(
          await render('released', 0, reuse: true, reused: false),
          reference,
        );
      } finally {
        await JuceAudioEngine.releaseGeneralMidiPreviewBank(staged.path);
      }
    });
  }, skip: !Platform.isMacOS || bankPath.isEmpty);
}
