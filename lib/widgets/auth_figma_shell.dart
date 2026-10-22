import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/helpers/orientation_policy.dart';
import 'package:mixroom/helpers/platform_capabilities.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/providers/locale_provider.dart';
import 'package:mixroom/widgets/mixroom_glass_menu_host.dart';
import 'package:provider/provider.dart';

const String kMixroomSignInBackgroundAsset =
    'assets/auth/sign_in_background.webp';
const String kMixroomSignInBackgroundTileAsset =
    'assets/auth/sign_in_background_tile.png';
const String kMixroomDesktopAuthBackgroundAsset =
    'assets/auth/desktop_auth_background.webp';
const String kMixroomLaunchBackgroundNoLogoTabletAsset =
    'assets/auth/launch_background_no_logo_tablet.png';
const String kMixroomLaunchSplashAsset = 'assets/mixroom_launch_screen.webp';
const String kMixroomLaunchWaveformAsset = 'assets/short_white_splash.png';
const String kMixroomBrandMarkAsset = 'assets/auth/brand_mark.png';
const String kMixroomWordmarkAsset = 'assets/auth/wordmark.png';
const String kMixroomGoogleSocialAsset = 'assets/auth/social_google.png';
const String kMixroomAppleSocialAsset = 'assets/auth/social_apple.png';
const String kMixroomKakaoSocialAsset = 'assets/auth/social_kakao.png';
const String kMixroomBackArrowAsset = 'assets/auth/back_arrow.png';
const String kMixroomCalendarIconAsset = 'assets/auth/calendar_icon.png';
const String kMixroomDropdownIconAsset = 'assets/auth/dropdown_icon.png';
const String kMixroomSendIconAsset = 'assets/auth/send_icon.png';
const String kMixroomResendIconAsset = 'assets/auth/resend_icon.png';
const String kMixroomCheckIconAsset = 'assets/auth/check_icon.png';
const String kMixroomEyeIconAsset = 'assets/auth/eye_icon.png';
const String kMixroomEyeOffIconAsset = 'assets/auth/eye_off_icon.png';
const String kMixroomLocaleFlagEnAsset = 'assets/auth/flag_en.svg';
const String kMixroomLocaleFlagKoAsset = 'assets/auth/flag_ko.svg';
const String kMixroomLocaleFlagJaAsset = 'assets/auth/flag_ja.svg';
const String kMixroomGoogleSocialIconAsset = 'assets/auth/icon_google.svg';
const String kMixroomAppleSocialIconAsset = 'assets/auth/icon_apple.svg';
const String kMixroomKakaoSocialIconAsset = 'assets/auth/icon_kakao.svg';
// Figma's neutral surfaces inherit their pastel blue from the backdrop.
const Color kMixroomAuthGlassTint = Color.fromRGBO(244, 244, 244, 0.30);
const Color kMixroomAuthGlassBorder = Color.fromRGBO(244, 244, 244, 0.20);
const Color kMixroomAuthButtonGlassTint = Color.fromRGBO(244, 244, 244, 0.20);
const Color kMixroomAuthSocialGlassTint = Color.fromRGBO(244, 244, 244, 0.20);
const LiquidGlassSettings kMixroomAuthGlassSettings = LiquidGlassSettings(
  glassColor: kMixroomAuthGlassTint,
);
const LiquidGlassSettings kMixroomAuthButtonGlassSettings = LiquidGlassSettings(
  glassColor: kMixroomAuthButtonGlassTint,
);
const Color kMixroomCreateAccountGlassTint = Color.fromRGBO(0, 149, 255, 0.60);
const LiquidGlassSettings kMixroomCreateAccountGlassSettings =
    LiquidGlassSettings(glassColor: kMixroomCreateAccountGlassTint);
const LiquidGlassSettings kMixroomAuthSocialGlassSettings = LiquidGlassSettings(
  glassColor: kMixroomAuthSocialGlassTint,
);
// Keep the language menu's established material behavior, with the same 20%
// neutral tint used by its trigger instead of GlassMenu's 12% default veil.
const LiquidGlassSettings kMixroomAuthLanguageMenuGlassSettings =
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
// The tablet Figma frame is 1387 x 969, with its 1387 x 811.5 background
// centered vertically inside the black frame.
const double kMixroomFigmaLandscapeBackgroundHeightFactor = 811.5 / 969;

bool mixroomUseTabletLandscapeAuthLayout(BuildContext context) {
  final platform = PlatformCapabilities.current;
  final size = MediaQuery.sizeOf(context);
  return platform.isMobile &&
      isTabletLogicalSize(size) &&
      size.width >= size.height;
}

