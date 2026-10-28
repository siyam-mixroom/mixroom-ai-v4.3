import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../helpers/halo.dart';
import '../helpers/mix_change_highlighter.dart';
import '../helpers/tablet_daw_panel_layout.dart';
import 'editor_window_drag_exclusion.dart';

/// Figma's toolbar geometry, with a readable desktop typography adaptation.
abstract final class EditorToolbarStyle {
  static const height = 48.0;
  static const macHeight = 48.0;
  static const hitHeight = 48.0;
  static const macRadius = 24.0;
  static const tabletRadius = 24.0;
  static const macTempoWidth = 292.0;
  static const macValueSize = 16.0;
  static const macKeySize = 16.0;
  static const macSupportingSize = 10.5;
  static const panelTabSize = 12.0;
  static const projectTitleSize = 12.0;
  static const exportIconSize = 16.0;

  // Preserve the original responsive action-button geometry, independently
  // of the glass material or the project header's intentionally custom shape.
  static double actionSize({required double width, required bool desktop}) {
    if (!desktop) return 46.0;
    final scale = width >= 1900
        ? 1.26
        : width >= 1600
        ? 1.16
        : width >= 1360
        ? 1.08
        : 1.0;
    return 42.0 * scale;
  }

  // The macOS toolbar now has dedicated title chrome: its two outer circular
  // actions should match the same 48px control row, at every window width.
  static double exportSize({
    required double width,
    required bool desktop,
    required bool macOS,
  }) => macOS ? macHeight : actionSize(width: width, desktop: desktop);

  // Native controls end at x=28; the 224px tile spans x=38..262 in a 272px rail.
  // Leave the same 10px clearance on either side of the project tile.
  static const macProjectHeaderLeftShift = 10.0;
  static const macProjectControlGap = 10.0;
  static const macNativeControlSlotWidth = 36.0;
  // Balance the tools as their own functional group, independently of native
  // chrome, track-card gutters, and the scrollbar's narrower visual column.
  static const macEmbeddedToolsInset = 10.0;
  static const macEmbeddedMagnetWidth = 44.0;
  static const magnetAsset = 'assets/magnet-solid-full.svg';
  static const magnetIconSize = 17.0;
  static const embeddedMagnetRadius = 8.0;
  static const backOpticalOffset = Offset(-1, 0);
  // Center the actual 44px action below Back, leaving equal clear space from
  // the rail's left edge and the first divider. Padding is outside the button:
  // its selected face, hover feedback, and hitbox continue to match.
  static EdgeInsets macEmbeddedMagnetSlotPadding({
    double toolbarHeight = macHeight,
  }) {
    final leading = math.max(0.0, (toolbarHeight - macEmbeddedMagnetWidth) / 2);
    return EdgeInsets.only(
      left: leading,
      right: macEmbeddedToolsInset + leading,
    );
  }

  // Selection and library hover/press feedback share the whole action surface.
  // Insetting only the selected face makes short controls look clickable beyond
  // their visible bounds. Keep the glyph small, not the selected surface.
  static const embeddedMagnetPadding = EdgeInsets.zero;

  static const projectActionWidth = 48.0;
  // Both right-hand actions end at the same rail inset. Matching Settings'
  // width keeps the Grid divider directly below the project-header divider.
  static double embeddedGridWidth({
    required double railWidth,
    required bool macOS,
  }) => macOS
      ? projectActionWidth
      : projectActionWidth +
            (macOS || railWidth - 12 >= 236 ? macProjectHeaderLeftShift : 0);
  static const mainGlassColor = Color.fromRGBO(244, 244, 244, mainTint);
  static const mainTint = .20;
  static const toolsTint = .10;
  static const selectedTint = .80;
  static const groupGap = 12.0;
  static const pressStretch = .15;
  static const selectionDuration = Duration(milliseconds: 160);
  static const foreground = Color(0xFFF4F4F4);
  static const selectedForeground = Color(0xFF195EA0);

  static bool exportControlSelected({
    required bool sheetOpen,
    required bool panelVisible,
    required bool exportPanelSelected,
    required bool exporting,
  }) => sheetOpen || (panelVisible && (exportPanelSelected || exporting));

  // Grow the common row, not just the labels, when accessibility text grows.
  static double surfaceHeight(TextScaler scaler, {required bool macOS}) =>
      math.max(
        macOS ? macHeight : height,
        scaler.scale(18) + scaler.scale(14) + 11,
      );
}

