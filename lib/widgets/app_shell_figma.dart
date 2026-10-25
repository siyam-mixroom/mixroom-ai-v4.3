import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/helpers/orientation_policy.dart';
import 'package:mixroom/helpers/platform_capabilities.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/models/feedback_models.dart';

import 'editor_window_drag_exclusion.dart';
import 'popup_glass_material.dart';

const String kMixroomShellBackgroundAsset =
    'assets/app_shell/shell_background.webp';
const String kMixroomFigmaHomeBackgroundAsset =
    'assets/app_shell/figma_home_background.webp';
const String kMixroomShellBrandMarkAsset = 'assets/app_shell/brand_mark.png';
const String kMixroomShellWordmarkAsset = 'assets/app_shell/wordmark.png';
const String kMixroomShortWhiteLogoAsset = 'assets/short_white.png';
const String kMixroomShellHomeAsset = 'assets/app_shell/nav_home.svg';
const String kMixroomShellHomeActiveAsset =
    'assets/app_shell/nav_home_active.svg';
const String kMixroomShellPlatformAsset = 'assets/app_shell/nav_platform.svg';
const String kMixroomShellPlatformActiveAsset =
    'assets/app_shell/nav_platform_active.svg';
const String kMixroomShellAddAsset = 'assets/app_shell/nav_add.svg';
const String kMixroomShellProjectsAsset = 'assets/app_shell/nav_projects.svg';
const String kMixroomShellProjectsActiveAsset =
    'assets/app_shell/nav_projects_active.svg';
const String kMixroomShellAccountAsset = 'assets/app_shell/nav_account.svg';
const String kMixroomShellAccountActiveAsset =
    'assets/app_shell/nav_account_active.svg';
const String kMixroomShellFilterAsset = 'assets/app_shell/projects_filter.svg';
const String kMixroomShellImportAsset = 'assets/app_shell/import_icon.svg';
const String kMixroomShellCheckboxCheckedAsset =
    'assets/app_shell/checkbox_checked.svg';
const String kMixroomShellProfileAvatarAsset =
    'assets/app_shell/profile_avatar.svg';
const String kMixroomShellAccountProfileHeadAsset =
    'assets/app_shell/account_profile_head.svg';
const String kMixroomShellAccountEditPencilAsset =
    'assets/app_shell/account_edit_pencil.svg';
const String kMixroomShellAccountEditCheckAsset =
    'assets/app_shell/account_edit_check.svg';

const double kMixroomMainDockHeight = 80;
const double kMixroomMainDockOverlapInset = 98;
const double kMixroomDesktopRailWidth = 80;
const double kMixroomDesktopTitleBarHeight = 34;

const double _kMixroomBrandMarkAspectRatio = 2616 / 1644;
const double _kMixroomWordmarkAspectRatio = 4096 / 591;

// Figma mobile Rectangle 150: the paint's 50% opacity multiplies its
// 80%-alpha stops. Its transform maps y to t = 1/3 + (16/27)*y.
const LinearGradient _kMixroomDockGradient = LinearGradient(
  begin: Alignment(0, -2.125),
  end: Alignment(0, 1.25),
  colors: [
    Color.fromRGBO(25, 94, 160, 0.40),
    Color.fromRGBO(244, 244, 244, 0.40),
  ],
);
const LiquidVerticalRoundedRectangle _kMixroomDockShape =
    LiquidVerticalRoundedRectangle(topRadius: 39, bottomRadius: 0);
const Color _kMixroomDockInactiveTint = Color.fromRGBO(244, 244, 244, 0.20);

const Color _kMixroomRailInactiveIconColor = Color.fromRGBO(
  244,
  244,
  244,
  0.70,
);
const Color _kMixroomRailSelectedIconColor = Color.fromRGBO(
  244,
  244,
  244,
  0.96,
);
const Color _kMixroomRailHoverColor = Color.fromRGBO(244, 244, 244, 0.07);
const Color _kMixroomRailBrandSurfaceColor = Color.fromRGBO(
  244,
  244,
  244,
  0.055,
);

const LiquidGlassSettings _kMixroomSideRailGlassSettings = LiquidGlassSettings(
  glassColor: Color.fromRGBO(25, 94, 160, 0.12),
  backerColor: Color.fromRGBO(5, 13, 22, 0.42),
  bodyMode: GlassBodyMode.adaptive,
  blur: 10,
  thickness: 20,
  refractiveIndex: 1.12,
  lightIntensity: 0.12,
  fresnelStrength: 0.08,
  saturation: 0.96,
  glowIntensity: 0.02,
  standardOpacityMultiplier: 0.90,
  shadowElevation: 0,
  edgeAbsorption: 0.04,
);

const LiquidGlassSettings _kMixroomRailSelectionGlassSettings =
    LiquidGlassSettings(
      glassColor: Color.fromRGBO(10, 132, 255, 0.20),
      lightIntensity: 0.06,
      fresnelStrength: 0.04,
      saturation: 1.0,
      glowIntensity: 0.0,
      standardOpacityMultiplier: 1.0,
      shadowElevation: 0,
      edgeAbsorption: 0.02,
    );

const LiquidGlassSettings _kMixroomRailPrimaryGlassSettings =
    LiquidGlassSettings(
      glassColor: Color.fromRGBO(10, 132, 255, 0.50),
      lightIntensity: 0.10,
      fresnelStrength: 0.06,
      saturation: 1.0,
      glowIntensity: 0.02,
      standardOpacityMultiplier: 1.0,
      shadowElevation: 0,
      edgeAbsorption: 0.025,
    );

// Uses the blue end of Figma's glass palette with the library's Standard
// material behavior.
const LiquidGlassSettings _kMixroomRailInfoGlassSettings = LiquidGlassSettings(
  blur: 10,
  thickness: 10,
  glassColor: Color.fromRGBO(25, 94, 160, 0.20),
  lightIntensity: 0.7,
  ambientStrength: 0.4,
  saturation: 1.2,
  refractiveIndex: 0.7,
  chromaticAberration: 0.0,
);

const LiquidGlassSettings _kMixroomShellStandardGlassSettings =
    LiquidGlassSettings(
      blur: 10,
      thickness: 10,
      glassColor: Color.fromRGBO(244, 244, 244, 0.20),
      lightIntensity: 0.7,
      ambientStrength: 0.4,
      saturation: 1.2,
      refractiveIndex: 0.7,
      chromaticAberration: 0.0,
    );

enum MixroomMainTab { home, platform, projects, account }

BoxDecoration mixroomShellSurfaceDecoration({
  double radius = 24,
  Color color = const Color.fromRGBO(244, 244, 244, 0.18),
  bool strong = false,
}) {
  final topTone = Color.lerp(
    color,
    Colors.white,
    strong ? 0.12 : 0.07,
  )!.withValues(alpha: strong ? 0.24 : 0.20);
  final bottomTone = Color.lerp(
    color,
    const Color(0xFF08111B),
    strong ? 0.68 : 0.56,
  )!.withValues(alpha: strong ? 0.78 : 0.68);
  return BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        topTone,
        Color.lerp(
          color,
          const Color(0xFF0B1726),
          0.42,
        )!.withValues(alpha: strong ? 0.46 : 0.38),
        bottomTone,
      ],
      stops: const [0.0, 0.38, 1.0],
    ),
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(
      color: Color.lerp(
        Colors.white.withValues(alpha: strong ? 0.17 : 0.13),
        const Color(0xFF7FD4FF),
        strong ? 0.18 : 0.08,
      )!,
      width: strong ? 1.0 : 0.9,
    ),
    boxShadow: [
      BoxShadow(
        color: Colors.black.withValues(alpha: strong ? 0.34 : 0.26),
        blurRadius: strong ? 30 : 22,
        spreadRadius: strong ? 2 : 0,
        offset: const Offset(0, 14),
      ),
      BoxShadow(
        color: const Color(0xFF2E9DFF).withValues(alpha: strong ? 0.10 : 0.05),
        blurRadius: strong ? 28 : 20,
        spreadRadius: 0,
        offset: const Offset(0, 8),
      ),
    ],
  );
}

BoxDecoration mixroomShellDockDecoration() {
  return BoxDecoration(
    gradient: const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: <Color>[
        Color.fromRGBO(39, 96, 156, 0.84),
        Color.fromRGBO(27, 72, 121, 0.92),
        Color.fromRGBO(118, 170, 220, 0.98),
      ],
      stops: <double>[0.05, 0.42, 1.0],
    ),
    borderRadius: const BorderRadius.vertical(top: Radius.circular(39)),
    border: Border.all(color: Colors.white.withValues(alpha: 0.14), width: 0.8),
    boxShadow: [
      BoxShadow(
        color: Colors.black.withValues(alpha: 0.46),
        blurRadius: 34,
        spreadRadius: 6,
        offset: const Offset(0, -10),
      ),
    ],
  );
}

