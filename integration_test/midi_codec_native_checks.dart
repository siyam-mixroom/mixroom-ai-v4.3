import 'dart:io';

import 'package:collection/collection.dart';
import 'package:mixroom/helpers/standard_midi_file.dart';

void _check(String field, Object? actual, Object? expected) {
  if (!const DeepCollectionEquality().equals(actual, expected)) {
    throw StateError('$field expected $expected, received $actual.');
  }
}

Future<void> exerciseNativeMidiCodec({
  void Function(String step)? progress,
}) async {
  final scratch = await Directory.systemTemp.createTemp(
    'mixroom-midi-codec-native',
  );
  try {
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

    progress?.call('ordinary native decode');
    final ordinary = await readStandardMidiFile(midi.path);
    _check('ordinary performance payload', ordinary.performance, null);
    _check('program', ordinary.parts.single.program, 9);
    _check('note onset', ordinary.parts.single.notes.single.startBeat, 0);
    _check('note duration', ordinary.parts.single.notes.single.lengthBeats, 1);
    _check('initial volume', ordinary.parts.single.initialMix?.volume, 105);
    _check('initial pan', ordinary.parts.single.initialMix?.panUi, .5);

    progress?.call('timed native decode');
    final timed = await readStandardMidiFile(
      midi.path,
      includePerformance: true,
    );
    final performance = timed.performance!;
    _check(
      'source event order',
      performance.events.map((event) => event.status).toList(),
      [0xb0, 0xb0, 0xc0, 0x90, 0x80],
    );
    _check('source clock', performance.secondsAtTick(480), .5);
    _check(
      'ordinary and timed note projection',
      timed.parts.single.notes.single.toJson(),
      ordinary.parts.single.notes.single.toJson(),
    );
  } finally {
    await scratch.delete(recursive: true);
  }
}
