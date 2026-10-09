import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/helpers/tablet_daw_panel_layout.dart';
import 'package:mixroom/helpers/timeline_scrollbar_lane.dart';

/// Rectangle 150 in the tablet editor (349:48179), rotated into screen space.
abstract final class EditorLeftPanelStyle {
  static const radius = 34.0;
  static const blue = Color.fromRGBO(25, 94, 160, .40);
  static const white = Color.fromRGBO(244, 244, 244, .40);
  // Figma's gradient handles extend past the panel. Preserve that range rather
  // than making the bottom fully white or starting the fade at the top.
  static const gradient = LinearGradient(
    begin: Alignment(0, -.02468), // 48.766% of the panel's height.
    end: Alignment(0, 1.7232), // 136.16% of the panel's height.
    colors: [blue, white],
  );
  static const corners = BorderRadius.only(
    topRight: Radius.circular(radius),
    bottomRight: Radius.circular(radius),
  );
  static const shadow = BoxShadow(
    color: Color.fromRGBO(0, 0, 0, .25),
    blurRadius: 15,
    spreadRadius: 8,
  );
  static const glass = LiquidGlassSettings(
    glassColor: Colors.transparent,
    blur: 10,
    thickness: 20,
    lightIntensity: .80,
  );
}

/// A single, non-interactive glass backdrop behind the entire editor rail.
/// Controls remain siblings, so they retain their own material and hit testing.
class EditorLeftPanelBackdrop extends StatelessWidget {
  const EditorLeftPanelBackdrop({super.key, required this.width});

