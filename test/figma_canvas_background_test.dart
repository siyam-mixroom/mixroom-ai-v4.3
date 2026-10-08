import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';

void main() {
  testWidgets('Figma artwork stays bottom-anchored without color washes', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.runAsync(() async {
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await precacheImage(
        const AssetImage(kMixroomFigmaHomeBackgroundAsset),
        tester.element(find.byType(SizedBox).first),
      );
    });

    for (final size in [
      const Size(1387, 969),
      const Size(1360, 788),
      const Size(1180, 720),
      const Size(1024, 768),
      const Size(390, 844),
    ]) {
      tester.view.physicalSize = size;
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => taps++,
            child: const IgnorePointer(child: MixroomFigmaHomeBackground()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final background = find.byType(MixroomFigmaHomeBackground);
      final image = find.descendant(
        of: background,
        matching: find.byType(Image),
      );
      final imageWidget = tester.widget<Image>(image);
      expect(
        (imageWidget.image as AssetImage).assetName,
        kMixroomFigmaHomeBackgroundAsset,
      );
      expect(imageWidget.fit, BoxFit.fitWidth);
      expect(imageWidget.alignment, Alignment.bottomCenter);
      expect(tester.getSize(image).width, size.width);
      expect(
        tester.getSize(image).height,
        closeTo(size.width * 485 / 1387, .01),
      );
      expect(tester.getBottomLeft(image).dy, size.height);
      final canvas = tester.widget<ColoredBox>(
        find.descendant(of: background, matching: find.byType(ColoredBox)),
      );
      expect(canvas.color, const Color(0xFF020402));
      expect(
        find.descendant(of: background, matching: find.byType(Opacity)),
        findsNothing,
      );
      expect(
        find.descendant(of: background, matching: find.byType(DecoratedBox)),
        findsNothing,
      );
      await tester.tapAt(tester.getCenter(background));
      await tester.pump();
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    }
  });
}
