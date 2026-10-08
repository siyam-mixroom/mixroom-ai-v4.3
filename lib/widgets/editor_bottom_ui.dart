import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

/// Expansion uses only free dock space, never the adjacent Mix/Add hit targets.
Rect editorExpandedChatBarRect({
  required Rect baseRect,
  required double availableRight,
  required double maxWidth,
}) {
  final right = availableRight.clamp(
    baseRect.right,
    baseRect.left + (maxWidth < baseRect.width ? baseRect.width : maxWidth),
  );
  return Rect.fromLTRB(baseRect.left, baseRect.top, right, baseRect.bottom);
}

/// Floating editor controls: one Standard material per group, not a dock strip.
abstract final class EditorBottomStyle {
  static const controlSize = 48.0;
  static const dockExtent = 68.0;
  static const transportColor = Color.fromRGBO(244, 244, 244, .30);
  static const utilityColor = Color.fromRGBO(244, 244, 244, .50);
  static const primaryColor = Color.fromRGBO(0, 149, 255, .60);
  static const insetColor = Color.fromRGBO(244, 244, 244, .20);
  // The metronome body carries more visual weight than its right-hand arm.
  static const metronomeOpticalOffset = Offset(2, 0);
}

class EditorBottomGlassSurface extends StatelessWidget {
  const EditorBottomGlassSurface({
    super.key,
    required this.child,
    this.color = EditorBottomStyle.transportColor,
    this.radius = 24,
  });

  final Widget child;
  final Color color;
  final double radius;

  @override
  Widget build(BuildContext context) => GlassContainer(
    quality: GlassQuality.standard,
    useOwnLayer: true,
    clipBehavior: Clip.antiAlias,
    shape: LiquidRoundedRectangle(borderRadius: radius),
    settings: LiquidGlassSettings(glassColor: color),
    child: child,
  );
}

/// Library hover/press/keyboard feedback; transparent mode avoids nested glass.
class EditorBottomGlassControl extends StatelessWidget {
  const EditorBottomGlassControl({
    super.key,
    required this.label,
    required this.onTap,
    required this.child,
    this.width = EditorBottomStyle.controlSize,
    this.height = EditorBottomStyle.controlSize,
    this.color = EditorBottomStyle.utilityColor,
    this.surface = true,
    this.selected = false,
    this.onLongPress,
    this.onSecondaryTap,
    this.onPressedChanged,
    this.showHoverHint = false,
  });

  final String label;
  final VoidCallback? onTap;
  final Widget child;
  final double? width;
  final double height;
  final Color color;
  final bool surface;
  final bool selected;
  final bool showHoverHint;
  final VoidCallback? onLongPress;
  final VoidCallback? onSecondaryTap;
  final ValueChanged<bool>? onPressedChanged;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      selected: selected,
      child: TooltipVisibility(
        visible: showHoverHint,
        child: Semantics(
          tooltip: showHoverHint ? null : label,
          child: Tooltip(
            message: label,
            child: Listener(
              onPointerDown: onTap == null
                  ? null
                  : (_) => onPressedChanged?.call(true),
              onPointerUp: (_) => onPressedChanged?.call(false),
              onPointerCancel: (_) => onPressedChanged?.call(false),
              child: GestureDetector(
                onLongPress: onTap == null ? null : onLongPress,
                onSecondaryTap: onTap == null ? null : onSecondaryTap,
                child: GlassButton.custom(
                  label: label,
                  onTap: onTap ?? () {},
                  enabled: onTap != null,
                  width: width,
                  height: height,
                  quality: GlassQuality.standard,
                  useOwnLayer: surface,
                  style: surface
                      ? GlassButtonStyle.filled
                      : GlassButtonStyle.transparent,
                  shape: LiquidRoundedRectangle(borderRadius: 24),
                  settings: surface
                      ? LiquidGlassSettings(glassColor: color)
                      : null,
                  stretch: reducedMotion ? 0 : .15,
                  interactionScale: reducedMotion ? 1 : null,
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum EditorBottomIconKind {
  undo,
  redo,
  restart,
  play,
  record,
  metronome,
  loop,
  add,
}

/// Preserve the original transport glyphs, including their intrinsic padding.
/// Button geometry and interaction remain independent of the icon's size.
class EditorTransportIcon extends StatelessWidget {
  const EditorTransportIcon(
    this.icon, {
    super.key,
    required this.size,
    this.color = Colors.white,
  });

  final IconData icon;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => Icon(icon, size: size, color: color);
}

/// Exact reference vectors at their exported dimensions (no icon stretching).
class EditorBottomIcon extends StatelessWidget {
  const EditorBottomIcon(this.kind, {super.key, this.color});
  final EditorBottomIconKind kind;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final (asset, width, height, turns) = switch (kind) {
      EditorBottomIconKind.undo => ('editor_transport_undo', 16.0, 6.0, 0),
      EditorBottomIconKind.redo => ('editor_transport_redo', 16.0, 6.0, 0),
      EditorBottomIconKind.restart => (
        'editor_transport_restart',
        14.0626,
        15.0001,
        2,
      ),
      EditorBottomIconKind.play => (
        'editor_transport_play',
        14.0714,
        17.9091,
        0,
      ),
      EditorBottomIconKind.record => ('editor_transport_record', 15.0, 15.0, 0),
      EditorBottomIconKind.metronome => (
        'editor_metronome',
        17.5067,
        19.9996,
        0,
      ),
      EditorBottomIconKind.loop => ('editor_loop', 18.5894, 18.0, 1),
      EditorBottomIconKind.add => ('editor_add', 20.0, 20.0, 0),
    };
    return ExcludeSemantics(
      child: Transform.translate(
        offset: kind == EditorBottomIconKind.metronome
            ? EditorBottomStyle.metronomeOpticalOffset
            : Offset.zero,
        child: RotatedBox(
          quarterTurns: turns,
          child: SvgPicture.asset(
            'assets/daw/$asset.svg',
            width: width,
            height: height,
            colorFilter: color == null
                ? null
                : ColorFilter.mode(color!, BlendMode.srcIn),
          ),
        ),
      ),
    );
  }
}
