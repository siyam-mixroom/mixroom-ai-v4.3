import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _between(String source, String start, String end) {
  final from = source.indexOf(start);
  expect(from, greaterThanOrEqualTo(0), reason: 'missing "$start"');
  final to = source.indexOf(end, from + start.length);
  expect(to, greaterThan(from), reason: 'missing "$end" after "$start"');
  return source.substring(from, to);
}

void main() {
  late String editor;
  late String timeline;

  setUpAll(() {
    editor = File('lib/screens/audio_editor.dart').readAsStringSync();
    timeline = File('lib/screens/audio_timeline_pro.dart').readAsStringSync();
  });

  test('typing a custom clarification reply keeps chat above the keyboard', () {
    expect(
      editor,
      contains(
        'onFocusChanged:\n'
        '                                                                                _handleChatClarificationFocusChanged,',
      ),
    );
    final tracking = _between(
      editor,
      'bool _chatShouldTrackKeyboardInset(BuildContext overlayContext)',
      '\n  }\n',
    );
    expect(
      tracking,
      contains('if (_chatExpanded && _chatClarificationInputFocused) return true;'),
    );
  });

  test('the chat text field survives wrapper changes while typing', () {
    final surface = _between(
      editor,
      'Widget _buildBottomChatBarSurface()',
      '\n  bool _shouldFloatTabletDesktopChatBar',
    );
    expect(surface, contains('key: _chatBarKey,'));
  });

  test('touch tap-away waits for tap-up and ignores the history panel', () {
    expect(editor, isNot(contains('onTapDown: (_) => _collapseChatWindow(),')));
    expect(
      editor,
      contains(
        'onTapUp: PlatformCapabilities.current.isDesktop\n'
        '                          ? null',
      ),
    );
    final tapAway = _between(
      editor,
      'void _collapseChatWindowFromTapAway(Offset globalPosition)',
      '\n  void _collapseChatWindow(',
    );
    expect(tapAway, contains('_chatHistoryPanelKey'));
    expect(tapAway, contains('historyRect.contains(globalPosition)'));
  });

  test('scrolling or tapping chat history keeps the keyboard open', () {
    final history = _between(
      editor,
      'chatAnimatedListBuilder:',
      'composerBuilder:',
    );
    expect(
      history,
      contains(
        'keyboardDismissBehavior:\n'
        '                                                            ScrollViewKeyboardDismissBehavior\n'
        '                                                                .manual,',
      ),
    );
    expect(
      editor,
      contains(
        'focusNode:\n'
        '                                              _chatHistorySelectionFocusNode,',
      ),
    );
    expect(
      editor,
      contains('canRequestFocus: PlatformCapabilities.current.isDesktop,'),
    );
    final historyPanel = _between(
      editor,
      'key: _chatHistoryPanelKey,',
      'chatAnimatedListBuilder:',
    );
    expect(historyPanel, isNot(contains('descendantsAreFocusable:')));
  });

  test('touching the timeline does not take focus from a text field', () {
    final request = _between(
      timeline,
      'void _requestTimelineFocus()',
      '\n  bool _showPastePopupForEmptyTimelinePointerDown',
    );
    expect(
      request,
      contains(
        'if (!PlatformCapabilities.current.isDesktop && _textFieldHasFocus())',
      ),
    );
  });

  test('chat surfaces above the bar follow its multi-line growth', () {
    final history = _between(
      editor,
      'final chatHistoryBaseBottom =',
      ';',
    );
    expect(history, contains('_chatBarGrowth'));
    final overlayRect = _between(
      editor,
      'Rect _displayedBottomChatBarRectForOverlay({',
      '\n  Rect _displayedBottomChatBarSlotForOverlay',
    );
    expect(overlayRect, contains('slot.top - _chatBarGrowth'));
    final snack = _between(editor, 'final snackBottomInset =', ';');
    expect('_chatBarGrowth'.allMatches(snack), hasLength(2));
  });
}
