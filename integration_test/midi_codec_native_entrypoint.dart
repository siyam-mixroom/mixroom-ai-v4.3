import 'dart:io';

import 'package:flutter/widgets.dart';

import 'midi_codec_native_checks.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final result = Platform.environment['MIXROOM_MIDI_CODEC_PROOF'];
  if (result == null || result.isEmpty) {
    stderr.writeln('Set MIXROOM_MIDI_CODEC_PROOF to a fresh result file.');
    exit(64);
  }
  runApp(const SizedBox.shrink());
  try {
    await exerciseNativeMidiCodec();
    await File(result).writeAsString(
      'native-midi-ordinary-and-timed:${Platform.operatingSystem}',
      flush: true,
    );
    exit(0);
  } catch (error, stack) {
    stderr.writeln('$error\n$stack');
    exit(1);
  }
}
