import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/helpers/platform_capabilities.dart';
import 'package:mixroom/widgets/mixroom_glass_menu_host.dart';
import 'package:mixroom/widgets/project_context_menu_region.dart';

Widget options(String title, VoidCallback onSelected) => MixroomGlassMenuHost(
  builder: (context, controller, reduceMotion) {
    ProjectContextMenuRegion.bind(context, controller);
    return GlassMenu(
      controller: controller,
      menuWidth: 200,
      menuAlignment: GlassMenuAlignment.topRight,
      autoAdjustToScreen: true,
      triggerBuilder: (context, toggle) =>
          TextButton(onPressed: toggle, child: Text('More $title')),
      items: [GlassMenuItem(title: title, onTap: onSelected)],
    );
  },
);

Future<void> rightClick(WidgetTester tester, Offset position) async {
  await tester.tapAt(
    position,
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryMouseButton,
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => PlatformCapabilities.debugResetForCurrentPlatform());

  testWidgets('card opens the same options at each right-click position', (
    tester,
  ) async {
    PlatformCapabilities.debugResetForCurrentPlatform();
    var selected = 0;
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProjectContextMenuRegion(
            child: InkWell(
              onTap: () => opened++,
              child: SizedBox.expand(
                child: Align(
                  alignment: Alignment.topRight,
                  child: options('Choice', () => selected++),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await rightClick(tester, const Offset(100, 120));
    final first = tester.getTopLeft(find.text('Choice'));
    expect(first.dx, greaterThanOrEqualTo(100));
    expect(first.dx, lessThan(150));
    expect(first.dy, greaterThanOrEqualTo(120));
    expect(first.dy, lessThan(170));
    expect(opened, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Choice'), findsNothing);

    await rightClick(tester, const Offset(300, 250));
    final second = tester.getTopLeft(find.text('Choice'));
    expect(second.dx - first.dx, closeTo(200, 0.01));
    expect(second.dy - first.dy, closeTo(130, 0.01));
    await tester.tap(find.text('Choice'));
    await tester.pumpAndSettle();
    expect(selected, 1);
    expect(opened, 0);

    // The button still opens at its own position after a pointer-driven open.
    await tester.tap(find.text('More Choice'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Choice')).dx, greaterThan(550));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(50, 400));
    expect(opened, 1);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('nested cards use their own menu and clamp at the screen edge', (
    tester,
  ) async {
    PlatformCapabilities.debugResetForCurrentPlatform();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProjectContextMenuRegion(
            child: Column(
              children: [
                options('Parent', () {}),
                Expanded(
                  child: ProjectContextMenuRegion(
                    child: SizedBox.expand(
                      child: Align(
                        alignment: Alignment.topRight,
                        child: options('Child', () {}),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await rightClick(tester, const Offset(790, 590));
    expect(find.text('Parent'), findsNothing);
    expect(find.text('Child'), findsOneWidget);
    final rect = tester.getRect(find.text('Child'));
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(800));
    expect(rect.bottom, lessThanOrEqualTo(600));
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('Child'), findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
