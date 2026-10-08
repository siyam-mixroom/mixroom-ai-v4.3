import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/widgets/editor_browser_ui.dart';
import 'package:mixroom/widgets/editor_panel_ui.dart';
import 'package:mixroom/widgets/editor_piano_ui.dart';
import 'package:mixroom/widgets/editor_popup_ui.dart';
import 'package:mixroom/widgets/editor_toolbar_ui.dart';
import 'package:mixroom/widgets/editor_track_detail_ui.dart';

Future<void> host(WidgetTester tester, Widget child, {double scale = 1}) =>
    tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.macOS),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: true,
            textScaler: TextScaler.linear(scale),
          ),
          child: child!,
        ),
        home: Scaffold(body: Center(child: child)),
      ),
    );

Finder paintedSurface(Finder control, Color color) => find.descendant(
  of: control,
  matching: find.byWidgetPredicate(
    (widget) =>
        widget is DecoratedBox &&
        widget.decoration is BoxDecoration &&
        (widget.decoration as BoxDecoration).color == color,
  ),
);

void expectSameRect(Rect actual, Rect expected) {
  expect(actual.left, closeTo(expected.left, .01));
  expect(actual.top, closeTo(expected.top, .01));
  expect(actual.width, closeTo(expected.width, .01));
  expect(actual.height, closeTo(expected.height, .01));
}

