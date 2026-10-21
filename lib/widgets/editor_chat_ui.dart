import 'package:flutter/material.dart';

import 'editor_control_density.dart';
import 'editor_panel_ui.dart';
import 'editor_popup_ui.dart';

/// Mobile keyboard insets already supply the native animation's positions.
/// A second tween makes the input lag behind its history panel. Both surfaces
/// use this policy; desktop resizing retains its existing transition.
Duration editorChatPositionDuration(
  BuildContext context, {
  required bool isDesktop,
}) => MediaQuery.disableAnimationsOf(context) || !isDesktop
    ? Duration.zero
    : const Duration(milliseconds: 190);

/// Chat shares the editor's readable neutral material, not a separate blur,
/// painted rim or glass layer around every message. Keep its existing corners.
class EditorChatSurface extends StatelessWidget {
  const EditorChatSurface({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      EditorPopupSurface(radius: 29, child: child);
}

/// Match compact editor actions while retaining touch targets, labels,
/// disabled feedback and the library's pointer/keyboard interactions.
class EditorChatHeaderAction extends StatelessWidget {
  const EditorChatHeaderAction({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.iconOnly = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool iconOnly;

  @override
  Widget build(BuildContext context) {
    final height = iconOnly
        ? EditorControlDensity.extent(context, 34)
        : EditorControlDensity.textHeight(context, 34, fontSize: 12);
    return EditorPanelAction(
      label: label,
      showHoverHint: iconOnly,
      onTap: onPressed,
      width: iconOnly ? height : null,
      height: height,
      radius: height / 2,
      child: iconOnly
          ? Icon(icon, size: 16)
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 11),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 15),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'Pretendard',
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        height: 1,
                        letterSpacing: -.1,
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
