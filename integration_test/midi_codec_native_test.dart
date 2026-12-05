import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mixroom/helpers/standard_midi_file.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final supported =
      !kIsWeb &&
      (Platform.isMacOS ||
          Platform.isWindows ||
          Platform.isIOS ||
          Platform.isAndroid);

  testWidgets('the native MIDI bridge returns ordinary and timed imports', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox.shrink());
    final scratch = await Directory.systemTemp.createTemp(
      'mixroom-midi-codec-native',
    );
    addTearDown(() => scratch.delete(recursive: true));
    await tester.runAsync(() async {
      final midi = File('${scratch.path}/bell.mid');
      await midi.writeAsBytes(const [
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
        1,
        0xe0,
        0x4d,
        0x54,
        0x72,
        0x6b,
        0,
        0,
        0,
        24,
        0,
        0xb0,
        7,
        105,
        0,
        0xb0,
        10,
        64,
        0,
        0xc0,
        9,
        0,
        0x90,
        76,
        100,
        0x83,
        0x60,
        0x80,
        76,
        0,
        0,
        0xff,
        0x2f,
        0,
      ]);

      final ordinary = await readStandardMidiFile(midi.path);
      expect(ordinary.performance, isNull);
      expect(ordinary.parts.single.program, 9);
      expect(ordinary.parts.single.notes.single.startBeat, 0);
      expect(ordinary.parts.single.notes.single.lengthBeats, 1);
      expect(ordinary.parts.single.initialMix?.volume, 105);
      expect(ordinary.parts.single.initialMix?.panUi, .5);

      final timed = await readStandardMidiFile(
        midi.path,
        includePerformance: true,
      );
      final performance = timed.performance!;
      expect(performance.events.map((event) => event.status), [
        0xb0,
        0xb0,
        0xc0,
        0x90,
        0x80,
      ]);
      expect(performance.secondsAtTick(480), .5);
      expect(
        timed.parts.single.notes.single.toJson(),
        ordinary.parts.single.notes.single.toJson(),
      );
    });
  }, skip: !supported);
}
