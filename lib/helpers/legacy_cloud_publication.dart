import 'dart:convert';
import 'dart:io';

import 'package:mixroom/helpers/cloud_project_asset_index.dart';
import 'package:flutter/foundation.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/project_bundle_limits.dart';
import 'package:mixroom/helpers/project_comments_portability.dart';
import 'package:mixroom/helpers/project_comments_publication_handoff.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';
import 'package:mixroom/models/models.dart';
import 'package:path/path.dart' as p;

/// One finite legacy upload owns its files until its existing upload settles.
/// This is a private working copy, not a persistent publication journal.
class LegacyCloudCapture {
  LegacyCloudCapture._(
    this.snapshot,
    this.source,
    this.comments,
    this.detachedComments,
    this._commentsUnavailable,
    this._detachedCommentsUnavailable,
    this.assets,
    this.assetsFingerprint,
  );
  final CloudProjectAssetIndex assets;
  final String assetsFingerprint;
  final Directory snapshot;
  final Map<String, dynamic> source;
  final ProjectCommentsPortableSnapshot comments, detachedComments;
  final bool _commentsUnavailable, _detachedCommentsUnavailable;

  bool commentsUnavailableFor(bool detached) =>
      detached ? _detachedCommentsUnavailable : _commentsUnavailable;

  ProjectCommentsPortableSnapshot commentsFor(
    bool detached,
    CloudDownloadOperation operation,
  ) => ProjectCommentsPortableSnapshot(
    source: snapshot,
    document: (detached ? detachedComments : comments).document,
    requireCurrent: operation.check,
    // The document's eligibility was checked against its original linked
    // or detached binding before capture. Export reads this exact private
    // project file; it must never validate an original-directory snapshot
    // against the private path.
    sourceBinding: projectCommentsSourceBinding(source),
  );

  Future<void> dispose() async {
    if (await snapshot.exists()) await snapshot.delete(recursive: true);
  }
}

class LegacyCloudUploadPlan {
  LegacyCloudUploadPlan({
    required this.source,
    required this.cloudProjectId,
    required this.workspaceId,
    required this.organizationId,
    required this.expectedRevision,
    this.detached = false,
    this.preflightWorkspaceId,
    this.preflightOrganizationId,
    this.rebasedRevision,
  });
  final Map<String, dynamic> source;
  final String? cloudProjectId;
  final String workspaceId, organizationId;
  final int? expectedRevision;
  final bool detached;
  // Preserve the old still-open editor bookkeeping independently from later
  // entitlement/default-workspace fallbacks used only by this upload.
  final String? preflightWorkspaceId, preflightOrganizationId;
  final int? rebasedRevision;

  Future<void> checkWorkingBinding(
    Directory directory,
    CloudDownloadOperation operation,
  ) async {
    operation.check();
    _requireBinding(
      source,
      await ProjectManager.readProjectJson(directory),
      directory,
      operation,
    );
  }
}

String _id(Map<String, dynamic> source) =>
    (source['cloudProjectId'] ?? source['cloud_project_id'] ?? '').toString();
int? _revision(Map<String, dynamic> source) {
  final value =
      source['cloudDocumentRevision'] ?? source['cloud_document_revision'];
  return value is num
      ? value.toInt()
      : int.tryParse((value ?? '').toString().trim());
}

void _requireBinding(
  Map<String, dynamic> source,
  Map<String, dynamic> current,
  Directory directory,
  CloudDownloadOperation operation,
) {
  operation.check();
  if (ProjectManager.accountLibraryEnabled &&
      ((source['libraryAccountId'] ?? source['cloudAccountId']) !=
              operation.accountId ||
          (current['libraryAccountId'] ?? current['cloudAccountId']) !=
              operation.accountId)) {
    throw const CloudDownloadException(
      'ACCESS_DENIED',
      'This project belongs to another account.',
    );
  }
  final before = projectCommentsSourceBinding(source);
  final after = projectCommentsSourceBinding(current);
  if (SharedCloudCachePaths.isManaged(directory) ||
      before['projectId']!.isEmpty ||
      ['cloudGroupId', 'cloud_group_id'].any(
        (key) =>
            (source[key] ?? '').toString().isNotEmpty ||
            (current[key] ?? '').toString().isNotEmpty,
      ) ||
      before.entries.any((entry) => after[entry.key] != entry.value) ||
      source['cloud_account_id'] != current['cloud_account_id'] ||
      (source['cloudDocumentRevision'] ?? source['cloud_document_revision']) !=
          (current['cloudDocumentRevision'] ??
              current['cloud_document_revision']) ||
      source['cloudPublicationId'] != current['cloudPublicationId'] ||
      source['cloud_publication_id'] != current['cloud_publication_id']) {
    throw const CloudDownloadException(
      'LOCAL_WORK_CHANGED',
      'The local cloud association changed. Please reopen this project.',
    );
  }
}

