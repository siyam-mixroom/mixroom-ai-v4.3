import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'editor_popup_ui.dart';
import 'editor_track_ui.dart';

/// The caller owns anchoring, dismissal and action availability. This keeps
/// the original menu footprint while sharing the editor's one-layer material.
class EditorAddMenu extends StatelessWidget {
  const EditorAddMenu({
    super.key,
    required this.visible,
    required this.width,
    required this.child,
    this.maxHeight = double.infinity,
  });

  final bool visible;
  final double width;
  final double maxHeight;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final duration = reducedMotion
        ? Duration.zero
        : EditorPopupReveal.compactDuration;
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
            alignment: Alignment.bottomRight,
            scaleFrom: 1,
            contentSigma: 0,
            child: RepaintBoundary(
              child: SizedBox(
                width: width,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: maxHeight),
                  child: EditorPopupSurface(
                    menu: true,
                    // Preserve the old 1px border's content inset, not its rim.
                    padding: const EdgeInsets.all(1),
                    child: ScrollConfiguration(
                      behavior: ScrollConfiguration.of(context)
                          .copyWith(scrollbars: false),
                      child: SingleChildScrollView(
                        primary: false,
                        child: child,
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

/// Flat menu rows use library pointer/keyboard feedback, not another glass
/// layer or a Material ripple. Labels, icons and padding retain their sizes.
class EditorAddMenuAction extends StatelessWidget {
  const EditorAddMenuAction({
    super.key,
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.trailing,
    this.selected = false,
    this.enabled = true,
    this.horizontalInset = 10,
    this.topPadding = 6,
    this.bottomPadding = 0,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback onTap;
  final bool selected, enabled;
  final double horizontalInset, topPadding, bottomPadding;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final foreground = selected
        ? EditorPopupStyle.selectedForeground
        : EditorPopupStyle.foreground;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        horizontalInset,
        topPadding,
        horizontalInset,
        bottomPadding,
      ),
      child: Semantics(
        selected: selected,
        child: GlassButton.custom(
          label: title,
          onTap: onTap,
          enabled: enabled,
          height: null,
          width: double.infinity,
          quality: GlassQuality.standard,
          style: GlassButtonStyle.transparent,
          shape: const LiquidRoundedRectangle(borderRadius: 18),
          stretch: reducedMotion ? 0 : .15,
          interactionScale: reducedMotion ? 1 : null,
          child: AnimatedContainer(
            duration: reducedMotion
                ? Duration.zero
                : EditorPopupReveal.compactDuration,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: selected ? EditorPopupStyle.selected : Colors.transparent,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(
              crossAxisAlignment: subtitle == null
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.only(top: subtitle == null ? 0 : 2),
                  child: Icon(icon, size: 19, color: foreground),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontFamily: 'Pretendard',
                          color: foreground,
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          letterSpacing: -.15,
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 3),
                        Text(
                          subtitle!,
                          style: TextStyle(
                            fontFamily: 'Pretendard',
                            color: foreground.withValues(alpha: .70),
                            fontSize: 11.5,
                            fontWeight: FontWeight.w400,
                            height: 1.15,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailing != null) ...[const SizedBox(width: 10), trailing!],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class EditorAddMenuCount extends StatelessWidget {
  const EditorAddMenuCount({
    super.key,
    required this.count,
    required this.active,
  });

  final int count;
  final bool active;

  @override
  Widget build(BuildContext context) => EditorGroupingCountBadge(
    label: '$count',
    active: active,
    minWidth: 30,
    height: 24,
    horizontalPadding: 9,
    fontSize: 12,
  );
}