bool mixroomUseTabletDesktopAuthLayout(BuildContext context) {
  return PlatformCapabilities.current.isDesktop ||
      mixroomUseTabletLandscapeAuthLayout(context);
}

bool mixroomUseTabletDesktopAuthBackground(BuildContext context) {
  final platform = PlatformCapabilities.current;
  final size = MediaQuery.sizeOf(context);
  return platform.isDesktop || (platform.isMobile && isTabletLogicalSize(size));
}

double mixroomAuthCornerControlTopInset() {
  return !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS ? 36 : 10;
}

class MixroomAuthBackground extends StatelessWidget {
  const MixroomAuthBackground({
    super.key,
    this.assetPath = kMixroomSignInBackgroundAsset,
  });

  final String assetPath;

  @override
  Widget build(BuildContext context) {
    final platform = PlatformCapabilities.current;
    final useLaunchBackgroundWithoutLogo =
        assetPath == kMixroomSignInBackgroundAsset &&
        mixroomUseTabletDesktopAuthBackground(context);
    if (useLaunchBackgroundWithoutLogo) {
      return const _MixroomFigmaLandscapeBackground();
    }

    final useDesktopSplashFit =
        assetPath == kMixroomLaunchSplashAsset && platform.isDesktop;
    return ColoredBox(
      color: const Color(0xFF090909),
      child: Image.asset(
        assetPath,
        fit: useDesktopSplashFit ? BoxFit.contain : BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        alignment: useDesktopSplashFit ? Alignment.center : Alignment.center,
        filterQuality: FilterQuality.high,
      ),
    );
  }
}

class MixroomAuthPageScaffold extends StatelessWidget {
  const MixroomAuthPageScaffold({
    super.key,
    required this.body,
    this.resizeToAvoidBottomInset,
  });

  final Widget body;
  final bool? resizeToAvoidBottomInset;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        const _MixroomFullBleedAuthBackground(),
        Scaffold(
          backgroundColor: Colors.transparent,
          resizeToAvoidBottomInset: resizeToAvoidBottomInset,
          body: body,
        ),
      ],
    );
  }
}

class _MixroomFullBleedAuthBackground extends StatelessWidget {
  const _MixroomFullBleedAuthBackground();

  @override
  Widget build(BuildContext context) {
    final displaySize = currentFlutterDisplayLogicalSize();
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = displaySize == null
            ? constraints.maxWidth
            : math.max(constraints.maxWidth, displaySize.width);
        final height = displaySize == null
            ? constraints.maxHeight
            : math.max(constraints.maxHeight, displaySize.height);

        return OverflowBox(
          alignment: Alignment.center,
          minWidth: width,
          maxWidth: width,
          minHeight: height,
          maxHeight: height,
          child: const SizedBox.expand(child: MixroomAuthBackground()),
        );
      },
    );
  }
}

class _MixroomFigmaLandscapeBackground extends StatelessWidget {
  const _MixroomFigmaLandscapeBackground();

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFF000100),
      child: Center(
        child: FractionallySizedBox(
          widthFactor: 1,
          heightFactor: kMixroomFigmaLandscapeBackgroundHeightFactor,
          child: Image.asset(
            kMixroomDesktopAuthBackgroundAsset,
            fit: BoxFit.cover,
            width: double.infinity,
            height: double.infinity,
            alignment: Alignment.center,
            filterQuality: FilterQuality.high,
          ),
        ),
      ),
    );
  }
}

class MixroomLaunchSplash extends StatelessWidget {
  const MixroomLaunchSplash({super.key});

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.macOS) {
      return const Stack(
        fit: StackFit.expand,
        children: [
          _MixroomFigmaLandscapeBackground(),
          _MixroomLaunchBrandArtwork(),
        ],
      );
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      final tablet = isTabletLogicalSize(MediaQuery.sizeOf(context));
      return Image.asset(
        tablet
            ? 'ios/Runner/Assets.xcassets/LaunchBackground.imageset/background-ipad.png'
            : kMixroomLaunchSplashAsset,
        // AuthGate's AnimatedSwitcher gives its children loose constraints.
        // Fill the viewport before fitting the artwork, like the native splash.
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.fill,
      );
    }
    return const ColoredBox(color: Color(0xFF090909));
  }
}

