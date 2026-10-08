import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

void main() {
  testWidgets(
    'mobile Standard shares explicit non-overlap captures',
    (tester) async {
      await tester.runAsync(LightweightLiquidGlass.preWarm);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BackdropGroup(
              child: Column(
                children: [
                  for (var i = 0; i < 2; i++)
                    const Padding(
                      padding: EdgeInsets.all(8),
                      child: GlassContainer(
                        quality: GlassQuality.standard,
                        useOwnLayer: true,
                        width: 150,
                        height: 60,
                        child: Center(child: Text('Card')),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final layers = <BackdropFilterLayer>[];
      void visit(Layer layer) {
        if (layer is BackdropFilterLayer) layers.add(layer);
        if (layer is ContainerLayer) {
          for (
            Layer? child = layer.firstChild;
            child != null;
            child = child.nextSibling
          ) {
            visit(child);
          }
        }
      }

      visit(tester.binding.renderViews.first.debugLayer!);
      expect(layers, hasLength(2));
      expect(layers.map((layer) => layer.backdropKey).toSet(), hasLength(1));
      expect(layers.first.backdropKey, isNotNull);
      expect(find.byType(LiquidGlassLayer), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'Standard grouping preserves mixed card tints and pixels',
    (tester) async {
      await tester.runAsync(LightweightLiquidGlass.preWarm);
      Future<List<int>> pixels(bool grouped) async {
        final cards = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final color in [
              const Color(0x33F4F4F4),
              const Color(0x990095FF),
            ])
              Padding(
                padding: const EdgeInsets.all(12),
                child: GlassContainer(
                  quality: GlassQuality.standard,
                  useOwnLayer: true,
                  settings: LiquidGlassSettings(glassColor: color, blur: 6),
                  width: 180,
                  height: 60,
                  child: const Center(child: Text('Card')),
                ),
              ),
          ],
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: RepaintBoundary(
                  key: const ValueKey('pixels'),
                  child: SizedBox(
                    width: 240,
                    height: 190,
                    child: Stack(
                      children: [
                        const Positioned.fill(
                          child: CustomPaint(painter: _Backdrop()),
                        ),
                        Center(
                          child: grouped ? BackdropGroup(child: cards) : cards,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('pixels')),
        );
        return (await tester.runAsync(() async {
          final image = await boundary.toImage();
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

      final reference = await pixels(false);
      final grouped = await pixels(true);
      expect(grouped, orderedEquals(reference));
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'Standard portal never shares its host capture',
    (tester) async {
      await tester.runAsync(LightweightLiquidGlass.preWarm);
      final controller = OverlayPortalController();
      const card = GlassContainer(
        quality: GlassQuality.standard,
        useOwnLayer: true,
        width: 120,
        height: 50,
        child: Text('Card'),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BackdropGroup(
              child: Column(
                children: [
                  card,
                  OverlayPortal(
                    controller: controller,
                    overlayChildBuilder: (_) =>
                        const Positioned(left: 40, top: 40, child: card),
                    child: const SizedBox(width: 120, height: 50),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      controller.show();
      await tester.pumpAndSettle();
      final keys = <BackdropKey?>[];
      void visit(Layer layer) {
        if (layer is BackdropFilterLayer) keys.add(layer.backdropKey);
        if (layer is ContainerLayer) {
          for (
            Layer? child = layer.firstChild;
            child != null;
            child = child.nextSibling
          ) {
            visit(child);
          }
        }
      }

      visit(tester.binding.renderViews.first.debugLayer!);
      expect(keys, hasLength(2));
      expect(keys.where((key) => key == null), hasLength(1));
      expect(keys.whereType<BackdropKey>(), hasLength(1));
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets('normal builds reject shader ablation', (tester) async {
    expect(
      () => LightweightLiquidGlass.diagnosticShaderPaintingDisabled = true,
      throwsStateError,
    );
  });
}

class _Backdrop extends CustomPainter {
  const _Backdrop();
  @override
  void paint(Canvas canvas, Size size) {
    for (var x = 0.0; x < size.width; x += 12) {
      canvas.drawRect(
        Rect.fromLTWH(x, 0, 12, size.height),
        Paint()
          ..color = (x / 12).round().isEven
              ? const Color(0xFF195EA0)
              : const Color(0xFF060D18),
      );
    }
  }

  @override
  bool shouldRepaint(_Backdrop oldDelegate) => false;
}
