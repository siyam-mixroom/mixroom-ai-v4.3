import 'package:flutter/material.dart';
import 'package:mixroom/helpers/app_popup.dart';

Future<void> promptMicrophonePermissionSettings({
  required BuildContext context,
  required Future<void> Function() openSettings,
}) async {
  final confirmed = await showAppConfirmDialog(
    context: context,
    title: 'Microphone access',
    message: 'To record audio, please allow microphone access for Mixroom in Settings.',
    cancelLabel: 'Close',
    confirmLabel: 'Open Settings',
    icon: Icons.mic_rounded,
  );
  if (confirmed && context.mounted) {
    await openSettings();
  }
}
