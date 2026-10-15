import 'package:mixroom/l10n/l10n.dart';

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/widgets/mixroom_glass_menu_host.dart';
import 'package:mixroom/helpers/cloud_sync_preferences.dart';

class SharedProjectAction {
  const SharedProjectAction(
    this.value,
    this.label, {
    this.enabled = true,
    this.detail,
    this.selected = false,
  });
  final String value, label;
  final bool enabled, selected;
  final String? detail;
}

SharedProjectAction sharedAccessRefreshMenuItem({required bool checking}) =>
    SharedProjectAction(
      'refresh-access',
      checking ? 'Checking access…' : 'Refresh access',
      enabled: !checking,
    );

List<SharedProjectAction> editorCloudSaveModeItems({
  required CloudSyncMode mode,
  required bool enabled,
}) => [
  for (final option in CloudSyncMode.values)
    SharedProjectAction(
      option.name,
      option == CloudSyncMode.auto ? 'Auto cloud saves' : 'Manual cloud saves',
      enabled: enabled,
      selected: mode == option,
    ),
];

/// Uses the same glass menu and keyboard handling as the Projects actions.
class SharedProjectActionsMenu extends StatelessWidget {
  const SharedProjectActionsMenu({
    super.key,
    required this.actions,
    required this.onSelected,
    this.triggerKey,
    this.status = '',
  });
  final List<SharedProjectAction> actions;
  final ValueChanged<String> onSelected;
  final Key? triggerKey;
  final String status;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final width = math.min(300.0, media.size.width - 24);
    const style = TextStyle(
      inherit: false,
      decoration: TextDecoration.none,
      fontFamily: 'Pretendard',
      fontSize: 14,
      color: Color(0xFFF4F4F4),
      height: 1.35,
    );
    final heights = <double>[];
    for (final action in actions) {
      final painter = TextPainter(
        text: TextSpan(
          text: [
            L10n.translate(context, action.label),
            if (action.detail != null)
              L10n.cloudProjectMessage(context, action.detail!),
          ].join('\n'),
          style: style,
        ),
        textScaler: media.textScaler,
        textDirection: Directionality.of(context),
      )..layout(maxWidth: width - 68);
      heights.add(math.max(44, painter.height + 16));
      painter.dispose();
    }
    final statusPainter = TextPainter(
      text: TextSpan(
        text: L10n.cloudProjectMessage(context, status),
        style: style,
      ),
      textScaler: media.textScaler,
      textDirection: Directionality.of(context),
    )..layout(maxWidth: width - 56);
    final statusHeight = status.isEmpty ? 0.0 : statusPainter.height + 16;
    statusPainter.dispose();
    // GlassMenu renders 12 px at each end and 2 px between every item,
    // including the optional status row. Include those in its fixed viewport.
    final itemCount = actions.length + (status.isNotEmpty ? 1 : 0);
    final total =
        heights.fold(0.0, (a, b) => a + b) +
        statusHeight +
        24 +
        math.max(0, itemCount - 1) * 2;
    final available = math.max(
      48.0,
      media.size.height - media.padding.vertical - media.viewInsets.bottom - 24,
    );
    return MixroomGlassMenuHost(
      builder: (context, controller, reduceMotion) => GlassMenu(
        controller: controller,
        menuWidth: width,
        menuHeight: math.min(total, available),
        menuBorderRadius: 24,
        autoAdjustToScreen: true,
        menuAlignment: GlassMenuAlignment.topRight,
        menuPadding: const EdgeInsets.all(12),
        quality: GlassQuality.standard,
        interactionScale: reduceMotion ? 1 : 1.02,
        stretch: reduceMotion ? 0 : .5,
        settings: const LiquidGlassSettings(glassColor: Color(0x33F4F4F4)),
        triggerBuilder: (context, toggle) => IconButton(
          key: triggerKey,
          tooltip: L10n.translate(context, "Project actions"),
          onPressed: toggle,
          icon: const Icon(Icons.more_vert, size: 20, color: Color(0xFFF4F4F4)),
        ),
        items: [
          if (status.isNotEmpty)
            GlassMenuLabel(
              height: statusHeight,
              child: Text(
                L10n.cloudProjectMessage(context, status),
                style: style.copyWith(color: Colors.white70),
              ),
            ),
          for (var i = 0; i < actions.length; i++)
            GlassMenuItem(
              key: ValueKey('shared_action_${actions[i].value}'),
              title: [
                L10n.translate(context, actions[i].label),
                if (actions[i].detail != null)
                  L10n.cloudProjectMessage(context, actions[i].detail!),
              ].join('\n'),
              maxLines: 8,
              height: heights[i],
              enabled: actions[i].enabled,
              titleStyle: style,
              trailing: actions[i].selected
                  ? const Icon(Icons.check, size: 18, color: Colors.white)
                  : null,
              onTap: () {
                if (actions[i].enabled) onSelected(actions[i].value);
              },
            ),
        ],
      ),
    );
  }
}