/// Freeze local input before any legacy network preflight. Comment selection
/// performs no fetch; its linked/detached alternatives preserve the old
/// successful-missing-listing ordering without consulting a disposed editor.
Future<LegacyCloudCapture?> captureLegacyCloudProject({
  required Directory directory,
  required CloudDownloadOperation operation,
  String projectId = '',
  String knownFingerprint = '',
  String publishedName = '',
}) async {
  Directory? snapshot;
  try {
    operation.check();
    // Preserve the old legacy ensureProjectId fallback before a private
    // capture needs a stable acknowledgement binding. A valid legacy alias
    // remains the identity; prefer the already-open editor's ID if provided.
    await ProjectManager.mergeCloudPublication(
      directory,
      (source) {
        operation.check();
        if (ProjectManager.accountLibraryEnabled &&
            (source['libraryAccountId'] ?? source['cloudAccountId']) !=
                operation.accountId) {
          throw const CloudDownloadException(
            'ACCESS_DENIED',
            'This project belongs to another account.',
          );
        }
        if (SharedCloudCachePaths.isManaged(directory) ||
            [
              'cloudGroupId',
              'cloud_group_id',
            ].any((key) => (source[key] ?? '').toString().isNotEmpty)) {
          throw const CloudDownloadException(
            'LOCAL_WORK_CHANGED',
            'Shared projects cannot use a legacy upload.',
          );
        }
        if ((source['projectId'] ?? source['project_id'] ?? '')
                .toString()
                .trim()
                .isEmpty &&
            projectId.trim().isNotEmpty) {
          source['projectId'] = projectId.trim();
        }
        ProjectManager.ensureProjectIdInJson(source);
      },
      requireWrite: operation.check,
      skipIfUnchanged: true,
    );
    await ProjectManager.prepareFirstPublicationClipIdentities(
      directory,
      requireWrite: operation.check,
    );
    final initial = await ProjectManager.readProjectJson(directory);
    _requireBinding(initial, initial, directory, operation);
    var commentsUnavailable = false, detachedCommentsUnavailable = false;
    final comments =
        await ProjectCommentsPublicationHandoff.snapshotForPublication(
          directory: directory,
          operation: operation,
          project: initial,
          onUnavailable: () {
            commentsUnavailable = true;
          },
        );
    final detachedSource = Map<String, dynamic>.from(initial);
    ProjectManager.stripCloudSyncMetadata(detachedSource);
    final detachedComments = _id(initial).isEmpty
        ? comments
        : await ProjectCommentsPublicationHandoff.snapshotForPublication(
            directory: directory,
            operation: operation,
            project: detachedSource,
            onUnavailable: () {
              detachedCommentsUnavailable = true;
            },
          );
    if (_id(initial).isEmpty) detachedCommentsUnavailable = commentsUnavailable;
    return await ProjectFileOperations.exclusive(directory, () async {
      operation.check();
      final source = await ProjectManager.readProjectJson(directory);
      _requireBinding(initial, source, directory, operation);
      comments.validateProject(source);
      final detached = Map<String, dynamic>.from(source);
      ProjectManager.stripCloudSyncMetadata(detached);
      if (_id(source).isNotEmpty) detachedComments.validateProject(detached);
      final fingerprint = ProjectCompatibilityService.cloudChangeFingerprint(
        source,
      );
      // Share main's cached, worker-backed asset checks with autosync and the
      // library. JSON equality alone cannot detect a replaced audio file.
      for (final folder in [
        'audio',
        ProjectCompatibilityService.directoryName,
      ]) {
        if (await FileSystemEntity.type(
              p.join(directory.path, folder),
              followLinks: false,
            ) ==
            FileSystemEntityType.link) {
          throw const FormatException('Unsupported linked asset');
        }
      }
      final assets = await CloudProjectAssetIndex.read(directory);
      if (assets.totalBytes > ProjectBundleLimits.extractedBytes ||
          assets.paths.length + 2 > ProjectBundleLimits.entries) {
        throw const CloudSharingException(
          'BUNDLE_TOO_LARGE',
          'The project has too many or oversized assets.',
        );
      }
      if (knownFingerprint == fingerprint &&
          (publishedName.isEmpty || publishedName == source['name']) &&
          source['cloudPublishedAssetsFingerprint'] is String &&
          source['cloudPublishedAssetsFingerprint'] ==
              await assets.fingerprint(useCache: true)) {
        await assets.saveBaseline(
          source['cloudPublishedAssetsFingerprint'] as String,
        );
        return null;
      }
      ProjectCompatibilityService.inspect(source);
      snapshot = await Directory.systemTemp.createTemp(
        'mixroom_legacy_capture_',
      );
      final assetsFingerprint = await assets.copyTo(
        snapshot!,
        check: operation.check,
      );
      final paths = assets.paths.keys.toSet();
      operation.check();
      final latest = await ProjectManager.readProjectJson(directory);
      _requireBinding(source, latest, directory, operation);
      if (!await assets.isCurrent() ||
          fingerprint !=
              ProjectCompatibilityService.cloudChangeFingerprint(latest) ||
          source['name'] != latest['name']) {
        throw const CloudSharingException(
          'LOCAL_WORK_CHANGED',
          'The source changed while preparing the copy. Please retry.',
        );
      }
      for (final rawTrack in (source['tracks'] as List? ?? const [])) {
        final track = (rawTrack as Map).cast<String, dynamic>();
        final fileName = (track['fileName'] as String? ?? '').trim();
        if (ClipKindWire.fromWire(track['clipType']?.toString()) ==
            ClipKind.midi) {
          continue;
        }
        if (fileName.isNotEmpty &&
            !paths.contains(p.join('audio', p.basename(fileName)))) {
          throw const CloudSharingException(
            'MISSING_PROJECT_ASSET',
            'An audio asset required by this snapshot is missing. Your local work is kept.',
          );
        }
      }
      await copyPortableProjectComments(
        source: directory,
        destination: snapshot!,
        snapshot: comments,
      );
      await File(p.join(snapshot!.path, 'project.json'))
          .writeAsString(jsonEncode(source), flush: true);
      operation.check();
      return LegacyCloudCapture._(
        snapshot!,
        source,
        comments,
        detachedComments,
        commentsUnavailable,
        detachedCommentsUnavailable,
        assets,
        assetsFingerprint,
      );
    });
  } catch (_) {
    if (snapshot != null && await snapshot!.exists()) {
      try {
        await snapshot!.delete(recursive: true);
      } catch (_) {}
    }
    rethrow;
  }
}

