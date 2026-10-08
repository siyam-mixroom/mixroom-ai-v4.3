import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/widgets/editor_back_button.dart';
import 'package:mixroom/widgets/editor_bottom_ui.dart';
import 'package:mixroom/widgets/editor_browser_ui.dart';
import 'package:mixroom/widgets/editor_panel_ui.dart';
import 'package:mixroom/widgets/editor_piano_ui.dart';
import 'package:mixroom/widgets/editor_toolbar_ui.dart';
import 'package:mixroom/widgets/editor_track_detail_ui.dart';
import 'package:mixroom/widgets/account_glass_ui.dart';

typedef Control = Widget Function(String, VoidCallback);
final quietControls = <String, Control>{
  'settings': (label, tap) => EditorToolbarAction(
    label: label,
    onTap: tap,
    width: 48,
    height: 48,
    child: const Icon(Icons.settings),
  ),
  'export': (label, tap) => EditorToolbarCircle(
    label: label,
    onTap: tap,
    child: const Icon(Icons.upload),
  ),
  'panel tab': (label, tap) => EditorToolbarSegment(
    label: label,
    onTap: tap,
    width: 70,
    child: const Icon(Icons.tune),
  ),
  'back': (label, tap) => EditorBackButton(label: label, onTap: tap),
  'panel action': (label, tap) => EditorPanelAction(
    label: label,
    onTap: tap,
    width: 80,
    child: const Icon(Icons.add),
  ),
  'piano category': (label, tap) => PianoRollControl(
    label: label,
    onTap: tap,
    width: 70,
    child: const Icon(Icons.piano),
  ),
  'bottom control': (label, tap) => EditorBottomGlassControl(
    label: label,
    onTap: tap,
    child: const Icon(Icons.play_arrow),
  ),
};

void main() {
  testWidgets('quiet password eye retains its spoken hint and toggle', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final controller = TextEditingController();
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AccountPasswordField(
            label: 'Password',
            hint: 'Password',
            controller: controller,
            obscureText: true,
            visibilityLabel: 'Show password',
            onToggleVisibility: () => calls++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final eye = find.byType(IconButton);
    expect(
      tester.getSemantics(eye).getSemanticsData().tooltip,
      'Show password',
    );
    handle.dispose();
    await tester.tap(eye);
    await tester.pumpAndSettle();
    expect(calls, 1);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });
  for (final entry in quietControls.entries) {
    testWidgets(
      '${entry.key}: no branch-added hover popup; semantics and keyboard retained',
      (tester) async {
        final semantics = tester.ensureSemantics();
        var calls = 0;
        const label = 'Accessible action';
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(child: entry.value(label, () => calls++)),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final control = find.byType(GlassButton);
        final before = tester.getRect(control);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        await mouse.moveTo(before.center);
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(find.text(label), findsNothing);
        expect(tester.getRect(control), before);
        expect(find.bySemanticsLabel(label), findsWidgets);
        await tester.tap(control);
        await tester.pumpAndSettle();
        expect(calls, 1);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(calls, 2);
        await mouse.removePointer();
        semantics.dispose();
        expect(tester.takeException(), isNull);
      },
    );
  }
  final legacy = <String, Control>{
    'file browser': (label, tap) => EditorBrowserIconButton(
      label: label,
      onTap: tap,
      icon: Icons.info_outline,
    ),
    'parameter entry': (label, tap) => EditorParameterAction(
      label: label,
      onTap: tap,
      width: 70,
      height: 32,
      child: const Icon(Icons.edit),
    ),
    'piano icon': (label, tap) => PianoRollControl(
      label: label,
      onTap: tap,
      width: 32,
      showHoverHint: true,
      child: const Icon(Icons.info_outline),
    ),
    'chat help': (label, tap) => EditorBottomGlassControl(
      label: label,
      onTap: tap,
      showHoverHint: true,
      child: const Icon(Icons.help_outline),
    ),
  };
  for (final entry in legacy.entries) {
    testWidgets('${entry.key}: pre-branch hover hints are preserved', (
      tester,
    ) async {
      const label = 'Existing hint';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: Center(child: entry.value(label, () {}))),
        ),
      );
      await tester.pumpAndSettle();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.byType(GlassButton)));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text(label), findsOneWidget);
      await mouse.removePointer();
    });
  }
}
