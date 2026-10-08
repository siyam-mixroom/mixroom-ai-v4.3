import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/widgets/account_glass_ui.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';
import 'package:mixroom/widgets/auth_figma_shell.dart';
import 'package:mixroom/widgets/editor_back_button.dart';
import 'package:mixroom/widgets/editor_bottom_ui.dart';
import 'package:mixroom/widgets/editor_browser_ui.dart';
import 'package:mixroom/widgets/editor_chat_ui.dart';
import 'package:mixroom/widgets/editor_panel_ui.dart';
import 'package:mixroom/widgets/editor_piano_ui.dart';
import 'package:mixroom/widgets/editor_popup_ui.dart';
import 'package:mixroom/widgets/editor_toolbar_ui.dart';
import 'package:mixroom/widgets/editor_track_detail_ui.dart';

typedef ControlBuilder = Widget Function(Key key, VoidCallback onTap);

// A compact desktop icon or an intentional circular target gutter is not a
// chip-fill mismatch. These tests retain its current geometry rather than
// making all controls larger or shrinking every target to its glyph.
final cases = <(String, ControlBuilder, double)>[
  (
    'account action',
    (key, tap) =>
        AccountGlassAction(key: key, onPressed: tap, child: const Text('Done')),
    0,
  ),
  (
    'feedback action',
    (key, tap) => MixroomFeedbackAction(
      key: key,
      onPressed: tap,
      child: const Text('Done'),
    ),
    0,
  ),
  (
    'auth back',
    (key, tap) => MixroomAuthBackCircleButton(key: key, onTap: tap),
    0,
  ),
  (
    'auth primary',
    (key, tap) =>
        MixroomGlassPillButton(key: key, label: 'Next', onTap: tap, width: 160),
    0,
  ),
  (
    'popup action',
    (key, tap) => EditorPopupButton(
      key: key,
      onPressed: tap,
      width: 120,
      height: 44,
      selected: true,
      child: const Text('Apply'),
    ),
    0,
  ),
  (
    'browser header',
    (key, tap) => EditorBrowserIconButton(
      key: key,
      label: 'Close',
      icon: Icons.close,
      onTap: tap,
      width: 30,
      height: 30,
      iconSize: 16,
    ),
    0,
  ),
  (
    'instrument row',
    (key, tap) => EditorInstrumentPickerRow(
      key: key,
      name: 'Upright Piano',
      categoryLabel: 'Keys',
      icon: Icons.piano,
      isLocked: false,
      onTap: tap,
    ),
    0,
  ),
  (
    'panel action',
    (key, tap) => EditorPanelAction(
      key: key,
      label: 'Mute',
      onTap: tap,
      width: 110,
      height: 44,
      selected: true,
      child: const Text('Mute'),
    ),
    0,
  ),
  (
    'chat action',
    (key, tap) => EditorChatHeaderAction(
      key: key,
      label: 'Copy',
      icon: Icons.copy,
      onPressed: tap,
    ),
    0,
  ),
  (
    'piano action',
    (key, tap) => PianoRollControl(
      key: key,
      label: 'On',
      onTap: tap,
      width: 74,
      height: 36,
      selected: true,
      child: const Text('On'),
    ),
    0,
  ),
  (
    'effect action',
    (key, tap) => EditorEffectControl(
      key: key,
      label: 'On',
      onTap: tap,
      width: 110,
      height: 36,
      selected: true,
      child: const Text('On'),
    ),
    0,
  ),
  (
    'parameter action',
    (key, tap) => EditorParameterAction(
      key: key,
      label: 'Gain',
      onTap: tap,
      width: 64,
      height: 36,
      child: const Text('0 dB'),
    ),
    0,
  ),
  (
    'toolbar segment',
    (key, tap) => EditorToolbarSegment(
      key: key,
      label: 'Track',
      onTap: tap,
      width: 110,
      height: 48,
      selected: true,
      child: const Text('Track'),
    ),
    0,
  ),
  (
    'toolbar action',
    (key, tap) => EditorToolbarAction(
      key: key,
      label: 'Tempo',
      onTap: tap,
      width: 120,
      height: 48,
      child: const Text('120 BPM'),
    ),
    0,
  ),
  (
    'toolbar circle',
    (key, tap) => EditorToolbarCircle(
      key: key,
      label: 'Export',
      onTap: tap,
      size: 42,
      hitSize: 48,
      child: const Icon(Icons.ios_share, size: 16),
    ),
    3,
  ),
  (
    'editor back',
    (key, tap) => EditorBackButton(
      key: key,
      label: 'Back',
      onTap: tap,
      visualSize: 42,
      hitSize: 48,
    ),
    3,
  ),
  (
    'transport',
    (key, tap) => EditorBottomGlassControl(
      key: key,
      label: 'Play',
      onTap: tap,
      width: 44,
      height: 44,
      child: const Icon(Icons.play_arrow, size: 18),
    ),
    0,
  ),
];

void expectRect(Rect actual, Rect expected) {
  expect(actual.left, closeTo(expected.left, .01));
  expect(actual.top, closeTo(expected.top, .01));
  expect(actual.width, closeTo(expected.width, .01));
  expect(actual.height, closeTo(expected.height, .01));
}

void main() {
  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.iOS,
    TargetPlatform.android,
  ]) {
    for (final scale in [1.0, 2.0]) {
      for (final (name, buildControl, inset) in cases) {
        testWidgets('$name has aligned hit bounds ($platform ${scale}x)', (
          tester,
        ) async {
          var calls = 0;
          const key = ValueKey('control');
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(platform: platform),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  disableAnimations: true,
                  textScaler: TextScaler.linear(scale),
                ),
                child: child!,
              ),
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 260,
                    child: Align(
                      widthFactor: 1,
                      heightFactor: 1,
                      child: buildControl(key, () => calls++),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final control = find.byKey(key);
          final button = find.descendant(
            of: control,
            matching: find.byType(GlassButton),
          );
          final target = tester.getRect(control);
          final visual = tester.getRect(button);
          expectRect(visual, target.deflate(inset));
          expect(visual.center, target.center);
          final glass = find.descendant(
            of: control,
            matching: find.byType(GlassContainer),
          );
          if (glass.evaluate().isNotEmpty) {
            expectRect(tester.getRect(glass.first), visual);
          }
          // Touch the actual edge, not only the text/icon at the center.
          await tester.tapAt(Offset(target.right - 1, target.center.dy));
          await tester.pumpAndSettle();
          expect(calls, 1);
          await tester.tapAt(Offset(target.right + 2, target.center.dy));
          await tester.pumpAndSettle();
          expect(calls, 1);
          expect(tester.takeException(), isNull);
        });
      }
    }
  }
}
