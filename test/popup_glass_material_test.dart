import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/widgets/account_glass_ui.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';
import 'package:mixroom/widgets/editor_popup_ui.dart';
import 'package:mixroom/widgets/popup_glass_material.dart';

Widget host(Widget child, {GlassQuality quality = GlassQuality.standard}) =>
    MaterialApp(
      home: GlassAdaptiveScope(
        minQuality: quality,
        maxQuality: quality,
        initialQuality: quality,
        allowStepUp: false,
        child: Center(child: SizedBox(width: 300, child: child)),
      ),
    );

void main() {
  testWidgets(
    'popup material preserves the original frosted recipe on every platform',
    (tester) async {
      for (final surface in [
        const EditorPopupSurface(child: Text('Popup')),
        const MixroomFeedbackSurface(child: Text('Popup')),
      ]) {
        await tester.pumpWidget(host(surface));
        final glass = tester.widget<GlassContainer>(
          find.byType(GlassContainer),
        );
        expect(glass.quality, GlassQuality.standard);
        expect(glass.settings!.blur, const LiquidGlassSettings().blur);
        expect(
          glass.settings!.saturation,
          const LiquidGlassSettings().saturation,
        );
        expect(glass.shape, const LiquidRoundedRectangle(borderRadius: 24));
        expect(find.text('Popup'), findsOneWidget);
      }
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.macOS,
    }),
  );

  testWidgets(
    'mobile feedback material does not flatten Profile content',
    (tester) async {
      await tester.pumpWidget(
        host(const AccountGlassSurface(child: Text('Profile draft'))),
      );
      final glass = tester.widget<GlassContainer>(find.byType(GlassContainer));
      expect(glass.quality, GlassQuality.standard);
      expect(glass.settings!.blur, const LiquidGlassSettings().blur);
      expect(glass.settings!.glassColor, kAccountGlassTint);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'mobile popup tint and backer remain unchanged in both tiers',
    (tester) async {
      for (final quality in [GlassQuality.standard, GlassQuality.minimal]) {
        await tester.pumpWidget(
          host(
            const EditorPopupSurface(child: Text('Readable')),
            quality: quality,
          ),
        );
        final glass = tester.widget<GlassContainer>(
          find.byType(GlassContainer),
        );
        expect(glass.settings!.glassColor, EditorPopupStyle.panelTint);
        expect(glass.settings!.backerColor, EditorPopupStyle.backer);
        expect(glass.quality, GlassQuality.standard);
        expect(glass.settings!.blur, const LiquidGlassSettings().blur);
        if (quality == GlassQuality.minimal) {
          // A quality downgrade must keep the frost, not flatten the popup.
          expect(
            find.byWidgetPredicate((w) => w is BackdropFilter && w.enabled),
            findsOneWidget,
          );
        }
      }
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'mobile reveal uses short unscaled fade without content blur',
    (tester) async {
      await tester.pumpWidget(
        host(
          const EditorPopupReveal(
            child: EditorPopupSurface(child: Text('Opening')),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 40));
      final transition = tester.widget<GlassMaterializeTransition>(
        find.byType(GlassMaterializeTransition),
      );
      expect(transition.scaleFrom, 1);
      expect(transition.contentSigma, 0);
      expect(
        find.byWidgetPredicate((w) => w is ImageFiltered && w.enabled),
        findsNothing,
      );
      await tester.pump(const Duration(milliseconds: 120));
      expect(transition.animation.value, 1);
      expect(PopupGlassMaterial.duration, const Duration(milliseconds: 160));
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets('compact popup motion is limited to native mobile platforms', (
    tester,
  ) async {
    expect(
      PopupGlassMaterial.fastMotion,
      defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS,
    );
    const recipe = LiquidGlassSettings(blur: 7, saturation: 1.2);
    expect(identical(PopupGlassMaterial.settings(recipe), recipe), isTrue);
  }, variant: TargetPlatformVariant.all());

  testWidgets(
    'mobile popup reveal respects reduced motion',
    (tester) async {
      await tester.pumpWidget(
        host(
          const MediaQuery(
            data: MediaQueryData(disableAnimations: true),
            child: EditorPopupReveal(
              child: EditorPopupSurface(child: Text('Immediate popup')),
            ),
          ),
        ),
      );
      expect(find.byType(GlassMaterializeTransition), findsNothing);
      expect(find.text('Immediate popup'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'mobile editor and feedback dialogs fade and dismiss normally',
    (tester) async {
      for (final editor in [true, false]) {
        int? result;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  Widget dialog(BuildContext context) => Center(
                    child: TextButton(
                      onPressed: () => Navigator.of(context).pop(7),
                      child: const Text('Close popup'),
                    ),
                  );
                  result = editor
                      ? await showEditorGlassDialog<int>(
                          context: context,
                          builder: dialog,
                        )
                      : await showMixroomFeedbackDialog<int>(
                          context: context,
                          builder: dialog,
                        );
                },
                child: const Text('Open popup'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open popup'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        final transition = tester.widget<GlassMaterializeTransition>(
          find.byType(GlassMaterializeTransition),
        );
        expect(transition.scaleFrom, 1);
        expect(transition.contentSigma, 0);
        await tester.pump(const Duration(milliseconds: 80));
        expect(transition.animation.value, 1);
        await tester.tap(find.text('Close popup'));
        await tester.pumpAndSettle();
        expect(find.text('Close popup'), findsNothing);
        expect(result, 7);
        expect(tester.takeException(), isNull);
      }
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
