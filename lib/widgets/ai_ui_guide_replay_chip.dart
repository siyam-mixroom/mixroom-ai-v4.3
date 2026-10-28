import 'package:flutter/material.dart';

class AiUiGuideReplayChip extends StatelessWidget {
  const AiUiGuideReplayChip({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 14, top: 6, bottom: 2),
      child: Semantics(
        button: true,
        enabled: onPressed != null,
        label: label,
        child: TextButton.icon(
          key: const ValueKey<String>('ai_ui_guide_replay'),
          onPressed: onPressed,
          style: TextButton.styleFrom(
            minimumSize: const Size(0, 36),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            foregroundColor: const Color(0xFFD8EEFF),
            backgroundColor: Colors.white.withValues(alpha: 0.08),
            disabledForegroundColor: Colors.white38,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(999),
              side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
            ),
          ),
          icon: const Icon(Icons.highlight_alt_rounded, size: 16),
          label: Text(
            label,
            style: const TextStyle(
              fontFamily: 'Pretendard',
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