class _MixroomLaunchBrandArtwork extends StatelessWidget {
  const _MixroomLaunchBrandArtwork();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;

        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned(
              top: height * 0.36,
              left: (width - (height * 0.218)) / 2,
              width: height * 0.218,
              height: height * 0.137,
              child: Image.asset(
                kMixroomLaunchWaveformAsset,
                fit: BoxFit.fill,
                alignment: Alignment.center,
                filterQuality: FilterQuality.high,
              ),
            ),
            Positioned(
              top: height * 0.497,
              left: width * 0.4275,
              width: width * 0.145,
              child: Image.asset(
                kMixroomWordmarkAsset,
                fit: BoxFit.fitWidth,
                filterQuality: FilterQuality.high,
              ),
            ),
          ],
        );
      },
    );
  }
}

class MixroomLocaleSelector extends StatelessWidget {
  const MixroomLocaleSelector({super.key});

  static const Map<String, String> _displayCodes = <String, String>{
    'en': 'EN',
    'ko': 'KR',
    'ja': 'JP',
  };

  static String _localeFlagAsset(Locale locale) {
    switch (locale.languageCode) {
      case 'ko':
        return kMixroomLocaleFlagKoAsset;
      case 'ja':
        return kMixroomLocaleFlagJaAsset;
      case 'en':
      default:
        return kMixroomLocaleFlagEnAsset;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<LocaleProvider>(
      builder: (context, localeProvider, _) {
        final locale = L10n.resolveSupportedLocale(localeProvider.locale);
        final code =
            MixroomLocaleSelector._displayCodes[locale.languageCode] ??
            locale.languageCode.toUpperCase();

        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              code,
              style: const TextStyle(
                fontFamily: 'Pretendard',
                color: Color(0xFFF4F4F4),
                fontSize: 15,
                height: 22 / 15,
                decoration: TextDecoration.underline,
                decorationColor: Color(0xFFF4F4F4),
                fontWeight: FontWeight.w400,
              ),
            ),
            const SizedBox(width: 10),
            TooltipVisibility(visible: false, child: Semantics(tooltip: L10n.translate(context, 'Language'), child: Tooltip(
              message: L10n.translate(context, 'Language'),
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(context)
                    .copyWith(scrollbars: false),
                child: MixroomGlassMenuHost(
                  builder: (context, controller, reduceMotion) => GlassMenu(
                    controller: controller,
                    interactionScale: reduceMotion ? 1 : 1.02,
                    stretch: reduceMotion ? 0 : 0.5,
                    menuAlignment: GlassMenuAlignment.topRight,
                    autoAdjustToScreen: true,
                    menuPadding: const EdgeInsets.all(12),
                    menuWidth: 204,
                    menuBorderRadius: 24,
                    itemBorderRadius: 18,
                    quality: GlassQuality.standard,
                    settings: kMixroomAuthLanguageMenuGlassSettings,
                    selectionColor: const Color.fromRGBO(244, 244, 244, 0.14),
                    triggerBuilder: (context, toggle) => InkWell(
                      onTap: toggle,
                      borderRadius: BorderRadius.circular(24),
                      child: Semantics(
                        button: true,
                        label: L10n.translate(context, 'Language'),
                        child: _MixroomCircularGlassButton(
                          size: 48,
                          showShadow: false,
                          icon: SvgPicture.asset(
                            MixroomLocaleSelector._localeFlagAsset(locale),
                            width: 25,
                            height: 25,
                          ),
                        ),
                      ),
                    ),
                    items: L10n.supportedLocales.map((supportedLocale) {
                      final itemCode =
                          MixroomLocaleSelector._displayCodes[supportedLocale
                              .languageCode] ??
                          supportedLocale.languageCode.toUpperCase();
                      final itemName = L10n.languageName(supportedLocale);
                      final isSelected =
                          supportedLocale.languageCode == locale.languageCode;

                      return GlassMenuItem(
                        title: '$itemCode  $itemName',
                        height: 52,
                        isSelected: isSelected,
                        icon: SvgPicture.asset(
                          MixroomLocaleSelector._localeFlagAsset(
                            supportedLocale,
                          ),
                          width: 25,
                          height: 25,
                        ),
                        trailing: isSelected
                            ? const Icon(
                                Icons.check_rounded,
                                size: 18,
                                color: Color.fromRGBO(244, 244, 244, 0.82),
                              )
                            : null,
                        titleStyle: const TextStyle(
                          fontFamily: 'Pretendard',
                          color: Color(0xFFF4F4F4),
                          fontSize: 14,
                          height: 20 / 14,
                          fontWeight: FontWeight.w500,
                        ),
                        onTap: () => L10n.setLocale(context, supportedLocale),
                      );
                    }).toList(),
                  ),
                ),
              ),
            ))),
          ],
        );
      },
    );
  }
}

