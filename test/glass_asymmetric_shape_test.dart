import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

void main() {
  testWidgets(
    'Standard rectangular glass preserves square bottom corners and rim',
    (tester) async {
      await tester.runAsync(LightweightLiquidGlass.preWarm);

      Future<List<int>> lowerHalfPixels(LiquidShape shape) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: RepaintBoundary(
                key: const ValueKey('asymmetric-glass'),
                child: SizedBox(
                  width: 160,
                  height: 110,
                  child: ColoredBox(
                    color: Colors.black,
                    child: Padding(
                      padding: const EdgeInsets.all(5),
                      child: GlassContainer(
                        useOwnLayer: true,
                        quality: GlassQuality.standard,
                        shape: shape,
                        settings: const LiquidGlassSettings(
                          glassColor: Color.fromRGBO(244, 244, 244, .40),
                        ),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('asymmetric-glass')),
        );
        return (await tester.runAsync(() async {
          final image = await boundary.toImage();
          try {
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            );
            return bytes!.buffer.asUint8List().sublist(160 * 55 * 4);
          } finally {
            image.dispose();
          }
        }))!;
      }

      // The existing asymmetric superellipse path already passes separate
      // corner radii to the shader. Both shapes have the same straight lower
      // half; only their top-corner clipping differs.
      final expected = await lowerHalfPixels(
        const LiquidVerticalRoundedSuperellipse(topRadius: 39, bottomRadius: 0),
      );
      final actual = await lowerHalfPixels(
        const LiquidVerticalRoundedRectangle(topRadius: 39, bottomRadius: 0),
      );
      expect(actual.length, expected.length);
      var maximumChannelDifference = 0;
      for (var i = 0; i < actual.length; i++) {
        final difference = (actual[i] - expected[i]).abs();
        if (difference > maximumChannelDifference) {
          maximumChannelDifference = difference;
        }
      }
      // ClipRRect and ClipRSuperellipse differ by one quantization step at
      // straight antialiased edges. A rounded lower rim differed by 21+.
      expect(maximumChannelDifference, lessThanOrEqualTo(2));
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