/// Preserve the legacy decision tree using captured operation values. A newer
/// working document may remain on disk, but cannot authorize rebasing older
/// captured music over a different remote revision.
Future<LegacyCloudUploadPlan?> preflightLegacyCloudUpload({
  required Directory directory,
  required LegacyCloudCapture capture,
  required CloudDownloadOperation operation,
  required CloudProjectService service,
  bool externalPluginHosting = false,
  List<CloudProjectAccessItem> fallbackProjects = const [],
  List<WorkspaceAccessItem> fallbackWorkspaces = const [],
  String defaultWorkspaceId = '',
}) async {
  final source = capture.source;
  final sourceId = _id(source).trim();
  var workspace =
      (source['cloudWorkspaceId'] ?? source['cloud_workspace_id'] ?? '')
          .toString()
          .trim();
  var organization =
      (source['cloudOrganizationId'] ?? source['cloud_organization_id'] ?? '')
          .toString()
          .trim();
  var revision = _revision(source);
  String? preflightWorkspaceId, preflightOrganizationId;
  int? rebasedRevision;
  var detached = false;
  Map<String, dynamic> acknowledgementSource = source;
  await LegacyCloudUploadPlan(
    source: source,
    cloudProjectId: sourceId,
    workspaceId: workspace,
    organizationId: organization,
    expectedRevision: revision,
  ).checkWorkingBinding(directory, operation);
  if (sourceId.isNotEmpty) {
    CloudProjectAccessSnapshot? listing;
    try {
      listing = await service.listProjects(auth: operation.auth);
    } catch (error) {
      operation.check();
      debugPrint('Cloud revision preflight skipped: $error');
    }
    operation.check();
    _requireBinding(
      source,
      await ProjectManager.readProjectJson(directory),
      directory,
      operation,
    );
    if (listing != null) {
      CloudProjectAccessItem? remote;
      for (final project in listing.cloudProjects) {
        if (project.projectId == sourceId) {
          remote = project;
          break;
        }
      }
      if (remote?.isGrouped ?? false) return null;
      if (remote == null) {
        await ProjectManager.mergeCloudPublication(
          directory,
          (current) {
            _requireBinding(source, current, directory, operation);
            ProjectManager.stripCloudSyncMetadata(current);
          },
          requireWrite: operation.check,
          skipIfUnchanged: true,
        );
        acknowledgementSource = Map<String, dynamic>.from(source);
        ProjectManager.stripCloudSyncMetadata(acknowledgementSource);
        workspace = organization = '';
        revision = null;
        detached = true;
      } else {
        workspace = remote.workspaceId.trim();
        organization = remote.organizationId.trim();
        preflightWorkspaceId = workspace;
        preflightOrganizationId = organization;
        if (revision != remote.documentRevision) {
          Future<void> requireSameMusic() async {
            operation.check();
            final current = await ProjectManager.readProjectJson(directory);
            _requireBinding(source, current, directory, operation);
            if (ProjectCompatibilityService.cloudChangeFingerprint(current) !=
                ProjectCompatibilityService.cloudChangeFingerprint(source)) {
              throw const CloudSharingException(
                'LOCAL_WORK_CHANGED',
                'The source changed during cloud preparation. Please retry.',
              );
            }
          }

          await requireSameMusic();
          File? downloadedBundle;
          var sameRemoteSource = false;
          try {
            final downloaded = await service.downloadBundle(
              auth: operation.auth,
              project: remote,
              operation: operation,
            );
            downloadedBundle = downloaded.file;
            final remoteSource =
                await ProjectBundle.readCanonicalProjectJsonFromBundle(
                  downloaded.file,
                );
            operation.check();
            sameRemoteSource =
                remoteSource != null &&
                ProjectCompatibilityService.cloudChangeFingerprint(
                      remoteSource,
                    ) ==
                    ProjectCompatibilityService.cloudChangeFingerprint(source);
          } catch (error) {
            operation.check();
            debugPrint('Cloud revision content check skipped: $error');
          } finally {
            if (downloadedBundle != null) {
              try {
                await downloadedBundle.delete();
              } catch (_) {}
            }
          }
          await requireSameMusic();
          final desktopPluginSource =
              remote.workspaceId.trim().isEmpty &&
              externalPluginHosting &&
              ProjectCompatibilityService.inspect(source).needsPluginAudio;
          if (!sameRemoteSource && !desktopPluginSource) {
            throw const CloudSharingException(
              'REVISION_CONFLICT',
              'Cloud revision conflict. Reopen the project before saving to cloud.',
            );
          }
          revision = remote.documentRevision;
          rebasedRevision = revision;
        }
      }
    }
  }
  final cloudId = detached || sourceId.isEmpty ? null : sourceId;
  if (cloudId != null && (workspace.isEmpty || organization.isEmpty)) {
    for (final project in fallbackProjects) {
      if (project.projectId != cloudId) continue;
      workspace = project.workspaceId.trim();
      organization = project.organizationId.trim();
      break;
    }
  }
  if (cloudId == null && workspace.isEmpty && defaultWorkspaceId.isNotEmpty) {
    for (final item in fallbackWorkspaces) {
      if (item.workspaceId != defaultWorkspaceId ||
          item.status.trim().toLowerCase() != 'active') {
        continue;
      }
      workspace = item.workspaceId;
      organization = item.organizationId;
      break;
    }
  }
  final result = LegacyCloudUploadPlan(
    source: acknowledgementSource,
    cloudProjectId: cloudId,
    workspaceId: workspace,
    organizationId: organization,
    expectedRevision: revision,
    detached: detached,
    preflightWorkspaceId: preflightWorkspaceId,
    preflightOrganizationId: preflightOrganizationId,
    rebasedRevision: rebasedRevision,
  );
  await result.checkWorkingBinding(directory, operation);
  return result;
}
