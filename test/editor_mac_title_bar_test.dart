import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/widgets/editor_back_button.dart';

void main() {
  const channel = MethodChannel('mixroom/editor_window_controls');

  testWidgets(
    'separate black strip, centered title, horizontal native controls',
    (tester) async {
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return false;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      tester.view.physicalSize = const Size(1180, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        const MaterialApp(
          home: EditorMacTitleBar(
            enabled: true,
            projectName: 'Untitled Project #005',
            child: SizedBox.expand(key: ValueKey('editor_body')),
          ),
        ),
      );
      await tester.pump();
      final strip = find.byKey(const ValueKey('editor_mac_title_bar'));
      final title = find.byKey(const ValueKey('editor_mac_window_title'));
      final body = find.byKey(const ValueKey('editor_body'));
      expect(tester.getSize(strip), const Size(1180, 36));
      expect(tester.getCenter(title).dx, 590);
      expect(tester.getTopLeft(body).dy, 36);
      expect(tester.getSize(body).height, 684);
      expect(find.text('Mixroom | Untitled Project #005'), findsOneWidget);
      expect(calls.last.arguments['vertical'], false);
      expect(calls.last.arguments['centerFromTop'], 18);
      final background = tester.widget<ColoredBox>(
        find.descendant(of: strip, matching: find.byType(ColoredBox)),
      );
      expect(background.color, Colors.black);
      await tester.pumpWidget(const SizedBox());
      expect(calls.last.arguments['centerFromTop'], isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'title updates and long names remain within native-control insets',
    (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (_) async => false,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      Future<void> show(String name) => tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: EditorMacTitleBar(
              enabled: true,
              projectName: name,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );
      await show('Original');
      await show('Very long project name ' * 20);
      final title = find.byKey(const ValueKey('editor_mac_window_title'));
      final rect = tester.getRect(title);
      expect(rect.left, greaterThanOrEqualTo(88));
      expect(rect.right, lessThanOrEqualTo(712));
      expect(tester.widget<Text>(title).overflow, TextOverflow.ellipsis);
      expect(find.text('Mixroom | Original'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('tablet and phone content receives no strip or native calls', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      return false;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: EditorMacTitleBar(
          enabled: false,
          projectName: 'Test',
          child: SizedBox.expand(key: ValueKey('editor_body')),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('editor_mac_title_bar')), findsNothing);
    expect(tester.getTopLeft(find.byKey(const ValueKey('editor_body'))).dy, 0);
    expect(calls, isEmpty);
  });
}