/// Preserve the editor's dock position while letting Scaffold place transient
/// notices above the banner's actual (including scaled-text) height.
class SharedProjectAccessBannerLocation extends FloatingActionButtonLocation {
  const SharedProjectAccessBannerLocation({required this.bottomInset});

  final double bottomInset;

  @override
  bool operator ==(Object other) =>
      other is SharedProjectAccessBannerLocation &&
      other.bottomInset == bottomInset;

  @override
  int get hashCode => bottomInset.hashCode;

  @override
  Offset getOffset(ScaffoldPrelayoutGeometry geometry) => Offset(
    (geometry.scaffoldSize.width - geometry.floatingActionButtonSize.width) / 2,
    geometry.scaffoldSize.height -
        bottomInset -
        geometry.floatingActionButtonSize.height,
  );
}

/// The Viewer dock replaces the AI input; details live in its action menu.
class SharedProjectAccessBanner extends StatelessWidget {
  const SharedProjectAccessBanner({
    super.key,
    required this.editor,
    required this.owner,
    required this.status,
    required this.actions,
  });
  final bool editor;
  final String owner, status;
  final Widget actions;

  @override
  Widget build(BuildContext context) => Semantics(
    value: L10n.cloudProjectMessage(context, status),
    child: Container(
      constraints: const BoxConstraints(maxWidth: 320),
      padding: const EdgeInsets.only(left: 12, right: 4, top: 4, bottom: 4),
      decoration: BoxDecoration(
        color: const Color.fromRGBO(244, 244, 244, .20),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white24),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  editor
                      ? L10n.translate(context, "Edit access")
                      : L10n.translate(context, "View Only"),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    inherit: false,
                    decoration: TextDecoration.none,
                    fontFamily: 'Pretendard',
                    fontSize: 15,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFFF4F4F4),
                  ),
                ),
                Tooltip(
                  message: L10n.translateWithParams(
                    context,
                    "Owned by {owner}",
                    {"owner": (owner).toString()},
                  ),
                  child: Text(
                    L10n.translateWithParams(context, "Owned by {owner}", {
                      "owner": (owner).toString(),
                    }),
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      inherit: false,
                      decoration: TextDecoration.none,
                      fontFamily: 'Pretendard',
                      fontSize: 12,
                      height: 1.2,
                      color: Color(0xFFF4F4F4),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions,
        ],
      ),
    ),
  );
}

/// Shared editing controls live at the top of Project Settings, never over the
/// timeline. Keep the same action model/guards as the Viewer dock.
class SharedProjectEditorSettings extends StatelessWidget {
  const SharedProjectEditorSettings({
    super.key,
    required this.owner,
    required this.status,
    required this.actions,
  });

  final String owner, status;
  final Widget actions;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  L10n.translate(context, 'Edit access'),
                  style: const TextStyle(
                    inherit: false,
                    decoration: TextDecoration.none,
                    fontFamily: 'Pretendard',
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    height: 1.3,
                    color: Color(0xFFF4F4F4),
                  ),
                ),
                Text(
                  L10n.translateWithParams(context, 'Owned by {owner}', {
                    'owner': owner,
                  }),
                  style: const TextStyle(
                    inherit: false,
                    decoration: TextDecoration.none,
                    fontFamily: 'Pretendard',
                    fontSize: 12,
                    height: 1.35,
                    color: Colors.white70,
                  ),
                ),
              ],
            ),
          ),
          actions,
        ],
      ),
      if (status.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text(
          L10n.cloudProjectMessage(context, status),
          key: const Key('daw_editor_save_status'),
          textAlign: TextAlign.center,
          style: const TextStyle(
            inherit: false,
            decoration: TextDecoration.none,
            fontFamily: 'Pretendard',
            fontSize: 13,
            height: 1.35,
            color: Colors.white70,
          ),
        ),
      ],
    ],
  );
}
