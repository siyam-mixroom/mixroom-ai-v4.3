import 'package:flutter/material.dart';
import 'package:mixroom/ai/cloud_llm_service.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/widgets/editor_bottom_ui.dart';

class ChatUsageRing extends StatelessWidget {
  const ChatUsageRing({
    super.key,
    required this.status,
    required this.loading,
    required this.onTap,
  });

  final AiPromptRateLimitStatus? status;
  final bool loading;
  final VoidCallback onTap;

  static String windowText(
    BuildContext context,
    AiPromptRateLimitWindow window,
  ) {
    final used = L10n.translateWithParams(context, '{count} used', {
      'count': window.used.toString(),
    });
    return window.unlimited
        ? '$used · ${L10n.translate(context, 'Unlimited')}'
        : '${window.used}/${window.limit} · ${window.remainingPercent}% ${L10n.translate(context, 'left')}';
  }

  @override
  Widget build(BuildContext context) {
    final usage = status;
    String tr(String value) => L10n.translate(context, value);
    final label = [
      tr('Prompt usage'),
      if (usage == null) tr(loading ? 'Loading usage…' : 'Usage unavailable'),
      if (usage != null) ...[
        '${tr('Daily')}  ${windowText(context, usage.daily)}',
        '${tr('Weekly')}  ${windowText(context, usage.weekly)}',
        if (usage.extraPromptBank.available)
          '${tr('Extra bank')}  ${usage.extraPromptBank.remaining}',
      ],
    ].join('\n');
    final unlimited =
        usage != null && usage.daily.unlimited && usage.weekly.unlimited;
    return EditorBottomGlassControl(
      key: const ValueKey('chat-usage'),
      label: label,
      showHoverHint: true,
      onTap: onTap,
      surface: false,
      width: 40,
      height: 44,
      child: SizedBox.square(
        dimension: 20,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: CircularProgressIndicator(
                strokeWidth: 2,
                value: usage == null
                    ? (loading ? null : 0)
                    : usage.remainingPercent / 100,
                backgroundColor: Colors.white24,
                color: usage?.isBlocked == true
                    ? const Color(0xFFE98883)
                    : const Color(0xFFCFD4D9),
              ),
            ),
            if (unlimited)
              const Icon(Icons.all_inclusive, size: 12, color: Colors.white70),
            if (usage == null && !loading)
              const Icon(Icons.more_horiz, size: 12, color: Colors.white54),
          ],
        ),
      ),
    );
  }
}