Widget _mixroomShellChromeOverlay({
  required double radius,
  bool intense = false,
}) {
  return IgnorePointer(
    child: Stack(
      children: [
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.white.withValues(alpha: intense ? 0.065 : 0.04),
                  Colors.white.withValues(alpha: 0.0),
                  Colors.black.withValues(alpha: intense ? 0.08 : 0.05),
                ],
                stops: const [0.0, 0.42, 1.0],
              ),
            ),
          ),
        ),
        Positioned(
          left: 4,
          top: 4,
          child: Container(
            width: radius + 10,
            height: radius * 0.7,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(radius - 2),
                bottomRight: Radius.circular(radius),
              ),
              gradient: RadialGradient(
                center: const Alignment(-0.95, -0.95),
                radius: 1.05,
                colors: [
                  Colors.white.withValues(alpha: intense ? 0.15 : 0.10),
                  Colors.white.withValues(alpha: 0.0),
                ],
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

double mixroomShellBottomPadding(BuildContext context) {
  if (mixroomUsesSideRailNavigation(context)) {
    return 28;
  }
  return mixroomShellDockBottomInset(context) + kMixroomMainDockOverlapInset;
}

double mixroomShellDockBottomInset(BuildContext context) {
  // Use viewPadding so keyboard (viewInsets) changes do not shift the dock.
  final bottomPadding = MediaQuery.of(context).viewPadding.bottom;
  if (defaultTargetPlatform == TargetPlatform.android) {
    return bottomPadding;
  }
  if (defaultTargetPlatform == TargetPlatform.iOS) {
    // Keep iOS dock slightly elevated without the overly high full safe-area lift.
    return (bottomPadding * 0.35).clamp(8.0, 14.0).toDouble();
  }
  return 0.0;
}

bool get mixroomUsesDesktopRailNavigation =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

bool mixroomUsesTabletLandscapeShell(BuildContext context) {
  final platform = PlatformCapabilities.current;
  final size = MediaQuery.sizeOf(context);
  final displaySize = currentFlutterDisplayLogicalSize();
  return platform.isMobile &&
      isTabletLogicalWindowOrDisplaySize(
        logicalWindowSize: size,
        logicalDisplaySize: displaySize,
      ) &&
      size.width >= size.height;
}

bool mixroomUsesPhoneLayout(BuildContext context) {
  final platform = PlatformCapabilities.current;
  final size = MediaQuery.sizeOf(context);
  final displaySize = currentFlutterDisplayLogicalSize();
  return platform.isMobile &&
      !isTabletLogicalWindowOrDisplaySize(
        logicalWindowSize: size,
        logicalDisplaySize: displaySize,
      );
}

bool mixroomUsesSideRailNavigation(BuildContext context) {
  return mixroomUsesDesktopRailNavigation ||
      mixroomUsesTabletLandscapeShell(context);
}

class MixroomDesktopTitleBar extends StatelessWidget {
  const MixroomDesktopTitleBar({super.key});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: kMixroomDesktopTitleBarHeight,
      child: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  const Color(0xFF070C12).withValues(alpha: 0.96),
                  const Color(0xFF070C12).withValues(alpha: 0.90),
                ],
              ),
              border: Border(
                bottom: BorderSide(
                  color: Colors.white.withValues(alpha: 0.075),
                  width: 0.8,
                ),
              ),
            ),
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
  }
}

class MixroomShellBackground extends StatelessWidget {
  const MixroomShellBackground({super.key});

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Color(0xFF06080D)),
        Image.asset(
          kMixroomShellBackgroundAsset,
          width: double.infinity,
          height: double.infinity,
          fit: BoxFit.cover,
          alignment: Alignment.topCenter,
          filterQuality: FilterQuality.high,
        ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color.fromRGBO(3, 5, 9, 0.22),
                Color.fromRGBO(6, 10, 17, 0.08),
                Color.fromRGBO(4, 8, 14, 0.42),
              ],
              stops: [0.0, 0.38, 1.0],
            ),
          ),
        ),
        Positioned(
          left: -120,
          bottom: -180,
          child: IgnorePointer(
            child: Container(
              width: 460,
              height: 460,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    const Color(0xFF2D8CFF).withValues(alpha: 0.22),
                    const Color(0xFF2D8CFF).withValues(alpha: 0.06),
                    Colors.transparent,
                  ],
                  stops: const [0.0, 0.34, 1.0],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          right: -100,
          top: -120,
          child: IgnorePointer(
            child: Container(
              width: 320,
              height: 320,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    const Color(0xFF8FE0FF).withValues(alpha: 0.12),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The background strip shared by Figma's Home and tablet-editor frames.
///
/// Figma places this artwork along the bottom of a black canvas rather than
/// stretching it to fill the viewport. Keeping the same composition prevents
/// the blue glow from being cropped out on wide desktop and tablet windows.
class MixroomFigmaHomeBackground extends StatelessWidget {
  const MixroomFigmaHomeBackground({super.key});

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Color(0xFF020402)),
        Align(
          alignment: Alignment.bottomCenter,
          child: Image.asset(
            kMixroomFigmaHomeBackgroundAsset,
            width: double.infinity,
            fit: BoxFit.fitWidth,
            alignment: Alignment.bottomCenter,
            filterQuality: FilterQuality.high,
          ),
        ),
      ],
    );
  }
}

const double _kMixroomLogoRasterOversample = 2.0;

int _mixroomRasterCacheExtent(BuildContext context, double logicalExtent) {
  final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
  return (logicalExtent * devicePixelRatio * _kMixroomLogoRasterOversample)
      .round()
      .clamp(1, 8192);
}

class _MixroomShellRasterAsset extends StatelessWidget {
  const _MixroomShellRasterAsset({
    required this.assetPath,
    required this.aspectRatio,
    this.width,
    this.height,
    this.alignment = Alignment.center,
    this.fit = BoxFit.contain,
  });

  final String assetPath;
  final double aspectRatio;
  final double? width;
  final double? height;
  final Alignment alignment;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final effectiveWidth =
        width ?? (height == null ? null : height! * aspectRatio);
    final effectiveHeight =
        height ?? (width == null ? null : width! / aspectRatio);
    return RepaintBoundary(
      child: Image.asset(
        assetPath,
        width: width,
        height: height,
        fit: fit,
        alignment: alignment,
        filterQuality: FilterQuality.high,
        isAntiAlias: true,
        cacheWidth: effectiveWidth == null
            ? null
            : _mixroomRasterCacheExtent(context, effectiveWidth),
        cacheHeight: effectiveHeight == null
            ? null
            : _mixroomRasterCacheExtent(context, effectiveHeight),
      ),
    );
  }
}

class MixroomShellBrandMark extends StatelessWidget {
  const MixroomShellBrandMark({
    super.key,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
    this.alignment = Alignment.center,
  });

  final double? width;
  final double? height;
  final BoxFit fit;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    return _MixroomShellRasterAsset(
      assetPath: kMixroomShellBrandMarkAsset,
      aspectRatio: _kMixroomBrandMarkAspectRatio,
      width: width,
      height: height,
      fit: fit,
      alignment: alignment,
    );
  }
}

class MixroomShellWordmark extends StatelessWidget {
  const MixroomShellWordmark({
    super.key,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
    this.alignment = Alignment.centerLeft,
  });

  final double? width;
  final double? height;
  final BoxFit fit;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    return _MixroomShellRasterAsset(
      assetPath: kMixroomShellWordmarkAsset,
      aspectRatio: _kMixroomWordmarkAspectRatio,
      width: width,
      height: height,
      fit: fit,
      alignment: alignment,
    );
  }
}

class MixroomShellShortLogo extends StatelessWidget {
  const MixroomShellShortLogo({
    super.key,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
    this.alignment = Alignment.center,
  });

  final double? width;
  final double? height;
  final BoxFit fit;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    return _MixroomShellRasterAsset(
      assetPath: kMixroomShortWhiteLogoAsset,
      aspectRatio: _kMixroomBrandMarkAspectRatio,
      width: width,
      height: height,
      fit: fit,
      alignment: alignment,
    );
  }
}

class MixroomShellSurface extends StatelessWidget {
  const MixroomShellSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.radius = 24,
    this.color = const Color.fromRGBO(244, 244, 244, 0.18),
    this.strong = false,
    this.liquidGlass = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color color;
  final bool strong;
  final bool liquidGlass;