/// Keep global monitoring beside tempo, while tools stay above the tracks.
/// The analyzer takes the remaining width without shrinking normal controls.
class EditorToolbarMonitorGroup extends StatelessWidget {
  const EditorToolbarMonitorGroup({
    super.key,
    required this.compactTablet,
    required this.tempoBuilder,
    required this.analyzer,
    required this.height,
  });

  final bool compactTablet;
  final Widget Function(bool compact, double width) tempoBuilder;
  final Widget analyzer;
  final double height;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const regularWidth =
          TabletDawPanelLayout.topBarRegularTempoPillWidth +
          TabletDawPanelLayout.topBarRegularGap +
          TabletDawPanelLayout.topBarRegularMinAnalyzerWidth;
      final compact = compactTablet || constraints.maxWidth < regularWidth;
      final tempoWidth = TabletDawPanelLayout.topBarTempoPillWidth(
        compactTablet: compact,
      );
      final gap = TabletDawPanelLayout.topBarGap(compact: compact);
      // Extremely wide resized side panels may leave less than one pill.
      // Keep tempo reachable in that case; never create a RenderFlex overflow.
      final showAnalyzer = constraints.maxWidth >= tempoWidth + gap + 24;
      return SizedBox(
        height: height,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              key: const ValueKey('editor_top_tempo_slot'),
              width: math.min(tempoWidth, constraints.maxWidth),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: tempoBuilder(compact, tempoWidth),
              ),
            ),
            if (showAnalyzer) ...[
              SizedBox(width: gap),
              Expanded(
                child: RepaintBoundary(
                  key: const ValueKey('editor_top_analyzer_slot'),
                  child: analyzer,
                ),
              ),
            ],
          ],
        ),
      );
    },
  );
}

class EditorToolbarDivider extends StatelessWidget {
  const EditorToolbarDivider({super.key, required this.macOS});
  final bool macOS;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 1,
    height: 32,
    child: ColoredBox(color: Colors.white.withValues(alpha: .16)),
  );
}

/// Inset vertical separators retain the tools' existing one-pixel slots.
class EditorEditingToolsDivider extends StatelessWidget {
  const EditorEditingToolsDivider({super.key, required this.rowHeight});
  final double rowHeight;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 1,
    height: math.max(0, math.min(28, rowHeight - 8)),
    child: const ColoredBox(color: Color.fromRGBO(255, 255, 255, .16)),
  );
}

/// Identical panel tabs in the main toolbar and expanded side-panel header.
class EditorToolbarPanelTabs extends StatelessWidget {
  const EditorToolbarPanelTabs({
    super.key,
    required this.width,
    required this.labels,
    required this.selectedIndex,
    required this.onTap,
  }) : assert(labels.length == 3);

