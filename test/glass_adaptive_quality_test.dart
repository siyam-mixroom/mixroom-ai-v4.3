import 'dart:ui' show FrameTiming;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:liquid_glass_widgets/utils/glass_quality_adapter.dart';
import 'package:mixroom/helpers/app_glass_quality.dart';

List<FrameTiming> frames(int count, int rasterUs) => List.generate(
  count,
  (_) => FrameTiming(
    vsyncStart: 0,
    buildStart: 0,
    buildFinish: 1000,
    rasterStart: 1000,
    rasterFinish: 1000 + rasterUs,
    rasterFinishWallTime: 1000 + rasterUs,
  ),
);

void main() {
  setUp(() {
    GlassQualityAdapter.clearSessionCache();
    GlassQualityAdapter.skipStaticProbeForTesting = true;
  });
  tearDown(() {
    GlassQualityAdapter.clearSessionCache();
    GlassQualityAdapter.skipStaticProbeForTesting = false;
  });

  testWidgets('explicit grouped quality respects a Minimal scope ceiling', (
    tester,
  ) async {
    await tester.pumpWidget(
      GlassAdaptiveScope(
        minQuality: GlassQuality.minimal,
        maxQuality: GlassQuality.minimal,
        child: const MaterialApp(
          home: AdaptiveLiquidGlassLayer(
            quality: GlassQuality.standard,
            child: SizedBox(width: 80, height: 40),
          ),
        ),
      ),
    );
    expect(
      tester
          .widget<InheritedLiquidGlass>(find.byType(InheritedLiquidGlass))
          .quality,
      GlassQuality.minimal,
    );
    expect(find.byType(LiquidGlassLayer), findsNothing);
  });

  testWidgets('Standard groups do not create a Premium renderer layer', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: AdaptiveLiquidGlassLayer(
          quality: GlassQuality.standard,
          child: SizedBox(width: 80, height: 40),
        ),
      ),
    );
    expect(find.byType(LiquidGlassLayer), findsNothing);
    expect(
      tester
          .widget<InheritedLiquidGlass>(find.byType(InheritedLiquidGlass))
          .quality,
      GlassQuality.standard,
    );
  });

  testWidgets('setup forwards custom warm-up thresholds', (tester) async {
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        adaptiveQuality: true,
        adaptiveConfig: const GlassAdaptiveScopeConfig(
          maxQuality: GlassQuality.standard,
          warmupPremiumThresholdMs: 12,
          warmupStandardThresholdMs: 16,
        ),
        child: const SizedBox(),
      ),
    );
    final scope = tester.widget<GlassAdaptiveScope>(
      find.byType(GlassAdaptiveScope),
    );
    expect(scope.warmupPremiumThresholdMs, 12);
    expect(scope.warmupStandardThresholdMs, 16);
    final dynamic state = tester.state(find.byType(GlassAdaptiveScope));
    final adapter = state.adapter as GlassQualityAdapter;
    adapter.simulateFrameTimings(frames(270, 19000));
    await tester.pump();
    await tester.pump();
    expect(adapter.phase, AdaptivePhase.runtime);
    expect(adapter.currentQuality, GlassQuality.minimal);
  });

  testWidgets('first frame cannot exceed the configured ceiling', (
    tester,
  ) async {
    GlassQuality? firstFrame;
    await tester.pumpWidget(
      GlassAdaptiveScope(
        initialQuality: GlassQuality.premium,
        maxQuality: GlassQuality.standard,
        child: Builder(
          builder: (context) {
            firstFrame ??= GlassAdaptiveScopeData.of(context).effectiveQuality;
            return const SizedBox();
          },
        ),
      ),
    );
    expect(firstFrame, GlassQuality.standard);
  });

  testWidgets('static safety probe takes effect before the first render', (
    tester,
  ) async {
    GlassQualityAdapter.skipStaticProbeForTesting = false;
    GlassQuality? firstFrame;
    await tester.pumpWidget(
      GlassAdaptiveScope(
        maxQuality: GlassQuality.standard,
        child: Builder(
          builder: (context) {
            firstFrame ??= GlassAdaptiveScopeData.of(context).effectiveQuality;
            return const SizedBox();
          },
        ),
      ),
    );
    final dynamic state = tester.state(find.byType(GlassAdaptiveScope));
    expect(firstFrame, (state.adapter as GlassQualityAdapter).currentQuality);
  });

  testWidgets('changing only restored initial quality updates the scope', (
    tester,
  ) async {
    GlassQuality? quality;
    Widget app(GlassQuality initial) => GlassAdaptiveScope(
      initialQuality: initial,
      maxQuality: GlassQuality.standard,
      child: Builder(
        builder: (context) {
          quality = GlassAdaptiveScopeData.of(context).effectiveQuality;
          return const SizedBox();
        },
      ),
    );
    await tester.pumpWidget(app(GlassQuality.standard));
    expect(quality, GlassQuality.standard);
    await tester.pumpWidget(app(GlassQuality.minimal));
    expect(quality, GlassQuality.minimal);
  });

  test('warm-up thresholds participate in config equality', () {
    const original = GlassAdaptiveScopeConfig();
    const different = GlassAdaptiveScopeConfig(warmupStandardThresholdMs: 16);
    expect(original, isNot(different));
  });

  test('mobile quality targets 60 fps without forcing a rendering tier', () {
    final config = AppGlassQuality.mobileConfig;
    expect(config.targetFrameMs, 16);
    expect(config.warmupStandardThresholdMs, 16);
    expect(config.maxQuality, GlassQuality.standard);
    expect(config.minQuality, GlassQuality.minimal);
    expect(config.initialQuality, isNull);
    expect(config.degradeThresholdMultiplier, 1);
  });

  testWidgets(
    'display mode updates preserve fields, focus and application state',
    (tester) async {
      tester.view.display.refreshRate = 120;
      addTearDown(tester.view.display.resetRefreshRate);
      final controller = TextEditingController();
      final focus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        AppGlassQualityScope(
          child: MaterialApp(
            home: Scaffold(
              body: TextField(controller: controller, focusNode: focus),
            ),
          ),
        ),
      );
      expect(
        tester
            .widget<GlassAdaptiveScope>(find.byType(GlassAdaptiveScope))
            .targetFrameMs,
        16,
      );
      await tester.enterText(find.byType(TextField), 'Keep this draft');
      final state = tester.state(find.byType(TextField));
      expect(focus.hasFocus, true);
      final dynamic adaptiveState = tester.state(
        find.byType(GlassAdaptiveScope),
      );
      final adapterBeforeResize = adaptiveState.adapter;
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pump();
      expect(adaptiveState.adapter, same(adapterBeforeResize));
      expect(tester.state(find.byType(TextField)), same(state));
      tester.view.display.refreshRate = 60;
      await tester.pump();
      expect(
        tester
            .widget<GlassAdaptiveScope>(find.byType(GlassAdaptiveScope))
            .targetFrameMs,
        16,
      );
      expect(tester.state(find.byType(TextField)), same(state));
      expect(adaptiveState.adapter, same(adapterBeforeResize));
      expect(controller.text, 'Keep this draft');
      expect(focus.hasFocus, true);
      await tester.pumpWidget(const SizedBox.shrink());
      tester.view.display.refreshRate = 90;
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  test('mobile uses measured adaptation; desktop and web stay unchanged', () {
    expect(AppGlassQuality.adaptiveOn(TargetPlatform.iOS), true);
    expect(AppGlassQuality.adaptiveOn(TargetPlatform.android), true);
    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.fuchsia,
    ]) {
      expect(AppGlassQuality.adaptiveOn(platform), false);
    }
    expect(AppGlassQuality.adaptiveOn(TargetPlatform.iOS, isWeb: true), false);
    expect(AppGlassQuality.mobileConfig.initialQuality, isNull);
    expect(AppGlassQuality.mobileConfig.maxQuality, GlassQuality.standard);
    expect(AppGlassQuality.mobileConfig.minQuality, GlassQuality.minimal);
  });

  GlassQualityAdapter adapter({double? multiplier, bool allowStepUp = true}) {
    final config = AppGlassQuality.mobileConfig;
    return GlassQualityAdapter(
      minQuality: config.minQuality,
      maxQuality: config.maxQuality,
      targetFrameMs: config.targetFrameMs,
      allowStepUp: allowStepUp,
      warmupPremiumThresholdMs: config.warmupPremiumThresholdMs,
      warmupStandardThresholdMs: config.warmupStandardThresholdMs,
      degradeThresholdMultiplier:
          multiplier ?? config.degradeThresholdMultiplier,
      onQualityChanged: (_, _) {},
    );
  }

  test(
    'fast warm-up keeps Standard; sustained missed budget falls to Minimal',
    () {
      final controller = adapter();
      controller.simulateFrameTimings(frames(270, 12000));
      expect(controller.phase, AdaptivePhase.runtime);
      expect(controller.currentQuality, GlassQuality.standard);
      controller.simulateFrameTimings(frames(120, 19000));
      expect(controller.currentQuality, GlassQuality.standard);
      controller.simulateFrameTimings(frames(120, 19000));
      expect(controller.currentQuality, GlassQuality.minimal);
      // Immediate recovery is suppressed by the existing eight-second cooldown.
      controller.simulateFrameTimings(frames(1200, 6000));
      expect(controller.currentQuality, GlassQuality.minimal);
    },
  );

  test('slow warm-up falls to Minimal without Premium intermediate frames', () {
    final controller = adapter();
    controller.simulateFrameTimings(frames(270, 19000));
    expect(controller.currentQuality, GlassQuality.minimal);
  });

  test(
    'isolated slow window does not degrade; library default is unchanged',
    () {
      final controller = adapter();
      controller.simulateFrameTimings(frames(270, 12000));
      controller.simulateFrameTimings(frames(120, 19000));
      controller.simulateFrameTimings(frames(120, 12000));
      controller.simulateFrameTimings(frames(120, 19000));
      expect(controller.currentQuality, GlassQuality.standard);
      final legacy = adapter(multiplier: 1.5);
      legacy.simulateFrameTimings(frames(270, 12000));
      legacy.simulateFrameTimings(frames(240, 19000));
      expect(legacy.currentQuality, GlassQuality.standard);
      expect(const GlassAdaptiveScopeConfig().degradeThresholdMultiplier, 1.5);
    },
  );

  test('recovery is slower than degradation and can be disabled', () {
    final previousCooldown = GlassQualityAdapter.cooldownDuration;
    GlassQualityAdapter.cooldownDuration = Duration.zero;
    addTearDown(() => GlassQualityAdapter.cooldownDuration = previousCooldown);
    for (final allowStepUp in [true, false]) {
      final controller = adapter(allowStepUp: allowStepUp);
      controller.simulateFrameTimings(frames(270, 19000));
      controller.simulateFrameTimings(frames(9 * 120, 6000));
      expect(controller.currentQuality, GlassQuality.minimal);
      controller.simulateFrameTimings(frames(120, 6000));
      expect(
        controller.currentQuality,
        allowStepUp ? GlassQuality.standard : GlassQuality.minimal,
      );
    }
  });

  testWidgets(
    'quality changes retain child state, focus, geometry and settings',
    (tester) async {
      const settings = LiquidGlassSettings(
        glassColor: Color(0x33F4F4F4),
        blur: 6,
      );
      final controller = TextEditingController(text: 'Unsent draft');
      final focus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      Widget app(GlassQuality quality) => GlassAdaptiveScope(
        minQuality: quality,
        maxQuality: quality,
        initialQuality: quality,
        child: MaterialApp(
          home: Scaffold(
            body: AdaptiveLiquidGlassLayer(
              settings: settings,
              quality: GlassQuality.standard,
              child: SizedBox(
                width: 240,
                height: 100,
                child: TextField(controller: controller, focusNode: focus),
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(app(GlassQuality.standard));
      await tester.tap(find.byType(TextField));
      await tester.enterText(find.byType(TextField), 'Edited unsent draft');
      final state = tester.state(find.byType(TextField));
      final bounds = tester.getRect(find.byType(TextField));
      for (final tier in [GlassQuality.minimal, GlassQuality.standard]) {
        await tester.pumpWidget(app(tier));
        await tester.pump();
        expect(tester.state(find.byType(TextField)), same(state));
        expect(tester.getRect(find.byType(TextField)), bounds);
        expect(controller.text, 'Edited unsent draft');
        expect(focus.hasFocus, true);
        final inherited = tester.widget<InheritedLiquidGlass>(
          find.byType(InheritedLiquidGlass),
        );
        expect(inherited.settings, settings);
        expect(inherited.quality, tier);
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final tier in [GlassQuality.standard, GlassQuality.minimal]) {
    testWidgets(
      '${tier.name} anchored modal sheet opens and returns its result',
      (tester) async {
        GlassModalSheet.debugMorphSupportsBlending = true;
        addTearDown(() => GlassModalSheet.debugMorphSupportsBlending = null);
        String? result;
        await tester.pumpWidget(
          GlassAdaptiveScope(
            minQuality: tier,
            maxQuality: tier,
            initialQuality: tier,
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (context) {
                    return Center(
                      child: TextButton(
                        onPressed: () async {
                          result = await GlassModalSheet.show<String>(
                            context: context,
                            quality: GlassQuality.standard,
                            morphFromRect: const Rect.fromLTWH(
                              360,
                              280,
                              80,
                              44,
                            ),
                            halfSize: 240,
                            builder: (sheetContext) => TextButton(
                              onPressed: () =>
                                  Navigator.of(sheetContext).pop('accepted'),
                              child: const Text('Close sheet'),
                            ),
                          );
                        },
                        child: const Text('Open sheet'),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open sheet'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byType(LiquidGlassLayer), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Close sheet'));
        await tester.pumpAndSettle();
        expect(result, 'accepted');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '${tier.name} retains the high-contrast accessibility fallback',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                highContrast: true,
                disableAnimations: true,
              ),
              child: Scaffold(
                body: Center(
                  child: GlassContainer(
                    quality: tier,
                    useOwnLayer: true,
                    width: 160,
                    height: 60,
                    settings: const LiquidGlassSettings(
                      glassColor: Color(0x33F4F4F4),
                    ),
                    child: const Text('Readable action'),
                  ),
                ),
              ),
            ),
          ),
        );
        final colors = tester
            .widgetList<DecoratedBox>(find.byType(DecoratedBox))
            .map((widget) => widget.decoration)
            .whereType<BoxDecoration>()
            .map((decoration) => decoration.color)
            .whereType<Color>();
        expect(colors.any((color) => color.a >= .40 && color.a < 1), true);
        expect(find.text('Readable action'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '${tier.name} menu opens, selects once and closes without Premium layers',
      (tester) async {
        var selections = 0;
        await tester.pumpWidget(
          GlassAdaptiveScope(
            minQuality: tier,
            maxQuality: tier,
            initialQuality: tier,
            child: MaterialApp(
              home: Scaffold(
                body: Center(
                  child: GlassMenu(
                    quality: GlassQuality.standard,
                    trigger: const SizedBox(
                      width: 80,
                      height: 44,
                      child: Text('Open menu'),
                    ),
                    items: [
                      GlassMenuItem(title: 'Choose', onTap: () => selections++),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open menu'));
        await tester.pumpAndSettle();
        expect(find.byType(LiquidGlassLayer), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('Choose'));
        await tester.pumpAndSettle();
        expect(selections, 1);
        expect(find.text('Open menu'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '${tier.name} popover remains dismissible without Premium layers',
      (tester) async {
        var closed = 0;
        await tester.pumpWidget(
          GlassAdaptiveScope(
            minQuality: tier,
            maxQuality: tier,
            initialQuality: tier,
            child: MaterialApp(
              home: Scaffold(
                body: Center(
                  child: GlassPopover(
                    quality: GlassQuality.standard,
                    trigger: const SizedBox(
                      width: 80,
                      height: 44,
                      child: Text('Open panel'),
                    ),
                    popoverWidth: 240,
                    popoverHeight: 120,
                    onClose: () => closed++,
                    contentBuilder: (context, close) =>
                        TextButton(onPressed: close, child: const Text('Done')),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open panel'));
        await tester.pumpAndSettle();
        expect(find.byType(LiquidGlassLayer), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();
        expect(closed, 1);
        expect(find.text('Open panel'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
