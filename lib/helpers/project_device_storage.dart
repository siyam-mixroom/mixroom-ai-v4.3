import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_asset_fingerprint.dart';
import 'package:mixroom/helpers/cloud_project_asset_index.dart';
import 'package:mixroom/helpers/cloud_project_operations.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/cloud_project_share_capabilities.dart';
import 'package:mixroom/helpers/owner_cloud_publication.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';
import 'package:mixroom/helpers/shared_cloud_cache_store.dart';

bool deviceProjectSyncInFlight(ProjectMeta project) =>
    ProjectManager.cloudProjectSyncInFlight.value.contains(project.projectId) ||
    ProjectManager.cloudProjectSyncInFlight.value.contains(
      project.cloudProjectId,
    );

Future<bool> hasUnsyncedDeviceChanges(
  ProjectMeta project,
  String account, {
  bool requireVerifiedAssets = false,
  bool verifyAssetContents = true,
}) async {
  if (deviceProjectSyncInFlight(project) || project.cloudProjectId == null) {
    return true;
  }
  if (SharedCloudCachePaths.isManaged(project.dir)) {
    final record = await SharedCloudCacheStore(
      await ProjectManager.libraryDirectory(),
    ).readFor(project.dir, account);
    if (!record.hasEditorProvenance) {
      // Read-only downloads have no authored draft to sync. Former Editors
      // keep their provenance and still take the full draft checks below.
      return !record.matchesDocument(
        await ProjectManager.readProjectJson(project.dir),
      );
    }
    if (verifyAssetContents) {
      return await record.hasLocalChanges() ||
          (requireVerifiedAssets && record.assetsFingerprint == null);
    }
    final source = await ProjectManager.readProjectJson(project.dir);
    return !record.matchesDocument(source) ||
        (record.baselineTitle != null &&
            source['name'] != record.baselineTitle) ||
        record.assetsFingerprint == null ||
        !await (await CloudProjectAssetIndex.read(project.dir))
            .matchesBaseline(record.assetsFingerprint!);
  }
  final source = await ProjectManager.readProjectJson(project.dir);
  if ((source['libraryAccountId'] ?? source['cloudAccountId']) != account ||
      source['cloudChangeFingerprint'] !=
          ProjectCompatibilityService.cloudChangeFingerprint(source) ||
      (source['cloudPublishedName'] != null &&
          source['cloudPublishedName'] != source['name'])) {
    return true;
  }
  final assets = source['cloudPublishedAssetsFingerprint'];
  if (assets == null) return requireVerifiedAssets || !verifyAssetContents;
  if (!verifyAssetContents) {
    return !await (await CloudProjectAssetIndex.read(project.dir))
        .matchesBaseline(assets as String);
  }
  return assets !=
      await cloudProjectAssetsFingerprint(
        project.dir,
        includeCompatibility: true,
      );
}

Future<void> removeProjectFromDevice({
  required AuthService auth,
  required CloudProjectService service,
  required ProjectMeta project,
}) async {
  final operation = CloudDownloadOperation(auth);
  final release = await CloudProjectOperations.acquire(
    operation.accountId,
    project.cloudProjectId ?? '',
  );
  try {
    operation.check();
    // Confirm the cloud project still exists and remains downloadable.
    if ((project.cloudGroupId ?? '').isNotEmpty) {
      final token = await CloudProjectShareCapabilities.instance.read(
        operation,
        project.cloudGroupId!,
        project.cloudProjectId!,
        null,
      );
      await service.resolveInvitation(
        operation: operation,
        groupId: project.cloudGroupId!,
        projectId: project.cloudProjectId!,
        shareToken: token,
      );
    } else {
      final snapshot = await service.listProjects(auth: auth);
      if (!snapshot.cloudProjects.any(
        (cloud) =>
            cloud.projectId == project.cloudProjectId &&
            (cloud.ownerUserId == operation.accountId ||
                cloud.workspaceId.isNotEmpty) &&
            cloud.status == 'active' &&
            cloud.isBundleStorage,
      )) {
        throw StateError(
          'Could not confirm the cloud copy. Your project is kept.',
        );
      }
    }
    operation.check();
    if (await OwnerCloudPublication.hasCreationIntentFor(project.dir) ||
        await OwnerCloudPublication.hasAnyIntent(
          project.cloudProjectId ?? '',
        )) {
      throw StateError('Wait for cloud sync to finish.');
    }
    await ProjectFileOperations.exclusive(project.dir, () async {
      if (await hasUnsyncedDeviceChanges(
        project,
        operation.accountId,
        requireVerifiedAssets: true,
      )) {
        throw StateError(
          'Sync this project before removing it from this device.',
        );
      }
      operation.check();
      // This action explicitly clears the entire device copy, including local
      // undo/version history and reusable audio encodings. The cloud remains.
      await project.dir.delete(recursive: true);
    });
    if (SharedCloudCachePaths.isManaged(project.dir)) {
      await SharedCloudCacheStore(await ProjectManager.libraryDirectory())
          .removeDeleted(project.dir, operation.accountId);
    }
    ProjectManager.notifyProjectLibraryChanged();
  } finally {
    release();
    operation.dispose();
  }
}