  final double width;
  final List<String> labels;
  final int? selectedIndex;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) => EditorToolbarSurface(
    radius: EditorToolbarStyle.macRadius,
    child: SizedBox(
      width: width,
      height: EditorToolbarStyle.height,
      child: Row(
        children: [
          for (var index = 0; index < labels.length; index++) ...[
            if (index > 0) const EditorToolbarDivider(macOS: true),
            Expanded(
              child: EditorToolbarSegment(
                label: selectedIndex == index
                    ? 'Hide ${labels[index]} panel'
                    : 'Show ${labels[index]} panel',
                width: (width - 2) / 3,
                height: EditorToolbarStyle.height,
                selected: selectedIndex == index,
                radius: BorderRadius.horizontal(
                  left: Radius.circular(index == 0 ? 22 : 0),
                  right: Radius.circular(index == 2 ? 22 : 0),
                ),
                contentInset: 0,
                onTap: () => onTap(index),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      labels[index],
                      style: TextStyle(
                        fontFamily: 'Pretendard',
                        fontSize: EditorToolbarStyle.panelTabSize,
                        fontWeight: FontWeight.w600,
                        height: 1,
                        color: selectedIndex == index
                            ? EditorToolbarStyle.selectedForeground
                            : EditorToolbarStyle.foreground.withValues(
                                alpha: .78,
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    ),
  );
}

/// One glass group with independently actionable Back and Settings ends.
Widget _projectSettingsButton({
  required MixChangeHighlighter? highlighter,
  required Key? settingsKey,
  required String settingsLabel,
  required VoidCallback onSettings,
  required double actionWidth,
  required double height,
  required double radius,
}) {
  final button = EditorToolbarAction(
    key: settingsKey,
    identifier: 'daw.project_settings',
    label: settingsLabel,
    onTap: onSettings,
    width: actionWidth,
    height: height,
    transparent: true,
    radius: radius,
    child: Center(
      child: SvgPicture.asset(
        'assets/daw/editor_settings.svg',
        width: 18,
        height: 18,
      ),
    ),
  );
  final guide = highlighter;
  if (guide == null) return button;
  return Halo(
    highlighter: guide,
    haloKey: const HaloKey('tutorial:project_settings'),
    borderRadius: BorderRadius.circular(radius),
    child: button,
  );
}

class EditorProjectHeader extends StatelessWidget {
  const EditorProjectHeader({
    super.key,
    required this.title,
    required this.backLabel,
    required this.settingsLabel,
    required this.onBack,
    required this.onSettings,
    required this.width,
    required this.height,
    required this.macOS,
    this.separateBack = false,
    this.backKey,
    this.settingsKey,
    this.highlighter,
  });

  final String title;
  final String backLabel;
  final String settingsLabel;
  final VoidCallback onBack;
  final VoidCallback onSettings;
  final double width;
  final double height;
  final bool macOS;
  final bool separateBack;
  final Key? backKey;
  final Key? settingsKey;
  final MixChangeHighlighter? highlighter;

  @override
  Widget build(BuildContext context) {
    final compact = macOS || width < 236;
    const actionWidth = EditorToolbarStyle.projectActionWidth;
    final radius = macOS
        ? EditorToolbarStyle.macRadius
        : EditorToolbarStyle.tabletRadius;
    const backGap = EditorToolbarStyle.macProjectControlGap;
    final projectTile = SizedBox(
      width: separateBack ? math.max(0, width - height - backGap) : width,
      height: height,
      child: EditorToolbarSurface(
        radius: radius,
        child: Row(
          children: [
            if (!separateBack) ...[
              EditorToolbarAction(
                key: backKey,
                identifier: 'daw.navigation.back',
                label: backLabel,
                onTap: onBack,
                width: actionWidth,
                height: height,
                transparent: true,
                radius: radius,
                child: Center(
                  child: Transform.translate(
                    offset: Offset(macOS ? -4 : 0, 0),
                    child: SvgPicture.asset(
                      'assets/daw/editor_back.svg',
                      key: const ValueKey('editor_project_back_icon'),
                      width: 10,
                      height: 18,
                    ),
                  ),
                ),
              ),
              EditorToolbarDivider(macOS: macOS),
            ],
            Expanded(
              child: Padding(
                key: const ValueKey('editor_project_title_section'),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Align(
                  alignment: separateBack
                      ? Alignment.center
                      : Alignment.centerLeft,
                  child: TooltipVisibility(
                    visible: false,
                    child: Semantics(
                      tooltip: title,
                      child: Tooltip(
                        message: title,
                        child: Text(
                          title,
                          textAlign: separateBack
                              ? TextAlign.center
                              : TextAlign.start,
                          maxLines: compact ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'Pretendard',
                            fontSize: compact
                                ? EditorToolbarStyle.projectTitleSize
                                : 12,
                            fontWeight: FontWeight.w600,
                            color: EditorToolbarStyle.foreground,
                            height: compact ? 1.15 : 1,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            EditorToolbarDivider(macOS: macOS),
            _projectSettingsButton(
              highlighter: highlighter,
              settingsKey: settingsKey,
              settingsLabel: settingsLabel,
              onSettings: onSettings,
              actionWidth: actionWidth,
              height: height,
              radius: radius,
            ),
          ],
        ),
      ),
    );
    if (!separateBack) return projectTile;
    return SizedBox(
      width: width,
      height: height,
      child: Row(
        children: [
          EditorToolbarCircle(
            key: backKey,
            label: backLabel,
            identifier: 'daw.navigation.back',
            onTap: onBack,
            size: height,
            child: Transform.translate(
              offset: EditorToolbarStyle.backOpticalOffset,
              child: SvgPicture.asset(
                'assets/daw/editor_back.svg',
                key: const ValueKey('editor_project_back_icon'),
                width: 10,
                height: 18,
                fit: BoxFit.contain,
              ),
            ),
          ),
          const SizedBox(width: backGap),
          projectTile,
        ],
      ),
    );
  }
}

/// Center the Grid value on Settings' axis, independently of its trailing
/// dropdown affordance. Reserve equal space around the value so longer grid
/// labels can scale down without colliding with the arrow.
class EditorToolbarGridValue extends StatelessWidget {
  const EditorToolbarGridValue({
    super.key,
    required this.primary,
    required this.secondary,
  });

  final String primary;
  final String secondary;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => SizedBox(
      width: constraints.maxWidth,
      height: constraints.maxHeight,
      child: Stack(
        alignment: Alignment.center,
        children: [
          SizedBox(
            width: math.max(0, constraints.maxWidth - 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    primary,
                    maxLines: 1,
                    softWrap: false,
                    style: const TextStyle(
                      fontFamily: 'Pretendard',
                      color: EditorToolbarStyle.foreground,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      height: 1,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                if (secondary.isNotEmpty) ...[
                  const SizedBox(height: 1),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      secondary,
                      maxLines: 1,
                      softWrap: false,
                      style: const TextStyle(
                        fontFamily: 'Pretendard',
                        color: Color.fromRGBO(255, 255, 255, .70),
                        fontSize: 8.2,
                        fontWeight: FontWeight.w400,
                        height: 1,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const Positioned(
            right: 0,
            top: 0,
            bottom: 0,
            child: Center(
              child: Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 10,
                color: Color.fromRGBO(255, 255, 255, .62),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Fits the pair together, keeping baselines and spacing intact at large text
/// scales rather than allowing the secondary line to overflow a 48px group.
class EditorToolbarValue extends StatelessWidget {
  const EditorToolbarValue({
    super.key,
    required this.primary,
    required this.secondary,
    this.width,
    this.height = EditorToolbarStyle.height,
    this.primarySize = 16,
    this.secondarySize = 10.5,
  });

  final String primary;
  final String secondary;
  final double? width;
  final double height;
  final double primarySize;
  final double secondarySize;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: SizedBox(
      width: width,
      height: height,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5),
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  primary,
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    fontFamily: 'Pretendard',
                    fontSize: primarySize,
                    fontWeight: FontWeight.w800,
                    height: 1,
                    color: EditorToolbarStyle.foreground,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (secondary.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    secondary,
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      fontFamily: 'Pretendard',
                      fontSize: secondarySize,
                      fontWeight: FontWeight.w600,
                      height: 1,
                      color: EditorToolbarStyle.foreground.withValues(
                        alpha: .58,
                      ),
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// Embedded editing tools share the rail's glass and continuous gradient.
/// Floating tools retain their own surface; interaction styling is unchanged.
class EditorEditingToolsSurface extends StatelessWidget {
  const EditorEditingToolsSurface({
    super.key,
    required this.child,
    required this.embedded,
    required this.height,
  });

  final Widget child;
  final bool embedded;
  final double height;

  @override
  Widget build(BuildContext context) => embedded
      ? ClipRect(child: child)
      : EditorToolbarSurface(
          tint: EditorToolbarStyle.toolsTint,
          radius: height / 2,
          child: child,
        );
}

/// One Standard-glass layer per group, without manually painted gloss or rims.
class EditorToolbarSurface extends StatelessWidget {
  const EditorToolbarSurface({
    super.key,
    required this.child,
    this.tint = EditorToolbarStyle.mainTint,
    this.radius = 24,
  });

  final Widget child;
  final double tint;
  final double radius;

  @override
  Widget build(BuildContext context) => EditorWindowDragExclusion(
    child: GlassContainer(
      quality: GlassQuality.standard,
      useOwnLayer: true,
      clipBehavior: Clip.antiAlias,
      shape: LiquidRoundedRectangle(borderRadius: radius),
      settings: LiquidGlassSettings(
        glassColor: EditorToolbarStyle.foreground.withValues(alpha: tint),
      ),
      child: child,
    ),
  );
}

/// Static Standard glass behind the independently repainting analyzer plot.
/// Keep the analyzer's established radius, footprint, and gesture surface.
class EditorVisualizerSurface extends StatelessWidget {
  const EditorVisualizerSurface({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => EditorToolbarSurface(
    radius: 14,
    child: RepaintBoundary(child: SizedBox.expand(child: child)),
  );
}

/// Transparent library interactions inside the single grouped glass surface.
class EditorToolbarSegment extends StatelessWidget {
  const EditorToolbarSegment({
    super.key,
    required this.label,
    required this.onTap,
    required this.child,
    required this.width,
    this.height = EditorToolbarStyle.height,
    this.selected = false,
    this.radius = const BorderRadius.all(Radius.circular(12)),
    this.interactionRadius = 12,
    this.contentInset = 4,
    this.contentPadding,
  });

  final String label;
  final VoidCallback? onTap;
  final Widget child;
  final double width;
  final double height;
  final bool selected;
  final BorderRadius radius;
  final double interactionRadius;
  final double contentInset;
  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      selected: selected,
      child: TooltipVisibility(
        visible: false,
        child: Semantics(
          tooltip: label,
          child: Tooltip(
            message: label,
            child: GlassButton.custom(
              label: label,
              onTap: onTap ?? () {},
              enabled: onTap != null,
              width: width,
              height: height,
              style: GlassButtonStyle.transparent,
              quality: GlassQuality.standard,
              shape: LiquidRoundedRectangle(borderRadius: interactionRadius),
              stretch: reduceMotion ? 0 : EditorToolbarStyle.pressStretch,
              interactionScale: reduceMotion ? 1 : null,
              child: AnimatedContainer(
                duration: reduceMotion
                    ? Duration.zero
                    : EditorToolbarStyle.selectionDuration,
                margin: contentPadding ?? EdgeInsets.all(contentInset),
                decoration: BoxDecoration(
                  color: selected
                      ? EditorToolbarStyle.foreground.withValues(
                          alpha: EditorToolbarStyle.selectedTint,
                        )
                      : Colors.transparent,
                  borderRadius: radius,
                ),
                alignment: Alignment.center,
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A filled group action (tempo), or a transparent action within a group
/// (Settings). Long press stays separate from the library's tap recognizer.
class EditorToolbarAction extends StatelessWidget {
  const EditorToolbarAction({
    super.key,
    required this.label,
    required this.onTap,
    required this.child,
    required this.width,
    required this.height,
    this.onLongPress,
    this.transparent = false,
    this.radius = 20,
    this.identifier,
  });
  final String label;
  final String? identifier;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Widget child;
  final double width;
  final double height;
  final double radius;
  final bool transparent;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return EditorWindowDragExclusion(
      child: Semantics(
        identifier: identifier,
        child: TooltipVisibility(
          visible: false,
          child: Semantics(
            tooltip: label,
            child: Tooltip(
              message: label,
              child: GestureDetector(
                excludeFromSemantics: true,
                onLongPress: onTap == null ? null : onLongPress,
                child: GlassButton.custom(
                  label: label,
                  onTap: onTap ?? () {},
                  enabled: onTap != null,
                  width: width,
                  height: height,
                  style: transparent
                      ? GlassButtonStyle.transparent
                      : GlassButtonStyle.filled,
                  quality: GlassQuality.standard,
                  useOwnLayer: !transparent,
                  shape: LiquidRoundedRectangle(borderRadius: radius),
                  settings: LiquidGlassSettings(
                    glassColor: EditorToolbarStyle.foreground.withValues(
                      alpha: EditorToolbarStyle.mainTint,
                    ),
                  ),
                  stretch: reduceMotion ? 0 : EditorToolbarStyle.pressStretch,
                  interactionScale: reduceMotion ? 1 : null,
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

class EditorToolbarCircle extends StatelessWidget {
  const EditorToolbarCircle({
    super.key,
    required this.label,
    required this.onTap,
    required this.child,
    this.identifier,
    this.size = EditorToolbarStyle.height,
    this.selected = false,
    this.hitSize,
  });

  final String label;
  final String? identifier;
  final VoidCallback? onTap;
  final Widget child;
  final double size;
  final bool selected;
  final double? hitSize;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return EditorWindowDragExclusion(
      child: Semantics(
        identifier: identifier,
        selected: selected,
        child: TooltipVisibility(
          visible: false,
          child: Semantics(
            tooltip: label,
            child: Tooltip(
              message: label,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: onTap,
                child: SizedBox.square(
                  dimension: hitSize ?? size,
                  child: Center(
                    child: GlassButton.custom(
                      label: label,
                      onTap: onTap ?? () {},
                      enabled: onTap != null,
                      width: size,
                      height: size,
                      quality: GlassQuality.standard,
                      useOwnLayer: true,
                      shape: const LiquidOval(),
                      settings: const LiquidGlassSettings(
                        glassColor: EditorToolbarStyle.mainGlassColor,
                      ),
                      stretch: reduceMotion
                          ? 0
                          : EditorToolbarStyle.pressStretch,
                      interactionScale: reduceMotion ? 1 : null,
                      child: AnimatedContainer(
                        duration: reduceMotion
                            ? Duration.zero
                            : EditorToolbarStyle.selectionDuration,
                        margin: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: selected
                              ? EditorToolbarStyle.foreground.withValues(
                                  alpha: EditorToolbarStyle.selectedTint,
                                )
                              : Colors.transparent,
                        ),
                        alignment: Alignment.center,
                        child: selected
                            ? ColorFiltered(
                                colorFilter: const ColorFilter.mode(
                                  EditorToolbarStyle.selectedForeground,
                                  BlendMode.srcIn,
                                ),
                                child: child,
                              )
                            : child,
                      ),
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
