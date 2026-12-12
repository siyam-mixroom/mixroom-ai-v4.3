import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'midi_codec_native_checks.dart';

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
    await tester.runAsync(exerciseNativeMidiCodec);
  }, skip: !supported);
}