class MixroomBrandLockup extends StatelessWidget {
  const MixroomBrandLockup({
    super.key,
    this.showWelcome = true,
    this.showMark = true,
  });

  final bool showWelcome;
  final bool showMark;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showMark) ...[
          Image.asset(
            kMixroomBrandMarkAsset,
            width: 100,
            height: 63,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.high,
          ),
          const SizedBox(height: 26),
        ],
        if (showWelcome) ...[
          Text(
            L10n.translate(context, 'Welcome to'),
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: 'Pretendard',
              color: Color(0xFFF4F4F4),
              fontSize: 15,
              height: 22 / 15,
              fontWeight: FontWeight.w400,
            ),
          ),
          const SizedBox(height: 4),
        ],
        Image.asset(
          kMixroomWordmarkAsset,
          width: 162,
          height: 23,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.high,
        ),
        const SizedBox(height: 8),
        Text(
          L10n.translate(context, 'Fast, AI-assisted music production'),
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontFamily: 'Pretendard',
            color: Color(0xFFF4F4F4),
            fontSize: 15,
            height: 22 / 15,
            fontWeight: FontWeight.w400,
          ),
        ),
      ],
    );
  }
}

class MixroomAuthTopBar extends StatelessWidget {
  const MixroomAuthTopBar({super.key, this.onBack});

  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: onBack == null
                ? const SizedBox(width: 48, height: 48)
                : MixroomAuthBackCircleButton(onTap: onBack),
          ),
          IgnorePointer(
            child: Image.asset(
              kMixroomBrandMarkAsset,
              width: 76,
              height: 48,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.high,
            ),
          ),
          const Align(
            alignment: Alignment.centerRight,
            child: MixroomLocaleSelector(),
          ),
        ],
      ),
    );
  }
}

class MixroomAuthBackCircleButton extends StatelessWidget {
  const MixroomAuthBackCircleButton({super.key, required this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: GlassButton.custom(
        label: 'Back',
        onTap: onTap ?? () {},
        enabled: enabled,
        interactionScale: reduceMotion ? 1 : null,
        stretch: reduceMotion ? 0 : 0.5,
        width: 48,
        height: 48,
        useOwnLayer: true,
        quality: GlassQuality.standard,
        style: GlassButtonStyle.filled,
        shape: const LiquidRoundedRectangle(borderRadius: 24),
        settings: kMixroomAuthButtonGlassSettings,
        child: Center(
          child: Transform.translate(
            offset: const Offset(-1, 0),
            child: SvgPicture.asset(
              kMixroomBackArrowAsset,
              width: 10,
              height: 18,
            ),
          ),
        ),
      ),
    );
  }
}

class MixroomGlassPanel extends StatelessWidget {
  const MixroomGlassPanel({
    super.key,
    required this.child,
    this.radius = 24,
    this.borderColor = kMixroomAuthGlassBorder,
  });

  final Widget child;
  final double radius;
  final Color borderColor;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: const [
          BoxShadow(
            color: Color.fromRGBO(0, 0, 0, 0.25),
            blurRadius: 15,
            spreadRadius: 8,
          ),
        ],
      ),
      child: GlassContainer(
        useOwnLayer: true,
        quality: GlassQuality.standard,
        clipBehavior: Clip.antiAlias,
        shape: LiquidRoundedRectangle(
          borderRadius: radius,
          side: BorderSide(color: borderColor),
        ),
        settings: kMixroomAuthGlassSettings,
        child: child,
      ),
    );
  }
}

class MixroomGlassDivider extends StatelessWidget {
  const MixroomGlassDivider({super.key});

  @override
  Widget build(BuildContext context) {
    return const Divider(
      height: 1,
      thickness: 1,
      color: Color.fromRGBO(244, 244, 244, 0.15),
      indent: 23,
      endIndent: 23,
    );
  }
}

class MixroomGlassTextFieldRow extends StatelessWidget {
  const MixroomGlassTextFieldRow({
    super.key,
    required this.controller,
    required this.label,
    this.hintText,
    this.focusNode,
    this.keyboardType,
    this.textInputAction,
    this.onChanged,
    this.onSubmitted,
    this.obscureText = false,
    this.readOnly = false,
    this.onTap,
    this.suffix,
    this.trailingText,
  });

  final TextEditingController controller;
  final String label;
  final String? hintText;
  final FocusNode? focusNode;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool obscureText;
  final bool readOnly;
  final VoidCallback? onTap;
  final Widget? suffix;
  final String? trailingText;

