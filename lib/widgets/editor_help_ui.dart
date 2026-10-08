import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_shell_figma.dart';
import 'editor_popup_ui.dart';

/// Compact anchored help keeps the same hierarchy without opening a modal.
class EditorHelpPopover extends StatefulWidget {
  const EditorHelpPopover({
    super.key,
    required this.title,
    required this.body,
    required this.closeLabel,
    required this.onClose,
  });

  final String title, body, closeLabel;
  final VoidCallback onClose;

  @override
  State<EditorHelpPopover> createState() => _EditorHelpPopoverState();
}

class _EditorHelpPopoverState extends State<EditorHelpPopover> {
  final _focus = FocusNode(debugLabel: 'Editor help');
  FocusNode? _returnFocus;

  @override
  void initState() {
    super.initState();
    _returnFocus = FocusManager.instance.primaryFocus;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    final restoreFocus = _focus.hasFocus;
    _focus.dispose();
    if (restoreFocus && _returnFocus?.context?.mounted == true) {
      _returnFocus!.requestFocus();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _focus,
    onKeyEvent: (_, event) {
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.escape) {
        widget.onClose();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: EditorPopupReveal(
      compactMotion: true,
      child: MixroomFeedbackSurface(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const _HelpIcon(icon: Icons.info_outline_rounded),
                const SizedBox(width: 12),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      widget.title,
                      style: EditorHelpDialog.bodyStyle.copyWith(
                        color: EditorPopupStyle.foreground,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                TooltipVisibility(
                  visible: false,
                  child: Semantics(
                    tooltip: widget.closeLabel,
                    child: Tooltip(
                      message: widget.closeLabel,
                      child: EditorPopupButton(
                        onPressed: widget.onClose,
                        width: 44,
                        height: 44,
                        padding: EdgeInsets.zero,
                        child: Semantics(
                          label: widget.closeLabel,
                          child: const Icon(Icons.close_rounded, size: 16),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Flexible(
              child: SingleChildScrollView(
                primary: false,
                padding: const EdgeInsets.only(
                  left: EditorHelpDialog.textInset,
                ),
                child: Text(widget.body, style: EditorHelpDialog.bodyStyle),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// One quiet glass surface, one text column, and a reachable dismissal action.
/// Only the explanation scrolls; the heading and footer never leave the panel.
class EditorHelpDialog extends StatelessWidget {
  const EditorHelpDialog({
    super.key,
    required this.title,
    required this.children,
    required this.actionLabel,
    required this.onClose,
    this.icon = Icons.help_outline_rounded,
    this.primaryAction = false,
    this.maxWidth = 420,
  });

  final String title, actionLabel;
  final List<Widget> children;
  final VoidCallback onClose;
  final IconData icon;
  final bool primaryAction;
  final double maxWidth;

  static const textInset = 40.0;
  static const bodyStyle = TextStyle(
    fontFamily: 'Pretendard',
    fontSize: 13,
    fontWeight: FontWeight.w400,
    height: 1.4,
    color: Color(0xD1F4F4F4),
  );

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: Colors.transparent,
    surfaceTintColor: Colors.transparent,
    shadowColor: Colors.transparent,
    elevation: 0,
    insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    clipBehavior: Clip.antiAlias,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: MixroomFeedbackSurface(
        padding: EdgeInsets.zero,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
              child: Row(
                children: [
                  _HelpIcon(icon: icon),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontFamily: 'Pretendard',
                          color: EditorPopupStyle.foreground,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          height: 1.25,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                primary: false,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: DefaultTextStyle(
                  style: bodyStyle,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: children,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
              child: Align(
                alignment: Alignment.centerRight,
                child: EditorPopupButton(
                  onPressed: onClose,
                  primary: primaryAction,
                  child: Text(actionLabel),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _HelpIcon extends StatelessWidget {
  const _HelpIcon({required this.icon});
  final IconData icon;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      width: 28,
      height: 28,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: const Color.fromRGBO(244, 244, 244, .08),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Icon(icon, size: 17, color: const Color(0xD1F4F4F4)),
    ),
  );
}

class EditorHelpParagraph extends StatelessWidget {
  const EditorHelpParagraph(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(
      left: EditorHelpDialog.textInset,
      bottom: 12,
    ),
    child: Text(text),
  );
}

class EditorHelpSection extends StatelessWidget {
  const EditorHelpSection(this.title, {super.key});
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: EditorHelpDialog.textInset, bottom: 8),
    child: Semantics(
      header: true,
      child: Text(
        title,
        style: EditorHelpDialog.bodyStyle.copyWith(
          fontWeight: FontWeight.w600,
          color: EditorPopupStyle.foreground,
        ),
      ),
    ),
  );
}

class EditorHelpTip extends StatelessWidget {
  const EditorHelpTip({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    this.showDivider = true,
  });
  final IconData icon;
  final String title, body;
  final bool showDivider;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _HelpIcon(icon: icon),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    title,
                    style: EditorHelpDialog.bodyStyle.copyWith(
                      fontWeight: FontWeight.w600,
                      color: EditorPopupStyle.foreground,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(body),
                ],
              ),
            ),
          ],
        ),
      ),
      if (showDivider)
        const Padding(
          padding: EdgeInsets.only(left: EditorHelpDialog.textInset),
          child: Divider(
            height: 1,
            thickness: .75,
            color: EditorPopupStyle.divider,
          ),
        ),
    ],
  );
}

class EditorHelpBullet extends StatelessWidget {
  const EditorHelpBullet(this.text, {super.key, this.icon = Icons.circle});
  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: SizedBox(
            width: 28,
            child: Padding(
              padding: EdgeInsets.only(top: icon == Icons.circle ? 7 : 3),
              child: Icon(
                icon,
                size: icon == Icons.circle ? 5 : 16,
                color: const Color(0xD1F4F4F4),
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(child: Text(text)),
      ],
    ),
  );
}
