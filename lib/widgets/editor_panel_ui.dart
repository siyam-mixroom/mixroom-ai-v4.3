import 'package:flutter/material.dart';

import 'control_surface_layout.dart';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'editor_left_panel_ui.dart';

/// The editor's two side rails share Figma's blue-to-neutral material range.
/// Information stays flat inside it: meters and sliders must not pay for a
/// glass layer on every audio frame.
abstract final class EditorPanelStyle {
  static const foreground = Color(0xFFF4F4F4);
  static const secondary = Color.fromRGBO(244, 244, 244, .70);
  static const primary = Color.fromRGBO(0, 149, 255, .60);
  static const neutral = Color.fromRGBO(244, 244, 244, .12);
  static const selected = Color.fromRGBO(244, 244, 244, .80);
  static const selectedForeground = Color(0xFF195EA0);
  static const radius = 34.0;
  static const transition = Duration(milliseconds: 160);
  static const corners = BorderRadius.only(
    topLeft: Radius.circular(radius),
    bottomLeft: Radius.circular(radius),
  );

  static BoxDecoration sectionDecoration({Color? accent, double radius = 16}) =>
      BoxDecoration(
        // A quiet working surface, not another frosted/glossy panel.
        color: accent == null
            ? const Color.fromRGBO(9, 33, 53, .32)
            : Color.lerp(
                const Color(0xFF092135),
                accent,
                .12,
              )!.withValues(alpha: .40),
        borderRadius: BorderRadius.circular(radius),
      );

  static BoxDecoration insetDecoration({double radius = 10}) => BoxDecoration(
    color: const Color.fromRGBO(0, 0, 0, .16),
    borderRadius: BorderRadius.circular(radius),
  );

  static Duration duration(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : transition;
}

/// One independently cached Standard glass backdrop. The square window-side
/// corners are obtained by clipping the off-canvas end, not painting a rim.
class EditorRightPanelSurface extends StatelessWidget {
  const EditorRightPanelSurface({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      borderRadius: EditorPanelStyle.corners,
      boxShadow: [EditorLeftPanelStyle.shadow],
    ),
    child: ClipRRect(
      borderRadius: EditorPanelStyle.corners,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            left: 0,
            right: -EditorPanelStyle.radius,
            top: 0,
            bottom: 0,
            child: IgnorePointer(
              child: RepaintBoundary(
                child: GlassContainer(
                  quality: GlassQuality.standard,
                  useOwnLayer: true,
                  clipBehavior: Clip.antiAlias,
                  shape: const LiquidRoundedRectangle(
                    borderRadius: EditorPanelStyle.radius,
                  ),
                  settings: const LiquidGlassSettings(
                    glassColor: Colors.transparent,
                  ),
                  child: const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: EditorLeftPanelStyle.gradient,
                    ),
                    child: SizedBox.expand(),
                  ),
                ),
              ),
            ),
          ),
          Material(type: MaterialType.transparency, child: child),
        ],
      ),
    ),
  );
}

/// Keep both actions readable when a resized/touch panel cannot fit a pair.
/// The controls and callbacks are unchanged; only their allocation adapts.
class EditorPanelActionPair extends StatelessWidget {
  const EditorPanelActionPair({
    super.key,
    required this.first,
    required this.second,
  });

  final Widget first, second;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final labelScale = MediaQuery.textScalerOf(context).scale(12) / 12;
      if (constraints.maxWidth < 240 * labelScale) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [first, const SizedBox(height: 8), second],
        );
      }
      return Row(
        children: [
          Expanded(child: first),
          const SizedBox(width: 8),
          Expanded(child: second),
        ],
      );
    },
  );
}

/// Use the library's focus, keyboard, hover and press feedback. Flat inset
/// fills avoid stacking optical layers inside the side-panel material.
class EditorPanelAction extends StatelessWidget {
  const EditorPanelAction({
    super.key,
    required this.label,
    required this.onTap,
    required this.child,
    this.width,
    this.height = 44,
    this.radius = 16,
    this.selected = false,
    this.primary = false,
    this.showHoverHint = false,
  });

  final String label;
  final VoidCallback? onTap;
  final Widget child;
  final double? width;
  final double height;
  final double radius;
  final bool selected;
  final bool primary;
  final bool showHoverHint;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    return ControlSurfaceLayout(
      width: width,
      height: height,
      builder: (context, surfaceBounds) => Semantics(
        selected: selected,
        child: TooltipVisibility(
          visible: showHoverHint,
          child: Semantics(
            tooltip: showHoverHint ? null : label,
            child: Tooltip(
              message: label,
              child: GlassButton.custom(
                label: label,
                onTap: onTap ?? () {},
                enabled: onTap != null,
                width: width,
                height: height,
                quality: GlassQuality.standard,
                style: GlassButtonStyle.transparent,
                shape: LiquidRoundedRectangle(borderRadius: radius),
                stretch: reducedMotion ? 0 : .15,
                interactionScale: reducedMotion ? 1 : null,
                child: AnimatedContainer(
                  duration: EditorPanelStyle.duration(context),
                  constraints: surfaceBounds,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selected
                        ? EditorPanelStyle.selected
                        : primary
                        ? EditorPanelStyle.primary
                        : EditorPanelStyle.neutral,
                    borderRadius: BorderRadius.circular(radius),
                  ),
                  child: IconTheme.merge(
                    data: IconThemeData(
                      color: selected
                          ? EditorPanelStyle.selectedForeground
                          : EditorPanelStyle.foreground,
                    ),
                    child: DefaultTextStyle.merge(
                      style: TextStyle(
                        fontFamily: 'Pretendard',
                        color: selected
                            ? EditorPanelStyle.selectedForeground
                            : EditorPanelStyle.foreground,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                      child: child,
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

/// Stable meter geometry with the original tap and vertical-drag affordances.
class EditorPanelMasterMeter extends StatelessWidget {
  const EditorPanelMasterMeter({
    super.key,
    required this.title,
    required this.toggleLabel,
    required this.levelLabel,
    required this.levelColor,
    required this.expanded,
    required this.onToggle,
    required this.meter,
  });

  final String title;
  final String toggleLabel;
  final String levelLabel;
  final Color levelColor;
  final bool expanded;
  final VoidCallback onToggle;
  final Widget meter;

  @override
  Widget build(BuildContext context) => Semantics(
    toggled: expanded,
    child: GestureDetector(
      onVerticalDragUpdate: (details) {
        if ((details.delta.dy < -2 && !expanded) ||
            (details.delta.dy > 3 && expanded)) {
          onToggle();
        }
      },
      child: EditorPanelAction(
        label: toggleLabel,
        onTap: onToggle,
        height: 94,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        const Icon(
                          Icons.surround_sound_outlined,
                          size: 16,
                          color: EditorPanelStyle.foreground,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      levelLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: levelColor,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    expanded
                        ? Icons.keyboard_arrow_down_rounded
                        : Icons.keyboard_arrow_up_rounded,
                    size: 20,
                    color: EditorPanelStyle.foreground,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(child: RepaintBoundary(child: meter)),
            ],
          ),
        ),
      ),
    ),
  );
}
