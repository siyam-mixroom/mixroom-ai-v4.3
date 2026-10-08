import 'package:flutter/material.dart';

import 'control_surface_layout.dart';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'editor_panel_ui.dart';

/// Shared material for the inline Volume / Effects / Automation expansion.
/// Audio data remains a flat, independently painted working surface.
abstract final class EditorTrackDetailStyle {
  static const surface = Color.fromRGBO(244, 244, 244, .20);
  static const header = Color.fromRGBO(9, 33, 53, .28);
  static const lane = Color.fromRGBO(9, 33, 53, .32);
  static const inset = Color.fromRGBO(0, 0, 0, .12);
  static const divider = Color.fromRGBO(244, 244, 244, .16);
  static const sliderActive = Color(0xFF0095FF);
  static const sliderInactive = Color.fromRGBO(244, 244, 244, .22);
  static const sliderThumb = Color(0xFFF4F4F4);

  static BoxDecoration deviceDecoration({
    required bool selected,
    required bool dragging,
    required bool active,
    Color? accent,
  }) => BoxDecoration(
    color: selected
        ? EditorPanelStyle.selected
        : Color.alphaBlend(
            (accent ?? Colors.transparent).withValues(
              alpha: accent == null
                  ? 0
                  : active
                  ? .12
                  : .05,
            ),
            Color.fromRGBO(244, 244, 244, active ? .12 : .06),
          ),
    borderRadius: BorderRadius.circular(24),
    // This is a functional selection/reordering outline, not a glossy rim.
    border: selected || dragging
        ? Border.all(color: sliderActive, width: dragging ? 2 : 1)
        : null,
    boxShadow: dragging
        ? const [
            BoxShadow(
              color: Color.fromRGBO(0, 0, 0, .25),
              blurRadius: 16,
              offset: Offset(0, 6),
            ),
          ]
        : null,
  );
}

/// Flat FX controls use the same selection and interaction feedback as the
/// editor tabs. Callers retain their exact padding, height and menu anchors.
class EditorEffectControl extends StatelessWidget {
  const EditorEffectControl({
    super.key,
    required this.label,
    required this.onTap,
    required this.child,
    this.width,
    this.height,
    this.radius = 14,
    this.padding = EdgeInsets.zero,
    this.selected = false,
    this.filled = true,
  });

  final String label;
  final VoidCallback? onTap;
  final Widget child;
  final double? width, height;
  final double radius;
  final EdgeInsetsGeometry padding;
  final bool selected, filled;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final foreground = selected
        ? EditorPanelStyle.selectedForeground
        : EditorPanelStyle.foreground;
    return ControlSurfaceLayout(
      width: width,
      height: height,
      builder: (context, surfaceBounds) => Semantics(
        selected: selected,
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
            alignment: height == null ? null : Alignment.center,
            width: width,
            padding: padding,
            decoration: BoxDecoration(
              color: selected
                  ? EditorPanelStyle.selected
                  : filled
                  ? EditorPanelStyle.neutral
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(radius),
            ),
            child: IconTheme.merge(
              data: IconThemeData(color: foreground),
              child: DefaultTextStyle.merge(
                style: TextStyle(fontFamily: 'Pretendard', color: foreground),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Match the editor's restrained menu reveal without sliding or cropping
/// actionable rows. Closed menus remain inert for pointers and keyboards.
class EditorEffectMenuReveal extends StatelessWidget {
  const EditorEffectMenuReveal({
    super.key,
    required this.visible,
    required this.width,
    required this.child,
  });

  final bool visible;
  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final duration = EditorPanelStyle.duration(context);
    return IgnorePointer(
      ignoring: !visible,
      child: ExcludeFocus(
        excluding: !visible,
        child: ExcludeSemantics(
          excluding: !visible,
          child: GlassMaterialize(
            visible: visible,
            duration: duration,
            exitDuration: duration,
            scaleFrom: 1,
            contentSigma: 0,
            alignment: Alignment.topRight,
            maintainState: true,
            child: RepaintBoundary(
              child: SizedBox(width: width, child: child),
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact parameter actions share library feedback, not another optical
/// layer. Explicit dimensions preserve the existing gain/pan and FX layouts.
class EditorParameterAction extends StatelessWidget {
  const EditorParameterAction({
    super.key,
    required this.label,
    required this.onTap,
    required this.child,
    required this.width,
    required this.height,
    this.radius = 7,
    this.surfaced = true,
  });

  final String label;
  final VoidCallback? onTap;
  final Widget child;
  final double width;
  final double height;
  final double radius;
  final bool surfaced;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    return Tooltip(
      message: label,
      waitDuration: const Duration(milliseconds: 450),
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
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: surfaced ? EditorPanelStyle.neutral : Colors.transparent,
            borderRadius: BorderRadius.circular(radius),
          ),
          child: Center(
            child: DefaultTextStyle(
              style: const TextStyle(
                fontFamily: 'Pretendard',
                color: EditorPanelStyle.foreground,
                fontSize: 12,
                fontWeight: FontWeight.w400,
                height: 1,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
              child: IconTheme(
                data: const IconThemeData(
                  color: EditorPanelStyle.foreground,
                  size: 15,
                ),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The outer expansion has one cached Standard backdrop. Graphs, meters and
/// plugin content are siblings, so changing data doesn't rebuild opticals.
class EditorTrackDetailSurface extends StatelessWidget {
  const EditorTrackDetailSurface({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      Positioned.fill(
        child: IgnorePointer(
          child: RepaintBoundary(
            child: GlassContainer(
              quality: GlassQuality.standard,
              useOwnLayer: true,
              clipBehavior: Clip.hardEdge,
              shape: const LiquidRoundedRectangle(borderRadius: 0),
              settings: const LiquidGlassSettings(
                glassColor: EditorTrackDetailStyle.surface,
              ),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ),
      Material(type: MaterialType.transparency, child: child),
    ],
  );
}

/// The same library feedback and white/blue selection as the editor tabs,
/// while retaining the existing inline row's compact dimensions.
class EditorTrackDetailTab extends StatelessWidget {
  const EditorTrackDetailTab({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.height,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final double height;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => EditorPanelAction(
    label: label,
    selected: selected,
    onTap: onTap,
    height: height,
    width: double.infinity,
    radius: 12,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (icon != null) ...[
            Icon(
              icon,
              size: 14,
              color: selected
                  ? EditorPanelStyle.selectedForeground
                  : EditorPanelStyle.secondary,
            ),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(label, maxLines: 1, softWrap: false),
            ),
          ),
        ],
      ),
    ),
  );
}
