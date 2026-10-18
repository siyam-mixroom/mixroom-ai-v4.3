import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/editor_text_entry.dart';

void main() {
  testWidgets('nearby comment fields do not suppress transport shortcuts', (tester) async {
    final timelineFocus = FocusNode();
    final commentFocus = FocusNode();
    var playPauseRequests = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Focus(
      focusNode: timelineFocus,
      onKeyEvent: (_, event) {
        if (isEditorTextEntryFocused()) return KeyEventResult.ignored;
        if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.space) {
          playPauseRequests++;
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: TextField(focusNode: commentFocus),
    ))));
    timelineFocus.requestFocus();
    await tester.pump();
    expect(isEditorTextEntryFocused(), isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(playPauseRequests, 1);
    commentFocus.requestFocus();
    await tester.pump();
    expect(isEditorTextEntryFocused(), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(playPauseRequests, 1);
    timelineFocus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(playPauseRequests, 2);
    await tester.pumpWidget(const SizedBox.shrink());
    timelineFocus.dispose();
    commentFocus.dispose();
  });
}
