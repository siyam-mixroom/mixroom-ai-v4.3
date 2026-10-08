import 'dart:ui' show SemanticsAction, SemanticsActionEvent;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/widgets/mixroom_glass_menu_host.dart';

Future<GlassMenuController> openMenu(
  WidgetTester tester, {
  required VoidCallback onTap,
  bool scrollable = false,
  bool reducedMotion = false,
  bool pointerOpen = true,
  VoidCallback? onClose,
  double textScale = 1,
}) async {
  late GlassMenuController menuController;
  await tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          disableAnimations: reducedMotion,
          textScaler: TextScaler.linear(textScale),
        ),
        child: Scaffold(
          body: Center(
            child: MixroomGlassMenuHost(
              builder: (context, controller, reduceMotion) {
                menuController = controller;
                return GlassMenu(
                  controller: controller,
                  onClose: onClose,
                  quality: GlassQuality.standard,
                  interactionScale: reduceMotion ? 1 : 1.02,
                  stretch: reduceMotion ? 0 : 0.5,
                  menuHeight: scrollable ? 160 : null,
                  triggerBuilder: (context, toggle) => TextButton(
                    onPressed: toggle,
                    child: const Text('Open menu'),
                  ),
                  items: [
                    GlassMenuItem(title: 'First action', onTap: onTap),
                    GlassMenuItem(
                      title: 'Unavailable action',
                      enabled: false,
                      onTap: () => fail('Disabled action must not activate'),
                    ),
                    const GlassMenuDivider(),
                    GlassMenuItem(title: 'Last action', onTap: onTap),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    ),
  );
  if (pointerOpen) {
    await tester.tap(find.text('Open menu'));
  } else {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  }
  await tester.pumpAndSettle();
  expect(menuController.isOpen, isTrue);
  return menuController;
}

void main() {
  for (final scrollable in [false, true]) {
    for (final reducedMotion in [false, true]) {
      final mode = 'scrollable=$scrollable reducedMotion=$reducedMotion';
      for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
        testWidgets('menu keyboard ${key.keyLabel} activates once ($mode)', (
          tester,
        ) async {
          var calls = 0;
          final controller = await openMenu(
            tester,
            onTap: () => calls++,
            scrollable: scrollable,
            reducedMotion: reducedMotion,
          );
          // Exercise real traversal, rather than invoking the callback directly.
          for (var i = 0; i < 6; i++) {
            final firstContext = tester.element(find.text('First action'));
            if (Focus.of(firstContext).hasFocus) break;
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pump();
          }
          expect(
            Focus.of(tester.element(find.text('First action'))).hasFocus,
            isTrue,
          );
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
          expect(calls, 1);
          expect(controller.isOpen, isFalse);
          expect(tester.takeException(), isNull);
        });
      }

      testWidgets('menu screen-reader tap activates once ($mode)', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        var calls = 0;
        final controller = await openMenu(
          tester,
          onTap: () => calls++,
          scrollable: scrollable,
          reducedMotion: reducedMotion,
        );
        final node = tester.getSemantics(find.text('First action'));
        expect(node.getSemanticsData().label, 'First action');
        expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
        tester.binding.performSemanticsAction(
          SemanticsActionEvent(
            viewId: tester.view.viewId,
            nodeId: node.id,
            type: SemanticsAction.tap,
          ),
        );
        await tester.pumpAndSettle();
        semantics.dispose();
        expect(calls, 1);
        expect(controller.isOpen, isFalse);
        expect(tester.takeException(), isNull);
      });

      testWidgets('menu pointer tap still activates once ($mode)', (
        tester,
      ) async {
        var calls = 0;
        final controller = await openMenu(
          tester,
          onTap: () => calls++,
          scrollable: scrollable,
          reducedMotion: reducedMotion,
        );
        await tester.tap(find.text('First action'));
        await tester.pumpAndSettle();
        expect(calls, 1);
        expect(controller.isOpen, isFalse);
        expect(tester.takeException(), isNull);
      });

      testWidgets(
        'disabled item cannot activate or receive Tab focus ($mode)',
        (tester) async {
          final semantics = tester.ensureSemantics();
          var calls = 0;
          final controller = await openMenu(
            tester,
            onTap: () => calls++,
            scrollable: scrollable,
            reducedMotion: reducedMotion,
          );
          final disabled = find.text('Unavailable action');
          final data = tester.getSemantics(disabled).getSemanticsData();
          expect(data.hasAction(SemanticsAction.tap), isFalse);
          semantics.dispose();
          await tester.tap(disabled);
          await tester.pumpAndSettle();
          expect(calls, 0);
          expect(controller.isOpen, isTrue);
          for (var i = 0; i < 6; i++) {
            expect(Focus.of(tester.element(disabled)).hasFocus, isFalse);
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pump();
          }
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(controller.isOpen, isFalse);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets('activation guard resets after reopening ($mode)', (
        tester,
      ) async {
        var calls = 0;
        var closes = 0;
        final controller = await openMenu(
          tester,
          onTap: () => calls++,
          onClose: () => closes++,
          scrollable: scrollable,
          reducedMotion: reducedMotion,
        );
        for (var round = 0; round < 2; round++) {
          await tester.tap(find.text('First action'));
          await tester.pumpAndSettle();
          expect(calls, round + 1);
          expect(closes, round + 1);
          expect(controller.isOpen, isFalse);
          if (round == 0) {
            await tester.tap(find.text('Open menu'));
            await tester.pumpAndSettle();
            expect(controller.isOpen, isTrue);
          }
        }
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('repeated semantic activation while closing dispatches once', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var calls = 0;
    var closes = 0;
    final controller = await openMenu(
      tester,
      onTap: () => calls++,
      onClose: () => closes++,
    );
    final node = tester.getSemantics(find.text('First action'));
    for (var i = 0; i < 3; i++) {
      tester.binding.performSemanticsAction(
        SemanticsActionEvent(
          viewId: tester.view.viewId,
          nodeId: node.id,
          type: SemanticsAction.tap,
        ),
      );
    }
    await tester.pumpAndSettle();
    semantics.dispose();
    expect(calls, 1);
    expect(closes, 1);
    expect(controller.isOpen, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('native non-scroll drag and cancel do not fire an action', (
    tester,
  ) async {
    var calls = 0;
    final controller = await openMenu(tester, onTap: () => calls++);
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('First action')),
    );
    await tester.pump();
    // The native menu's threshold is 10px, smaller than Flutter's tap slop.
    // A callback repair must not accidentally turn this drag into a tap.
    await gesture.moveBy(const Offset(0, 11));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(calls, 0);
    expect(controller.isOpen, isTrue);
    final cancelled = await tester.startGesture(
      tester.getCenter(find.text('First action')),
    );
    await cancelled.cancel();
    await tester.pumpAndSettle();
    expect(calls, 0);
    await tester.tap(find.text('First action'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(controller.isOpen, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('200% text menu still supports semantic activation', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var calls = 0;
    final controller = await openMenu(
      tester,
      onTap: () => calls++,
      textScale: 2,
      reducedMotion: true,
    );
    final node = tester.getSemantics(find.text('First action'));
    tester.binding.performSemanticsAction(
      SemanticsActionEvent(
        viewId: tester.view.viewId,
        nodeId: node.id,
        type: SemanticsAction.tap,
      ),
    );
    await tester.pumpAndSettle();
    semantics.dispose();
    expect(calls, 1);
    expect(controller.isOpen, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keyboard selection returns focus to trigger for reopening', (
    tester,
  ) async {
    var calls = 0;
    final controller = await openMenu(tester, onTap: () => calls++);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(controller.isOpen, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(
      Focus.of(tester.element(find.text('First action'))).hasFocus,
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(controller.isOpen, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(controller.isOpen, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(controller.isOpen, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Escape from a focused item returns to the opening control', (
    tester,
  ) async {
    final controller = await openMenu(
      tester,
      onTap: () => fail('Escape must not select an action'),
      pointerOpen: false,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(
      Focus.of(tester.element(find.text('First action'))).hasFocus,
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(controller.isOpen, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(controller.isOpen, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(controller.isOpen, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('menu action can open a dialog without losing its focus', (
    tester,
  ) async {
    var confirms = 0;
    final controller = await openMenu(
      tester,
      pointerOpen: false,
      onTap: () {
        showDialog<void>(
          context: tester.element(find.text('Open menu')),
          builder: (context) => AlertDialog(
            title: const Text('Action dialog'),
            actions: [
              TextButton(
                autofocus: true,
                onPressed: () {
                  confirms++;
                  Navigator.of(context).pop();
                },
                child: const Text('Confirm action'),
              ),
            ],
          ),
        );
      },
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(controller.isOpen, isFalse);
    expect(find.text('Action dialog'), findsOneWidget);
    expect(
      Focus.of(tester.element(find.text('Confirm action'))).hasFocus,
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(confirms, 1);
    expect(find.text('Action dialog'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
