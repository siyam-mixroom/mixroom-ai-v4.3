import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

const _innerKey = ValueKey('nested-material');
const _settings = LiquidGlassSettings(
  glassColor: Color.fromRGBO(244, 244, 244, .8),
  blur: 6,
  saturation: 1.5,
);

Widget _scene({
  bool highContrast = false,
  bool platformView = false,
  bool nested = true,
  double parentBlur = 6,
  double visibility = 1,
  VoidCallback? onTap,
}) {
  final inner = GlassContainer(
    key: _innerKey,
    quality: GlassQuality.minimal,
    useOwnLayer: true,
    platformViewBackdrop: platformView,
    settings: _settings.copyWith(visibility: visibility),
    width: 100,
    height: 44,
    child: GestureDetector(
      onTap: onTap,
      child: const Center(child: Text('Select')),
    ),
  );
  return MaterialApp(
    home: Scaffold(
      body: GlassAccessibilityScope(
        reduceTransparency: highContrast,
        child: Center(
          child: nested
              ? GlassContainer(
                  quality: GlassQuality.minimal,
                  useOwnLayer: true,
                  settings: _settings.copyWith(blur: parentBlur),
                  width: 200,
                  height: 100,
                  child: Center(child: inner),
                )
              : inner,
        ),
      ),
    ),
  );
}

Finder get _innerFilters => find.descendant(
  of: find.byKey(_innerKey),
  matching: find.byType(BackdropFilter),
);

