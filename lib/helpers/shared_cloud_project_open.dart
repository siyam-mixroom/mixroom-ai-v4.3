import 'dart:async';
import 'dart:io';

import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/daw_project_copy.dart';
import 'package:mixroom/helpers/project_comments_cloud_portability.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_open_resolver.dart';
import 'package:mixroom/helpers/cloud_project_cache.dart';
import 'package:mixroom/helpers/cloud_project_operations.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/shared_cloud_cache_store.dart';
import 'package:mixroom/models/entitlement_models.dart';

enum SharedDraftChoice { keepDevice, takeCloud, keepBoth, cancel }

class SharedCloudOpenResult {
  const SharedCloudOpenResult(this.record, [this.warning, this.authorizationOutcome]);
  final SharedCloudCacheRecord record;
  final String? warning;
  final String? authorizationOutcome;
}

/// Access refresh selects permissions; verified import alone advances the base.
/// Explicit On Device opening can use retained Viewer access to downloaded bytes.
class SharedCloudProjectOpen {
  SharedCloudProjectOpen(this.service);
  final CloudProjectService service;

  Future<SharedCloudOpenResult> openCached({
    required AuthService auth,
    required Directory directory,
    required CloudDownloadOperation operation,
    required int maxProjects,
    bool refresh = true,
    bool explicitCloud = false,
    Future<SharedDraftChoice> Function()? chooseDraft,
  }) async {
    operation.check();
    await CloudProjectOperations.waitForIdle(
      operation.accountId,
      (await ProjectManager.readProjectJson(
            directory,
          ))['cloudProjectId']?.toString() ??
          '',
    ).timeout(
      kCloudOpenCheckTimeout,
      onTimeout: () {
        operation.cancel();
        throw const CloudDownloadException(
          'OPENING_BUSY',
          'A cloud save is still finishing. Retry opening this project after it completes.',
        );
      },
    );
    operation.check();
    final store = SharedCloudCacheStore(
      await ProjectManager.libraryDirectory(),
    );
    await store.recover(
      directory,
      operation.accountId,
      requireCurrent: operation.check,
    );
    operation.check();
    var record = await store.readFor(directory, operation.accountId);
    record.context(auth); // Validate session/account before any network work.
    if (!refresh ||
        !service.authenticatedDownloadsEnabled ||
        !service.viewerDownloadsEnabled ||
        (record.hasEditorProvenance && !service.editorEntryEnabled)) {
      if (explicitCloud) {
        throw const CloudDownloadException(
          'DOWNLOADS_DISABLED',
          'Cloud downloads are temporarily disabled.',
        );
      }
      return SharedCloudOpenResult(record);
    }
    final cloud = CloudProjectAccessItem.fromJson({
      'project_id': record.verified.projectId,
      'group_id': record.verified.groupId,
      'workspace_id': record.verified.workspaceId,
      'organization_id': record.verified.organizationId,
      'user_id': record.verified.effectiveOwnerId,
      'name': directory.path.split(Platform.pathSeparator).last,
      'member_kind': record.verified.memberKind,
      'status': 'active',
      'storage_mode': 'blob_mixroom',
      'document_revision': record.verified.revision,
      'can_write': false,
      'owner_profile': {
        'user_id': record.verified.effectiveOwnerId,
        'display_name': record.ownerDisplayName,
      },
    });
    final refreshOperation = CloudDownloadOperation(auth);
    VerifiedCloudDownload latest;
    try {
      latest = await service
          .authorizeDownload(project: cloud, operation: refreshOperation)
          .timeout(
            kCloudOpenCheckTimeout,
            onTimeout: () {
              refreshOperation.cancel();
              throw TimeoutException('Cached access refresh timed out.');
            },
          );
    } catch (error) {
      operation.check();
      final denied = error is CloudDownloadException && error.deniesAccess;
      if (denied && error.code == 'GROUP_NOT_FOUND') {
        await store.recordGroupAccessDenied(operation.accountId, record.verified.groupId,
            requireCurrent: operation.check);
        record = await store.readFor(directory, operation.accountId);
      } else if (denied && record.accessRole != null) {
        record = await store.updateAccess(
          record,
          'none',
          requireCurrent: operation.check,
        );
      }
      if (explicitCloud) rethrow;
      if (record.hasEditorProvenance &&
          !denied &&
          !isNetworkUnavailableError(error) &&
          !(error is CloudDownloadException &&
              {
                'DOWNLOAD_UNAVAILABLE',
                'DOWNLOADS_DISABLED',
                'DOWNLOAD_DEPENDENCY_FAILURE',
                'DOWNLOAD_CONTENTION',
                'SHARING_UNAVAILABLE',
              }.contains(error.code))) {
        rethrow;
      }
      return SharedCloudOpenResult(
        record,
        record.isEditor
            ? 'Cloud access could not be refreshed. This device draft uses your last verified Edit access; changes stay on this device.'
            : 'Cloud access could not be refreshed. Opened this device copy in View Only.',
        denied ? error.code : null,
      );
    } finally {
      refreshOperation.dispose();
    }
    operation.check();
    if ((!latest.isViewer && !latest.isEditor) ||
        latest.effectiveOwnerId != record.verified.effectiveOwnerId) {
      throw const CloudDownloadException(
        'ACCESS_DENIED',
        'Project access changed. Your device copy is kept.',
      );
    }
    final upgrade = latest.isEditor && !record.isEditor;
    if (!upgrade && record.accessRole != null) {
      record = await store.updateAccess(
        record,
        latest.role,
        requireCurrent: operation.check,
      );
    }
    if (!upgrade && latest.revision <= record.verified.revision) {
      record = await store.refreshTitle(record, latest, requireCurrent: operation.check);
      return SharedCloudOpenResult(record);
    }
    final projects = await ProjectManager.listProjects();
    operation.check();
    final local = projects
        .where((p) => p.dir.absolute.path == directory.absolute.path)
        .single;
    var replaceDraft = false;
    if (await record.hasLocalChanges()) {
      if (!record.hasEditorProvenance && !upgrade) {
        return SharedCloudOpenResult(
          record,
          'This device copy changed. It was kept in View Only; save an independent copy before replacing it.',
        );
      }
      final choice = await chooseDraft?.call() ?? SharedDraftChoice.keepDevice;
      operation.check();
      if (choice == SharedDraftChoice.cancel) {
        throw const CloudDownloadException(
          'CANCELLED',
          'Project opening was cancelled. Your draft is kept.',
        );
      }
      if (choice == SharedDraftChoice.keepDevice) {
        return SharedCloudOpenResult(
          record,
          'Your device draft and its original cloud base were kept.',
        );
      }
      if (choice == SharedDraftChoice.keepBoth) {
        final policy = DawProjectAccessPolicy.shared(
          record.context(auth),
          auth,
        );
        try {
          await policy.validateProject(directory);
          await saveIndependentDawProjectCopy(
            source: directory,
            access: policy,
            maxProjects: maxProjects,
            useCompatibleAudio: false,
            commentsSnapshot: await cachedCloudCommentsPortableSnapshot(source: directory,
              library: await ProjectManager.libraryDirectory(), project: await ProjectManager.readProjectJson(directory),
              operation: operation, access: policy),
          );
          operation.check();
        } finally {
          policy.dispose();
        }
      }
      replaceDraft = true;
    }
    await VerifiedCloudProjectCache(service).downloadAndCommit(
      auth: auth,
      cloud: cloud.withPublication(latest.revision, latest.sizeBytes),
      operation: operation,
      audioStrategy: ImportAudioStrategy.convertFlacToWav48k,
      local: local,
      maxProjects: maxProjects,
      replaceDraft: replaceDraft,
    );
    operation.check();
    record = await store.readFor(directory, operation.accountId);
    return SharedCloudOpenResult(record);
  }
}
