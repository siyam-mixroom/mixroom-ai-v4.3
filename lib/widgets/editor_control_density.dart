import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Restore compact pointer controls without shrinking phone/tablet targets.
/// Use the host platform, not window width: a small desktop window is still
/// pointer-driven, and a landscape tablet still needs touch-sized controls.
abstract final class EditorControlDensity {
  static bool isDesktop(BuildContext context) =>
      switch (Theme.of(context).platform) {
        TargetPlatform.macOS ||
        TargetPlatform.windows ||
        TargetPlatform.linux => true,
        _ => false,
      };

  static double extent(BuildContext context, double desktop) =>
      isDesktop(context) ? desktop : math.max(44, desktop);

  static double fontSize(
    BuildContext context,
    double desktop, {
    double touch = 12,
  }) => isDesktop(context) ? desktop : touch;

  /// Text actions can grow for accessibility instead of clipping scaled text.
  static double textHeight(
    BuildContext context,
    double desktop, {
    required double fontSize,
  }) => math.max(
    extent(context, desktop),
    MediaQuery.textScalerOf(context).scale(fontSize) * 1.4 + 12,
  );
}
