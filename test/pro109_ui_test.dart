import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/models/app_update_policy.dart';
import 'package:mixroom/widgets/auth_figma_shell.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';
import 'package:mixroom/widgets/soft_update_dialog.dart';

void main() {
  final output = Platform.environment['PRO109_UI_ARTIFACTS'];
  setUpAll(() async {
    if (output != null) {
      await (FontLoader('Pretendard')
            ..addFont(rootBundle.load('assets/fonts/Pretendard-Regular.otf'))
            ..addFont(rootBundle.load('assets/fonts/Pretendard-Bold.otf')))
          .load();
    }
  });
  for (final size in [
    const Size(390, 844),
    const Size(1024, 768),
    const Size(1280, 800),
  ]) {
    for (final force in [false, true]) {
      testWidgets(
        'update dialog fits $size force=$force with readable primary text',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = size;
          await tester.binding.setSurfaceSize(size);
          final key = GlobalKey();
          try {
            await tester.pumpWidget(
              MaterialApp(
                home: RepaintBoundary(
                  key: key,
                  child: Scaffold(
                    backgroundColor: const Color(0xFF090909),
                    body: SoftUpdateDialog(
                      decision: AppUpdateDecision(
                        type: force
                            ? AppUpdatePromptType.force
                            : AppUpdatePromptType.soft,
                        currentVersion: '1.4.0',
                        latestVersion: '1.4.1',
                        minSupportedVersion: '1.3.0',
                        storeUrl: 'https://mixroom.app',
                        promptCadenceHours: 24,
                      ),
                      onUpdatePressed: () {},
                      onLaterPressed: () {},
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(find.byType(MixroomShellDialog), findsOneWidget);
            final update = find.widgetWithText(
              MixroomShellDialogButton,
              'Update now',
            );
            expect(
              tester.widget<MixroomShellDialogButton>(update).accent,
              isTrue,
            );
            final labelStyle = DefaultTextStyle.of(
              tester.element(find.text('Update now')),
            ).style;
            expect(labelStyle.color, const Color(0xFFF4F4F4));
            expect(find.text('Later'), force ? findsNothing : findsOneWidget);
            expect(tester.takeException(), isNull);
            if (output != null) {
              await _capture(
                tester,
                key,
                '$output/update-${size.width.toInt()}-$force.png',
              );
            }
          } finally {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
            await tester.binding.setSurfaceSize(null);
          }
        },
      );
    }
  }
  for (final size in [
    const Size(390, 844),
    const Size(430, 932),
    const Size(1024, 768),
    const Size(1194, 834),
    const Size(1280, 800),
    const Size(844, 390),
  ]) {
    testWidgets('iOS launch stays branded during authentication at $size', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      await tester.binding.setSurfaceSize(size);
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        final key = GlobalKey();
        await tester.pumpWidget(
          MaterialApp(
            home: RepaintBoundary(
              key: key,
              child: const AnimatedSwitcher(
                duration: Duration(milliseconds: 320),
                child: MixroomLaunchSplash(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final image = tester.widget<Image>(find.byType(Image));
        await tester.runAsync(
          () => precacheImage(image.image, key.currentContext!),
        );
        await tester.pumpAndSettle();
        expect(
          (image.image as AssetImage).assetName,
          size.shortestSide >= 600
              ? 'ios/Runner/Assets.xcassets/LaunchBackground.imageset/background-ipad.png'
              : kMixroomLaunchSplashAsset,
        );
        expect(tester.getRect(find.byType(Image)), Offset.zero & size,
          reason: 'The splash must fill the auth switcher without side borders.');
        if (output != null)
          await _capture(
            tester,
            key,
            '$output/splash-${size.width.toInt()}.png',
          );
        expect(tester.takeException(), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = null;
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.binding.setSurfaceSize(null);
      }
    });
  }
}

Future<void> _capture(WidgetTester tester, GlobalKey key, String path) async {
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final shot = await boundary.toImage();
    final bytes = (await shot.toByteData(format: ui.ImageByteFormat.png))!;
    await File(path).parent.create(recursive: true);
    await File(path).writeAsBytes(bytes.buffer.asUint8List());
    shot.dispose();
  });
}
