import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import 'editor_popup_ui.dart';

enum ProjectSettingsSection {
  project('Project Settings', Icons.settings_outlined),
  audio('Audio', Icons.headphones_outlined),
  timeline('Timeline & Playback', Icons.view_timeline_outlined),
  midi('MIDI & Plugins', Icons.piano_outlined),
  sharing('Sharing & Comments', Icons.people_outline),
  help('Help & Diagnostics', Icons.help_outline);

  const ProjectSettingsSection(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// Desktop settings stay in the toolbar popover, one group at a time.
class ProjectSettingsMenu extends StatefulWidget {
  const ProjectSettingsMenu({
    super.key,
    required this.builder,
    required this.onNavigate,
    required this.footer,
    required this.showSharing,
  });

  final Widget Function(ProjectSettingsSection section) builder;
  final VoidCallback onNavigate;
  final Widget footer;
  final bool showSharing;

  @override
  State<ProjectSettingsMenu> createState() => _ProjectSettingsMenuState();
}

class _ProjectSettingsMenuState extends State<ProjectSettingsMenu> {
  ProjectSettingsSection _section = ProjectSettingsSection.project;

  void _navigate(ProjectSettingsSection section) {
    FocusScope.of(context).unfocus();
    widget.onNavigate();
    final scrollable = Scrollable.maybeOf(context);
    setState(() => _section = section);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && scrollable != null && scrollable.mounted) {
        scrollable.position.jumpTo(0);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final isRoot = _section == ProjectSettingsSection.project;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (isRoot)
          Text(
            L10n.translate(context, 'Project Settings'),
            textAlign: TextAlign.center,
            style: EditorPopupStyle.text.copyWith(
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          )
        else
          TextButton.icon(
            key: const Key('project_settings_back'),
            onPressed: () => _navigate(ProjectSettingsSection.project),
            icon: const Icon(Icons.chevron_left, size: 20),
            label: Text(L10n.translate(context, 'Project Settings')),
            style: TextButton.styleFrom(
              alignment: Alignment.centerLeft,
              foregroundColor: EditorPopupStyle.foreground,
              padding: EdgeInsets.zero,
              textStyle: EditorPopupStyle.text.copyWith(fontSize: 12),
            ),
          ),
        if (!isRoot) ...[
          Text(
            L10n.translate(context, _section.label),
            style: EditorPopupStyle.text.copyWith(
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        const SizedBox(height: 10),
        widget.builder(_section),
        if (isRoot)
          for (final section in ProjectSettingsSection.values)
            if (section != ProjectSettingsSection.project &&
                (section != ProjectSettingsSection.sharing ||
                    widget.showSharing))
              TextButton(
                key: ValueKey('project_settings_${section.name}'),
                onPressed: () => _navigate(section),
                style: TextButton.styleFrom(
                  foregroundColor: EditorPopupStyle.foreground,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  textStyle: EditorPopupStyle.text,
                ),
                child: Row(
                  children: [
                    Icon(section.icon, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(L10n.translate(context, section.label)),
                    ),
                    const SizedBox(width: 4),
                    const Icon(Icons.chevron_right, size: 18),
                  ],
                ),
              ),
        const SizedBox(height: 12),
        widget.footer,
      ],
    );
  }
}