  @override
  Widget build(BuildContext context) {
    final hasValue = controller.text.trim().isNotEmpty;
    return SizedBox(
      height: 58,
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        keyboardType: keyboardType,
        textInputAction: textInputAction,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        obscureText: obscureText,
        readOnly: readOnly,
        onTap: onTap,
        cursorColor: Colors.white,
        style: const TextStyle(
          fontFamily: 'Pretendard',
          color: Color(0xFFF4F4F4),
          fontSize: 15,
          height: 22 / 15,
          fontWeight: FontWeight.w400,
        ),
        decoration: InputDecoration(
          border: InputBorder.none,
          isDense: true,
          // A single placeholder needs a slight optical downward offset. Once
          // the label floats, balance the two-line label/value group instead.
          contentPadding: hasValue
              ? const EdgeInsets.fromLTRB(23, 18, 23, 18)
              : const EdgeInsets.fromLTRB(23, 22, 23, 14),
          hintText: hasValue ? null : (hintText ?? label),
          hintStyle: const TextStyle(
            fontFamily: 'Pretendard',
            color: Color(0xFFF4F4F4),
            fontSize: 15,
            height: 22 / 15,
            fontWeight: FontWeight.w400,
          ),
          labelText: hasValue ? label : null,
          labelStyle: const TextStyle(
            fontFamily: 'Pretendard',
            color: Color.fromRGBO(244, 244, 244, 0.50),
            fontSize: 12,
            height: 18 / 12,
            fontWeight: FontWeight.w400,
          ),
          floatingLabelBehavior: FloatingLabelBehavior.always,
          suffixIconConstraints: const BoxConstraints(
            minWidth: 0,
            minHeight: 0,
          ),
          suffixIcon: _MixroomGlassSuffix(
            trailingText: trailingText,
            suffix: suffix,
          ),
        ),
      ),
    );
  }
}

class MixroomSignInFieldsCard extends StatelessWidget {
  const MixroomSignInFieldsCard({
    super.key,
    required this.emailController,
    required this.passwordController,
    required this.hidePassword,
    required this.onEmailChanged,
    required this.onPasswordChanged,
    required this.onTogglePasswordVisibility,
    this.onEmailSubmitted,
    this.onPasswordSubmitted,
    this.onEmailEditingComplete,
    this.emailFocusNode,
    this.passwordFocusNode,
    this.hasError = false,
  });

  final TextEditingController emailController;
  final TextEditingController passwordController;
  final bool hidePassword;
  final ValueChanged<String> onEmailChanged;
  final ValueChanged<String> onPasswordChanged;
  final VoidCallback onTogglePasswordVisibility;
  final ValueChanged<String>? onEmailSubmitted;
  final ValueChanged<String>? onPasswordSubmitted;
  final VoidCallback? onEmailEditingComplete;
  final FocusNode? emailFocusNode;
  final FocusNode? passwordFocusNode;
  final bool hasError;

