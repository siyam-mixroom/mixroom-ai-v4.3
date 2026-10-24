import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  late String editor;

  setUpAll(() {
    editor = File('lib/screens/audio_editor.dart').readAsStringSync();
  });

  test('every thinking label reads the same working flag', () {
    expect(editor, contains('waitWorking: _chatWaitWorking'));
    expect(editor, contains('_ChatThinkingBubble(working: _chatWaitWorking)'));
    expect(editor, contains('working: waitWorking'));
    expect(editor, contains('kChatWaitWorkingLabel'));
    expect(editor, contains('kChatWaitThinkingLabel'));
    expect(editor, isNot(contains("'Thinking...'")));
    expect(editor, isNot(contains("'Thinking'")));
  });

  test('ending or stopping a request clears the working label', () {
    final endStart = editor.indexOf('void _endChatFlow(int flowId)');
    final stopStart = editor.indexOf('void _stopActiveChatFlow()', endStart);
    final stopEnd = editor.indexOf(
      '\n  void _resolveAiV3Clarification',
      stopStart,
    );
    expect(endStart, greaterThanOrEqualTo(0));
    expect(stopStart, greaterThan(endStart));
    expect(stopEnd, greaterThan(stopStart));

    final endFlow = editor.substring(endStart, stopStart);
    final stopFlow = editor.substring(stopStart, stopEnd);
    for (final body in [endFlow, stopFlow]) {
      expect(body, contains('_chatWaitWorkingTimer?.cancel()'));
      expect(body, contains('_chatWaitWorking = false'));
    }
    expect(editor, contains('Timer(kChatWaitWorkingAfter,'));
  });
}
