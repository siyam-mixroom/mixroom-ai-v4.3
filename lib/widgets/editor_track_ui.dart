import 'package:flutter/material.dart';

import '../helpers/tablet_daw_panel_layout.dart';

/// Tablet Figma track materials, shared by the desktop/tablet row headers.
/// Geometry and gain/meter interactions remain owned by the timeline.
abstract final class EditorTrackStyle {
  static const audio = Color.fromRGBO(22, 64, 105, .80);
  static const instrument = Color.fromRGBO(22, 97, 105, .80);
  static const controls = Color.fromRGBO(9, 9, 9, .30);
  static const foreground = Color(0xFFF4F4F4);
  static const selectedForeground = Color(0xFF195EA0);
  static const gainFill = Color(0xFF0095FF);
  // Grouping keeps its explicit checkmarks; the fill must remain readable
  // with the same white labels and icons used by ordinary track headers.
  static const groupingSelection = Color.fromRGBO(25, 94, 160, .88);
  static const groupingCircleRightInset = 12.0;
  static const transition = Duration(milliseconds: 120);

  // Pointer-driven desktop sliders should not inherit tablet-sized thumbs.
  // These are visual sizes only; the timeline retains its larger drag region.
  static const desktopGainThumb = Size(20, 16);
  static const desktopCompactGainThumb = Size(18, 14);
  static const tabletGainThumb = Size(29.468, 24);
  static const tabletCompactGainThumb = Size(22, 18);
  static const desktopGainTrackHeight = 4.0;
  static const tabletGainTrackHeight = 6.0;
  // 4.5px of visible clearance from the desktop scrollbar's right edge.
  // Its wider, invisible scroll/resize target is retained by the timeline.
  static const desktopCardLeftInset =
      18.5 + TabletDawPanelLayout.desktopTrackClearance;
  // Keep cards/footer fixed when the native buttons and scrollbar move left.
  static const macOSCardLeftInset =
      26.0 + TabletDawPanelLayout.desktopTrackClearance;
  // Eight pixels after the touch scrollbar's visible right edge. Previously
  // regular tablet cards started at 44px, leaving a disconnected empty gutter.
  static const tabletCardLeftInset = 32.0;
  static const compactTabletCardLeftInset = 28.0;

  static Color cardColor({
    required bool instrumentLane,
    required bool group,
    required bool selected,
    required bool groupingSelected,
  }) {
    if (groupingSelected) return groupingSelection;
    final base = instrumentLane || group ? instrument : audio;
    // Figma does not specify track-header selection. Keep the existing state
    // visible, but without the old bright wash and external selection glow.
    return selected
        ? Color.lerp(base, foreground, .18)!.withValues(alpha: .88)
        : base;
  }
}

/// A count is supporting information, not a warning. Share the selected
/// white/blue palette across the grouping footer, Add badge and menu.
class EditorGroupingCountBadge extends StatelessWidget {
  const EditorGroupingCountBadge({
    super.key,
    required this.label,
    this.active = true,
    this.minWidth = 18,
    this.height = 18,
    this.horizontalPadding = 5,
    this.fontSize = 10,
  });

  final String label;
  final bool active;
  final double minWidth, height, horizontalPadding, fontSize;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : EditorTrackStyle.transition,
    constraints: BoxConstraints(minWidth: minWidth),
    height: height,
    padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: active
          ? const Color.fromRGBO(244, 244, 244, .80)
          : const Color.fromRGBO(244, 244, 244, .12),
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      label,
      maxLines: 1,
      softWrap: false,
      style: TextStyle(
        fontFamily: 'Pretendard',
        color: active
            ? EditorTrackStyle.selectedForeground
            : EditorTrackStyle.foreground.withValues(alpha: .70),
        fontSize: fontSize,
        fontWeight: FontWeight.w600,
        height: 1,
      ),
    ),
  );
}

/// Figma track cards are flat SOLID fills at 80%, with no strokes or effects.
/// Keep their 10px left corners and square right edges; glass belongs to the
/// surrounding toolbar/popovers, not these working track surfaces.
class EditorTrackSurface extends StatelessWidget {
  const EditorTrackSurface({
    super.key,
    required this.color,
    required this.child,
    this.radius = 10,
  });

  final Color color;
  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : EditorTrackStyle.transition,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.only(
        topLeft: Radius.circular(radius),
        bottomLeft: Radius.circular(radius),
      ),
    ),
    child: child,
  );
}

/// Figma's quiet divided M/S backing, not another refracting layer next to
/// every card. The selected cell and hover state provide the action feedback.
class EditorTrackMixControls extends StatelessWidget {
  const EditorTrackMixControls({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(5),
    child: ColoredBox(color: EditorTrackStyle.controls, child: child),
  );
}

/// Visual feedback only: the timeline retains its immediate pointer-down
/// activation and group-aware Mute/Solo callbacks.
class EditorTrackToggleFace extends StatefulWidget {
  const EditorTrackToggleFace({
    super.key,
    required this.label,
    required this.active,
    required this.borderRadius,
    required this.fontSize,
  });

  final String label;
  final bool active;
  final BorderRadius borderRadius;
  final double fontSize;

  @override
  State<EditorTrackToggleFace> createState() => _EditorTrackToggleFaceState();
}

class _EditorTrackToggleFaceState extends State<EditorTrackToggleFace> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    child: AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : EditorTrackStyle.transition,
      decoration: BoxDecoration(
        color: widget.active
            ? EditorTrackStyle.foreground
            : Colors.white.withValues(alpha: _hovered ? .10 : 0),
        borderRadius: widget.active
            ? BorderRadius.circular(5)
            : widget.borderRadius,
      ),
      alignment: Alignment.center,
      child: Text(
        widget.label,
        style: TextStyle(
          fontFamily: 'Pretendard',
          color: widget.active
              ? EditorTrackStyle.selectedForeground
              : EditorTrackStyle.foreground,
          fontSize: widget.fontSize,
          fontWeight: FontWeight.w600,
          height: 1,
        ),
      ),
    ),
  );
}
