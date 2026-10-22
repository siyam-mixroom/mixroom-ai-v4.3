import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../models/app_update_policy.dart';
import 'app_shell_figma.dart';

class SoftUpdateDialog extends StatelessWidget {
  const SoftUpdateDialog({
    super.key,
    required this.decision,
    required this.onUpdatePressed,
    required this.onLaterPressed,
  });

  final AppUpdateDecision decision;
  final VoidCallback onUpdatePressed;
  final VoidCallback onLaterPressed;

  @override
  Widget build(BuildContext context) {
    final isForce = decision.type == AppUpdatePromptType.force;
    return MixroomShellDialog(
      maxWidth: 390,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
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
                child: const Icon(
                  Icons.system_update_alt_rounded,
                  color: Color(0xFFF4F4F4),
                  size: 19,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  L10n.translate(
                    context,
                    isForce ? 'Update Required' : 'Update Available',
                  ),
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
            L10n.translate(
              context,
              isForce
                  ? 'A newer version of Mixroom is required to keep using the app.'
                  : 'Update for the latest fixes, improvements, and AI reliability updates.',
            ),
            style: kMixroomFeedbackBodyStyle,
          ),
          const SizedBox(height: 16),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 22,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _VersionLabel(
                label: L10n.translate(context, 'Current'),
                value: decision.currentVersion,
              ),
              const Icon(
                Icons.arrow_forward_rounded,
                size: 16,
                color: Color(0x99F4F4F4),
              ),
              _VersionLabel(
                label: L10n.translate(context, 'Latest'),
                value: decision.latestVersion,
              ),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              if (!isForce) ...[
                Expanded(
                  child: MixroomShellDialogButton(
                    label: L10n.translate(context, 'Later'),
                    onPressed: onLaterPressed,
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: MixroomShellDialogButton(
                  label: L10n.translate(context, 'Update now'),
                  accent: true,
                  onPressed: onUpdatePressed,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _VersionLabel extends StatelessWidget {
  const _VersionLabel({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: const TextStyle(
          fontFamily: 'Pretendard',
          color: Color(0x99F4F4F4),
          fontSize: 12,
          height: 1.4,
        ),
      ),
      const SizedBox(height: 3),
      Text(
        value,
        style: const TextStyle(
          fontFamily: 'Pretendard',
          color: Color(0xFFF4F4F4),
          fontSize: 14,
          fontWeight: FontWeight.w600,
          height: 1.4,
        ),
      ),
    ],
  );
}
