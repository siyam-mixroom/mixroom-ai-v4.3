import 'package:flutter/material.dart';
import 'package:mixroom/helpers/entitlement_service.dart';
import 'package:mixroom/models/entitlement_models.dart';

class CloudProjectLocation {
  static const allWorkspaceId = '*';
  static const expiredAccessMessage =
      'Access to this space has expired. Contact your school or studio administrator to restore it.';
  static const pausedAccessMessage =
      'Editing is paused for this space. Ask your school or studio administrator to check its subscription or access.';
  static const viewOnlyAccessMessage =
      'You have view-only access to this space. Contact your school or studio administrator if you need to edit.';
  const CloudProjectLocation.all()
    : workspaceId = allWorkspaceId,
      organizationId = '',
      label = 'All locations',
      localizeLabel = true,
      subtitle = '',
      icon = Icons.folder_open_rounded,
      canWrite = false,
      status = 'active',
      readOnlyMessage = null;

  const CloudProjectLocation.personal()
    : workspaceId = '',
      organizationId = '',
      label = 'Personal',
      localizeLabel = true,
      subtitle = '',
      icon = Icons.person_rounded,
      canWrite = true,
      status = 'active',
      readOnlyMessage = null;

  const CloudProjectLocation.workspace({
    required this.workspaceId,
    required this.organizationId,
    required this.label,
    this.localizeLabel = false,
    required this.subtitle,
    required this.canWrite,
    required this.status,
    this.readOnlyMessage,
  }) : icon = canWrite ? Icons.groups_2_rounded : Icons.lock_rounded;

  final String workspaceId;
  final String organizationId;
  final String label;
  final bool localizeLabel;
  final String subtitle;
  final IconData icon;
  final bool canWrite;
  final String status;
  final String? readOnlyMessage;

  bool get isPersonal => workspaceId.isEmpty;
  bool get isReadOnly => !canWrite;
  String? get readOnlyExplanation =>
      canWrite || isPersonal || workspaceId == allWorkspaceId
      ? null
      : readOnlyMessage ?? _readOnlyMessage([status]);
}

List<CloudProjectLocation> cloudProjectLocations(
  EntitlementService entitlement, {
  CloudProjectStorageSummary? storage,
}) {
  final organizationsById = {
    for (final org in entitlement.effectiveOrganizations)
      org.organizationId: org,
  };
  final seenWorkspaceIds = <String>{''};
  final destinations = <CloudProjectLocation>[
    const CloudProjectLocation.personal(),
  ];
  for (final workspace in entitlement.effectiveWorkspaces) {
    final workspaceId = workspace.workspaceId.trim();
    if (workspaceId.isEmpty || !seenWorkspaceIds.add(workspaceId)) continue;
    final organization = organizationsById[workspace.organizationId];
    final orgName = (organization?.name ?? '').trim();
    final planLabel = (organization?.planLabel ?? '').trim();
    final canWrite = workspace.canWrite && (organization?.canWrite ?? true);
    final sameOrganization = entitlement.effectiveWorkspaces
        .where((other) => other.organizationId == workspace.organizationId)
        .length;
    final label = orgName.isNotEmpty
        ? (sameOrganization > 1 && workspace.name.isNotEmpty
              ? '${workspace.name} · $orgName'
              : orgName)
        : workspace.name;
    final usesFallbackLabel = label.isEmpty;
    destinations.add(
      CloudProjectLocation.workspace(
        workspaceId: workspaceId,
        organizationId: workspace.organizationId,
        label: usesFallbackLabel ? 'Shared Cloud' : label,
        localizeLabel: usesFallbackLabel,
        subtitle: canWrite
            ? (planLabel.isEmpty ? 'Shared cloud project space' : planLabel)
            : 'Read-only cloud storage',
        canWrite: canWrite,
        readOnlyMessage: _readOnlyMessage([
          workspace.status,
          organization?.status ?? '',
        ], organization: organization),
        status: workspace.status.trim().isNotEmpty
            ? workspace.status.trim().toLowerCase()
            : (organization?.status ?? 'active').trim().toLowerCase(),
      ),
    );
  }
  storage ??= entitlement.cloudProjectsAccess?.storage;
  if (storage != null) {
    for (final location in storage.locations) {
      final workspaceId = location.workspaceId.trim();
      if (workspaceId.isEmpty || !seenWorkspaceIds.add(workspaceId)) continue;
      final planLabel = defaultPlanLabelForCode(location.planCode);
      final usesFallbackLabel = location.label.trim().isEmpty;
      destinations.add(
        CloudProjectLocation.workspace(
          workspaceId: workspaceId,
          organizationId: location.organizationId,
          label: usesFallbackLabel ? 'Shared Cloud' : location.label.trim(),
          localizeLabel: usesFallbackLabel,
          subtitle: location.canWrite
              ? (planLabel.isEmpty ? 'Shared cloud project space' : planLabel)
              : 'Read-only cloud storage',
          canWrite: location.canWrite,
          readOnlyMessage: _readOnlyMessage([
            location.workspaceStatus,
            location.organizationStatus,
            location.status,
          ], organization: organizationsById[location.organizationId]),
          status: _cloudStorageLocationStatus(location),
        ),
      );
    }
  }
  return destinations;
}

String _cloudStorageLocationStatus(CloudProjectStorageLocation location) {
  for (final status in <String>[
    location.workspaceStatus,
    location.organizationStatus,
    location.status,
  ]) {
    final normalized = status.trim().toLowerCase();
    if (normalized.isNotEmpty) return normalized;
  }
  return 'active';
}

String _readOnlyMessage(
  List<String> statuses, {
  OrganizationAccessItem? organization,
}) {
  if (organization?.accessExpired == true) {
    return CloudProjectLocation.expiredAccessMessage;
  }
  if (statuses.any(
    (status) => {'locked', 'suspended'}.contains(status.trim().toLowerCase()),
  )) {
    return CloudProjectLocation.pausedAccessMessage;
  }
  return CloudProjectLocation.viewOnlyAccessMessage;
}