  @override
  Widget build(BuildContext context) {
    final borderColor = hasError
        ? const Color.fromRGBO(255, 126, 136, 0.65)
        : Colors.transparent;
    final platform = Theme.of(context).platform;
    final emailAction = platform == TargetPlatform.iOS
        ? TextInputAction.done
        : TextInputAction.next;
    return MixroomGlassPanel(
      borderColor: borderColor,
      child: Column(
        children: [
          _MixroomFieldRow(
            controller: emailController,
            focusNode: emailFocusNode,
            hintText: L10n.translate(context, 'Email or Username'),
            keyboardType: TextInputType.emailAddress,
            textInputAction: emailAction,
            onChanged: onEmailChanged,
            onSubmitted: onEmailSubmitted,
            onEditingComplete: onEmailEditingComplete,
          ),
          const MixroomGlassDivider(),
          _MixroomFieldRow(
            controller: passwordController,
            focusNode: passwordFocusNode,
            hintText: L10n.translate(context, 'Password'),
            obscureText: hidePassword,
            textInputAction: TextInputAction.done,
            onChanged: onPasswordChanged,
            onSubmitted: onPasswordSubmitted,
            suffix: Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.only(right: 13),
                child: SizedBox.square(
                  dimension: 40,
                  child: IconButton(
                    onPressed: onTogglePasswordVisibility,
                    splashRadius: 18,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 40,
                      height: 40,
                    ),
                    icon: SvgPicture.asset(
                      hidePassword
                          ? kMixroomEyeIconAsset
                          : kMixroomEyeOffIconAsset,
                      width: 20,
                      height: 14,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MixroomFieldRow extends StatelessWidget {
  const _MixroomFieldRow({
    required this.controller,
    required this.hintText,
    required this.onChanged,
    this.focusNode,
    this.keyboardType,
    this.textInputAction,
    this.onSubmitted,
    this.onEditingComplete,
    this.obscureText = false,
    this.suffix,
  });

  final TextEditingController controller;
  final String hintText;
  final ValueChanged<String> onChanged;
  final FocusNode? focusNode;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onEditingComplete;
  final bool obscureText;
  final Widget? suffix;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 58,
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        keyboardType: keyboardType,
        textInputAction: textInputAction,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        onEditingComplete: onEditingComplete,
        obscureText: obscureText,
        cursorColor: Colors.white,
        style: const TextStyle(
          fontFamily: 'Pretendard',
          color: Color(0xFFF4F4F4),
          fontSize: 15,
          height: 22 / 15,
          fontWeight: FontWeight.w400,
        ),
        decoration: InputDecoration(
          border: InputBorder.none,
          contentPadding: const EdgeInsets.fromLTRB(23, 22, 23, 14),
          isDense: true,
          hintText: hintText,
          hintStyle: const TextStyle(
            fontFamily: 'Pretendard',
            color: Color(0xFFF4F4F4),
            fontSize: 15,
            height: 22 / 15,
            fontWeight: FontWeight.w400,
          ),
          suffixIconConstraints: const BoxConstraints.tightFor(
            width: 66,
            height: 58,
          ),
          suffixIcon: suffix,
        ),
      ),
    );
  }
}

class _MixroomGlassSuffix extends StatelessWidget {
  const _MixroomGlassSuffix({required this.trailingText, required this.suffix});

  final String? trailingText;
  final Widget? suffix;

  @override
  Widget build(BuildContext context) {
    if ((trailingText ?? '').trim().isEmpty && suffix == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      // A 20 px glyph centered in a 40 px action lands on the divider's
      // 23 px end inset with 13 px of outer padding.
      padding: const EdgeInsets.only(right: 13),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if ((trailingText ?? '').trim().isNotEmpty)
            Padding(
              padding: EdgeInsets.only(right: suffix == null ? 0 : 10),
              child: Text(
                trailingText!,
                style: const TextStyle(
                  fontFamily: 'Pretendard',
                  color: Color(0xFFF4F4F4),
                  fontSize: 15,
                  height: 22 / 15,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ),
          if (suffix != null) suffix!,
        ],
      ),
    );
  }
}

class _MixroomPressFeedback extends StatefulWidget {
  const _MixroomPressFeedback({
    required this.child,
    required this.enabled,
    this.pressScale = 0.965,
  });

  final Widget child;
  final bool enabled;
  final double pressScale;

  @override
  State<_MixroomPressFeedback> createState() => _MixroomPressFeedbackState();
}

class _MixroomPressFeedbackState extends State<_MixroomPressFeedback> {
  bool _pressed = false;

  @override
  void didUpdateWidget(_MixroomPressFeedback oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) _pressed = false;
  }

  void _setPressed(bool value) {
    if (!widget.enabled) value = false;
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedScale(
        scale: !reduceMotion && _pressed ? widget.pressScale : 1,
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: AnimatedOpacity(
          opacity: _pressed ? 0.9 : 1,
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 90),
          curve: Curves.easeOutCubic,
          child: widget.child,
        ),
      ),
    );
  }
}

class MixroomAuthConsentRow extends StatelessWidget {
  const MixroomAuthConsentRow({
    super.key,
    required this.value,
    required this.onChanged,
    this.label,
    this.richLabel,
  }) : assert(label != null || richLabel != null);

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? label;
  final Widget? richLabel;

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final textStyle = const TextStyle(
      fontFamily: 'Pretendard',
      color: Color.fromRGBO(244, 244, 244, 0.86),
      fontSize: 13,
      height: 18 / 13,
      fontWeight: FontWeight.w400,
    );

    return Semantics(
      button: true,
      checked: value,
      enabled: enabled,
      child: _MixroomPressFeedback(
        enabled: enabled,
        pressScale: 0.985,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: enabled ? () => onChanged!(!value) : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  AnimatedContainer(
                    duration: reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 140),
                    curve: Curves.easeOutCubic,
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: value
                          ? const Color.fromRGBO(244, 244, 244, 0.13)
                          : Colors.transparent,
                      border: Border.all(
                        color: value
                            ? const Color(0xFFF4F4F4)
                            : const Color.fromRGBO(244, 244, 244, 0.76),
                        width: 1.3,
                      ),
                    ),
                    child: value
                        ? const Icon(
                            Icons.check_rounded,
                            color: Color(0xFFF4F4F4),
                            size: 11,
                          )
                        : null,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DefaultTextStyle(
                      style: textStyle,
                      child: richLabel ?? Text(label!),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class MixroomAuthInlineLink extends StatelessWidget {
  const MixroomAuthInlineLink({
    super.key,
    required this.label,
    required this.onTap,
  });

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Semantics(
        link: true,
        enabled: onTap != null,
        child: Text(
          label,
          style: const TextStyle(
            fontFamily: 'Pretendard',
            color: Color(0xFFF4F4F4),
            fontSize: 13,
            height: 18 / 13,
            fontWeight: FontWeight.w500,
            decoration: TextDecoration.underline,
            decorationColor: Color(0xFFF4F4F4),
          ),
        ),
      ),
    );
  }
}

class MixroomFieldActionIconButton extends StatelessWidget {
  const MixroomFieldActionIconButton({
    super.key,
    required this.assetPath,
    required this.semanticLabel,
    required this.onPressed,
    required this.iconWidth,
    required this.iconHeight,
    this.turns = 0,
    this.offset = Offset.zero,
    this.disabledOpacity = 1,
  });

  final String assetPath;
  final String semanticLabel;
  final VoidCallback? onPressed;
  final double iconWidth;
  final double iconHeight;
  final double turns;
  final Offset offset;
  final double disabledOpacity;

  @override
  Widget build(BuildContext context) {
    final icon = SvgPicture.asset(
      assetPath,
      width: iconWidth,
      height: iconHeight,
    );
    return SizedBox.square(
      dimension: 40,
      child: TooltipVisibility(visible: false, child: MergeSemantics(child: Semantics(tooltip: semanticLabel, child: IconButton(tooltip: semanticLabel, onPressed: onPressed, splashRadius: 18, padding: EdgeInsets.zero, constraints: const BoxConstraints.tightFor(width: 40, height: 40), icon: Transform.translate(offset: offset, child: Opacity(opacity: onPressed == null ? disabledOpacity : 1, child: turns == 0 ? icon : Transform.rotate(angle: turns, child: icon))))))),
    );
  }
}

class MixroomPillButton extends StatelessWidget {
  const MixroomPillButton({
    super.key,
    required this.label,
    required this.onTap,
    required this.width,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onTap;
  final double width;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final disabled = onTap == null || busy;
    return _MixroomPressFeedback(
      enabled: !disabled && !busy,
      child: SizedBox(
        width: width,
        height: 48,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: disabled
                  ? const [
                      Color.fromRGBO(244, 244, 244, 0.22),
                      Color.fromRGBO(25, 94, 160, 0.22),
                    ]
                  : const [
                      Color.fromRGBO(244, 244, 244, 0.50),
                      Color.fromRGBO(25, 94, 160, 0.50),
                    ],
              stops: const [0.56, 1.0],
            ),
            boxShadow: const [
              BoxShadow(
                color: Color.fromRGBO(0, 0, 0, 0.25),
                blurRadius: 15,
                spreadRadius: 8,
              ),
            ],
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(24),
              onTap: disabled ? null : onTap,
              child: Center(
                child: busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            Color(0xFFF4F4F4),
                          ),
                        ),
                      )
                    : Text(
                        label,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontFamily: 'Pretendard',
                          color: Color(0xFFF4F4F4),
                          fontSize: 18,
                          height: 22 / 18,
                          fontWeight: FontWeight.w600,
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

class MixroomGlassPillButton extends StatelessWidget {
  const MixroomGlassPillButton({
    super.key,
    required this.label,
    required this.onTap,
    required this.width,
    this.busy = false,
    this.settings = kMixroomAuthButtonGlassSettings,
  });

  final String label;
  final VoidCallback? onTap;
  final double width;
  final bool busy;
  final LiquidGlassSettings settings;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null && !busy;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [
          BoxShadow(
            color: Color.fromRGBO(0, 0, 0, 0.25),
            blurRadius: 15,
            spreadRadius: 8,
          ),
        ],
      ),
      child: GlassButton.custom(
        label: label,
        onTap: onTap ?? () {},
        enabled: enabled,
        interactionScale: reduceMotion ? 1 : null,
        stretch: reduceMotion ? 0 : 0.5,
        width: width,
        height: 48,
        useOwnLayer: true,
        quality: GlassQuality.standard,
        style: GlassButtonStyle.filled,
        shape: const LiquidRoundedRectangle(borderRadius: 24),
        settings: settings,
        child: Center(
          child: busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.4,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      Color(0xFFF4F4F4),
                    ),
                  ),
                )
              : Text(
                  label,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontFamily: 'Pretendard',
                    color: Color(0xFFF4F4F4),
                    fontSize: 18,
                    height: 22 / 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
        ),
      ),
    );
  }
}

class MixroomSecondaryPillButton extends StatelessWidget {
  const MixroomSecondaryPillButton({
    super.key,
    required this.label,
    required this.onTap,
    required this.width,
  });

