import 'package:flutter/foundation.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

/// Preserve the established frosted material. Native mobile popup motion uses
/// the compact fade; quality selection remains with the existing app policy.
abstract final class PopupGlassMaterial {
  static bool get fastMotion =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static const duration = Duration(milliseconds: 160);

  static GlassQuality get quality => GlassQuality.standard;

  static LiquidGlassSettings settings(LiquidGlassSettings original) => original;
}
