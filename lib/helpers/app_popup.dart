import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';

enum AppPopupTone { info, success, warning, error }

const kAppSnackBarTheme = SnackBarThemeData(
  behavior: SnackBarBehavior.floating,
  backgroundColor: Colors.transparent,
  elevation: 0,
  showCloseIcon: false,
  shape: RoundedRectangleBorder(),
  insetPadding: EdgeInsets.fromLTRB(16, 0, 16, 16),
  contentTextStyle: kMixroomFeedbackBodyStyle,
);

/// Shared notice body; callers retain their own duration and dock placement.
class AppSnackBarContent extends StatelessWidget {
  const AppSnackBarContent({
    super.key,
    required this.message,
    required this.onClose,
    this.tone = AppPopupTone.info,
  });

  final String message;
  final VoidCallback onClose;
  final AppPopupTone tone;

  @override
  Widget build(BuildContext context) =>
      _AppToastBody(content: Text(message), tone: tone, onClose: onClose);
}

/// Shared presentation for both message helpers and queued/action snackbars.
/// ScaffoldMessenger still owns timing, replacement, swipe and route behavior.
SnackBar buildAppSnackBar({
  Key? key,
  required Widget content,
  Duration duration = const Duration(seconds: 4),
  AppPopupTone tone = AppPopupTone.info,
  SnackBarAction? action,
  EdgeInsetsGeometry? margin,
  bool? persist,
  VoidCallback? onVisible,
  DismissDirection? dismissDirection,
}) => SnackBar(
  key: key,
  behavior: SnackBarBehavior.floating,
  backgroundColor: Colors.transparent,
  elevation: 0,
  padding: EdgeInsets.zero,
  shape: const RoundedRectangleBorder(),
  showCloseIcon: false,
  margin: margin,
  duration: duration,
  persist: persist ?? action != null,
  onVisible: onVisible,
  dismissDirection: dismissDirection,
  content: content is AppSnackBarContent && action == null
      ? content
      : Builder(
          builder: (context) => _AppToastBody(
            content: content,
            tone: tone,
            action: action,
            onClose: ScaffoldMessenger.of(context).hideCurrentSnackBar,
          ),
        ),
);

