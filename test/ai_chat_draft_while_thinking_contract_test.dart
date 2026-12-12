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
    // Recording owns the input; thinking alone still permits a typed draft.
    expect(editor, contains('readOnly: readOnly || recording,'));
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

  test('thinking exposes Stop and only V4 can send a follow-up', () {
    // Return adds a line on touch devices; desktop Enter is gated by this.
    expect(
      editor,
      matches(
        r'canSubmit:\s*\(!isThinking \|\| sendsFollowUps\)\s*&&\s*!readOnly\s*&&\s*!dictating\s*&&\s*hasText,',
      ),
    );
    expect(
      editor,
      contains(
        'sendsFollowUps: LlmConfig.aiAgentEnabled && _aiAgentTurnRunning,',
      ),
    );
    expect(
      editor,
      contains(
        'final stops = isThinking && (dictating || !(sendsFollowUps && hasText));',
      ),
    );
    expect(editor, contains('onTap: enabled ? (stops ? onStop : onSubmit)'));

    final submitStart = editor.indexOf('Future<bool> _submitChatPrompt(');
    expect(submitStart, greaterThanOrEqualTo(0));
    final submitGuard = editor.substring(submitStart, submitStart + 1000);
    expect(submitGuard, contains('if (_isThinking) {'));
    final followUpStart = editor.indexOf(
      'Future<void> _submitBottomChatPrompt()',
    );
    final followUpEnd = editor.indexOf(
      '\n  Future<void> _openLocalComments',
      followUpStart,
    );
    final followUp = editor.substring(followUpStart, followUpEnd);
    expect(followUp, contains('_aiAgentSession?.steer(text)'));
    expect(
      followUp,
      contains('_queueAiAgentFollowUp(text, midiReference: midiReference)'),
    );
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