void main() {
  void iosTestWidgets(String description, WidgetTesterCallback callback) {
    testWidgets(
      description,
      callback,
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }

  void mobileTestWidgets(String description, WidgetTesterCallback callback) {
    testWidgets(
      description,
      callback,
      variant: TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );
  }

  int minimalFilters() => 1;

  Widget cards({
    required bool grouped,
    bool highContrast = false,
    List<Color>? colors,
  }) {
    final column = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < 2; i++)
          Padding(
            padding: EdgeInsets.all(10),
            child: GlassContainer(
              quality: GlassQuality.minimal,
              useOwnLayer: true,
              settings: _settings.copyWith(glassColor: colors?[i]),
              width: 180,
              height: 50,
              child: const Center(child: Text('Card')),
            ),
          ),
      ],
    );
    return MaterialApp(
      home: Scaffold(
        body: GlassAccessibilityScope(
          reduceTransparency: highContrast,
          child: Center(
            child: RepaintBoundary(
              key: const ValueKey('card-capture'),
              child: SizedBox(
                width: 220,
                height: 160,
                child: Stack(
                  children: [
                    const Positioned.fill(
                      child: CustomPaint(painter: _Backdrop()),
                    ),
                    Center(
                      child: grouped ? BackdropGroup(child: column) : column,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('Android composed frost preserves its desktop reference pixels', (
    tester,
  ) async {
    Future<List<int>> pixels(
      TargetPlatform platform,
      bool grouped,
      List<Color> colors,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      await tester.pumpWidget(cards(grouped: grouped, colors: colors));
      await tester.pumpAndSettle();
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('card-capture')),
      );
      return (await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        try {
          final data = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          return data!.buffer.asUint8List().toList();
        } finally {
          image.dispose();
        }
      }))!;
    }

    try {
      for (final colors in <List<Color>>[
        [const Color(0x33F4F4F4), const Color(0xCCF4F4F4)],
        [const Color(0x33195EA0), const Color(0x990095FF)],
      ]) {
        final reference = await pixels(TargetPlatform.macOS, false, colors);
        final composed = await pixels(TargetPlatform.android, false, colors);
        void compare(List<int> actual) {
          var largest = 0;
          var total = 0;
          for (var i = 0; i < reference.length; i++) {
            final delta = (actual[i] - reference[i]).abs();
            if (delta > largest) largest = delta;
            total += delta;
          }
          // Removing intermediate 8-bit surfaces changes rounding, not tint.
          expect(
            largest,
            lessThanOrEqualTo(3),
            reason: 'At most 3/255 from intermediate-surface rounding.',
          );
          expect(total / reference.length, lessThan(.25));
        }

        compare(composed);
        compare(await pixels(TargetPlatform.android, true, colors));
        final filters = tester.widgetList<BackdropFilter>(
          find.byType(BackdropFilter),
        );
        expect(filters, hasLength(2));
        expect(filters.map((f) => f.backdropGroupKey).toSet(), hasLength(1));
        expect(filters.first.backdropGroupKey, isNotNull);
      }
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop Minimal retains its saturation stage', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      await tester.pumpWidget(cards(grouped: true));
      final filters = tester.widgetList<BackdropFilter>(find.byType(BackdropFilter));
      expect(filters, hasLength(4));
      expect(filters.where((filter) => filter.filter is ui.ColorFilter), hasLength(2));
      expect(filters.where((filter) => filter.filter is ui.ColorFilter)
        .every((filter) => filter.backdropGroupKey == null), isTrue);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  iosTestWidgets(
    'ordinary mobile Minimal shares blur without local saturation passes',
    (tester) async {
      await tester.pumpWidget(cards(grouped: true));
      final filters = tester.widgetList<BackdropFilter>(
        find.byType(BackdropFilter),
      );
      expect(filters, hasLength(2));
      final blurKeys = filters
          .where((filter) => filter.filter is! ui.ColorFilter)
          .map((filter) => filter.backdropGroupKey)
          .toSet();
      expect(blurKeys, hasLength(1));
      expect(blurKeys.single, isNotNull);
      expect(
        filters
            .where((filter) => filter.filter is ui.ColorFilter)
            .every((filter) => filter.backdropGroupKey == null),
        true,
      );
      expect(filters.where((filter) => filter.filter is ui.ColorFilter), isEmpty);
      await tester.pumpWidget(cards(grouped: true, highContrast: true));
      expect(
        tester
            .widgetList<BackdropFilter>(find.byType(BackdropFilter))
            .every((filter) => filter.backdropGroupKey == null),
        true,
      );
    },
  );

  iosTestWidgets('shared blur preserves rendered card pixels', (tester) async {
    Future<List<int>> pixels(bool grouped) async {
      await tester.pumpWidget(cards(grouped: grouped));
      await tester.pumpAndSettle();
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('card-capture')),
      );
      return (await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        try {
          final data = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          return data!.buffer.asUint8List().toList();
        } finally {
          image.dispose();
        }
      }))!;
    }

    expect(await pixels(true), await pixels(false));
    expect(tester.takeException(), isNull);
  });

  mobileTestWidgets(
    'a menu opened from a glass host retains its own backdrop',
    (tester) async {
      var selected = 0;
      final menuApp = GlassAdaptiveScope(
        minQuality: GlassQuality.minimal,
        maxQuality: GlassQuality.minimal,
        initialQuality: GlassQuality.minimal,
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: GlassContainer(
                quality: GlassQuality.minimal,
                useOwnLayer: true,
                settings: _settings,
                width: 200,
                height: 100,
                child: Center(
                  child: GlassMenu(
                    quality: GlassQuality.standard,
                    settings: _settings,
                    trigger: const SizedBox(
                      width: 100,
                      height: 44,
                      child: Text('Open menu'),
                    ),
                    items: [
                      GlassMenuItem(title: 'Choose', onTap: () => selected++),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(BackdropGroup(child: menuApp));
      await tester.tap(find.text('Open menu'));
      await tester.pumpAndSettle();
      // The overlay resets the host's inherited material. It is not painted
      // inside that host, so sharing its blur would be a visual regression.
      expect(
        find.byType(BackdropFilter).evaluate().length,
        greaterThanOrEqualTo(2 * minimalFilters()),
      );
      expect(
        tester
            .widgetList<BackdropFilter>(find.byType(BackdropFilter))
            .where((filter) => filter.backdropGroupKey != null),
        hasLength(1),
        reason: 'Only the host shares the blur key, not the escaped overlay.',
      );
      await tester.tap(find.text('Choose'));
      await tester.pumpAndSettle();
      expect(selected, 1);
      expect(find.byType(BackdropFilter), findsNWidgets(minimalFilters()));
      expect(tester.takeException(), isNull);
    },
  );

  mobileTestWidgets(
    'nested Minimal reuses the outer frost without extra backdrop reads',
    (tester) async {
      var taps = 0;
      await tester.pumpWidget(_scene(onTap: () => taps++));
      expect(find.byType(BackdropFilter), findsNWidgets(minimalFilters()));
      expect(_innerFilters, findsNothing);
      expect(tester.getSize(find.byKey(_innerKey)), const Size(100, 44));
      final fills = tester.widgetList<DecoratedBox>(
        find.descendant(
          of: find.byKey(_innerKey),
          matching: find.byType(DecoratedBox),
        ),
      );
      expect(
        fills
            .map((box) => box.decoration)
            .whereType<ShapeDecoration>()
            .any((decoration) => decoration.color == _settings.glassColor),
        true,
        reason: 'Reuse blur, not a different vibrancy alpha or selected tint.',
      );
      await tester.tap(find.text('Select'));
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    },
  );

  mobileTestWidgets('standalone Minimal retains its blur and tint', (
    tester,
  ) async {
    await tester.pumpWidget(_scene(nested: false));
    expect(_innerFilters, findsNWidgets(minimalFilters()));
    expect(find.byType(LiquidGlassLayer), findsNothing);
  });

  mobileTestWidgets('zero-blur parent cannot remove a child backdrop', (
    tester,
  ) async {
    await tester.pumpWidget(_scene(parentBlur: 0));
    expect(_innerFilters, findsNWidgets(minimalFilters()));
    expect(tester.takeException(), isNull);
  });

  mobileTestWidgets('nested high-contrast fallback is not weakened', (
    tester,
  ) async {
    await tester.pumpWidget(_scene(highContrast: true));
    expect(_innerFilters, findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  mobileTestWidgets('platform-view frost retains the live backdrop route', (
    tester,
  ) async {
    await tester.pumpWidget(_scene(platformView: true));
    expect(_innerFilters, findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  mobileTestWidgets('fully dematerialized nested surface stays invisible', (
    tester,
  ) async {
    await tester.pumpWidget(_scene(visibility: 0));
    expect(_innerFilters, findsNothing);
    final opacity = tester.widget<Opacity>(
      find
          .descendant(of: find.byKey(_innerKey), matching: find.byType(Opacity))
          .first,
    );
    expect(opacity.opacity, 0);
    expect(tester.takeException(), isNull);
  });
}

class _Backdrop extends CustomPainter {
  const _Backdrop();
  @override
  void paint(Canvas canvas, Size size) {
    for (var x = 0; x < size.width; x += 8) {
      canvas.drawRect(
        Rect.fromLTWH(x.toDouble(), 0, 8, size.height),
        Paint()..color = (x ~/ 8).isEven ? Colors.blue : Colors.orange,
      );
    }
  }

  @override
  bool shouldRepaint(_Backdrop oldDelegate) => false;
}
