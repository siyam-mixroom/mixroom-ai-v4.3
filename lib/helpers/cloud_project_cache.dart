import 'dart:async';
import 'dart:io';

import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_asset_fingerprint.dart';
import 'package:mixroom/helpers/cloud_project_import_context.dart';
import 'package:mixroom/helpers/cloud_project_operations.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/cloud_open_resolver.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/project_comments_publication_handoff.dart';
import 'package:mixroom/helpers/project_comments_service.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/shared_cloud_cache_store.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';
import 'package:mixroom/helpers/shared_cloud_draft_recovery.dart';
import 'package:mixroom/models/entitlement_models.dart';

bool matchesGroupedCloudCache(
  ProjectMeta local,
  CloudProjectAccessItem cloud,
  String accountId,
) {
  if (local.cloudProjectId != cloud.projectId) return false;
  final account = local.cloudAccountId ?? '', group = local.cloudGroupId ?? '';
  if (account.isEmpty && group.isEmpty) return cloud.ownerUserId == accountId;
  return account == accountId && group == cloud.groupId;
}

/// A completed legacy upload may outlive the DAW. Merge only its provenance;
/// the account/session and local binding remain required after route disposal.
Future<void> acknowledgeLegacyCloudUpload({
  required Directory directory,
  required Map<String, dynamic> snapshot,
  required CloudProjectAccessItem publication,
  required CloudDownloadOperation operation,
  ProjectCommentsService? commentsService,
  String? assetsFingerprint,
}) async {
 await ProjectManager.mergeCloudPublication(directory, (current) {
  operation.check();
  final previousId = snapshot['cloudProjectId'] ?? snapshot['cloud_project_id'] ?? '';
  final currentId = current['cloudProjectId'] ?? current['cloud_project_id'] ?? '';
  final localId = snapshot['projectId'] ?? snapshot['project_id'];
  final currentLocalId = current['projectId'] ?? current['project_id'];
  final revision = publication.documentRevision;
  if (SharedCloudCachePaths.isManaged(directory) || publication.isGrouped ||
      publication.projectId.isEmpty || publication.status != 'active' ||
      localId is! String || localId.isEmpty ||
      (publication.localProjectId.isNotEmpty && publication.localProjectId != localId) ||
      ['cloudGroupId', 'cloud_group_id'].any((key) =>
          (snapshot[key] ?? '').toString().isNotEmpty || (current[key] ?? '').toString().isNotEmpty) ||
      currentLocalId != localId ||
      (currentId != previousId && currentId != publication.projectId) ||
      revision < 1 ||
      (publication.workspaceId.isEmpty && publication.ownerUserId != operation.accountId)) {
    throw const CloudDownloadException('LOCAL_WORK_CHANGED',
        'The local cloud association changed. Please reopen this project.');
  }
  final currentRevision = current['cloudDocumentRevision'] ?? current['cloud_document_revision'];
  final sameCloudIdentity = currentId == publication.projectId;
  if (sameCloudIdentity && currentRevision is int && currentRevision > revision) return;
  final unchangedBinding = currentId == previousId &&
      currentRevision == (snapshot['cloudDocumentRevision'] ?? snapshot['cloud_document_revision']);
  final alreadyAcknowledged = sameCloudIdentity && currentRevision == revision;
  if (!unchangedBinding && !alreadyAcknowledged) {
    throw const CloudDownloadException('LOCAL_WORK_CHANGED',
        'The local cloud association changed. Please reopen this project.');
  }
  current.addAll({
    'cloudProjectId': publication.projectId,
    'cloudAccountId': operation.accountId,
    'cloudDocumentRevision': revision,
    'cloudSyncedAt': DateTime.now().toUtc().toIso8601String(),
    'cloudChangeFingerprint': ProjectCompatibilityService.cloudChangeFingerprint(snapshot),
    'cloudPublishedName': snapshot['name'],
    if (assetsFingerprint != null) 'cloudPublishedAssetsFingerprint': assetsFingerprint,
  });
  for (final entry in {
    'cloudWorkspaceId': publication.workspaceId,
    'cloudOrganizationId': publication.organizationId,
  }.entries) {
    if (entry.value.isEmpty) { current.remove(entry.key); }
    else { current[entry.key] = entry.value; }
  }
  current.remove('cloudSourceFingerprint');
 }, requireWrite: operation.check, skipIfUnchanged: true);
 unawaited(ProjectCommentsPublicationHandoff.afterPublication(
   auth: operation.auth, sessionGeneration: operation.generation,
   directory: directory, localProjectId: (snapshot['projectId'] ?? snapshot['project_id']) as String,
   publication: publication, service: commentsService));
}

Future<void> refreshOwnerCloudTitle({
  required Directory directory,
  required CloudProjectAccessItem cloud,
  required CloudDownloadOperation operation,
}) async {
  if (cloud.ownerUserId != operation.accountId || cloud.familyDisplayName.isEmpty ||
      SharedCloudCachePaths.isManaged(directory)) {
    return;
  }
  await ProjectManager.mergeCloudPublication(directory, (current) async {
    operation.check();
    if (current['cloudProjectId'] == cloud.projectId && current['cloudAccountId'] == operation.accountId &&
        current['cloudDocumentRevision'] == cloud.documentRevision && current['name'] == current['cloudPublishedName']) {
      current['name'] = current['cloudPublishedName'] = cloud.displayName;
    }
  }, requireWrite: operation.check, skipIfUnchanged: true);
}

