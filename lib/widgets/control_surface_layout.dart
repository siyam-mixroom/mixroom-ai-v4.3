import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Pass the control's allocated minimum bounds to its painted inner surface.
/// GlassButton centers a loosely constrained child, so an inner fill otherwise
/// shrinks below an external minimum width or an explicit button height.
/// This adds no padding, enlarges no hit target, and keeps unbounded chips
/// content-sized. Surface margins, if any, remain the caller's responsibility.
class ControlSurfaceLayout extends StatelessWidget {
  const ControlSurfaceLayout({
    super.key,
    required this.builder,
    this.width,
    this.height,
    this.minWidth = 0,
  });

  final double? width, height;
  final double minWidth;
  final Widget Function(BuildContext context, BoxConstraints surfaceBounds)
  builder;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final widthFloor = width == null
          ? math.max(minWidth, bounds.minWidth)
          : width!.isFinite
          ? width!
          : bounds.hasBoundedWidth
          ? bounds.maxWidth
          : math.max(minWidth, bounds.minWidth);
      return builder(
        context,
        BoxConstraints(
          minWidth: bounds.constrainWidth(widthFloor),
          minHeight: bounds.constrainHeight(height ?? bounds.minHeight),
        ),
      );
    },
  );
}