  final double width;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: RepaintBoundary(
      child: SizedBox(
        width: width,
        height: double.infinity,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            borderRadius: EditorLeftPanelStyle.corners,
            boxShadow: [EditorLeftPanelStyle.shadow],
          ),
          child: ClipRRect(
            borderRadius: EditorLeftPanelStyle.corners,
            child: Stack(
              children: [
                Positioned(
                  // Move the library's left rounded corners off-canvas while
                  // retaining its properly rounded right-hand glass rim.
                  left: -EditorLeftPanelStyle.radius,
                  right: 0,
                  top: 0,
                  bottom: 0,
                  child: GlassContainer(
                    quality: GlassQuality.standard,
                    useOwnLayer: true,
                    clipBehavior: Clip.antiAlias,
                    shape: const LiquidRoundedRectangle(
                      borderRadius: EditorLeftPanelStyle.radius,
                    ),
                    settings: EditorLeftPanelStyle.glass,
                    child: const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: EditorLeftPanelStyle.gradient,
                      ),
                      child: SizedBox.expand(),
                    ),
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

/// Figma's neutral scrollbar visuals. The timeline owns all drag/resize logic.
class EditorLeftPanelScrollbar extends StatelessWidget {
  const EditorLeftPanelScrollbar({
    super.key,
    required this.width,
    required this.height,
    required this.centerX,
    required this.thumbTop,
    required this.thumbHeight,
    this.handleDiameter = visualWidth,
    this.trackWidth = visualWidth,
    this.active = false,
  });

  // Compact visuals; the timeline's wider invisible drag target is unchanged.
  static const visualWidth = 12.0;
  // A slightly stronger touch-device rail, still contained in the existing
  // invisible drag region. Desktop visuals and every drag/resize gesture stay
  // unchanged.
  static const tabletVisualWidth = 16.0;
  static const tabletCenterX = 16.0;
  // The scrollbar belongs to the track gutter, not the native window controls.
  static const macCenterX = 16.0;
  static const trackColor = Color.fromRGBO(9, 9, 9, .30);
  static const thumbColor = Color.fromRGBO(244, 244, 244, .50);
  static const handleColor = Color(0xFFF4F4F4);

  final double width;
  final double height;
  final double centerX;
  final double thumbTop;
  final double thumbHeight;
  final double handleDiameter;
  final double trackWidth;
  final bool active;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: height,
    child: Stack(
      children: [
        Positioned(
          left: centerX - trackWidth / 2,
          top: 0,
          bottom: 0,
          width: trackWidth,
          child: const DecoratedBox(
            key: ValueKey('editor_left_scrollbar_track'),
            decoration: BoxDecoration(
              color: trackColor,
              borderRadius: BorderRadius.all(Radius.circular(24)),
            ),
          ),
        ),
        Positioned(
          left: centerX - trackWidth / 2,
          top: thumbTop,
          child: AnimatedContainer(
            key: const ValueKey('editor_left_scrollbar_thumb'),
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 110),
            width: trackWidth,
            height: thumbHeight,
            decoration: BoxDecoration(
              color: active ? handleColor.withValues(alpha: .60) : thumbColor,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: (trackWidth - handleDiameter) / 2,
                  top: 0,
                  child: _EditorScrollbarHandle(
                    key: const ValueKey('editor_left_scrollbar_top'),
                    diameter: handleDiameter,
                  ),
                ),
                Positioned(
                  left: (trackWidth - handleDiameter) / 2,
                  bottom: 0,
                  child: _EditorScrollbarHandle(
                    key: const ValueKey('editor_left_scrollbar_bottom'),
                    diameter: handleDiameter,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

class _EditorScrollbarHandle extends StatelessWidget {
  const _EditorScrollbarHandle({super.key, required this.diameter});

  final double diameter;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: diameter,
    height: diameter,
    child: const DecoratedBox(
      decoration: BoxDecoration(
        color: EditorLeftPanelScrollbar.handleColor,
        shape: BoxShape.circle,
      ),
    ),
  );
}

/// Horizontal counterpart of the Figma rail, kept compact above ruler labels.
/// The editor retains ownership of scrolling and end-handle zoom gestures.
class EditorTimelineScrollbar extends StatelessWidget {
  const EditorTimelineScrollbar({
    super.key,
    required this.thumbLeft,
    required this.thumbWidth,
    required this.endInset,
    this.trailingInset,
    required this.hitHeight,
    this.active = false,
  });

  // Keep horizontal geometry independent of vertical scrollbar sizing.
  static const visualHeight = 10.0;
  // The entire drag target must clear the toolbar, not only the visible thumb.
  // AppKit expands the native titlebar host to contain the traffic lights.
  static const toolbarClearance = 2.0;
  static const toolbarReservedGap = 6.0;
  static const laneVerticalPadding = 6.0;
  static const desktopLaneHeight = visualHeight + laneVerticalPadding * 2;
  static const visualizerClearance = laneVerticalPadding;
  // Preserve the marker's established position below the desktop loop strip.
  // The scrollbar now lives entirely above the ruler, not inside that strip.
  static const rulerPlayheadTopInset =
      TabletDawPanelLayout.desktopLoopStripHeight + 2.0;
  static const playheadClearance =
      laneVerticalPadding + rulerPlayheadTopInset;
  // Do not let invisible drag padding intercept the ruler/playhead below it.
  static double overlayHitHeight(double requestedHeight) => requestedHeight
      .clamp(visualHeight, desktopLaneHeight)
      .toDouble();
  static const endPadding = 10.0;
  static const trailingPadding = 16.0;
  static const desktopRulerExtraHeight = 0.0;
  static const desktopRulerContentYOffset = 5.0;
  // Preserve the original subdued horizontal track on the black ruler.
  static const trackColor = EditorLeftPanelScrollbar.trackColor;
  static double overlayTop(double timelineTop, {double hitHeight = 22}) =>
      resolveTimelineScrollbarLane(
        timelineTop: timelineTop,
        clearGapAboveTimeline: desktopLaneHeight,
      ).top;

  final double thumbLeft;
  final double thumbWidth;
  final double endInset;
  final double? trailingInset;
  final double hitHeight;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final top = (hitHeight - visualHeight).clamp(0.0, double.infinity) / 2;
    return SizedBox(
      height: hitHeight,
      child: Stack(
        children: [
          Positioned(
            left: endInset,
            right: trailingInset ?? endInset,
            top: top,
            height: visualHeight,
            child: const DecoratedBox(
              key: ValueKey('editor_horizontal_scrollbar_track'),
              decoration: BoxDecoration(
                color: trackColor,
                borderRadius: BorderRadius.all(Radius.circular(24)),
              ),
            ),
          ),
          Positioned(
            left: thumbLeft,
            top: top,
            width: thumbWidth,
            height: visualHeight,
            child: AnimatedContainer(
              key: const ValueKey('editor_horizontal_scrollbar_thumb'),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 110),
              decoration: BoxDecoration(
                color: active
                    ? EditorLeftPanelScrollbar.handleColor.withValues(
                        alpha: .60,
                      )
                    : EditorLeftPanelScrollbar.thumbColor,
                borderRadius: BorderRadius.circular(24),
              ),
              child: const Row(
                children: [
                  _EditorHorizontalScrollbarHandle(
                    key: ValueKey('editor_horizontal_scrollbar_start'),
                  ),
                  Expanded(child: SizedBox()),
                  _EditorHorizontalScrollbarHandle(
                    key: ValueKey('editor_horizontal_scrollbar_end'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EditorHorizontalScrollbarHandle extends StatelessWidget {
  const _EditorHorizontalScrollbarHandle({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox(
    width: EditorTimelineScrollbar.visualHeight,
    height: EditorTimelineScrollbar.visualHeight,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: EditorLeftPanelScrollbar.handleColor,
        shape: BoxShape.circle,
      ),
    ),
  );
}
