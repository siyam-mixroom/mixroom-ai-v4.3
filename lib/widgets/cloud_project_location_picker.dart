import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:mixroom/helpers/cloud_project_locations.dart';
import 'package:mixroom/helpers/entitlement_service.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/widgets/cloud_project_notice_dialog.dart';
import 'package:mixroom/widgets/account_glass_ui.dart';
import 'package:mixroom/widgets/cloud_project_location_help.dart';

/// Use the current writable location; ask when the destination is ambiguous.
Future<CloudProjectLocation?> chooseNewProjectLocation(
  BuildContext context,
  EntitlementService entitlement, {
  String? preferredWorkspaceId,
  List<CloudProjectLocation>? locations,
}) async {
  locations ??= cloudProjectLocations(entitlement);
  if (preferredWorkspaceId != null) {
    for (final location in locations) {
      if (location.workspaceId == preferredWorkspaceId && location.canWrite) {
        return location;
      }
    }
  }
  if (preferredWorkspaceId == null &&
      !entitlement.isLoadingCloudLocations &&
      !entitlement.hasCloudLocationError &&
      !locations.any((location) => !location.isPersonal && location.canWrite)) {
    return const CloudProjectLocation.personal();
  }
  return showDialog<CloudProjectLocation>(
    context: context,
    builder: (context) => CloudProjectNoticeDialog(
      title: Text(L10n.translate(context, 'Create project in')),
      content: Consumer<EntitlementService>(
        builder: (context, current, _) {
          final choices = {
            for (final location in locations!) location.workspaceId: location,
            for (final location in cloudProjectLocations(current))
              location.workspaceId: location,
          }.values;
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final location in choices)
                ListTile(
                  key: ValueKey('new_project_location_${location.workspaceId}'),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  hoverColor: Colors.white.withValues(alpha: 0.08),
                  focusColor: Colors.white.withValues(alpha: 0.08),
                  splashColor: Colors.white.withValues(alpha: 0.12),
                  enabled: location.canWrite,
                  leading: Icon(
                    location.icon,
                    color: location.canWrite
                        ? const Color(0xFFA4C2FF)
                        : Colors.white38,
                  ),
                  title: Text(
                    location.localizeLabel
                        ? L10n.translate(context, location.label)
                        : location.label,
                    style: TextStyle(
                      fontFamily: 'Pretendard',
                      fontSize: 14,
                      color: location.canWrite ? Colors.white : Colors.white38,
                    ),
                  ),
                  subtitle: location.isReadOnly
                      ? Text(
                          L10n.translate(context, 'Read-only cloud storage'),
                          style: const TextStyle(
                            fontFamily: 'Pretendard',
                            color: Colors.white38,
                            fontSize: 12,
                          ),
                        )
                      : null,
                  trailing: location.readOnlyExplanation == null
                      ? null
                      : CloudProjectLocationHelp(location: location),
                  onTap: location.canWrite
                      ? () => Navigator.pop(context, location)
                      : null,
                ),
              CloudProjectLocationDiscoveryStatus(entitlement: current),
            ],
          );
        },
      ),
      actions: [
        AccountGlassAction(
          onPressed: () => Navigator.pop(context),
          child: Text(L10n.translate(context, 'Cancel')),
        ),
      ],
    ),
  );
}

/// Show pending discovery explicitly instead of implying Personal is the only space.
class CloudProjectLocationDiscoveryStatus extends StatelessWidget {
  const CloudProjectLocationDiscoveryStatus({
    super.key,
    required this.entitlement,
  });
  final EntitlementService entitlement;

  @override
  Widget build(BuildContext context) {
    if (entitlement.hasCloudLocationError) {
      return TextButton.icon(
        onPressed: () => unawaited(entitlement.refreshCloudLocations()),
        icon: const Icon(
          Icons.refresh_rounded,
          size: 16,
          color: Colors.white70,
        ),
        label: Text(
          L10n.translate(context, 'Could not load locations. Retry'),
          style: const TextStyle(
            fontFamily: 'Pretendard',
            fontSize: 12,
            color: Colors.white70,
          ),
        ),
      );
    }
    if (!entitlement.isLoadingCloudLocations) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          const SizedBox.square(
            dimension: 14,
            child: CircularProgressIndicator(
              strokeWidth: 1.6,
              color: Color(0xFFA4C2FF),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              L10n.translate(context, 'Loading locations…'),
              style: const TextStyle(
                fontFamily: 'Pretendard',
                fontSize: 12,
                color: Colors.white70,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
