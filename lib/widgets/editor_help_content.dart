import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import 'editor_help_ui.dart';

Widget buildFileBrowserHelp(BuildContext context, VoidCallback onClose) {
  String t(String text) => L10n.translate(context, text);
  return EditorHelpDialog(
    title: t('File Browser Help'),
    actionLabel: t('Got it'),
    primaryAction: true,
    onClose: onClose,
    children: [
      EditorHelpParagraph(
        t('A few gestures that make browsing samples faster.'),
      ),
      EditorHelpTip(
        icon: Icons.create_new_folder_outlined,
        title: t('Add folders'),
        body: t('Load a folder into the browser.'),
      ),
      EditorHelpTip(
        icon: Icons.folder_open_outlined,
        title: t('Switch folder roots'),
        body: t('Tap a folder button to switch the current folder.'),
      ),
      EditorHelpTip(
        icon: Icons.play_circle_outline,
        title: t('Preview samples'),
        body: t('Preview an audio file.'),
      ),
      EditorHelpTip(
        icon: Icons.pan_tool_alt_outlined,
        title: t('Drag into timeline'),
        body: t('Hold and drag a file into the timeline.'),
      ),
      EditorHelpTip(
        icon: Icons.delete_outline,
        title: t('Remove folder roots'),
        body: t('Hold a folder button to remove it.'),
      ),
      EditorHelpTip(
        icon: Icons.multitrack_audio_outlined,
        title: t('Scrub preview'),
        body: t('Use the bottom waveform to seek preview playback.'),
        showDivider: false,
      ),
    ],
  );
}

Widget buildPianoRollHelp(BuildContext context, VoidCallback onClose) {
  String t(String text) => L10n.translate(context, text);
  return EditorHelpDialog(
    title: t('Piano Roll Quick Guide'),
    actionLabel: t('Got it'),
    primaryAction: true,
    onClose: onClose,
    children: [
      EditorHelpParagraph(t('A few gestures that make editing faster.')),
      EditorHelpTip(
        icon: Icons.touch_app_rounded,
        title: t('Create + shape notes'),
        body: t(
          'Tap empty grid to add. Drag to move. Pull right edge to resize.',
        ),
      ),
      EditorHelpTip(
        icon: Icons.select_all_rounded,
        title: t('Select groups quickly'),
        body: t('Hold empty space and drag a box to multi-select notes.'),
      ),
      EditorHelpTip(
        icon: Icons.pinch_rounded,
        title: t('Zoom + edit faster'),
        body: t(
          'Pinch with two fingers or use +/- buttons to zoom in time and pitch.',
        ),
      ),
      EditorHelpTip(
        icon: Icons.tune_rounded,
        title: t('Use the bottom tray'),
        body: t(
          'Duplicate, delete, and adjust length/velocity for selected notes.',
        ),
        showDivider: false,
      ),
    ],
  );
}

Widget buildTempoModeHelp(BuildContext context, VoidCallback onClose) =>
    EditorHelpDialog(
      title: L10n.translate(context, 'Tempo Mode'),
      icon: Icons.speed_rounded,
      maxWidth: 340,
      actionLabel: L10n.translate(context, 'Close'),
      onClose: onClose,
      children: [
        EditorHelpParagraph(
          L10n.translate(
            context,
            'Off: Clips ignore project tempo.\nResample: Clips follow tempo and shift pitch.\nStretch: Clips follow tempo and keep pitch.',
          ),
        ),
      ],
    );

Widget buildChatCapabilitiesHelp(BuildContext context, VoidCallback onClose) {
  String t(String text) => L10n.translate(context, text);
  return EditorHelpDialog(
    title: t('chat_help_title'),
    icon: Icons.question_mark_rounded,
    actionLabel: t('Close'),
    onClose: onClose,
    children: [
      EditorHelpParagraph(t('chat_help_intro')),
      EditorHelpParagraph(
        t(
          'AI requests send your prompt, recent chat context, and project summary to Mixroom and the active AI provider. Current provider: OpenAI. Raw audio is not sent.',
        ),
      ),
      EditorHelpSection(t('chat_help_can')),
      EditorHelpBullet(t('chat_help_can_mix'), icon: Icons.tune_rounded),
      EditorHelpBullet(
        t('chat_help_can_edit'),
        icon: Icons.content_cut_rounded,
      ),
      EditorHelpBullet(t('chat_help_can_tools'), icon: Icons.school_rounded),
      EditorHelpParagraph(t('chat_help_examples')),
      EditorHelpSection(t('chat_help_cannot')),
      EditorHelpBullet(
        t('chat_help_cannot_generate'),
        icon: Icons.block_rounded,
      ),
      EditorHelpBullet(t('chat_help_cannot_empty'), icon: Icons.block_rounded),
    ],
  );
}

Widget buildCompatibilityHelp(BuildContext context, VoidCallback onClose) {
  String t(String text) => L10n.translate(context, text);
  return EditorHelpDialog(
    title: t('Compatible version'),
    icon: Icons.offline_pin_outlined,
    actionLabel: t('Close'),
    onClose: onClose,
    children: [
      EditorHelpParagraph(
        t(
          'This project uses third-party plug-ins. Prepare a compatible version so anyone can open it on mobile or another device without those plug-ins.',
        ),
      ),
      EditorHelpTip(
        icon: Icons.tune_rounded,
        title: t('Your original stays editable'),
        body: t(
          'The editable project and its plug-in settings stay bundled and unchanged.',
        ),
      ),
      EditorHelpTip(
        icon: Icons.graphic_eq_rounded,
        title: t('Rendered audio keeps the sound'),
        body: t(
          'It covers third-party plug-ins and frozen tracks. A rendered Master track is added when needed.',
        ),
      ),
      EditorHelpTip(
        icon: Icons.call_split_rounded,
        title: t('Edits stay separate'),
        body: t(
          'Editing the compatible version creates a separate normal project.',
        ),
        showDivider: false,
      ),
      EditorHelpParagraph(
        t(
          'Prepare again after changing affected tracks or the master. Saving and cloud sync still work normally.',
        ),
      ),
    ],
  );
}