  @override
  Widget build(BuildContext context) {
    if (liquidGlass) {
      return GlassContainer(
        padding: padding,
        useOwnLayer: true,
        quality: GlassQuality.standard,
        clipBehavior: Clip.antiAlias,
        shape: LiquidRoundedRectangle(borderRadius: radius),
        settings: _kMixroomShellStandardGlassSettings.copyWith(
          glassColor: color,
        ),
        child: child,
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Stack(
          children: [
            Container(
              padding: padding,
              decoration: mixroomShellSurfaceDecoration(
                radius: radius,
                color: color,
                strong: strong,
              ),
              child: child,
            ),
            Positioned.fill(
              child: _mixroomShellChromeOverlay(
                radius: radius,
                intense: strong,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

const kMixroomFeedbackTint = Color.fromRGBO(244, 244, 244, 0.30);
const kMixroomFeedbackNeutralTint = Color.fromRGBO(244, 244, 244, 0.12);
const kMixroomFeedbackPrimaryTint = Color.fromRGBO(0, 149, 255, 0.60);
const kMixroomFeedbackDangerTint = Color.fromRGBO(196, 74, 74, 0.60);
// Button padding centers the font's natural line box. Body-copy leading should
// separate wrapped lines without shifting the first/last line inside a pill.
const kMixroomActionTextHeightBehavior = TextHeightBehavior(
  applyHeightToFirstAscent: false,
  applyHeightToLastDescent: false,
);
const kMixroomFeedbackBodyStyle = TextStyle(
  fontFamily: 'Pretendard',
  color: Color.fromRGBO(244, 244, 244, 0.82),
  fontSize: 14,
  fontWeight: FontWeight.w400,
  height: 1.4,
  decoration: TextDecoration.none,
);

class MixroomFeedbackSurface extends StatelessWidget {
  const MixroomFeedbackSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(20, 18, 20, 18),
    this.radius = 24,
    this.color = kMixroomFeedbackTint,
    this.isPopup = true,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color color;

  /// Reused Account content cards opt out; only feedback/popup surfaces change.
  final bool isPopup;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: GlassContainer(
      useOwnLayer: true,
      quality: isPopup ? PopupGlassMaterial.quality : GlassQuality.standard,
      clipBehavior: Clip.antiAlias,
      shape: LiquidRoundedRectangle(borderRadius: radius),
      settings: isPopup
          ? PopupGlassMaterial.settings(LiquidGlassSettings(glassColor: color))
          : LiquidGlassSettings(glassColor: color),
      padding: padding,
      child: child,
    ),
  );
}

class MixroomFeedbackAction extends StatelessWidget {
  const MixroomFeedbackAction({
    super.key,
    required this.onPressed,
    required this.child,
    this.color = kMixroomFeedbackNeutralTint,
  });
  final VoidCallback onPressed;
  final Widget child;
  final Color color;
  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return GlassButton.custom(
      onTap: onPressed,
      width: double.infinity,
      quality: GlassQuality.standard,
      useOwnLayer: true,
      shape: const LiquidRoundedRectangle(borderRadius: 24),
      settings: LiquidGlassSettings(glassColor: color),
      interactionScale: reduceMotion ? 1 : 0.97,
      stretch: reduceMotion ? 0 : 0.15,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: DefaultTextStyle(
            textAlign: TextAlign.center,
            textHeightBehavior: kMixroomActionTextHeightBehavior,
            style: const TextStyle(
              fontFamily: 'Pretendard',
              color: Color(0xFFF4F4F4),
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
            child: Center(widthFactor: 1, heightFactor: 1, child: child),
          ),
        ),
      ),
    );
  }
}

Future<T?> showMixroomFeedbackDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color barrierColor = const Color.fromRGBO(0, 0, 0, 0.58),
}) {
  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierColor: barrierColor,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    transitionDuration: reduceMotion
        ? Duration.zero
        : PopupGlassMaterial.fastMotion
        ? PopupGlassMaterial.duration
        : GlassDefaults.materializeDuration,
    pageBuilder: (routeContext, _, __) => InheritedTheme.captureAll(
      context,
      SafeArea(child: Builder(builder: builder)),
    ),
    transitionBuilder: (_, animation, __, child) => reduceMotion
        ? child
        : GlassMaterializeTransition(
            animation: animation,
            scaleFrom: PopupGlassMaterial.fastMotion ? 1 : 1.15,
            contentSigma: PopupGlassMaterial.fastMotion ? 0 : 8,
            child: child,
          ),
  );
}

class MixroomShellDialog extends StatelessWidget {
  const MixroomShellDialog({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(20, 18, 20, 18),
    this.radius = 24,
    this.maxWidth = 420,
    this.insetPadding = const EdgeInsets.symmetric(horizontal: 18),
    this.alignment,
    this.color = kMixroomFeedbackTint,
    this.strong = true,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final double maxWidth;
  final EdgeInsets insetPadding;
  final AlignmentGeometry? alignment;
  final Color color;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      alignment: alignment,
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
      ),
      clipBehavior: Clip.antiAlias,
      insetPadding: insetPadding,
      child: Material(
        color: Colors.transparent,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: MixroomFeedbackSurface(
            radius: radius,
            color: color,
            padding: padding,
            child: SingleChildScrollView(child: child),
          ),
        ),
      ),
    );
  }
}

class MixroomShellDialogButton extends StatelessWidget {
  const MixroomShellDialogButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.accent = false,
    this.danger = false,
  });

  final String label;
  final VoidCallback onPressed;
  final bool accent;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    return MixroomFeedbackAction(
      onPressed: onPressed,
      color: danger
          ? kMixroomFeedbackDangerTint
          : accent
          ? kMixroomFeedbackPrimaryTint
          : kMixroomFeedbackNeutralTint,
      child: Text(label),
    );
  }
}

class MixroomShellRoundButton extends StatelessWidget {
  const MixroomShellRoundButton({
    super.key,
    this.onTap,
    this.assetPath,
    this.icon,
    this.size = 48,
    this.iconExtent,
    this.active = false,
    this.activeWide = false,
    this.tint,
    this.fillColor,
    this.liquidGlass = false,
  }) : assert(assetPath != null || icon != null);

  final VoidCallback? onTap;
  final String? assetPath;
  final Widget? icon;
  final double size;
  final double? iconExtent;
  final bool active;
  final bool activeWide;
  final Color? tint;
  final Color? fillColor;
  final bool liquidGlass;

  @override
  Widget build(BuildContext context) =>
      EditorWindowDragExclusion(child: _buildButton(context));

  Widget _buildButton(BuildContext context) {
    final width = activeWide ? 76.0 : size;
    final fill =
        fillColor ??
        (active
            ? (activeWide
                  ? const Color.fromRGBO(0, 149, 255, 0.60)
                  : const Color.fromRGBO(244, 244, 244, 0.60))
            : const Color.fromRGBO(244, 244, 244, 0.22));
    final content =
        icon ??
        SvgPicture.asset(
          assetPath!,
          width: iconExtent ?? (activeWide ? 16 : 20),
          height: iconExtent ?? (activeWide ? 16 : 20),
          colorFilter: tint == null
              ? null
              : ColorFilter.mode(tint!, BlendMode.srcIn),
        );

    if (liquidGlass) {
      final reduceMotion = MediaQuery.disableAnimationsOf(context);
      return GlassButton.custom(
        onTap: onTap ?? () {},
        enabled: onTap != null,
        width: width,
        height: size,
        quality: GlassQuality.standard,
        useOwnLayer: true,
        shape: const LiquidRoundedRectangle(borderRadius: 24),
        settings: _kMixroomShellStandardGlassSettings.copyWith(
          glassColor: fill,
        ),
        interactionScale: reduceMotion ? 1 : 0.97,
        stretch: reduceMotion ? 0 : 0.15,
        child: content,
      );
    }

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(24),
        splashFactory: InkRipple.splashFactory,
        splashColor: Colors.white.withValues(alpha: 0.12),
        highlightColor: Colors.white.withValues(alpha: 0.05),
        overlayColor: WidgetStateProperty.resolveWith<Color?>((states) {
          if (states.contains(WidgetState.pressed)) {
            return Colors.white.withValues(alpha: 0.16);
          }
          if (states.contains(WidgetState.hovered)) {
            return Colors.white.withValues(alpha: 0.08);
          }
          if (states.contains(WidgetState.focused)) {
            return Colors.white.withValues(alpha: 0.10);
          }
          return Colors.transparent;
        }),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
            backdropGroupKey:
                !kIsWeb && defaultTargetPlatform == TargetPlatform.android
                ? _DockBackdropCapture.maybeOf(context)
                : null,
            child: Stack(
              children: [
                Container(
                  width: width,
                  height: size,
                  decoration: BoxDecoration(
                    color: fill,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: Colors.white.withValues(
                        alpha: active ? 0.14 : 0.10,
                      ),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.24),
                        blurRadius: 18,
                        spreadRadius: 1,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  alignment: Alignment.center,
                  child: content,
                ),
                Positioned.fill(
                  child: _mixroomShellChromeOverlay(
                    radius: 24,
                    intense: active || activeWide,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class MixroomShellWordmarkHeader extends StatelessWidget {
  const MixroomShellWordmarkHeader({
    super.key,
    this.showWordmark = false,
    this.topPadding = 58,
  });

  final bool showWordmark;
  final double topPadding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: topPadding),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const MixroomShellBrandMark(width: 76),
          if (showWordmark) ...[
            const SizedBox(height: 22),
            const MixroomShellWordmark(width: 162, alignment: Alignment.center),
          ],
        ],
      ),
    );
  }
}

class MixroomShellSegmentedControl<T> extends StatelessWidget {
  const MixroomShellSegmentedControl({
    super.key,
    required this.value,
    required this.options,
    required this.labelBuilder,
    required this.onChanged,
    this.liquidGlass = false,
    this.wrapLabels = false,
    this.fitLabels = false,
    this.wrappedLabelFontSize = 14,
    this.wrappedLabelMaxLines = 2,
  });

