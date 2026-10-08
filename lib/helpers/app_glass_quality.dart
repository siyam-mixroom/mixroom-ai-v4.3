import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

/// One measured-performance policy for mobile. Desktop material stays unchanged.
class AppGlassQuality {
  static bool adaptiveOn(TargetPlatform platform, {bool isWeb = kIsWeb}) =>
      !isWeb &&
      (platform == TargetPlatform.iOS || platform == TargetPlatform.android);

  // Null initialQuality intentionally enables cold-start warm-up. Standard is
  // the ceiling, not a forced tier: slower devices may use Minimal. Keep the
  // library's two-window degradation, slow recovery and eight-second cooldown.
  static const mobileConfig = GlassAdaptiveScopeConfig(
    minQuality: GlassQuality.minimal,
    maxQuality: GlassQuality.standard,
    targetFrameMs: 16,
    warmupPremiumThresholdMs: 12,
    warmupStandardThresholdMs: 16,
    degradeThresholdMultiplier: 1,
  );
}

/// Use the established 60 fps quality budget, not the display's maximum refresh
/// rate. Device measurements show that forcing a downgrade at 120 Hz can select
/// a slower rendering path. This policy does not cap the application's fps.
/// The library owns tier hysteresis, timing subscriptions and lifecycle.
class AppGlassQualityScope extends StatelessWidget {
  const AppGlassQualityScope({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => LiquidGlassWidgets.wrap(
    adaptiveQuality: AppGlassQuality.adaptiveOn(defaultTargetPlatform),
    adaptiveConfig: AppGlassQuality.mobileConfig,
    brightnessResolver: Theme.maybeBrightnessOf,
    child: child,
  );
}
