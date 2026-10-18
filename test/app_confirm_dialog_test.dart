import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/app_popup.dart';

void main() {
  for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.numpadEnter]) {
    testWidgets('${key.keyLabel} confirms when enabled', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.expand())),
      );
      final pending = showAppConfirmDialog(
        context: tester.element(find.byType(Scaffold)),
        title: 'Delete Row',
        message: 'Delete this row and all its clips?',
        confirmLabel: 'Delete',
        cancelLabel: 'Cancel',
        confirmOnEnter: true,
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      expect(await pending, isTrue);
    });
  }

  testWidgets('a locked confirm dialog ignores outside taps and Escape', (
    tester,
  ) async {
    final result = <bool>[];
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SizedBox.expand())),
    );
    final pending = showAppConfirmDialog(
      context: tester.element(find.byType(Scaffold)),
      title: 'Mix not ready on this device',
      message: 'Missing Test Plugin',
      confirmLabel: 'Plugin Manager',
      cancelLabel: 'Back',
      barrierDismissible: false,
      localizeText: false,
    ).then(result.add);
    await tester.pumpAndSettle();

    expect(find.text('Missing Test Plugin'), findsOneWidget);
    expect(find.text('Plugin Manager'), findsOneWidget);
    expect(find.text('Back'), findsOneWidget);

    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(find.text('Plugin Manager'), findsOneWidget);

    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    // true means the route handled the pop and stayed. A real pop would
    // remove the dialog and complete the result.
    expect(await navigator.maybePop(), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('Plugin Manager'), findsOneWidget);
    expect(result, isEmpty);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Plugin Manager'), findsOneWidget);
    expect(result, isEmpty);

    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(result, <bool>[false]);
    await pending;
  });

  testWidgets('Plugin Manager confirms and the default dialog can dismiss', (
    tester,
  ) async {
    final result = <bool>[];
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SizedBox.expand())),
    );
    final context = tester.element(find.byType(Scaffold));
    final pending = showAppConfirmDialog(
      context: context,
      title: 'Mix not ready on this device',
      message: 'Missing Test Plugin',
      confirmLabel: 'Plugin Manager',
      cancelLabel: 'Back',
      barrierDismissible: false,
      localizeText: false,
    ).then(result.add);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Plugin Manager'));
    await tester.pumpAndSettle();
    expect(result, <bool>[true]);
    await pending;

    final dismissed = showAppConfirmDialog(
      context: tester.element(find.byType(Scaffold)),
      title: 'Leave',
      message: 'Outside tap dismisses this one.',
      confirmLabel: 'Stay',
      cancelLabel: 'Leave',
    );
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(await dismissed, isFalse);
  });
}
