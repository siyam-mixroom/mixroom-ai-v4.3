import 'dart:convert';
import 'dart:io';

import 'package:integration_test/integration_test_driver.dart';

Future<void> main() async {
  await integrationDriver(
    writeResponseOnFailure: true,
    responseDataCallback: (data) async {
      if (data == null) return;
      final destination =
          Platform.environment['IPAD_UI_REPORT'] ??
          '/private/tmp/pro81-ipad-ui-performance.json';
      for (final entry in (data['screenshots'] as List? ?? const [])) {
        final screenshot = entry as Map;
        final name = screenshot['screenshotName'] ?? screenshot['name'];
        if (!const {
              'editor',
              'settings',
              'tempo',
              'library',
              'account',
            }.contains(name) &&
            !(name is String &&
                RegExp(
                  r'^(standard|minimal|adaptive)_[12]-(editor|settings|tempo|library|account)$',
                ).hasMatch(name))) {
          continue;
        }
        final screenshotDirectory = Platform.environment['IPAD_SCREENSHOT_DIR'];
        final target = screenshotDirectory == null
            ? File('/private/tmp/pro81-ipad-$name.png')
            : File('$screenshotDirectory/$name.png');
        await target.parent.create(recursive: true);
        await target.writeAsBytes((screenshot['bytes'] as List).cast<int>());
      }
      final measurements = Map<String, dynamic>.of(data)..remove('screenshots');
      await File(
        destination,
      ).writeAsString(const JsonEncoder.withIndent('  ').convert(measurements));
      stdout.writeln('iPad baseline report: $destination');
    },
  );
}
