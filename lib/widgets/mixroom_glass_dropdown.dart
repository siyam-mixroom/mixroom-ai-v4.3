import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

Future<T?> showMixroomGlassDropdown<T>({
  required BuildContext anchorContext,
  required Widget child,
  double verticalGap = 0,
  double horizontalInset = 12,
  double verticalInset = 6,
  double? minWidth,
  double? maxWidth,
  double? preferredHeight,
  bool preferAbove = false,
  double radius = 24,
  Color color = const Color.fromRGBO(244, 244, 244, 0.50),
  EdgeInsetsGeometry padding = const EdgeInsets.symmetric(
    horizontal: 4,
    vertical: 1,
  ),
}) {
  final anchorBox = anchorContext.findRenderObject() as RenderBox?;
  final overlay =
      Overlay.of(anchorContext).context.findRenderObject() as RenderBox?;
  if (anchorBox == null ||
      overlay == null ||
      !anchorBox.hasSize ||
      !overlay.hasSize) {
    return Future<T?>.value();
  }

  final anchorOffset = anchorBox.localToGlobal(Offset.zero, ancestor: overlay);

  return Navigator.of(anchorContext).push<T>(
    _MixroomGlassDropdownRoute<T>(
      anchorContext: anchorContext,
      initialAnchorRect: anchorOffset & anchorBox.size,
      verticalGap: verticalGap,
      horizontalInset: horizontalInset,
      verticalInset: verticalInset,
      minWidth: minWidth,
      maxWidth: maxWidth,
      preferredHeight: preferredHeight,
      preferAbove: preferAbove,
      radius: radius,
      color: color,
      padding: padding,
      child: child,
      reduceMotion: MediaQuery.disableAnimationsOf(anchorContext),
    ),
  );
}

class _MixroomGlassDropdownRoute<T> extends PopupRoute<T> {
  _MixroomGlassDropdownRoute({
    required this.anchorContext,
    required this.initialAnchorRect,
    required this.verticalGap,
    required this.horizontalInset,
    required this.verticalInset,
    required this.minWidth,
    required this.maxWidth,
    required this.preferredHeight,
    required this.preferAbove,
    required this.radius,
    required this.color,
    required this.padding,
    required this.child,
    required this.reduceMotion,
  });

  final BuildContext anchorContext;
  final Rect initialAnchorRect;
  final double verticalGap, horizontalInset, verticalInset;
  final double? minWidth, maxWidth, preferredHeight;
  final bool preferAbove;
  final double radius;
  final Color color;
  final EdgeInsetsGeometry padding;
  final Widget child;
  final bool reduceMotion;

  @override
  Color? get barrierColor => Colors.transparent;

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => 'Dismiss dropdown';

  @override
  Duration get transitionDuration =>
      reduceMotion ? Duration.zero : GlassDefaults.materializeDuration;

  @override
  Duration get reverseTransitionDuration =>
      reduceMotion ? Duration.zero : GlassDefaults.dematerializeDuration;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final surface = Material(
      type: MaterialType.transparency,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: GlassContainer(
          quality: GlassQuality.standard,
          useOwnLayer: true,
          clipBehavior: Clip.antiAlias,
          shape: LiquidRoundedRectangle(borderRadius: radius),
          settings: LiquidGlassSettings(glassColor: color),
          padding: padding,
          child: child,
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        var anchorRect = initialAnchorRect;
        final anchorBox = anchorContext.mounted
            ? anchorContext.findRenderObject() as RenderBox?
            : null;
        final overlay =
            Overlay.of(context).context.findRenderObject() as RenderBox?;
        if (anchorBox != null &&
            overlay != null &&
            anchorBox.hasSize &&
            overlay.hasSize) {
          anchorRect =
              anchorBox.localToGlobal(Offset.zero, ancestor: overlay) &
              anchorBox.size;
        }
        final media = MediaQuery.of(context);
        final safeLeft = horizontalInset + media.viewPadding.left;
        final safeRight = math.max(
          safeLeft,
          constraints.maxWidth - horizontalInset - media.viewPadding.right,
        );
        final safeTop = verticalInset + media.viewPadding.top;
        final safeBottom = math.max(
          safeTop,
          constraints.maxHeight -
              verticalInset -
              math.max(media.viewInsets.bottom, media.viewPadding.bottom),
        );
        final availableWidth = safeRight - safeLeft;
        final widthLimit = math.min(maxWidth ?? availableWidth, availableWidth);
        final width = anchorRect.width
            .clamp(math.min(minWidth ?? 0, widthLimit), widthLimit)
            .toDouble();
        final left = anchorRect.left
            .clamp(safeLeft, math.max(safeLeft, safeRight - width))
            .toDouble();
        final availableHeight = safeBottom - safeTop;
        final belowTop = anchorRect.bottom + verticalGap;
        final belowSpace = (safeBottom - belowTop)
            .clamp(0.0, availableHeight)
            .toDouble();
        final aboveSpace = (anchorRect.top - verticalGap - safeTop)
            .clamp(0.0, availableHeight)
            .toDouble();
        final desiredFitsBelow =
            preferredHeight == null || preferredHeight! <= belowSpace;
        final opensAbove = preferAbove
            ? aboveSpace >= belowSpace * 0.55
            : !desiredFitsBelow && aboveSpace > belowSpace;
        final sideHeight = math.max(1.0, opensAbove ? aboveSpace : belowSpace);
        final heightLimit = math.min(preferredHeight ?? sideHeight, sideHeight);
        final topLimit = math.max(safeTop, safeBottom - heightLimit);
        final top =
            (opensAbove ? anchorRect.top - verticalGap - heightLimit : belowTop)
                .clamp(safeTop, topLimit)
                .toDouble();
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () => Navigator.of(context).pop(),
                child: const SizedBox.expand(),
              ),
            ),
            Positioned(
              left: left,
              top: top,
              width: width,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: heightLimit),
                child: reduceMotion
                    ? surface
                    : GlassMaterializeTransition(
                        animation: animation,
                        alignment: opensAbove
                            ? Alignment.bottomCenter
                            : Alignment.topCenter,
                        child: surface,
                      ),
              ),
            ),
          ],
        );
      },
    );
  }
}
