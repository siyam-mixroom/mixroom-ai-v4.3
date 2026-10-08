import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/control_finders.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('brand popover traps tab focus and Escape closes it', (
    tester,
  ) async {
    final first = FocusNode();
    final second = FocusNode();
    await _pumpRail(
      tester,
      selectedTab: MixroomMainTab.home,
      onTabSelected: (_) {},
      onAddTap: () {},
      disableAnimations: true,
      surfaceSize: const Size(720, 720),
      brandPopoverBuilder: (context, close) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton(
            focusNode: first,
            onPressed: () {},
            child: const Text('First'),
          ),
          TextButton(
            focusNode: second,
            onPressed: close,
            child: const Text('Close'),
          ),
        ],
      ),
    );
    await tester.tap(find.bySemanticsLabel('About Mixroom'));
    await tester.pumpAndSettle();
    first.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(second.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(first.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('First'), findsNothing);
    await tester.tap(find.bySemanticsLabel('About Mixroom'));
    await tester.pumpAndSettle();
    expect(find.text('First'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    first.dispose();
    second.dispose();
  });

  testWidgets('side rail keeps its layout and restrained glass hierarchy', (
    tester,
  ) async {
    MixroomMainTab? selectedTab;
    var addTapCount = 0;

    await _pumpRail(
      tester,
      selectedTab: MixroomMainTab.home,
      onTabSelected: (tab) => selectedTab = tab,
      onAddTap: () => addTapCount += 1,
    );

    expect(
      tester.getSize(find.byType(MixroomMainSideRail)).width,
      kMixroomDesktopRailWidth,
    );

    final tooltipMessages = tester
        .widgetList<Tooltip>(find.byType(Tooltip))
        .map((tooltip) => tooltip.message)
        .toList();
    expect(tooltipMessages, const <String?>[
      'About Mixroom',
      'Home',
      'Projects',
      'Account',
      'New Project',
    ]);

    final hitTargets = find.descendant(
      of: find.byType(MixroomMainSideRail),
      matching: find.byType(AnimatedScale),
    );
    expect(hitTargets, findsNWidgets(5));
    final hitTargetSizes = hitTargets
        .evaluate()
        .map(
          (element) => tester.getSize(
            find.byElementPredicate((candidate) => candidate == element),
          ),
        )
        .toList();
    expect(
      hitTargetSizes.where((size) => size == const Size(52, 52)),
      hasLength(4),
    );
    expect(
      hitTargetSizes.where((size) => size == const Size(43, 43)),
      hasLength(1),
    );

    final panel = tester.widget<GlassContainer>(
      find.byKey(const ValueKey<String>('mixroom-side-rail-panel')),
    );
    expect(panel.quality, GlassQuality.standard);
    expect(panel.settings?.glassColor, const Color.fromRGBO(25, 94, 160, 0.12));
    expect(panel.settings?.backerColor, const Color.fromRGBO(5, 13, 22, 0.42));
    expect(panel.settings?.bodyMode, GlassBodyMode.adaptive);
    expect(panel.settings?.blur, 10);
    expect(panel.settings?.thickness, 20);

    final selectedSurface = tester.widget<GlassContainer>(
      find.byKey(const ValueKey<String>('selected')),
    );
    expect(
      selectedSurface.settings?.glassColor,
      const Color.fromRGBO(10, 132, 255, 0.20),
    );
    expect(
      tester.getSize(find.byKey(const ValueKey<String>('selected'))),
      const Size(48, 48),
    );

    final primarySurface = tester.widget<GlassContainer>(
      find.byKey(const ValueKey<String>('primary')),
    );
    expect(
      primarySurface.settings?.glassColor,
      const Color.fromRGBO(10, 132, 255, 0.50),
    );
    expect(
      tester.getSize(find.byKey(const ValueKey<String>('primary'))),
      const Size(48, 46),
    );
    expect(
      tester.getBottomRight(find.byType(MixroomMainSideRail)).dy -
          tester.getCenter(find.byKey(const ValueKey<String>('primary'))).dy,
      52,
    );

    for (final glass in tester.widgetList<GlassContainer>(
      find.descendant(
        of: find.byType(MixroomMainSideRail),
        matching: find.byType(GlassContainer),
      ),
    )) {
      expect(glass.quality, GlassQuality.standard);
    }

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(tester.getCenter(controlWithLabel('Home')));
    await tester.pump(const Duration(milliseconds: 180));
    expect(tester.takeException(), isNull);

    await tester.tap(controlWithLabel('Projects'));
    expect(selectedTab, MixroomMainTab.projects);

    await tester.tap(controlWithLabel('New Project'));
    expect(addTapCount, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('side rail disables decorative motion when requested', (
    tester,
  ) async {
    await _pumpRail(
      tester,
      selectedTab: MixroomMainTab.projects,
      disableAnimations: true,
      onTabSelected: (_) {},
      onAddTap: () {},
    );

    for (final scale in tester.widgetList<AnimatedScale>(
      find.descendant(
        of: find.byType(MixroomMainSideRail),
        matching: find.byType(AnimatedScale),
      ),
    )) {
      expect(scale.duration, Duration.zero);
    }
    for (final switcher in tester.widgetList<AnimatedSwitcher>(
      find.descendant(
        of: find.byType(MixroomMainSideRail),
        matching: find.byType(AnimatedSwitcher),
      ),
    )) {
      expect(switcher.duration, Duration.zero);
      expect(switcher.reverseDuration, Duration.zero);
    }
    for (final container in tester.widgetList<AnimatedContainer>(
      find.descendant(
        of: find.byType(MixroomMainSideRail),
        matching: find.byType(AnimatedContainer),
      ),
    )) {
      expect(container.duration, Duration.zero);
    }
  });

  testWidgets('brand details open in a standard glass popover', (tester) async {
    var closeCount = 0;
    await _pumpRail(
      tester,
      selectedTab: MixroomMainTab.home,
      onTabSelected: (_) {},
      onAddTap: () {},
      brandPopoverBuilder: (context, close) => SizedBox(
        height: 120,
        child: Column(
          children: [
            const Text('Mixroom details'),
            TextButton(onPressed: close, child: const Text('Close details')),
          ],
        ),
      ),
      onBrandPopoverClosed: () => closeCount += 1,
      surfaceSize: const Size(720, 720),
    );

    expect(
      find.byKey(const ValueKey<String>('mixroom-rail-info-popover')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('mixroom-rail-brand-surface')),
      findsOneWidget,
    );

    await tester.tap(find.bySemanticsLabel('About Mixroom'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Mixroom details'), findsOneWidget);
    final panel = tester.widget<GlassContainer>(
      find.byKey(const ValueKey<String>('mixroom-rail-info-panel')),
    );
    expect(panel.quality, GlassQuality.standard);
    expect(panel.width, 310);
    expect(panel.settings?.glassColor, const Color.fromRGBO(25, 94, 160, 0.20));
    expect(
      tester.getSize(
        find.byKey(const ValueKey<String>('mixroom-rail-brand-surface')),
      ),
      const Size(43, 43),
    );

    await tester.tapAt(const Offset(700, 700));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(closeCount, 1);
  });

  testWidgets('shell controls opt into one standard liquid-glass material', (
    tester,
  ) async {
    const tint = Color.fromRGBO(244, 244, 244, 0.20);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Scaffold(
            backgroundColor: const Color(0xFF07111C),
            body: Center(
              child: SizedBox(
                width: 320,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const MixroomShellSurface(
                      key: ValueKey<String>('glass-surface'),
                      liquidGlass: true,
                      color: tint,
                      child: Text('Surface'),
                    ),
                    const SizedBox(height: 12),
                    MixroomShellRoundButton(
                      key: const ValueKey<String>('glass-round-button'),
                      liquidGlass: true,
                      fillColor: tint,
                      icon: const Icon(Icons.more_horiz_rounded),
                      onTap: () {},
                    ),
                    const SizedBox(height: 12),
                    MixroomShellSegmentedControl<int>(
                      key: const ValueKey<String>('glass-segmented-control'),
                      value: 0,
                      options: const <int>[0, 1],
                      labelBuilder: (value) =>
                          value == 0 ? 'On Device' : 'Cloud',
                      onChanged: (_) {},
                      liquidGlass: true,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    for (final entry in const <String, Color>{
      'glass-surface': tint,
    }.entries) {
      final glasses = tester.widgetList<GlassContainer>(
        find.descendant(
          of: find.byKey(ValueKey<String>(entry.key)),
          matching: find.byType(GlassContainer),
        ),
      );
      expect(glasses, isNotEmpty);
      expect(glasses.first.quality, GlassQuality.standard);
      expect(glasses.first.settings?.glassColor, entry.value);
    }

    final round = tester.widget<GlassButton>(
      find.descendant(
        of: find.byKey(const ValueKey<String>('glass-round-button')),
        matching: find.byType(GlassButton),
      ),
    );
    expect(round.quality, GlassQuality.standard);
    expect(round.settings?.glassColor, tint);
    expect(round.useOwnLayer, isTrue);
    expect(round.width, 48);
    expect(round.height, 48);
    expect(round.stretch, 0);
    expect(round.interactionScale, 1);

    final segmented = tester.widget<GlassSegmentedControl>(
      find.descendant(
        of: find.byKey(const ValueKey<String>('glass-segmented-control')),
        matching: find.byType(GlassSegmentedControl),
      ),
    );
    expect(segmented.quality, GlassQuality.standard);
    expect(segmented.useOwnLayer, isTrue);
    expect(segmented.height, 48);
    expect(segmented.borderRadius, 24);
    expect(segmented.backgroundColor, Colors.transparent);
    final barBody = tester.widget<GlassContainer>(
      find.descendant(
        of: find.byKey(const ValueKey<String>('glass-segmented-control')),
        matching: find.byType(GlassContainer),
      ),
    );
    expect(
      barBody.settings?.glassColor,
      const Color.fromRGBO(244, 244, 244, 0.20),
    );
    expect(segmented.interactionBehavior, GlassInteractionBehavior.none);
    expect(
      segmented.selectedTextStyle?.color,
      const Color.fromRGBO(244, 244, 244, 0.98),
    );
    expect(
      segmented.unselectedTextStyle?.color,
      const Color.fromRGBO(244, 244, 244, 0.50),
    );
  });
}

Future<void> _pumpRail(
  WidgetTester tester, {
  required MixroomMainTab selectedTab,
  required ValueChanged<MixroomMainTab> onTabSelected,
  required VoidCallback onAddTap,
  bool disableAnimations = false,
  Widget Function(BuildContext context, VoidCallback close)?
  brandPopoverBuilder,
  VoidCallback? onBrandPopoverClosed,
  Size surfaceSize = const Size(360, 720),
}) async {
  await tester.binding.setSurfaceSize(surfaceSize);
  addTearDown(() => tester.binding.setSurfaceSize(null));

  await tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: disableAnimations),
        child: Scaffold(
          backgroundColor: const Color(0xFF07111C),
          body: Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              height: 680,
              child: MixroomMainSideRail(
                selectedTab: selectedTab,
                onTabSelected: onTabSelected,
                onAddTap: onAddTap,
                brandPopoverBuilder: brandPopoverBuilder,
                onBrandPopoverClosed: onBrandPopoverClosed,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}