  final String label;
  final VoidCallback? onTap;
  final double width;

  @override
  Widget build(BuildContext context) {
    final disabled = onTap == null;
    return _MixroomPressFeedback(
      enabled: !disabled,
      child: SizedBox(
        width: width,
        height: 48,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            color: disabled
                ? const Color.fromRGBO(244, 244, 244, 0.12)
                : const Color.fromRGBO(244, 244, 244, 0.20),
            boxShadow: const [
              BoxShadow(
                color: Color.fromRGBO(0, 0, 0, 0.25),
                blurRadius: 15,
                spreadRadius: 8,
              ),
            ],
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(24),
              onTap: onTap,
              child: Center(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'Pretendard',
                    color: disabled
                        ? const Color.fromRGBO(244, 244, 244, 0.52)
                        : const Color(0xFFF4F4F4),
                    fontSize: 18,
                    height: 22 / 18,
                    fontWeight: FontWeight.w600,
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

/// Shared optically centered provider assets for authentication and Account.
class MixroomSocialProviderIcon extends StatelessWidget {
  const MixroomSocialProviderIcon({super.key, required this.assetPath});
  final String assetPath;
  @override
  Widget build(BuildContext context) {
    final iconAsset = switch (assetPath) {
      kMixroomGoogleSocialAsset => kMixroomGoogleSocialIconAsset,
      kMixroomAppleSocialAsset => kMixroomAppleSocialIconAsset,
      kMixroomKakaoSocialAsset => kMixroomKakaoSocialIconAsset,
      _ => assetPath,
    };
    final size = switch (assetPath) {
      kMixroomGoogleSocialAsset => const Size(21.78, 22.22),
      kMixroomAppleSocialAsset => const Size(22.26, 24.20),
      kMixroomKakaoSocialAsset => const Size(24.96, 23.01),
      _ => const Size(22, 22),
    };
    final picture = SvgPicture.asset(
      iconAsset,
      width: size.width,
      height: size.height,
    );
    return switch (assetPath) {
      kMixroomAppleSocialAsset => Transform.translate(
        offset: const Offset(-1.02, -0.90),
        child: picture,
      ),
      kMixroomKakaoSocialAsset => Transform.translate(
        offset: const Offset(0.50, 0.50),
        child: picture,
      ),
      _ => picture,
    };
  }
}

class MixroomSocialIconButton extends StatelessWidget {
  const MixroomSocialIconButton({
    super.key,
    required this.assetPath,
    required this.semanticLabel,
    required this.onTap,
  });

  final String assetPath;
  final String semanticLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final icon = MixroomSocialProviderIcon(assetPath: assetPath);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      button: true,
      label: semanticLabel,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: Color.fromRGBO(0, 0, 0, 0.25),
              blurRadius: 15,
              spreadRadius: 8,
            ),
          ],
        ),
        child: GlassButton.custom(
          label: semanticLabel,
          onTap: onTap ?? () {},
          enabled: onTap != null,
          interactionScale: reduceMotion ? 1 : null,
          stretch: reduceMotion ? 0 : 0.5,
          width: 48,
          height: 48,
          useOwnLayer: true,
          quality: GlassQuality.standard,
          style: GlassButtonStyle.filled,
          shape: const LiquidRoundedRectangle(borderRadius: 24),
          settings: kMixroomAuthSocialGlassSettings,
          child: Opacity(
            opacity: onTap == null ? 0.45 : 1,
            child: Center(child: icon),
          ),
        ),
      ),
    );
  }
}

class _MixroomCircularGlassButton extends StatelessWidget {
  const _MixroomCircularGlassButton({
    required this.size,
    required this.icon,
    this.showShadow = true,
  });

  final double size;
  final Widget icon;
  final bool showShadow;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: showShadow
            ? const [
                BoxShadow(
                  color: Color.fromRGBO(0, 0, 0, 0.25),
                  blurRadius: 15,
                  spreadRadius: 8,
                ),
              ]
            : null,
      ),
      child: GlassContainer(
        width: size,
        height: size,
        useOwnLayer: true,
        quality: GlassQuality.standard,
        clipBehavior: Clip.antiAlias,
        shape: LiquidRoundedRectangle(borderRadius: size / 2),
        settings: kMixroomAuthButtonGlassSettings,
        child: Center(child: icon),
      ),
    );
  }
}