  final T value;
  final List<T> options;
  final String Function(T value) labelBuilder;
  final ValueChanged<T> onChanged;
  final bool liquidGlass;

  /// Allow the glass labels to wrap and grow with the system text size.
  final bool wrapLabels;
  final bool fitLabels;
  final double wrappedLabelFontSize;
  final int wrappedLabelMaxLines;

  @override
  Widget build(BuildContext context) =>
      EditorWindowDragExclusion(child: _buildControl(context));

  Widget _buildControl(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final selectedIndex = options.indexOf(value).clamp(0, options.length - 1);
    Widget buildGlassControl(double height, {double? verticalWidth}) {
      return SizedBox(
        height: height,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: GlassContainer(
                  useOwnLayer: true,
                  quality: GlassQuality.standard,
                  clipBehavior: Clip.antiAlias,
                  shape: const LiquidRoundedRectangle(borderRadius: 24),
                  settings: _kMixroomShellStandardGlassSettings.copyWith(
                    glassColor: const Color.fromRGBO(244, 244, 244, 0.20),
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
            if (options.length == 1)
              Semantics(
                selected: true,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: height),
                  child: Center(
                    heightFactor: 1,
                    child: Text(
                      labelBuilder(options.single),
                      style: TextStyle(
                        fontFamily: 'Pretendard',
                        color: const Color.fromRGBO(244, 244, 244, 0.98),
                        fontSize: wrapLabels ? wrappedLabelFontSize : 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              )
            else
              GlassSegmentedControl(
                segments: [
                  for (final option in options)
                    wrapLabels
                        ? GlassSegment(
                            id: option,
                            semanticLabel: labelBuilder(option),
                            icon: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              child: Text(
                                labelBuilder(option),
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontFamily: 'Pretendard',
                                  fontSize: wrappedLabelFontSize,
                                  height: 1.25,
                                  letterSpacing: 0,
                                  fontWeight: option == value
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                  color: Color.fromRGBO(
                                    244,
                                    244,
                                    244,
                                    option == value ? 0.98 : 0.50,
                                  ),
                                ),
                              ),
                            ),
                          )
                        : fitLabels
                        ? GlassSegment(
                            id: option,
                            semanticLabel: labelBuilder(option),
                            icon: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  labelBuilder(option),
                                  maxLines: 1,
                                  softWrap: false,
                                  style: TextStyle(
                                    fontFamily: 'Pretendard',
                                    fontSize: 14,
                                    fontWeight: option == value ? FontWeight.w600 : FontWeight.w400,
                                    color: Color.fromRGBO(244, 244, 244, option == value ? 0.98 : 0.50),
                                  ),
                                ),
                              ),
                            ),
                          )
                        : GlassSegment(label: labelBuilder(option)),
                ],
                selectedIndex: selectedIndex,
                onSegmentSelected: (index) {
                  if (index == selectedIndex) return;
                  HapticFeedback.selectionClick();
                  onChanged(options[index]);
                },
                height: verticalWidth ?? height,
                direction: verticalWidth == null
                    ? Axis.horizontal
                    : Axis.vertical,
                borderRadius: 24,
                padding: const EdgeInsets.all(2),
                selectedTextStyle: const TextStyle(
                  fontFamily: 'Pretendard',
                  color: Color.fromRGBO(244, 244, 244, 0.98),
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
                unselectedTextStyle: const TextStyle(
                  fontFamily: 'Pretendard',
                  color: Color.fromRGBO(244, 244, 244, 0.50),
                  fontSize: 14,
                  fontWeight: FontWeight.w400,
                ),
                backgroundColor: Colors.transparent,
                quality: GlassQuality.standard,
                useOwnLayer: true,
                interactionBehavior: reduceMotion
                    ? GlassInteractionBehavior.none
                    : GlassInteractionBehavior.full,
              ),
          ],
        ),
      );
    }

