import 'package:mixroom/helpers/legacy_cloud_project_publication.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/cloud_open_resolver.dart';
import 'package:mixroom/helpers/owner_cloud_publication.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/cloud_project_operations.dart';
import 'package:path/path.dart' as p;
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';

/// Finishes already-saved work while the library is open. The editor retains
/// responsibility for saving and rendering its live audio graph.
Future<void> syncLibraryProject({
  required AuthService auth,
  required CloudProjectService service,
  required ProjectMeta local,
  CloudProjectAccessItem? cloud,
  // A null record from a failed listing must remain retryable.
  bool cloudStatusAvailable = true,
  void Function()? beforePersonalCreation,
}) async {
  final operation = CloudDownloadOperation(auth);
  var activity = local.cloudProjectId ?? local.projectId;
  var saving = false;
  // Editor autosave and background Exit publication use this directory lease.
  // Read the binding after they finish, rather than capturing a stale revision.
  final release = await CloudProjectOperations.acquire(
    'legacy-publication', p.normalize(local.dir.absolute.path));
  try {
    operation.check();
    final source = await ProjectManager.readProjectJson(local.dir);
    if ((source['libraryAccountId'] ?? source['cloudAccountId']) != operation.accountId ||
        (source['projectId'] ?? source['project_id']) != local.projectId) {
      return;
    }
    final cloudId = (source['cloudProjectId'] ?? source['cloud_project_id']) as String?;
    activity = cloudId ?? local.projectId;
    final revision = source['cloudDocumentRevision'] ?? source['cloud_document_revision'];
    if (await OwnerCloudPublication.hasCreationIntentFor(local.dir)) return;
    operation.check();
    if ((source['cloudGroupId'] ?? '').toString().isNotEmpty ||
        (cloudId != null && await OwnerCloudPublication.hasAnyIntent(cloudId))) {
      await OwnerCloudPublication(service).publish(
        auth: auth,
        directory: local.dir,
        cloudProjectId: cloudId!,
        onlyIfChanged: true,
      );
      return;
    }
    // A missing remote or a newer revision requires the existing open/resolve
    // flow. Never recreate or overwrite it in the background.
    if (cloudId != null) {
      if ((!cloudStatusAvailable && cloud == null) ||
          (cloudId != local.cloudProjectId || revision != local.cloudDocumentRevision) &&
              (cloud?.projectId != cloudId || cloud?.documentRevision != revision)) {
        // A failed listing is unknown, not confirmation of a missing project.
        // Also refresh links established or advanced by an earlier queued save.
        final snapshot = await service.listProjects(auth: auth).timeout(kCloudOpenCheckTimeout);
        operation.check();
        cloud = null;
        for (final item in snapshot.cloudProjects) {
          if (item.projectId == cloudId) cloud = item;
        }
      }
      if (cloud == null) {
        throw const CloudDownloadException(
          'PROJECT_NOT_FOUND',
          'Cloud access could not be confirmed. Your work is saved on this device.',
        );
      }
      if (!cloud.canWrite ||
          (cloud.ownerUserId != operation.accountId && cloud.workspaceId.isEmpty)) {
        throw const CloudDownloadException(
          'ACCESS_DENIED',
          'This cloud project is read-only. Your work is saved on this device.',
        );
      }
      if (cloud.documentRevision != revision) {
        throw const CloudSharingException(
          'REVISION_CONFLICT',
          'This project has a different cloud version. Choose a version before saving.',
        );
      }
    }
    if (cloudId == null && cloud == null &&
        (source['cloudWorkspaceId'] ?? source['cloud_workspace_id'] ?? '').toString().isEmpty) {
      // Check only a genuinely new Personal destination, using the binding
      // read under the lease. Existing saves and recovery keep their path.
      beforePersonalCreation?.call();
    }
    await publishLegacyCloudProject(
      operation: operation,
      service: service,
      directory: local.dir,
      workspaceId: (cloud?.workspaceId ?? '').isEmpty ? null : cloud!.workspaceId,
      organizationId: (cloud?.organizationId ?? '').isEmpty ? null : cloud!.organizationId,
      onSaving: () {
        saving = true;
        ProjectManager.beginCloudProjectSync(activity);
      },
    );
  } finally {
    release();
    operation.dispose();
    if (saving) ProjectManager.endCloudProjectSync(activity);
  }
}
