import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/widgets/editor_chat_ui.dart';

const _style = TextStyle(fontSize: 15, height: 1.16);

Future<({TextEditingController controller, FocusNode focusNode})> _pumpField(
  WidgetTester tester, {
  required bool isDesktop,
  bool canSubmit = true,
  VoidCallback? onSubmit,
}) async {
  final controller = TextEditingController();
  final focusNode = FocusNode();
  addTearDown(controller.dispose);
  addTearDown(focusNode.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            width: 260,
            child: EditorChatPromptField(
              key: const ValueKey('prompt'),
              controller: controller,
              focusNode: focusNode,
              isDesktop: isDesktop,
              canSubmit: canSubmit,
              onSubmit: onSubmit ?? () {},
              style: _style,
            ),
          ),
        ),
      ),
    ),
  );
  return (controller: controller, focusNode: focusNode);
}

void main() {
  testWidgets('grows line by line up to five lines, then scrolls', (
    tester,
  ) async {
    final field = await _pumpField(tester, isDesktop: false);
    final prompt = find.byKey(const ValueKey('prompt'));
    final oneLine = tester.getSize(prompt).height;
    expect(oneLine, EditorChatPromptField.minHeight);

    final heights = <double>[];
    for (var lines = 2; lines <= 7; lines++) {
      field.controller.text = List.filled(lines, 'line').join('\n');
      await tester.pump();
      heights.add(tester.getSize(prompt).height);
    }

    expect(heights[0], greaterThan(oneLine));
    for (var i = 1; i < 4; i++) {
      expect(heights[i], greaterThan(heights[i - 1]));
    }
    // Lines six and seven scroll inside the five-line field.
    expect(heights[4], heights[3]);
    expect(heights[5], heights[3]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a click outside the field leaves the keyboard up', (
    tester,
  ) async {
    final field = await _pumpField(tester, isDesktop: false);
    field.focusNode.requestFocus();
    await tester.pump();
    expect(field.focusNode.hasFocus, isTrue);

    final gesture = await tester.startGesture(
      const Offset(10, 10),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.up();
    await tester.pump();

    expect(field.focusNode.hasFocus, isTrue);
  });

  testWidgets('long text wraps instead of staying on one line', (
    tester,
  ) async {
    final field = await _pumpField(tester, isDesktop: false);
    final prompt = find.byKey(const ValueKey('prompt'));
    final oneLine = tester.getSize(prompt).height;

    field.controller.text = List.filled(30, 'word').join(' ');
    await tester.pump();

    expect(tester.getSize(prompt).height, greaterThan(oneLine));
  });

  testWidgets(
    'Return inserts a new line and does not send',
    (tester) async {
      var submits = 0;
      await _pumpField(tester, isDesktop: false, onSubmit: () => submits++);
      final textField = tester.widget<TextField>(find.byType(TextField));
      expect(textField.textInputAction, TextInputAction.newline);
      expect(textField.keyboardType, TextInputType.multiline);

      await tester.showKeyboard(find.byType(TextField));
      await tester.testTextInput.receiveAction(TextInputAction.newline);
      await tester.pump();
      expect(submits, 0);
    },
    variant: const TargetPlatformVariant(<TargetPlatform>{
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets(
    'chat history keeps its text fields usable without stealing focus',
    (tester) async {
      final outside = FocusNode();
      final inner = FocusNode();
      final selection = FocusNode(canRequestFocus: false);
      addTearDown(outside.dispose);
      addTearDown(inner.dispose);
      addTearDown(selection.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: SelectionArea(
                    focusNode: selection,
                    child: Column(
                      children: [
                        const SizedBox(
                          height: 80,
                          child: Text('A chat message', key: ValueKey('msg')),
                        ),
                        TextField(
                          key: const ValueKey('inner'),
                          focusNode: inner,
                        ),
                      ],
                    ),
                  ),
                ),
                TextField(key: const ValueKey('outside'), focusNode: outside),
              ],
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('outside')));
      await tester.pump();
      expect(outside.hasFocus, isTrue);

      await tester.tap(find.byKey(const ValueKey('msg')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(outside.hasFocus, isTrue);

      await tester.tap(find.byKey(const ValueKey('inner')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(inner.hasFocus, isTrue);
    },
    variant: const TargetPlatformVariant(<TargetPlatform>{
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  group('desktop', () {
    final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

    testWidgets('Enter sends and Shift+Enter does not', variant: macOS, (
      tester,
    ) async {
      var submits = 0;
      final field = await _pumpField(
        tester,
        isDesktop: true,
        onSubmit: () => submits++,
      );
      field.focusNode.requestFocus();
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(submits, 0);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(submits, 1);
    });

    testWidgets('Enter does nothing while sending is not allowed', variant: macOS, (
      tester,
    ) async {
      var submits = 0;
      final field = await _pumpField(
        tester,
        isDesktop: true,
        canSubmit: false,
        onSubmit: () => submits++,
      );
      field.focusNode.requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(submits, 0);
    });

    testWidgets('Enter confirms an IME composition instead of sending', variant: macOS, (
      tester,
    ) async {
      var submits = 0;
      final field = await _pumpField(
        tester,
        isDesktop: true,
        onSubmit: () => submits++,
      );
      field.focusNode.requestFocus();
      await tester.pump();
      field.controller.value = const TextEditingValue(
        text: '한',
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange(start: 0, end: 1),
      );
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(submits, 0);
    });
  });
}
