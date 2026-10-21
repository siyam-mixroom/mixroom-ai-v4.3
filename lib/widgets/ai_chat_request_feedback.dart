import 'package:flutter/material.dart';

import '../ai/ai_chat_connection.dart';
import '../l10n/l10n.dart';
import 'editor_chat_ui.dart';

class AiChatRequestFeedback extends StatelessWidget {
  const AiChatRequestFeedback({
    super.key,
    this.failure,
    this.waiting = false,
    this.onRetry,
    this.onKeepWaiting,
    this.onStop,
  });

  final AiChatRequestFailure? failure;
  final bool waiting;
  final VoidCallback? onRetry;
  final VoidCallback? onKeepWaiting;
  final VoidCallback? onStop;

  @override
  Widget build(BuildContext context) {
    final title =
        failure?.title ??
        (waiting
            ? 'Working on your request…'
            : 'Your connection may be unstable…');
    final detail =
        failure?.message ??
        'This request is taking longer than usual. Check your internet connection or continue waiting.';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            L10n.translate(context, title),
            style: const TextStyle(
              fontFamily: 'Pretendard',
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (!waiting) ...[
            const SizedBox(height: 6),
            Text(
              L10n.translate(context, detail),
              style: const TextStyle(
                fontFamily: 'Pretendard',
                color: Colors.white70,
                fontSize: 12,
                height: 1.4,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (failure != null)
                EditorChatHeaderAction(
                  label: L10n.translate(context, 'Try Again'),
                  icon: Icons.refresh_rounded,
                  onPressed: onRetry,
                ),
              if (failure == null) ...[
                if (!waiting)
                  EditorChatHeaderAction(
                    label: L10n.translate(context, 'Keep Waiting'),
                    icon: Icons.hourglass_empty_rounded,
                    onPressed: onKeepWaiting,
                  ),
                EditorChatHeaderAction(
                  label: L10n.translate(context, 'Stop Request'),
                  icon: Icons.stop_rounded,
                  onPressed: onStop,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
