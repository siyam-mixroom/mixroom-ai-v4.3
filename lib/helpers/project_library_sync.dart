import 'package:mixroom/helpers/legacy_cloud_project_publication.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/owner_cloud_publication.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';

/// Finishes already-saved work while the library is open. The editor retains
/// responsibility for saving and rendering its live audio graph.
Future<void> syncLibraryProject({
  required AuthService auth,
  required CloudProjectService service,
  required ProjectMeta local,
  CloudProjectAccessItem? cloud,
}) async {
  final operation = CloudDownloadOperation(auth);
  final activity = local.cloudProjectId ?? local.projectId;
  var saving = false;
  try {
    if (local.libraryAccountId != operation.accountId) return;
    if (await OwnerCloudPublication.hasCreationIntentFor(local.dir)) return;
    operation.check();
    if ((local.cloudGroupId ?? '').isNotEmpty ||
        (local.cloudProjectId != null &&
            await OwnerCloudPublication.hasAnyIntent(local.cloudProjectId!))) {
      await OwnerCloudPublication(service).publish(
        auth: auth,
        directory: local.dir,
        cloudProjectId: local.cloudProjectId!,
        onlyIfChanged: true,
      );
      return;
    }
    // A missing remote or a newer revision requires the existing open/resolve
    // flow. Never recreate or overwrite it in the background.
    if (local.cloudProjectId != null) {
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
      if (cloud.documentRevision != local.cloudDocumentRevision) {
        throw const CloudSharingException(
          'REVISION_CONFLICT',
          'This project has a different cloud version. Choose a version before saving.',
        );
      }
    }
    await publishLegacyCloudProject(
      operation: operation,
      service: service,
      directory: local.dir,
      onSaving: () {
        saving = true;
        ProjectManager.beginCloudProjectSync(activity);
      },
    );
  } finally {
    operation.dispose();
    if (saving) ProjectManager.endCloudProjectSync(activity);
  }
}
