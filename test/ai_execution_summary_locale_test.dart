import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('verified execution retains mix details regardless of app locale', () {
    final source = File('lib/screens/audio_editor.dart').readAsStringSync();
    final completion = source.substring(
      source.indexOf('      final verifiedActionNotices ='),
      source.indexOf('      final completionMessage ='),
    );

    // Both the visible details and conversation history need the full report.
    expect(
      'executionSummariesByCommandId: executionSummariesByCommandId'
          .allMatches(completion)
          .length,
      2,
    );
    expect(completion, isNot(contains('localeOf')));
  });
}