void main() {
  for (final label in ['All', 'Keys', 'Guitars', 'Woodwinds', '全部', '모두']) {
    testWidgets('browser "$label" surface fills its minimum-width hit area', (
      tester,
    ) async {
      var calls = 0;
      await host(
        tester,
        UnconstrainedBox(
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 74),
            child: EditorBrowserChoice(
              key: const ValueKey('control'),
              label: label,
              icon: Icons.music_note,
              selected: true,
              height: 36,
              fontSize: 11.1,
              iconSize: 12.4,
              gap: 5,
              horizontalPadding: 10,
              onTap: () => calls++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final control = find.byKey(const ValueKey('control'));
      final bounds = tester.getRect(control);
      expect(bounds.height, 36);
      expect(bounds.width, greaterThanOrEqualTo(74));
      expectSameRect(
        tester.getRect(paintedSurface(control, EditorPanelStyle.selected)),
        bounds,
      );
      await tester.tapAt(Offset(bounds.right - 2, bounds.center.dy));
      await tester.pumpAndSettle();
      expect(calls, 1);
      await tester.tapAt(Offset(bounds.right + 2, bounds.center.dy));
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(tester.takeException(), isNull);
    });
  }

  for (final kind in ['panel', 'piano', 'effect', 'toolbar']) {
    testWidgets('$kind selected surface matches fixed control bounds', (
      tester,
    ) async {
      const key = ValueKey('control');
      final controlWidget = switch (kind) {
        'panel' => EditorPanelAction(
          key: key,
          label: 'On',
          onTap: () {},
          width: 110,
          height: 36,
          selected: true,
          child: const Text('On'),
        ),
        'piano' => PianoRollControl(
          key: key,
          label: 'On',
          onTap: () {},
          width: 110,
          height: 36,
          selected: true,
          child: const Text('On'),
        ),
        'effect' => EditorEffectControl(
          key: key,
          label: 'On',
          onTap: () {},
          width: 110,
          height: 36,
          selected: true,
          child: const Text('On'),
        ),
        _ => EditorToolbarSegment(
          key: key,
          label: 'On',
          onTap: () {},
          width: 110,
          height: 36,
          contentInset: 4,
          selected: true,
          child: const Text('On'),
        ),
      };
      await host(tester, controlWidget);
      await tester.pumpAndSettle();
      final control = find.byKey(key);
      final bounds = tester.getRect(control);
      expect(bounds.size, const Size(110, 36));
      final color = kind == 'toolbar'
          ? EditorToolbarStyle.foreground.withValues(alpha: .80)
          : EditorPopupStyle.selected;
      expectSameRect(
        tester.getRect(paintedSurface(control, color)),
        kind == 'toolbar' ? bounds.deflate(4) : bounds,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('expanded panel action fills its actual allotted segment', (
    tester,
  ) async {
    await host(
      tester,
      SizedBox(
        width: 260,
        child: Row(
          children: [
            Expanded(
              child: EditorPanelAction(
                key: const ValueKey('control'),
                label: 'On',
                onTap: () {},
                height: 44,
                selected: true,
                child: const Text('On'),
              ),
            ),
            const SizedBox(width: 12),
            const SizedBox(width: 44),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    final control = find.byKey(const ValueKey('control'));
    final bounds = tester.getRect(control);
    expect(bounds.size, const Size(204, 44));
    expectSameRect(
      tester.getRect(paintedSurface(control, EditorPanelStyle.selected)),
      bounds,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('natural chip stays content-sized without artificial expansion', (
    tester,
  ) async {
    await host(
      tester,
      const UnconstrainedBox(
        child: EditorBrowserChoice(
          label: 'All',
          icon: Icons.music_note,
          selected: true,
          onTap: noop,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final control = find.byType(EditorBrowserChoice);
    final bounds = tester.getRect(control);
    expect(bounds.width, lessThan(120));
    expectSameRect(
      tester.getRect(paintedSurface(control, EditorPanelStyle.selected)),
      bounds,
    );
    expect(tester.widget<GlassButton>(find.byType(GlassButton)).stretch, 0);
    expect(tester.takeException(), isNull);
  });

  for (final kind in ['piano', 'effect']) {
    testWidgets(
      '$kind preserves external minimum bounds without a fixed size',
      (tester) async {
        const key = ValueKey('control');
        final child = kind == 'piano'
            ? PianoRollControl(
                key: key,
                label: 'On',
                onTap: noop,
                height: null,
                selected: true,
                child: const Text('On'),
              )
            : EditorEffectControl(
                key: key,
                label: 'On',
                onTap: noop,
                selected: true,
                child: const Text('On'),
              );
        await host(
          tester,
          UnconstrainedBox(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 90, minHeight: 44),
              child: child,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final control = find.byKey(key);
        expect(tester.getRect(control).size, const Size(90, 44));
        expectSameRect(
          tester.getRect(paintedSurface(control, EditorPopupStyle.selected)),
          tester.getRect(control),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'neighboring browser chips keep separate surfaces and hit areas',
    (tester) async {
      var firstCalls = 0;
      var secondCalls = 0;
      await host(
        tester,
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 74),
              child: EditorBrowserChoice(
              key: const ValueKey('first'),
              label: 'All',
              icon: Icons.music_note,
                selected: true,
                height: 36,
                onTap: () => firstCalls++,
              ),
            ),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 74),
              child: EditorBrowserChoice(
              key: const ValueKey('second'),
              label: 'Keys',
              icon: Icons.piano,
                selected: false,
                height: 36,
                onTap: () => secondCalls++,
              ),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      final first = find.byKey(const ValueKey('first'));
      final second = find.byKey(const ValueKey('second'));
      final a = tester.getRect(first);
      final b = tester.getRect(second);
      expect(b.left - a.right, 8);
      expectSameRect(
        tester.getRect(paintedSurface(first, EditorPanelStyle.selected)),
        a,
      );
      expectSameRect(
        tester.getRect(paintedSurface(second, EditorPanelStyle.neutral)),
        b,
      );
      final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await pointer.addPointer(location: a.center);
      await pointer.moveTo(Offset(a.right - 1, a.center.dy));
      await tester.pumpAndSettle();
      // Hover decoration cannot shift the allocated target or the neighboring chip.
      expectSameRect(tester.getRect(first), a);
      expectSameRect(tester.getRect(second), b);
      await tester.tapAt(Offset(a.right + 4, a.center.dy));
      await tester.pumpAndSettle();
      expect(firstCalls, 0);
      expect(secondCalls, 0);
      await tester.tapAt(Offset(a.right - 1, a.center.dy));
      await tester.tapAt(Offset(b.left + 1, b.center.dy));
      await tester.pumpAndSettle();
      expect(firstCalls, 1);
      expect(secondCalls, 1);
      await pointer.removePointer();
      expect(tester.takeException(), isNull);
    },
  );
}

void noop() {}
