import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  late String editor;

  setUpAll(() {
    editor = File('lib/screens/audio_editor.dart').readAsStringSync();
  });

  test('thinking keeps the reused chat composer editable and focusable', () {
    expect(
      RegExp(r'readOnly: _dawTutorialChatPromptLocked,').allMatches(editor),
      hasLength(1),
    );
    expect(
      editor,
      isNot(contains('readOnly: _dawTutorialChatPromptLocked || _isThinking')),
    );
    expect(editor, contains('readOnly: readOnly,'));
    expect(
      editor,
      isNot(
        contains(
          'widget.readOnly ||\n'
          '                                                    widget.isThinking',
        ),
      ),
    );

    expect(editor, contains('onTapBar: _handleBottomChatBarTap,'));

    final bottomTapStart = editor.indexOf(
      'void _handleBottomChatBarTap({bool trackUiClick = true})',
    );
    final bottomTapEnd = editor.indexOf(
      '\n  Future<void> _submitBottomChatPrompt()',
      bottomTapStart,
    );
    expect(bottomTapStart, greaterThanOrEqualTo(0));
    expect(bottomTapEnd, greaterThan(bottomTapStart));
    final bottomTap = editor.substring(bottomTapStart, bottomTapEnd);
    expect(bottomTap, isNot(contains('if (_isThinking) return;')));
    expect(bottomTap, contains('_chatInputActive = Platform.isMacOS;'));
  });

  test('thinking still blocks a second submission and exposes Stop', () {
    expect(
      RegExp(
        r'textInputAction:\s+isThinking\s+'
        r'\? TextInputAction\.none\s+: TextInputAction\.send',
      ).hasMatch(editor),
      isTrue,
    );
    expect(
      RegExp(
        r'onSubmitted: isThinking\s+\? null\s+: \(_\) => onSubmit\(\)',
      ).hasMatch(editor),
      isTrue,
    );
    expect(
      RegExp(
        r'onTap: enabled\s+\? \(isThinking\s+\? onStop\s+: onSubmit\)',
      ).hasMatch(editor),
      isTrue,
    );

    final submitStart = editor.indexOf(
      'Future<bool> _submitChatPrompt(String userText) async {',
    );
    expect(submitStart, greaterThanOrEqualTo(0));
    final submitGuard = editor.substring(submitStart, submitStart + 1000);
    expect(submitGuard, contains('if (_isThinking) {'));
  });

  test('finishing or stopping a request does not erase a typed draft', () {
    final endStart = editor.indexOf('void _endChatFlow(int flowId)');
    final stopStart = editor.indexOf('void _stopActiveChatFlow()', endStart);
    final stopEnd = editor.indexOf(
      '\n  void _resolveAiV3Clarification',
      stopStart,
    );
    expect(endStart, greaterThanOrEqualTo(0));
    expect(stopStart, greaterThan(endStart));
    expect(stopEnd, greaterThan(stopStart));

    final lifecycle = editor.substring(endStart, stopEnd);
    expect(lifecycle, isNot(contains('_chatTextController.clear()')));
    expect(lifecycle, isNot(contains('_chatTextController.text =')));
  });
}