class VerifiedCloudProjectCache {
  VerifiedCloudProjectCache(this.service);
  final CloudProjectService service;
  Future<Directory> downloadAndCommit({
    required AuthService auth,
    required CloudProjectAccessItem cloud,
    required CloudDownloadOperation operation,
    required ImportAudioStrategy audioStrategy,
    ProjectMeta? local,
    int? maxProjects,
    Future<void> Function(Directory)? beforeUpdate,
    bool replaceDraft = false,
  }) async {
    final release = await CloudProjectOperations.acquire(
      operation.accountId,
      cloud.projectId,
    );
    CloudProjectDownloadResult? downloaded;
    SharedCloudCacheRecord? candidate, retained;
    try {
      operation.check();
      if (!service.usesAuthenticatedDownload(cloud)) {
        throw const CloudDownloadException(
          'DOWNLOAD_UNAVAILABLE',
          'Authenticated cloud downloads are disabled.',
        );
      }
      final recipient = cloud.ownerUserId != operation.accountId;
      final store = SharedCloudCacheStore(
        await ProjectManager.libraryDirectory(),
      );
      VerifiedCloudDownload? access;
      if (recipient) {
        if (!service.viewerDownloadsEnabled) {
          throw const CloudDownloadException(
            'VIEWER_DOWNLOADS_DISABLED',
            'Viewer downloads are disabled.',
          );
        }
        await store.ensureAvailable();
        access = await service.authorizeDownload(
          project: cloud,
          operation: operation,
        );
        cloud = cloud.withPublication(access.revision, access.sizeBytes);
        await store.recoverIdentity(
          operation.accountId,
          cloud.groupId,
          cloud.projectId,
          requireCurrent: operation.check,
        );
      }
      operation.check();
      final projects = await ProjectManager.listProjects();
      operation.check();
      var target = local;
      if (target == null) {
        for (final project in projects) {
          if (matchesGroupedCloudCache(project, cloud, operation.accountId)) {
            target = project;
            break;
          }
        }
      }
      String? expectedAssets, expectedTitle;
      if (target != null) {
        if (!matchesGroupedCloudCache(target, cloud, operation.accountId)) {
          throw const CloudDownloadException(
            'LOCAL_WORK_CHANGED',
            'The local cloud association changed. Please reopen this project.',
          );
        }
        if (recipient) {
          if (!SharedCloudCachePaths.isManaged(target.dir)) {
            throw const CloudDownloadException(
              'CACHE_ACCESS_UNAVAILABLE',
              'This shared copy needs access verification. Its files have been kept.',
            );
          }
          await store.recover(
            target.dir,
            operation.accountId,
            requireCurrent: operation.check,
          );
          retained = await store.readFor(target.dir, operation.accountId);
          if (retained.accessRole != null &&
              (!access!.isEditor || retained.isEditor)) {
            retained = await store.updateAccess(
              retained,
              access.role,
              requireCurrent: operation.check,
            );
          }
          final upgrade = access!.isEditor && !retained.isEditor;
          final dirty = await retained.hasLocalChanges();
          if (retained.hasEditorProvenance || upgrade) {
            // Older Viewer records cannot prove an asset baseline. Preserve
            // their bytes before a fresh Editor upgrade, even without a diff.
            if ((dirty || (upgrade && retained.assetsFingerprint == null)) &&
                (upgrade || access.revision > retained.verified.revision)) {
              if (dirty && !replaceDraft) {
                throw const CloudDownloadException(
                  'LOCAL_WORK_CHANGED',
                  'Your local draft is kept. Reopen to choose a version.',
                );
              }
              await SharedCloudDraftRecovery.preserve(
                retained,
                requireCurrent: operation.check,
              );
            }
            if (!upgrade && access.revision <= retained.verified.revision) {
              await store.refreshTitle(retained, access, requireCurrent: operation.check);
              return target.dir;
            }
          } else {
            final action = resolveLocalOpenAction(
              project: target,
              cloud: cloud,
            );
            if (local == null && action == LocalOpenAction.openLocal) {
              await store.refreshTitle(retained, access, requireCurrent: operation.check);
              return target.dir;
            }
            if (local == null &&
                action == LocalOpenAction.askUser &&
                !replaceDraft) {
              throw const CloudDownloadException(
                'LOCAL_WORK_CHANGED',
                'A local copy already exists with work to keep. Reopen it to choose which version to use.',
              );
            }
          }
          expectedAssets = await cloudProjectAssetsFingerprint(
            target.dir,
            includeCompatibility: true,
          );
          expectedTitle =
              (await ProjectManager.readProjectJson(target.dir))['name']
                  as String?;
        } else if (local == null) {
          final action = resolveLocalOpenAction(project: target, cloud: cloud);
          if (action == LocalOpenAction.openLocal) return target.dir;
          if (action == LocalOpenAction.askUser) {
            throw const CloudDownloadException(
              'LOCAL_WORK_CHANGED',
              'A local copy already exists with work to keep. Reopen it to choose which version to use.',
            );
          }
        }
      }
      if (target == null &&
          !await ProjectManager.canCreateNew(
            maxProjects: maxProjects ?? ProjectManager.maxProjects,
          )) {
        throw const CloudDownloadException(
          'LOCAL_PROJECT_LIMIT',
          'Your local project limit has been reached.',
        );
      }
      downloaded = await service.downloadBundle(
        auth: auth,
        project: cloud,
        operation: operation,
      );
      final verified = downloaded.verified;
      if (verified == null) {
        throw StateError('A verified cloud bundle is required.');
      }
      if (recipient != (verified.isViewer || verified.isEditor)) {
        throw const CloudDownloadException(
          'ACCESS_DENIED',
          'Project access changed. Please reopen it.',
        );
      }
      String? currentRole;
      if (recipient &&
          (verified.isEditor ||
              retained?.hasEditorProvenance == true ||
              access?.isEditor == true)) {
        final latest = await service.authorizeDownload(
          project: cloud,
          operation: operation,
        );
        if (latest.effectiveOwnerId != verified.effectiveOwnerId) {
          throw const CloudDownloadException(
            'ACCESS_DENIED',
            'Project ownership changed.',
          );
        }
        // Persist a known downgrade even when the subsequent import fails.
        if (latest.isViewer && retained?.accessRole != null) {
          retained = await store.updateAccess(
            retained!,
            'viewer',
            requireCurrent: operation.check,
          );
        }
        // A role upgrade needs a current verified snapshot, not an older Viewer transfer.
        currentRole = latest.isEditor && !verified.isEditor
            ? 'viewer'
            : latest.role;
      }
      late final CloudProjectImportContext context;
      context = CloudProjectImportContext(
        verified: verified,
        operation: operation,
        expectedLocalFingerprint: target?.sourceFingerprint,
        expectedAssetsFingerprint: expectedAssets,
        expectedLocalTitle: expectedTitle,
        beforeCommit: !recipient && target != null && beforeUpdate != null
            ? () => beforeUpdate(target!.dir)
            : null,
        prepareCacheAssets: recipient
            ? (directory, document, incomingAssets) async {
                operation.check();
                candidate = SharedCloudCacheRecord.incoming(
                  verified,
                  directory,
                  document,
                  cloud.ownerProfile.hasLabel
                      ? cloud.ownerProfile.label
                      : verified.effectiveOwnerId,
                );
                if (currentRole != null) {
                  candidate = SharedCloudCacheRecord(
                    verified,
                    directory,
                    candidate!.localProjectId,
                    candidate!.fingerprint,
                    candidate!.ownerDisplayName,
                    candidate!.verifiedAt,
                    accessRole: currentRole,
                    accessVerifiedAt: DateTime.now().toUtc().toIso8601String(),
                    baselineTitle: document['name'] as String,
                    assetsFingerprint: incomingAssets,
                    assetsFingerprintScope: 'all_assets_v1',
                  );
                }
                await store.prepare(candidate!);
                operation.check();
              }
            : null,
        commitCache: recipient ? () => store.complete(candidate!) : null,
      );
      if (target != null) {
        await ProjectBundleImport.updateProjectFromMixroomBundle(
          projectDir: target.dir,
          bundleFile: downloaded.file,
          audioStrategy: audioStrategy,
          cloudContext: context,
        );
        if (recipient) {
          await store.recover(
            target.dir,
            operation.accountId,
            requireCurrent: operation.check,
          );
          await store.readFor(target.dir, operation.accountId);
        }
        operation.check();
        return target.dir;
      }
      final directory = await ProjectBundleImport.importMixroomBundle(
        bundleFile: downloaded.file,
        audioStrategy: audioStrategy,
        cloudContext: context,
        managedCacheRoot: recipient
            ? SharedCloudCachePaths.accountRoot(
                store.library,
                operation.accountId,
              )
            : null,
      );
      operation.check();
      return directory;
    } catch (error) {
      if (cloud.ownerUserId != operation.accountId &&
          error is CloudDownloadException &&
          error.deniesAccess) {
        operation.check();
        final accessStore = SharedCloudCacheStore(await ProjectManager.libraryDirectory());
        if (error.code == 'GROUP_NOT_FOUND') {
          await accessStore.recordGroupAccessDenied(operation.accountId, cloud.groupId,
              requireCurrent: operation.check);
        } else {
          await accessStore.recordAccessDenied(
              operation.accountId,
              cloud.groupId,
              cloud.projectId,
              requireCurrent: operation.check,
            );
        }
      }
      if (candidate != null) {
        try {
          operation.check();
          await SharedCloudCacheStore(await ProjectManager.libraryDirectory())
              .recoverIdentity(
                operation.accountId,
                cloud.groupId,
                cloud.projectId,
                requireCurrent: operation.check,
              );
        } catch (_) {}
      }
      rethrow;
    } finally {
      try {
        await downloaded?.cleanup();
      } finally {
        release();
      }
    }
  }
}
