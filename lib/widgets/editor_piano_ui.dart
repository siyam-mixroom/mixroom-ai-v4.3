import 'package:flutter/material.dart';

import 'control_surface_layout.dart';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'editor_popup_ui.dart';

/// Informational groups stay flat inside the single piano-roll glass shell.
abstract final class PianoRollInstrumentStyle {
  static BoxDecoration group({double radius = 16}) => BoxDecoration(
    color: const Color.fromRGBO(244, 244, 244, .08),
    borderRadius: BorderRadius.circular(radius),
    // Keep the original 1px content inset without painting another rim.
    border: Border.all(color: Colors.transparent),
  );
}

/// Sequencer pads are lightweight working surfaces within the glass shell.
/// Keep beat accents and the distinct transport marker without per-pad glass
/// layers or colored shadows, even for long multi-lane patterns.
abstract final class PianoRollSequencerStyle {
  static const playback = Color(0xFFFFD45A);
  static const scrollbar = Color.fromRGBO(244, 244, 244, .70);
  static const activeDot = EditorPopupStyle.selectedForeground;

  static BoxDecoration lane({required bool selected}) => BoxDecoration(
    color: selected
        ? EditorPopupStyle.selected
        : const Color.fromRGBO(244, 244, 244, .08),
    borderRadius: BorderRadius.circular(8),
    border: Border.all(color: Colors.transparent),
  );

  static BoxDecoration step({
    required bool on,
    required bool selectedLane,
    required bool strongBeat,
    required bool barStart,
    required bool playing,
  }) {
    final base = on
        ? const Color(0xFFF4F4F4).withValues(alpha: selectedLane ? .80 : .60)
        : Colors.white.withValues(
            alpha: barStart ? .16 : (strongBeat ? .115 : .070),
          );
    return BoxDecoration(
      color: playing
          ? on
                ? Color.alphaBlend(playback.withValues(alpha: .34), base)
                : playback.withValues(alpha: .24)
          : base,
      borderRadius: BorderRadius.circular(7),
      border: Border.all(
        color: playing
            ? playback
            : Colors.white.withValues(alpha: on ? .44 : .10),
        width: playing ? 2 : 1,
      ),
    );
  }
}

/// Compact working controls inside the piano roll's existing glass shell.
/// These are flat fills with library interaction feedback, not a glass layer
/// per note, step or action. Callers retain their original dimensions.
class PianoRollControl extends StatelessWidget {
  const PianoRollControl({
    super.key,
    required this.label,
    required this.onTap,
    required this.child,
    this.width,
    this.height = 28,
    this.minWidth = 0,
    this.radius = 8,
    this.padding = EdgeInsets.zero,
    this.selected = false,
    this.danger = false,
    this.filled = true,
    this.showHoverHint = false,
  });

  final String label;
  final VoidCallback? onTap;
  final Widget child;
  final double? width, height;
  final double minWidth, radius;
  final EdgeInsetsGeometry padding;
  final bool selected, danger, filled;
  final bool showHoverHint;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final foreground = selected
        ? EditorPopupStyle.selectedForeground
        : danger
        ? const Color(0xFFFFB4B4)
        : EditorPopupStyle.foreground;
    return ControlSurfaceLayout(
      width: width,
      height: height,
      minWidth: minWidth,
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
                  duration: reducedMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 160),
                  constraints: surfaceBounds,
                  padding: padding,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selected
                        ? EditorPopupStyle.selected
                        : danger
                        ? const Color(0x40C44A4A)
                        : filled
                        ? const Color.fromRGBO(244, 244, 244, .08)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(radius),
                  ),
                  child: IconTheme.merge(
                    data: IconThemeData(color: foreground),
                    child: DefaultTextStyle.merge(
                      style: TextStyle(
                        fontFamily: 'Pretendard',
                        color: foreground,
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
