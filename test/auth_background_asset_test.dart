import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/helpers/platform_capabilities.dart';
import 'package:mixroom/widgets/auth_figma_shell.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('macOS auth back button clears the native title bar', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      expect(mixroomAuthCornerControlTopInset(), 36);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  test('non-macOS auth back button keeps its original inset', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      expect(mixroomAuthCornerControlTopInset(), 10);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('desktop auth uses the wide optimized background', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    PlatformCapabilities.debugResetForCurrentPlatform();
    try {
      await tester.pumpWidget(
        const MaterialApp(
          home: SizedBox.expand(child: MixroomAuthBackground()),
        ),
      );

      final image = tester.widget<Image>(find.byType(Image));
      expect(
        (image.image as AssetImage).assetName,
        kMixroomDesktopAuthBackgroundAsset,
      );
      expect(image.fit, BoxFit.cover);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      PlatformCapabilities.debugResetForCurrentPlatform();
    }
  });

  testWidgets('macOS launch composes the Figma landscape artwork', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      await tester.pumpWidget(
        const MaterialApp(home: SizedBox.expand(child: MixroomLaunchSplash())),
      );

      final assetNames = tester
          .widgetList<Image>(find.byType(Image))
          .map((image) => (image.image as AssetImage).assetName);
      expect(assetNames, contains(kMixroomDesktopAuthBackgroundAsset));
      expect(assetNames, contains(kMixroomLaunchWaveformAsset));
      expect(assetNames, contains(kMixroomWordmarkAsset));

      final figmaBackgroundFrame = tester
          .widgetList<FractionallySizedBox>(find.byType(FractionallySizedBox))
          .singleWhere(
            (box) =>
                box.heightFactor ==
                kMixroomFigmaLandscapeBackgroundHeightFactor,
          );
      expect(figmaBackgroundFrame.widthFactor, 1);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('auth credentials use restrained Figma-matched liquid glass', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: MixroomGlassPanel(
            child: const SizedBox(width: 348, height: 116),
          ),
        ),
      ),
    );

    final glass = tester.widget<GlassContainer>(find.byType(GlassContainer));
    expect(glass.useOwnLayer, isTrue);
    expect(glass.quality, GlassQuality.standard);
    expect(glass.settings?.glassColor, kMixroomAuthGlassTint);
    expect(glass.settings?.bodyMode, GlassBodyMode.adaptive);
    expect(glass.settings?.thickness, 20);
    expect(glass.settings?.blur, 5);
    expect(glass.settings?.ambientRim, 0);
    expect(glass.settings?.fresnelStrength, 1);
    expect(glass.settings?.refractiveIndex, 1.2);
    expect(glass.shape, isA<LiquidRoundedRectangle>());

    final shape = glass.shape as LiquidRoundedRectangle;
    expect(shape.borderRadius, 24);
    expect(shape.side.color, kMixroomAuthGlassBorder);
  });

  testWidgets('sign-in CTA uses translucent standard liquid glass', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: MixroomGlassPillButton(
            label: 'Sign In',
            width: 124,
            onTap: () {},
          ),
        ),
      ),
    );

    final glass = tester.widget<GlassButton>(find.byType(GlassButton));
    expect(glass.width, 124);
    expect(glass.height, 48);
    expect(glass.useOwnLayer, isTrue);
    expect(glass.quality, GlassQuality.standard);
    expect(glass.style, GlassButtonStyle.filled);
    expect(glass.settings, kMixroomAuthButtonGlassSettings);
    expect(glass.settings?.glassColor, kMixroomAuthButtonGlassTint);
    expect(glass.settings?.bodyMode, GlassBodyMode.adaptive);
    expect(glass.shape, isA<LiquidRoundedRectangle>());

    final shape = glass.shape as LiquidRoundedRectangle;
    expect(shape.side, BorderSide.none);
  });

  testWidgets('sign-in fields use the Figma text and eye insets', (
    tester,
  ) async {
    final emailController = TextEditingController();
    final passwordController = TextEditingController();
    addTearDown(emailController.dispose);
    addTearDown(passwordController.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 348,
              child: MixroomSignInFieldsCard(
                emailController: emailController,
                passwordController: passwordController,
                hidePassword: true,
                onEmailChanged: (_) {},
                onPasswordChanged: (_) {},
                onTogglePasswordVisibility: () {},
              ),
            ),
          ),
        ),
      ),
    );

    final fields = tester
        .widgetList<TextField>(find.byType(TextField))
        .toList();
    expect(fields, hasLength(2));
    expect(
      fields.first.decoration?.contentPadding,
      const EdgeInsets.fromLTRB(23, 22, 23, 14),
    );
    expect(
      fields.last.decoration?.suffixIconConstraints,
      const BoxConstraints.tightFor(width: 66, height: 58),
    );

    final eye = tester.widget<SvgPicture>(
      find.descendant(
        of: find.byType(IconButton),
        matching: find.byType(SvgPicture),
      ),
    );
    expect(eye.width, 20);
    expect(eye.height, 14);
    expect(tester.getSize(find.byType(IconButton)), const Size(40, 40));

    final divider = tester.widget<Divider>(find.byType(Divider));
    expect(divider.indent, 23);
    expect(divider.endIndent, 23);

    final panel = tester.widget<GlassContainer>(find.byType(GlassContainer));
    final panelShape = panel.shape as LiquidRoundedRectangle;
    expect(panelShape.side.color, Colors.transparent);
  });
}
