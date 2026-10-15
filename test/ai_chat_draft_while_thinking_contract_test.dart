import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  late String editor;

  setUpAll(() {
    editor = File('lib/screens/audio_editor.dart').readAsStringSync();
  });

  test('thinking keeps the reused chat composer editable and focusable', () {
    // View-only projects also lock editing. Thinking itself must not lock an
    // otherwise writable composer or prevent drafting the next message.
    final readOnlyArguments = RegExp(
      r'readOnly:\s*([^,\n]*_dawTutorialChatPromptLocked[^,\n]*),',
    ).allMatches(editor).toList();
    expect(readOnlyArguments, hasLength(1));
    expect(readOnlyArguments.single.group(1), isNot(contains('_isThinking')));
    expect(readOnlyArguments.single.group(1), contains('!_canMutateProject'));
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

    final tapArgument = RegExp(
      r'onTapBar:\s*([^,\n]*_handleBottomChatBarTap[^,\n]*),',
    ).firstMatch(editor)?.group(1);
    expect(tapArgument, isNotNull);
    expect(tapArgument, contains('_canMutateProject'));
    expect(tapArgument, isNot(contains('_isThinking')));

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
      RegExp(r'onSubmitted: isThinking\s+\? null\s+: \(_\) => onSubmit\(\)')
          .hasMatch(editor),
      isTrue,
    );
    expect(
      RegExp(r'onTap: enabled\s+\? \(isThinking\s+\? onStop\s+: onSubmit\)')
          .hasMatch(editor),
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