class _AppToastBody extends StatelessWidget {
  const _AppToastBody({
    required this.content,
    required this.tone,
    required this.onClose,
    this.action,
  });
  final Widget content;
  final AppPopupTone tone;
  final VoidCallback onClose;
  final SnackBarAction? action;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (tone) {
      AppPopupTone.success => (
        Icons.check_circle_outline,
        const Color(0xFF5EFF87),
      ),
      AppPopupTone.warning => (
        Icons.warning_amber_rounded,
        const Color(0xFFFFE57F),
      ),
      AppPopupTone.error => (Icons.error_outline, const Color(0xFFF3A1A1)),
      AppPopupTone.info => (Icons.info_outline, const Color(0xFF7FC8FF)),
    };
    return Center(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 420,
          maxHeight: math.min(
            320,
            math.max(
              64,
              (MediaQuery.sizeOf(context).height -
                      MediaQuery.viewInsetsOf(context).bottom -
                      MediaQuery.paddingOf(context).vertical) /
                  2,
            ),
          ),
        ),
        child: Semantics(
          liveRegion: true,
          child: MixroomFeedbackSurface(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Row(
                    children: [
                      ExcludeSemantics(
                        child: Icon(icon, size: 18, color: color),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ScrollConfiguration(
                          behavior: ScrollConfiguration.of(context)
                              .copyWith(scrollbars: false),
                          child: SingleChildScrollView(
                            primary: false,
                            child: DefaultTextStyle.merge(
                              style: kMixroomFeedbackBodyStyle,
                              child: content,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      TooltipVisibility(
                        visible: false,
                        child: MergeSemantics(
                          child: Semantics(
                            tooltip: MaterialLocalizations.of(context)
                                .closeButtonTooltip,
                            child: IconButton(
                              tooltip: MaterialLocalizations.of(context)
                                  .closeButtonTooltip,
                              constraints: const BoxConstraints(
                                minWidth: 44,
                                minHeight: 44,
                              ),
                              onPressed: onClose,
                              icon: const Icon(
                                Icons.close_rounded,
                                size: 20,
                                color: Color(0xFFF4F4F4),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (action != null)
                  Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.only(
                        right: 8,
                        top: 4,
                        bottom: 4,
                      ),
                      child: Theme(
                        data: Theme.of(context).copyWith(
                          snackBarTheme: SnackBarTheme.of(context).copyWith(
                            actionTextColor: const Color(0xFFF4F4F4),
                            actionBackgroundColor: const Color(0x14FFFFFF),
                          ),
                          textButtonTheme: TextButtonThemeData(
                            style: TextButton.styleFrom(
                              minimumSize: const Size(80, 44),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                              ),
                              shape: const StadiumBorder(
                                side: BorderSide(color: Color(0xFF8B8B8B)),
                              ),
                            ),
                          ),
                        ),
                        child: action!,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

void showAppSnackBar(
  BuildContext context,
  String message, {
  AppPopupTone tone = AppPopupTone.info,
  Duration duration = const Duration(seconds: 3),
  double bottomClearance = 0,
}) {
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  final localizedMessage = L10n.translate(context, message);
  final keyboard = MediaQuery.viewInsetsOf(context).bottom;
  final clearance = math.max(
    mixroomShellBottomPadding(context) + 16,
    bottomClearance + 12,
  );
  final resizesForKeyboard =
      Scaffold.maybeOf(context)?.widget.resizeToAvoidBottomInset != false;
  final bottomMargin = resizesForKeyboard
      ? math.max(16.0, clearance - keyboard)
      : math.max(clearance, keyboard > 0 ? keyboard + 16 : 16.0);

  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    buildAppSnackBar(
      margin: EdgeInsets.fromLTRB(16, 0, 16, bottomMargin),
      duration: duration,
      content: AppSnackBarContent(
        message: localizedMessage,
        tone: tone,
        onClose: messenger.hideCurrentSnackBar,
      ),
    ),
  );
}

Future<void> showAppMessageDialog({
  required BuildContext context,
  required String title,
  required String message,
  String buttonLabel = 'OK',
  IconData icon = Icons.info_outline,
}) {
  return showMixroomFeedbackDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.58),
    builder: (dialogContext) {
      return MixroomShellDialog(
        maxWidth: 380,
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.14),
                    ),
                  ),
                  child: Icon(icon, color: const Color(0xFFF4F4F4), size: 19),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontFamily: 'Pretendard',
                      color: Color(0xFFF4F4F4),
                      fontSize: 18,
                      height: 1.18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              message,
              style: TextStyle(
                fontFamily: 'Pretendard',
                color: Colors.white.withValues(alpha: 0.82),
                fontSize: 14,
                height: 1.4,
                fontWeight: FontWeight.w400,
              ),
            ),
            const SizedBox(height: 18),
            Align(
              alignment: Alignment.centerRight,
              child: SizedBox(
                width: 118,
                child: MixroomShellDialogButton(
                  label: buttonLabel,
                  accent: true,
                  onPressed: () => Navigator.of(dialogContext).pop(),
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

Future<void> showAppUpgradeDialog({
  required BuildContext context,
  required String title,
  required String message,
  String primaryLabel = 'View plans',
  String secondaryLabel = 'Not now',
  IconData icon = Icons.lock_outline_rounded,
  VoidCallback? onUpgrade,
}) async {
  if (!context.mounted) return;
  final action = await showMixroomFeedbackDialog<bool>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.58),
    builder: (dialogContext) {
      return MixroomShellDialog(
        maxWidth: 390,
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.14),
                    ),
                  ),
                  child: Icon(icon, color: Colors.white, size: 19),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    L10n.translate(context, title),
                    style: const TextStyle(
                      fontFamily: 'Pretendard',
                      color: Color(0xFFF4F4F4),
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      height: 1.18,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              L10n.translate(context, message),
              style: TextStyle(
                fontFamily: 'Pretendard',
                color: Colors.white.withValues(alpha: 0.82),
                fontSize: 14,
                fontWeight: FontWeight.w400,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: MixroomShellDialogButton(
                    label: L10n.translate(context, secondaryLabel),
                    onPressed: () => Navigator.of(dialogContext).pop(false),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: MixroomShellDialogButton(
                    label: L10n.translate(context, primaryLabel),
                    accent: true,
                    onPressed: () => Navigator.of(dialogContext).pop(true),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    },
  );
  if (action == true) {
    onUpgrade?.call();
  }
}

Future<bool> showAppConfirmDialog({
  required BuildContext context,
  required String title,
  required String message,
  String confirmLabel = 'Yes',
  String cancelLabel = 'No',
  IconData icon = Icons.graphic_eq_rounded,
  bool barrierDismissible = true,
  bool localizeText = true,
  bool confirmOnEnter = false,
}) async {
  if (!context.mounted) return false;
  final titleText = localizeText ? L10n.translate(context, title) : title;
  final messageText = localizeText ? L10n.translate(context, message) : message;
  final action = await showMixroomFeedbackDialog<bool>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierColor: Colors.black.withValues(alpha: 0.58),
    builder: (dialogContext) {
      Widget dialog = MixroomShellDialog(
        maxWidth: 390,
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.14),
                    ),
                  ),
                  child: Icon(icon, color: Colors.white, size: 19),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    titleText,
                    style: const TextStyle(
                      fontFamily: 'Pretendard',
                      color: Color(0xFFF4F4F4),
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      height: 1.18,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              messageText,
              style: TextStyle(
                fontFamily: 'Pretendard',
                color: Colors.white.withValues(alpha: 0.82),
                fontSize: 14,
                fontWeight: FontWeight.w400,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: MixroomShellDialogButton(
                    label: L10n.translate(context, cancelLabel),
                    onPressed: () => Navigator.of(dialogContext).pop(false),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: MixroomShellDialogButton(
                    label: L10n.translate(context, confirmLabel),
                    accent: true,
                    onPressed: () => Navigator.of(dialogContext).pop(true),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
      if (confirmOnEnter) {
        void confirm() {
          if (ModalRoute.of(dialogContext)?.isCurrent == true) {
            Navigator.of(dialogContext).pop(true);
          }
        }

        dialog = CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.enter): confirm,
            const SingleActivator(LogicalKeyboardKey.numpadEnter): confirm,
          },
          child: Focus(autofocus: true, child: dialog),
        );
      }
      if (barrierDismissible) return dialog;
      return PopScope(canPop: false, child: dialog);
    },
  );
  return action == true;
}
