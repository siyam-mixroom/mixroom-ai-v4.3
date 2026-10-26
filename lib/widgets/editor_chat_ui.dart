import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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

/// The AI prompt input. It wraps and grows up to [maxLines] lines, then
/// scrolls. Return inserts a new line on touch devices, where the send button
/// submits; on desktop Enter submits and Shift+Enter inserts a new line.
class EditorChatPromptField extends StatelessWidget {
  const EditorChatPromptField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.isDesktop,
    required this.canSubmit,
    required this.onSubmit,
    required this.style,
    this.hintText,
    this.hintStyle,
    this.readOnly = false,
    this.onTap,
  });

  static const int maxLines = 5;
  static const double minHeight = 44;

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool isDesktop;
  final bool canSubmit;
  final VoidCallback onSubmit;
  final TextStyle style;
  final String? hintText;
  final TextStyle? hintStyle;
  final bool readOnly;
  final VoidCallback? onTap;

  KeyEventResult _handleDesktopKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.enter &&
        key != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    // Shift+Enter falls through to the text input as a new line, and Enter
    // must still confirm an in-progress IME composition (Korean, Japanese).
    if (HardwareKeyboard.instance.isShiftPressed) return KeyEventResult.ignored;
    final composing = controller.value.composing;
    if (composing.isValid && !composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    if (canSubmit) onSubmit();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    Widget field = TextField(
      controller: controller,
      focusNode: focusNode,
      readOnly: readOnly,
      onTap: onTap,
      style: style,
      cursorColor: Colors.white,
      minLines: 1,
      maxLines: maxLines,
      keyboardType: TextInputType.multiline,
      textInputAction: TextInputAction.newline,
      // The default handler closes the keyboard for any non-touch pointer.
      // iOS can report a finger that way, so a tap on the chat history or
      // timeline was dismissing the keyboard while the user was still typing.
      onTapOutside: (_) {},
      decoration: InputDecoration(
        hintText: hintText,
        hintStyle: hintStyle,
        border: InputBorder.none,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 7),
      ),
      textAlignVertical: TextAlignVertical.center,
    );
    if (isDesktop) {
      field = Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _handleDesktopKey,
        child: field,
      );
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: minHeight),
      child: Align(
        alignment: Alignment.centerLeft,
        heightFactor: 1,
        child: field,
      ),
    );
  }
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
