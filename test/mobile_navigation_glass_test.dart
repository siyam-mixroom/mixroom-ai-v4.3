import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/providers/locale_provider.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  setUpAll(() async {
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  testWidgets(
    'phone dock has glass and retains geometry, order and callbacks',
    (tester) async {
      final locale = LocaleProvider();
      addTearDown(locale.dispose);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final selected = <MixroomMainTab>[];
      var adds = 0;
      for (final width in [320.0, 384.0, 600.0]) {
        final captureKey = GlobalKey();
        await tester.binding.setSurfaceSize(Size(width, 824));
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: locale,
            child: MaterialApp(
              home: Scaffold(
                body: RepaintBoundary(
                  key: captureKey,
                  child: Stack(
                    children: [
                      const Positioned.fill(
                        child: MixroomFigmaHomeBackground(),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: MixroomMainBottomDock(
                          selectedTab: MixroomMainTab.projects,
                          onTabSelected: selected.add,
                          onAddTap: () => adds++,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final dock = tester.widget<GlassContainer>(
          find.byKey(const ValueKey('mixroom-bottom-dock-glass')),
        );
        expect(dock.quality, GlassQuality.standard);
        expect(dock.settings!.glassColor, Colors.transparent);
        expect(
          dock.shape,
          const LiquidVerticalRoundedRectangle(topRadius: 39, bottomRadius: 0),
        );
        final gradient = tester.widget<DecoratedBox>(
          find.byKey(const ValueKey('mixroom-bottom-dock-gradient')),
        );
        final tint =
            (gradient.decoration as BoxDecoration).gradient! as LinearGradient;
        expect(tint.colors, [
          const Color.fromRGBO(25, 94, 160, .40),
          const Color.fromRGBO(244, 244, 244, .40),
        ]);
        expect(tint.begin, const Alignment(0, -2.125));
        expect(tint.end, const Alignment(0, 1.25));
        final dockRect = tester.getRect(find.byType(MixroomMainBottomDock));
        expect(dockRect.bottom, 824);
        final materialRect = tester.getRect(
          find.byKey(const ValueKey('mixroom-bottom-dock-glass')),
        );
        expect(materialRect.left, 12);
        expect(materialRect.right, width - 12);
        expect(materialRect.bottom, dockRect.bottom);
        final buttons = find.byType(MixroomShellRoundButton);
        expect(buttons, findsNWidgets(5));
        expect(find.byType(GlassButton), findsNWidgets(5));
        final widgets = tester
            .widgetList<MixroomShellRoundButton>(buttons)
            .toList();
        expect(widgets.map((w) => w.liquidGlass), everyElement(isTrue));
        expect(widgets.map((w) => w.assetPath).toList(), [
          kMixroomShellHomeAsset,
          kMixroomShellPlatformAsset,
          kMixroomShellAddAsset,
          kMixroomShellProjectsActiveAsset,
          kMixroomShellAccountAsset,
        ]);
        if (width == 384) {
          await tester.runAsync(() async {
            final boundary =
                captureKey.currentContext!.findRenderObject()
                    as RenderRepaintBoundary;
            final image = await boundary.toImage();
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            await File('/private/tmp/mobile-navigation-glass.png')
                .writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }
        for (var index = 0; index < 5; index++) {
          expect(
            tester.getSize(buttons.at(index)),
            Size(index == 2 ? 76 : 48, 48),
          );
          final rect = tester.getRect(buttons.at(index));
          expect(rect.left, greaterThanOrEqualTo(12));
          expect(rect.right, lessThanOrEqualTo(width - 12));
          await tester.tap(buttons.at(index));
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
      }
      expect(adds, 3);
      expect(selected, [
        for (var i = 0; i < 3; i++) ...[
          MixroomMainTab.home,
          MixroomMainTab.platform,
          MixroomMainTab.projects,
          MixroomMainTab.account,
        ],
      ]);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'glass round button keeps keyboard, disabled and reduced motion',
    (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Scaffold(
              body: Column(
                children: [
                  MixroomShellRoundButton(
                    liquidGlass: true,
                    icon: const Icon(Icons.home),
                    onTap: () => taps++,
                  ),
                  const MixroomShellRoundButton(
                    liquidGlass: true,
                    icon: Icon(Icons.add),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      final buttons = tester
          .widgetList<GlassButton>(find.byType(GlassButton))
          .toList();
      expect(buttons.first.interactionScale, 1);
      expect(buttons.first.stretch, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(taps, 1);
      await tester.tap(find.byType(MixroomShellRoundButton).last);
      await tester.pumpAndSettle();
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    },
  );
}