    if (liquidGlass) {
      if (!wrapLabels) return buildGlassControl(48);
      return LayoutBuilder(
        builder: (context, constraints) {
          TextPainter measure(T option, double width, {int? maxLines, String? word}) =>
              TextPainter(
                text: TextSpan(
                  text: word ?? labelBuilder(option),
                  style: TextStyle(
                    fontFamily: 'Pretendard',
                    fontSize: wrappedLabelFontSize,
                    height: 1.25,
                    letterSpacing: 0,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                textDirection: Directionality.of(context),
                textAlign: TextAlign.center,
                textScaler: MediaQuery.textScalerOf(context),
                maxLines: maxLines,
              )..layout(maxWidth: math.max(1, width));
          final cellWidth = (constraints.maxWidth - 4) / options.length - 8;
          var height = 48.0, vertical = false;
          for (final option in options) {
            final text = measure(option, cellWidth, maxLines: wrappedLabelMaxLines);
            vertical |= text.didExceedMaxLines;
            height = math.max(height, text.height + 16);
            text.dispose();
            // Latin words should remain intact; CJK labels retain their normal
            // character wrapping. Use the existing accessible full-width rows
            // if a word would otherwise split across narrow segment columns.
            for (final word in RegExp(r'[A-Za-z]+').allMatches(labelBuilder(option))) {
              final measured = measure(option, cellWidth, maxLines: 1, word: word.group(0));
              vertical |= measured.didExceedMaxLines;
              measured.dispose();
            }
          }
          // At accessibility sizes, full-width rows keep words readable instead
          // of fragmenting each label into a tall, narrow column.
          if (vertical) {
            height = 48;
            for (final option in options) {
              final text = measure(option, constraints.maxWidth - 12);
              height = math.max(height, text.height + 16);
              text.dispose();
            }
            return buildGlassControl(
              height * options.length + 4,
              verticalWidth: constraints.maxWidth,
            );
          }
          return buildGlassControl(height);
        },
      );
    }

    BorderRadius thumbRadiusForIndex(int index) {
      const outer = Radius.circular(18);
      const inner = Radius.circular(10);
      final isFirst = index == 0;
      final isLast = index == options.length - 1;
      return BorderRadius.only(
        topLeft: isFirst ? outer : inner,
        bottomLeft: isFirst ? outer : inner,
        topRight: isLast ? outer : inner,
        bottomRight: isLast ? outer : inner,
      );
    }

    return MixroomShellSurface(
      radius: 24,
      padding: liquidGlass ? EdgeInsets.zero : const EdgeInsets.all(3),
      color: liquidGlass
          ? const Color.fromRGBO(244, 244, 244, 0.20)
          : const Color.fromRGBO(244, 244, 244, 0.14),
      liquidGlass: liquidGlass,
      child: SizedBox(
        height: liquidGlass ? 48 : 44,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final segmentWidth = constraints.maxWidth / options.length;
            return ClipRRect(
              borderRadius: BorderRadius.circular(liquidGlass ? 24 : 21),
              child: Stack(
                children: [
                  if (!liquidGlass)
                    AnimatedPositioned(
                      duration: reduceMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      left: segmentWidth * selectedIndex,
                      top: 0,
                      bottom: 0,
                      width: segmentWidth,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: <Color>[
                              Color.fromRGBO(244, 244, 244, 0.25),
                              Color.fromRGBO(244, 244, 244, 0.17),
                            ],
                          ),
                          borderRadius: thumbRadiusForIndex(selectedIndex),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.12),
                              blurRadius: 10,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                      ),
                    ),
                  Row(
                    children: [
                      for (var i = 0; i < options.length; i++)
                        Expanded(
                          child: liquidGlass
                              ? _MixroomShellGlassSegmentButton(
                                  label: labelBuilder(options[i]),
                                  selected: options[i] == value,
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    onChanged(options[i]);
                                  },
                                )
                              : Material(
                                  color: Colors.transparent,
                                  child: InkWell(
                                    onTap: () {
                                      HapticFeedback.selectionClick();
                                      onChanged(options[i]);
                                    },
                                    borderRadius: thumbRadiusForIndex(i),
                                    overlayColor:
                                        WidgetStateProperty.resolveWith<Color?>(
                                          (states) {
                                            if (states.contains(
                                              WidgetState.pressed,
                                            )) {
                                              return Colors.white.withValues(
                                                alpha: 0.12,
                                              );
                                            }
                                            if (states.contains(
                                              WidgetState.hovered,
                                            )) {
                                              return Colors.white.withValues(
                                                alpha: 0.06,
                                              );
                                            }
                                            if (states.contains(
                                              WidgetState.focused,
                                            )) {
                                              return Colors.white.withValues(
                                                alpha: 0.08,
                                              );
                                            }
                                            return Colors.transparent;
                                          },
                                        ),
                                    child: Container(
                                      alignment: Alignment.center,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                      ),
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          labelBuilder(options[i]),
                                          maxLines: 1,
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontFamily: 'Pretendard',
                                            color: Colors.white.withValues(
                                              alpha: options[i] == value
                                                  ? 0.98
                                                  : 0.62,
                                            ),
                                            fontSize: 15,
                                            fontWeight: options[i] == value
                                                ? FontWeight.w600
                                                : FontWeight.w400,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                        ),
                    ],
                  ),
                  if (liquidGlass)
                    for (var i = 1; i < options.length; i++)
                      Positioned(
                        key: ValueKey<String>(
                          'mixroom-shell-segment-divider-$i',
                        ),
                        left: (segmentWidth * i) - 0.5,
                        top: 8,
                        bottom: 8,
                        width: 1,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: const Color.fromRGBO(244, 244, 244, 0.20),
                            borderRadius: BorderRadius.circular(0.5),
                          ),
                        ),
                      ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _MixroomShellGlassSegmentButton extends StatefulWidget {
  const _MixroomShellGlassSegmentButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_MixroomShellGlassSegmentButton> createState() =>
      _MixroomShellGlassSegmentButtonState();
}

class _MixroomShellGlassSegmentButtonState
    extends State<_MixroomShellGlassSegmentButton> {
  bool _hovered = false;
  bool _focused = false;
  bool _pressed = false;

  void _activate() => widget.onTap();

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final duration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 120);
    final labelOpacity = widget.selected
        ? 0.98
        : _hovered
        ? 0.88
        : _focused
        ? 0.82
        : 0.50;
    final highlightAlpha = _pressed
        ? 0.13
        : _hovered
        ? 0.085
        : _focused
        ? 0.07
        : 0.0;

    return Semantics(
      button: true,
      selected: widget.selected,
      label: widget.label,
      onTap: _activate,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (value) {
          if (_hovered != value) setState(() => _hovered = value);
        },
        onShowFocusHighlight: (value) {
          if (_focused != value) setState(() => _focused = value);
        },
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              _activate();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          onTap: _activate,
          child: AnimatedContainer(
            key: ValueKey<String>(
              'mixroom-shell-segment-highlight-${widget.label}',
            ),
            duration: duration,
            curve: Curves.easeOutCubic,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: highlightAlpha),
            ),
            child: Center(
              child: AnimatedScale(
                duration: duration,
                curve: Curves.easeOutCubic,
                scale: !reduceMotion && _pressed ? 0.985 : 1,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: AnimatedDefaultTextStyle(
                      key: ValueKey<String>(
                        'mixroom-shell-segment-label-${widget.label}',
                      ),
                      duration: duration,
                      curve: Curves.easeOutCubic,
                      style: TextStyle(
                        fontFamily: 'Pretendard',
                        color: Colors.white.withValues(alpha: labelOpacity),
                        fontSize: 14,
                        fontWeight: widget.selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                      child: Text(
                        widget.label,
                        maxLines: 1,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class MixroomMainBottomDock extends StatelessWidget {
  const MixroomMainBottomDock({
    super.key,
    required this.selectedTab,
    required this.onTabSelected,
    required this.onAddTap,
    this.addMenuOpen = false,
    this.creatingProject = false,
  });

  final MixroomMainTab selectedTab;
  final ValueChanged<MixroomMainTab> onTabSelected;
  final VoidCallback onAddTap;
  final bool addMenuOpen;
  final bool creatingProject;

  String _iconForTab(MixroomMainTab tab, bool active) {
    switch (tab) {
      case MixroomMainTab.home:
        return active ? kMixroomShellHomeActiveAsset : kMixroomShellHomeAsset;
      case MixroomMainTab.platform:
        return active
            ? kMixroomShellPlatformActiveAsset
            : kMixroomShellPlatformAsset;
      case MixroomMainTab.projects:
        return active
            ? kMixroomShellProjectsActiveAsset
            : kMixroomShellProjectsAsset;
      case MixroomMainTab.account:
        return active
            ? kMixroomShellAccountActiveAsset
            : kMixroomShellAccountAsset;
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = mixroomShellDockBottomInset(context);
    return IgnorePointer(
      ignoring: false,
      child: Container(
        height: kMixroomMainDockHeight + bottomInset,
        margin: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(39)),
          boxShadow: const [
            BoxShadow(
              color: Color.fromRGBO(0, 0, 0, .25),
              blurRadius: 15,
              spreadRadius: 8,
            ),
          ],
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: GlassContainer(
                  key: const ValueKey('mixroom-bottom-dock-glass'),
                  useOwnLayer: true,
                  quality: GlassQuality.standard,
                  clipBehavior: Clip.antiAlias,
                  shape: _kMixroomDockShape,
                  settings: _kMixroomShellStandardGlassSettings.copyWith(
                    // Tint is painted once by the Figma gradient; retain the
                    // library's existing backdrop and rim, not a second fill.
                    glassColor: Colors.transparent,
                  ),
                  child: const DecoratedBox(
                    key: ValueKey('mixroom-bottom-dock-gradient'),
                    decoration: BoxDecoration(gradient: _kMixroomDockGradient),
                    child: SizedBox.expand(),
                  ),
                ),
              ),
            ),
            LayoutBuilder(
              builder: (context, constraints) {
                // Keep the established 48/76px targets on narrow phones too.
                final horizontalPadding =
                    ((constraints.maxWidth - (48 * 4 + 76)) / 2)
                        .clamp(0.0, 15.0)
                        .toDouble();
                return Padding(
                  padding: EdgeInsets.fromLTRB(
                    horizontalPadding,
                    7,
                    horizontalPadding,
                    bottomInset + 7,
                  ),
                  child: _DockBackdropCapture.group(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children:
                          [
                                Semantics(
                                  label: L10n.translate(context, 'Home'),
                                  button: true,
                                  selected: selectedTab == MixroomMainTab.home,
                                  child: MixroomShellRoundButton(
                                    liquidGlass: true,
                                    assetPath: _iconForTab(
                                      MixroomMainTab.home,
                                      selectedTab == MixroomMainTab.home,
                                    ),
                                    active: selectedTab == MixroomMainTab.home,
                                    fillColor:
                                        selectedTab == MixroomMainTab.home
                                        ? null
                                        : _kMixroomDockInactiveTint,
                                    onTap: () =>
                                        onTabSelected(MixroomMainTab.home),
                                  ),
                                ),
                                Semantics(
                                  label: L10n.translate(context, 'Demos'),
                                  button: true,
                                  selected:
                                      selectedTab == MixroomMainTab.platform,
                                  child: MixroomShellRoundButton(
                                    liquidGlass: true,
                                    assetPath: _iconForTab(
                                      MixroomMainTab.platform,
                                      selectedTab == MixroomMainTab.platform,
                                    ),
                                    active:
                                        selectedTab == MixroomMainTab.platform,
                                    fillColor:
                                        selectedTab == MixroomMainTab.platform
                                        ? null
                                        : _kMixroomDockInactiveTint,
                                    onTap: () =>
                                        onTabSelected(MixroomMainTab.platform),
                                  ),
                                ),
                                Semantics(
                                  label: L10n.translate(
                                    context,
                                    creatingProject
                                        ? 'Creating project…'
                                        : 'New Project',
                                  ),
                                  button: true,
                                  enabled: !creatingProject,
                                  child: MixroomShellRoundButton(
                                    key: const ValueKey(
                                      'mixroom-create-project-button',
                                    ),
                                    liquidGlass: true,
                                    assetPath: !creatingProject && !addMenuOpen
                                        ? kMixroomShellAddAsset
                                        : null,
                                    iconExtent: 20,
                                    icon: creatingProject
                                        ? const SizedBox(
                                            width: 22,
                                            height: 22,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2.4,
                                              color: Color(0xFFF4F4F4),
                                            ),
                                          )
                                        : addMenuOpen
                                        ? const Icon(
                                            Icons.close_rounded,
                                            color: Color(0xFFF4F4F4),
                                            size: 22,
                                          )
                                        : null,
                                    active: !addMenuOpen,
                                    activeWide: true,
                                    fillColor: addMenuOpen
                                        ? const Color.fromRGBO(
                                            244,
                                            244,
                                            244,
                                            0.34,
                                          )
                                        : null,
                                    onTap: creatingProject ? null : onAddTap,
                                  ),
                                ),
                                Semantics(
                                  label: L10n.translate(context, 'Projects'),
                                  button: true,
                                  selected:
                                      selectedTab == MixroomMainTab.projects,
                                  child: MixroomShellRoundButton(
                                    liquidGlass: true,
                                    assetPath: _iconForTab(
                                      MixroomMainTab.projects,
                                      selectedTab == MixroomMainTab.projects,
                                    ),
                                    active:
                                        selectedTab == MixroomMainTab.projects,
                                    fillColor:
                                        selectedTab == MixroomMainTab.projects
                                        ? null
                                        : _kMixroomDockInactiveTint,
                                    onTap: () =>
                                        onTabSelected(MixroomMainTab.projects),
                                  ),
                                ),
                                Semantics(
                                  label: L10n.translate(context, 'Account'),
                                  button: true,
                                  selected:
                                      selectedTab == MixroomMainTab.account,
                                  child: MixroomShellRoundButton(
                                    liquidGlass: true,
                                    assetPath: _iconForTab(
                                      MixroomMainTab.account,
                                      selectedTab == MixroomMainTab.account,
                                    ),
                                    active:
                                        selectedTab == MixroomMainTab.account,
                                    fillColor:
                                        selectedTab == MixroomMainTab.account
                                        ? null
                                        : _kMixroomDockInactiveTint,
                                    onTap: () =>
                                        onTabSelected(MixroomMainTab.account),
                                  ),
                                ),
                              ]
                              .map((control) => MergeSemantics(child: control))
                              .toList(),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Only these five non-overlapping dock controls share their original blur.
/// Do not let arbitrary shell buttons opt into an enclosing card/list capture.
class _DockBackdropCapture extends InheritedWidget {
  const _DockBackdropCapture({required this.backdropKey, required super.child});
  final BackdropKey backdropKey;

  static Widget group({required Widget child}) => BackdropGroup(
    child: Builder(
      builder: (context) => _DockBackdropCapture(
        backdropKey: BackdropGroup.of(context)!.backdropKey,
        child: child,
      ),
    ),
  );

  static BackdropKey? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_DockBackdropCapture>()
      ?.backdropKey;

  @override
  bool updateShouldNotify(_DockBackdropCapture oldWidget) =>
      oldWidget.backdropKey != backdropKey;
}

class MixroomMainSideRail extends StatelessWidget {
  const MixroomMainSideRail({
    super.key,
    required this.selectedTab,
    required this.onTabSelected,
    required this.onAddTap,
    this.onBrandTap,
    this.brandPopoverBuilder,
    this.onBrandPopoverClosed,
    this.showBrandNotificationDot = false,
    this.topContentInset = 22,
    this.creatingProject = false,
  });

  final MixroomMainTab selectedTab;
  final ValueChanged<MixroomMainTab> onTabSelected;
  final VoidCallback onAddTap;
  final VoidCallback? onBrandTap;
  final Widget Function(BuildContext context, VoidCallback close)?
  brandPopoverBuilder;
  final VoidCallback? onBrandPopoverClosed;
  final bool showBrandNotificationDot;
  final double topContentInset;
  final bool creatingProject;

  String _iconForTab(MixroomMainTab tab, bool active) {
    switch (tab) {
      case MixroomMainTab.home:
        return active ? kMixroomShellHomeActiveAsset : kMixroomShellHomeAsset;
      case MixroomMainTab.platform:
        return active
            ? kMixroomShellPlatformActiveAsset
            : kMixroomShellPlatformAsset;
      case MixroomMainTab.projects:
        return active
            ? kMixroomShellProjectsActiveAsset
            : kMixroomShellProjectsAsset;
      case MixroomMainTab.account:
        return active
            ? kMixroomShellAccountActiveAsset
            : kMixroomShellAccountAsset;
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: kMixroomDesktopRailWidth,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            left: 0,
            top: 0,
            right: 0,
            bottom: 0,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: const BorderRadius.only(
                  topRight: Radius.circular(18),
                  bottomRight: Radius.circular(18),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.22),
                    blurRadius: 18,
                    offset: const Offset(4, 0),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: const BorderRadius.only(
                  topRight: Radius.circular(18),
                  bottomRight: Radius.circular(18),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Positioned(
                      left: -18,
                      top: 0,
                      right: 0,
                      bottom: 0,
                      child: IgnorePointer(
                        child: GlassContainer(
                          key: const ValueKey<String>(
                            'mixroom-side-rail-panel',
                          ),
                          useOwnLayer: true,
                          quality: GlassQuality.standard,
                          clipBehavior: Clip.antiAlias,
                          shape: const LiquidRoundedRectangle(borderRadius: 18),
                          settings: _kMixroomSideRailGlassSettings,
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(10, topContentInset, 10, 26),
            child: Column(
              children: [
                if (brandPopoverBuilder case final popoverBuilder?)
                  _MixroomRailBrandPopover(
                    key: const ValueKey<String>('mixroom-rail-info-popover'),
                    contentBuilder: popoverBuilder,
                    onClosed: onBrandPopoverClosed,
                    showNotificationDot: showBrandNotificationDot,
                  )
                else
                  _MixroomRailBrandButton(
                    onTap: onBrandTap,
                    showNotificationDot: showBrandNotificationDot,
                  ),
                const SizedBox(height: 24),
                _MixroomDesktopRailIconButton(
                  label: L10n.translate(context, 'Home'),
                  active: selectedTab == MixroomMainTab.home,
                  assetPath: _iconForTab(
                    MixroomMainTab.home,
                    selectedTab == MixroomMainTab.home,
                  ),
                  onTap: () => onTabSelected(MixroomMainTab.home),
                ),
                const SizedBox(height: 14),
                _MixroomDesktopRailIconButton(
                  label: L10n.translate(context, 'Demos'),
                  active: selectedTab == MixroomMainTab.platform,
                  assetPath: _iconForTab(
                    MixroomMainTab.platform,
                    selectedTab == MixroomMainTab.platform,
                  ),
                  onTap: () => onTabSelected(MixroomMainTab.platform),
                ),
                const SizedBox(height: 14),
                _MixroomDesktopRailIconButton(
                  label: L10n.translate(context, 'Projects'),
                  active: selectedTab == MixroomMainTab.projects,
                  assetPath: _iconForTab(
                    MixroomMainTab.projects,
                    selectedTab == MixroomMainTab.projects,
                  ),
                  onTap: () => onTabSelected(MixroomMainTab.projects),
                ),
                const SizedBox(height: 14),
                _MixroomDesktopRailIconButton(
                  label: L10n.translate(context, 'Account'),
                  active: selectedTab == MixroomMainTab.account,
                  assetPath: _iconForTab(
                    MixroomMainTab.account,
                    selectedTab == MixroomMainTab.account,
                  ),
                  onTap: () => onTabSelected(MixroomMainTab.account),
                ),
                const Spacer(),
                _MixroomDesktopRailIconButton(
                  label: L10n.translate(
                    context,
                    creatingProject ? 'Creating project…' : 'New Project',
                  ),
                  active: true,
                  emphasize: true,
                  icon: creatingProject
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: Color(0xFFF4F4F4),
                          ),
                        )
                      : const Icon(
                          Icons.add_rounded,
                          color: Color(0xFFF4F4F4),
                          size: 28,
                        ),
                  onTap: creatingProject ? null : onAddTap,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MixroomRailBrandPopover extends StatefulWidget {
  const _MixroomRailBrandPopover({
    super.key,
    required this.contentBuilder,
    required this.showNotificationDot,
    this.onClosed,
  });

  final Widget Function(BuildContext context, VoidCallback close)
  contentBuilder;
  final bool showNotificationDot;
  final VoidCallback? onClosed;

  @override
  State<_MixroomRailBrandPopover> createState() =>
      _MixroomRailBrandPopoverState();
}

class _MixroomRailBrandPopoverState extends State<_MixroomRailBrandPopover>
    with SingleTickerProviderStateMixin {
  static const _openDuration = Duration(milliseconds: 180);
  static const _closeDuration = Duration(milliseconds: 140);
  static const _panelOffset = Offset(24, 0);

  final _layerLink = LayerLink();
  final _overlayController = OverlayPortalController();
  late final AnimationController _animationController;
  late final Animation<double> _animation;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      vsync: this,
      duration: _openDuration,
      reverseDuration: _closeDuration,
    );
    _animation = CurvedAnimation(
      parent: _animationController,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
  }

  @override
  void dispose() {
    _animationController.dispose();
    super.dispose();
  }

  void _toggle() {
    if (_overlayController.isShowing) {
      _close();
    } else {
      _open();
    }
  }

  void _open() {
    if (_overlayController.isShowing || _closing) return;
    _overlayController.show();
    if (MediaQuery.disableAnimationsOf(context)) {
      _animationController.value = 1;
    } else {
      _animationController.forward(from: 0);
    }
  }

  Future<void> _close() async {
    if (!_overlayController.isShowing || _closing) return;
    _closing = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _animationController.value = 0;
    } else {
      await _animationController.reverse();
    }
    if (!mounted) return;
    _overlayController.hide();
    _closing = false;
    widget.onClosed?.call();
  }

  Widget _buildOverlay(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(
          child: ModalBarrier(
            color: Colors.transparent,
            dismissible: true,
            onDismiss: _close,
          ),
        ),
        CompositedTransformFollower(
          link: _layerLink,
          targetAnchor: Alignment.topRight,
          followerAnchor: Alignment.topLeft,
          offset: _panelOffset,
          showWhenUnlinked: false,
          child: FocusScope(
            autofocus: true,
            onKeyEvent: (node, event) {
              if (event is KeyDownEvent &&
                  event.logicalKey == LogicalKeyboardKey.escape) {
                _close();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: AnimatedBuilder(
              animation: _animation,
              child: RepaintBoundary(
                child: GlassContainer(
                  key: const ValueKey<String>('mixroom-rail-info-panel'),
                  width: 310,
                  useOwnLayer: true,
                  quality: GlassQuality.standard,
                  clipBehavior: Clip.antiAlias,
                  shape: const LiquidRoundedRectangle(borderRadius: 24),
                  settings: _kMixroomRailInfoGlassSettings,
                  child: widget.contentBuilder(context, _close),
                ),
              ),
              builder: (context, child) {
                final progress = _animation.value;
                return Opacity(
                  opacity: progress,
                  child: Transform.translate(
                    offset: Offset(-6 * (1 - progress), 0),
                    child: Transform.scale(
                      scale: 0.96 + (0.04 * progress),
                      alignment: Alignment.topLeft,
                      child: child,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return CompositedTransformTarget(
      link: _layerLink,
      child: OverlayPortal(
        controller: _overlayController,
        overlayChildBuilder: _buildOverlay,
        child: _MixroomRailBrandButton(
          onTap: _toggle,
          showNotificationDot: widget.showNotificationDot,
        ),
      ),
    );
  }
}

class _MixroomRailBrandSurface extends StatelessWidget {
  const _MixroomRailBrandSurface({
    required this.showNotificationDot,
    required this.highlighted,
    required this.duration,
  });

  final bool showNotificationDot;
  final bool highlighted;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        AnimatedContainer(
          key: const ValueKey<String>('mixroom-rail-brand-surface'),
          duration: duration,
          curve: Curves.easeOutCubic,
          width: 43,
          height: 43,
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 8),
          decoration: BoxDecoration(
            color: _kMixroomRailBrandSurfaceColor,
            borderRadius: BorderRadius.circular(15),
            border: Border.all(
              color: Colors.white.withValues(alpha: highlighted ? 0.12 : 0.075),
              width: 0.65,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.12),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
              if (highlighted)
                const BoxShadow(
                  color: Color.fromRGBO(10, 132, 255, 0.08),
                  blurRadius: 10,
                ),
            ],
          ),
          child: const ColorFiltered(
            colorFilter: ColorFilter.mode(Color(0xFFF4F4F4), BlendMode.srcIn),
            child: MixroomShellShortLogo(),
          ),
        ),
        if (showNotificationDot)
          Positioned(
            top: -2,
            right: -2,
            child: Semantics(
              label: L10n.translate(context, 'Update Available'),
              child: Container(
                key: const ValueKey('mixroom-update-available-dot'),
                width: 11,
                height: 11,
                decoration: BoxDecoration(
                  color: const Color(0xFFFF8A34),
                  shape: BoxShape.circle,
                  border: Border.all(color: const Color(0xFF080E15), width: 2),
                  boxShadow: const [
                    BoxShadow(color: Color(0x66FF8A34), blurRadius: 7),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _MixroomRailBrandButton extends StatefulWidget {
  const _MixroomRailBrandButton({
    required this.onTap,
    required this.showNotificationDot,
  });

  final VoidCallback? onTap;
  final bool showNotificationDot;

  @override
  State<_MixroomRailBrandButton> createState() =>
      _MixroomRailBrandButtonState();
}

class _MixroomRailBrandButtonState extends State<_MixroomRailBrandButton> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final label = widget.showNotificationDot
        ? L10n.translate(context, 'Update Available')
        : L10n.translate(context, 'About Mixroom');
    final hoverDuration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 160);
    final pressDuration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 140);

    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Semantics(
        button: widget.onTap != null,
        enabled: widget.onTap != null,
        label: label,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: widget.onTap,
            onHover: widget.onTap == null
                ? null
                : (hovered) => setState(() => _hovered = hovered),
            onFocusChange: widget.onTap == null
                ? null
                : (focused) => setState(() => _focused = focused),
            onHighlightChanged: widget.onTap == null
                ? null
                : (pressed) => setState(() => _pressed = pressed),
            mouseCursor: widget.onTap == null
                ? MouseCursor.defer
                : SystemMouseCursors.click,
            borderRadius: BorderRadius.circular(15),
            splashFactory: NoSplash.splashFactory,
            overlayColor: const WidgetStatePropertyAll<Color>(
              Colors.transparent,
            ),
            child: AnimatedScale(
              duration: pressDuration,
              curve: Curves.easeOutCubic,
              scale: reduceMotion || !_pressed ? 1 : 0.97,
              child: _MixroomRailBrandSurface(
                showNotificationDot: widget.showNotificationDot,
                highlighted: _hovered || _focused,
                duration: hoverDuration,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MixroomDesktopRailIconButton extends StatefulWidget {
  const _MixroomDesktopRailIconButton({
    required this.label,
    required this.active,
    required this.onTap,
    this.assetPath,
    this.icon,
    this.emphasize = false,
  }) : assert(assetPath != null || icon != null);

  final String label;
  final bool active;
  final VoidCallback? onTap;
  final String? assetPath;
  final Widget? icon;
  final bool emphasize;

  @override
  State<_MixroomDesktopRailIconButton> createState() =>
      _MixroomDesktopRailIconButtonState();
}

class _MixroomDesktopRailIconButtonState
    extends State<_MixroomDesktopRailIconButton> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final active = widget.active;
    final emphasize = widget.emphasize;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final hoverDuration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 160);
    final selectionDuration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 180);
    final reverseSelectionDuration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 140);
    final pressDuration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 140);
    final idleColor = _hovered || _focused
        ? _kMixroomRailHoverColor
        : Colors.transparent;
    return Tooltip(
      message: widget.label,
      waitDuration: const Duration(milliseconds: 450),
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        enabled: enabled,
        selected: active && !emphasize,
        label: widget.label,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: widget.onTap,
            onHover: (hovered) => setState(() => _hovered = hovered),
            onFocusChange: (focused) => setState(() => _focused = focused),
            onHighlightChanged: (pressed) => setState(() => _pressed = pressed),
            mouseCursor: enabled
                ? SystemMouseCursors.click
                : SystemMouseCursors.basic,
            borderRadius: BorderRadius.circular(emphasize ? 14 : 15),
            splashFactory: NoSplash.splashFactory,
            overlayColor: const WidgetStatePropertyAll<Color>(
              Colors.transparent,
            ),
            child: AnimatedScale(
              duration: pressDuration,
              curve: Curves.easeOutCubic,
              scale: reduceMotion || !_pressed ? 1.0 : 0.97,
              child: SizedBox(
                width: 52,
                height: 52,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    AnimatedSwitcher(
                      duration: selectionDuration,
                      reverseDuration: reverseSelectionDuration,
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, animation) {
                        final scale = Tween<double>(
                          begin: 0.96,
                          end: 1,
                        ).animate(animation);
                        return FadeTransition(
                          opacity: animation,
                          child: ScaleTransition(scale: scale, child: child),
                        );
                      },
                      child: emphasize
                          ? GlassContainer(
                              key: const ValueKey<String>('primary'),
                              width: 48,
                              height: 46,
                              useOwnLayer: true,
                              quality: GlassQuality.standard,
                              clipBehavior: Clip.antiAlias,
                              shape: const LiquidRoundedRectangle(
                                borderRadius: 14,
                              ),
                              settings: _kMixroomRailPrimaryGlassSettings,
                              child: const SizedBox.expand(),
                            )
                          : active
                          ? GlassContainer(
                              key: const ValueKey<String>('selected'),
                              width: 48,
                              height: 48,
                              useOwnLayer: true,
                              quality: GlassQuality.standard,
                              clipBehavior: Clip.antiAlias,
                              shape: const LiquidRoundedRectangle(
                                borderRadius: 15,
                              ),
                              settings: _kMixroomRailSelectionGlassSettings,
                              child: const SizedBox.expand(),
                            )
                          : AnimatedContainer(
                              key: const ValueKey<String>('idle'),
                              duration: hoverDuration,
                              curve: Curves.easeOutCubic,
                              width: 48,
                              height: 48,
                              decoration: BoxDecoration(
                                color: idleColor,
                                borderRadius: BorderRadius.circular(15),
                              ),
                            ),
                    ),
                    SizedBox(
                      width: emphasize ? 28 : 22,
                      height: emphasize ? 28 : 22,
                      child: Center(
                        child:
                            widget.icon ??
                            SvgPicture.asset(
                              widget.assetPath!,
                              width: 21,
                              height: 21,
                              colorFilter: ColorFilter.mode(
                                active && !emphasize
                                    ? _kMixroomRailSelectedIconColor
                                    : _kMixroomRailInactiveIconColor,
                                BlendMode.srcIn,
                              ),
                            ),
                      ),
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
}

enum MixroomFeedbackComposerState { feedback, bugReport }

class MixroomInlineFeedbackComposer extends StatefulWidget {
  const MixroomInlineFeedbackComposer({
    super.key,
    required this.onSubmit,
    this.initialSubmitted = false,
    this.compact = false,
    this.showBetaNotice = false,
    this.showBranding = true,
  });

  final Future<void> Function(
    FeedbackCategory category,
    String message,
    bool allowEmailContact,
  )
  onSubmit;
  final bool initialSubmitted;
  final bool compact;
  final bool showBetaNotice;
  final bool showBranding;

  @override
  State<MixroomInlineFeedbackComposer> createState() =>
      _MixroomInlineFeedbackComposerState();
}

class _MixroomInlineFeedbackComposerState
    extends State<MixroomInlineFeedbackComposer> {
  late final TextEditingController _controller;
  late final FocusNode _messageFocusNode;
  MixroomFeedbackComposerState _state = MixroomFeedbackComposerState.feedback;
  bool _allowEmailContact = false;
  bool _submitting = false;
  bool _submitted = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController();
    _messageFocusNode = FocusNode(debugLabel: 'inline_feedback_message');
    _submitted = widget.initialSubmitted;
  }

  @override
  void dispose() {
    _messageFocusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  FeedbackCategory get _category =>
      _state == MixroomFeedbackComposerState.bugReport
      ? FeedbackCategory.bugReport
      : FeedbackCategory.feedback;

  Future<void> _handleSubmit() async {
    _messageFocusNode.unfocus();
    final message = FeedbackTextSanitizer.sanitize(_controller.text);
    if (message.isEmpty || _submitting) return;
    setState(() => _submitting = true);
    try {
      await widget.onSubmit(_category, message, _allowEmailContact);
      if (!mounted) return;
      setState(() {
        _submitted = true;
        _controller.clear();
      });
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final topGap = widget.compact ? 14.0 : 96.0;
    final betaNoticeTopGap = widget.showBetaNotice && !widget.compact
        ? 34.0
        : 0.0;
    final betaNoticeBottomGap = widget.showBetaNotice && !widget.compact
        ? 40.0
        : widget.showBranding || widget.showBetaNotice
        ? topGap
        : 0.0;
    return Column(
      children: [
        if (widget.showBranding)
          if (widget.compact)
            const MixroomShellBrandMark(width: 54, fit: BoxFit.contain)
          else
            MixroomShellWordmarkHeader(showWordmark: true),
        if (widget.showBetaNotice) ...[
          SizedBox(height: betaNoticeTopGap),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 272),
            child: Text(
              L10n.translate(
                context,
                'There may be bugs or unexpected errors.',
              ),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'Pretendard',
                color: Colors.white.withValues(alpha: 0.68),
                fontSize: 13,
                fontWeight: FontWeight.w400,
                height: 18 / 13,
              ),
            ),
          ),
        ],
        SizedBox(height: betaNoticeBottomGap),
        Text(
          L10n.translate(context, 'Send Feedback'),
          style: const TextStyle(
            fontFamily: 'Pretendard',
            color: Color(0xFFF4F4F4),
            fontSize: 18,
            fontWeight: FontWeight.w400,
            height: 22 / 18,
          ),
        ),
        const SizedBox(height: 12),
        MixroomShellSegmentedControl<MixroomFeedbackComposerState>(
          value: _state,
          options: const [
            MixroomFeedbackComposerState.feedback,
            MixroomFeedbackComposerState.bugReport,
          ],
          labelBuilder: (state) => L10n.translate(
            context,
            state == MixroomFeedbackComposerState.feedback
                ? 'Feedback'
                : 'Bug Report',
          ),
          onChanged: (next) {
            setState(() => _state = next);
          },
        ),
        const SizedBox(height: 22),
        MixroomShellSurface(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          color: const Color.fromRGBO(244, 244, 244, 0.10),
          child: TextField(
            controller: _controller,
            focusNode: _messageFocusNode,
            minLines: 5,
            maxLines: 7,
            keyboardType: TextInputType.multiline,
            textInputAction: TextInputAction.done,
            textCapitalization: TextCapitalization.sentences,
            onSubmitted: (_) => _messageFocusNode.unfocus(),
            onEditingComplete: _messageFocusNode.unfocus,
            onTapOutside: (_) => _messageFocusNode.unfocus(),
            style: const TextStyle(
              fontFamily: 'Pretendard',
              color: Color(0xFFF4F4F4),
              fontSize: 15,
              height: 22 / 15,
            ),
            decoration: InputDecoration(
              border: InputBorder.none,
              isCollapsed: true,
              hintText: _state == MixroomFeedbackComposerState.feedback
                  ? L10n.translate(
                      context,
                      'Tell us what is working, missing, or would make this better.',
                    )
                  : L10n.translate(
                      context,
                      'Describe the bug, what you expected, and what happened.',
                    ),
              hintStyle: TextStyle(
                fontFamily: 'Pretendard',
                color: Colors.white.withValues(alpha: 0.48),
                fontSize: 15,
                height: 22 / 15,
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        GestureDetector(
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _allowEmailContact = !_allowEmailContact);
          },
          behavior: HitTestBehavior.opaque,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: _allowEmailContact
                    ? SvgPicture.asset(
                        kMixroomShellCheckboxCheckedAsset,
                        width: 20,
                        height: 20,
                      )
                    : Container(
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.65),
                            width: 1.4,
                          ),
                        ),
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      L10n.translate(
                        context,
                        'Allow Mixroom to respond by email.',
                      ),
                      style: const TextStyle(
                        fontFamily: 'Pretendard',
                        color: Color(0xFFF4F4F4),
                        fontSize: 15,
                        height: 15 / 15,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      L10n.translate(
                        context,
                        'Optional. We may follow up using your account email about this submission.',
                      ),
                      style: TextStyle(
                        fontFamily: 'Pretendard',
                        color: Colors.white.withValues(alpha: 0.72),
                        fontSize: 10,
                        height: 15 / 10,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        GestureDetector(
          onTap: _handleSubmit,
          child: MixroomShellSurface(
            radius: 24,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            color: const Color.fromRGBO(244, 244, 244, 0.58),
            child: SizedBox(
              width: double.infinity,
              child: Text(
                _submitted
                    ? L10n.translate(context, 'Thank you for the feedback!')
                    : L10n.translate(
                        context,
                        _submitting ? 'Sending...' : 'Submit',
                      ),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'Pretendard',
                  color: Colors.white.withValues(alpha: 0.96),
                  fontSize: 15,
                  fontWeight: FontWeight.w400,
                  height: 22 / 15,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
