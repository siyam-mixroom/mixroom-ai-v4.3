import 'dart:io';
import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_asset_index.dart';
import 'package:mixroom/helpers/cloud_project_cache.dart';
import 'package:mixroom/helpers/cloud_project_operations.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/project_comments_publication_handoff.dart';
import 'package:mixroom/helpers/project_comments_portability.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/helpers/project_bundle_limits.dart';
import 'package:mixroom/helpers/project_manager.dart';

/// Editor and library share one immutable legacy upload snapshot. The grouped
/// sharing protocol keeps its durable publication journal and receipt recovery.
/// Returns whether newer local changes remain after this upload.
Future<bool> publishLegacyCloudProject({
  required CloudDownloadOperation operation,
  required CloudProjectService service,
  required Directory directory,
  String? workspaceId,
  String? organizationId,
  int? expectedRevision,
  bool onlyIfChanged = true,
  void Function()? onPrepared,
  void Function()? onSaving,
}) async {
  operation.check();
  var initial = await ProjectManager.readProjectJson(directory);
  if (ProjectManager.accountLibraryEnabled &&
      (initial['libraryAccountId'] ?? initial['cloudAccountId']) !=
          operation.accountId) {
    throw const CloudDownloadException(
      'ACCESS_DENIED',
      'This project belongs to another account.',
    );
  }
  await ProjectManager.ensureProjectId(directory);
  operation.check();
  initial = await ProjectManager.readProjectJson(directory);
  Object? field(Map<String, dynamic> source, String key, String alias) =>
      source[key] ?? source[alias];
  final localId = field(initial, 'projectId', 'project_id');
  final cloudId = field(initial, 'cloudProjectId', 'cloud_project_id');
  final revision = field(
    initial,
    'cloudDocumentRevision',
    'cloud_document_revision',
  );
  final release = await CloudProjectOperations.acquire(
    operation.accountId,
    (cloudId ?? localId).toString(),
  );
  Directory? temporary;
  try {
    operation.check();
    await ProjectManager.prepareFirstPublicationClipIdentities(
      directory,
      requireWrite: operation.check,
    );
    final comments =
        await ProjectCommentsPublicationHandoff.snapshotForPublication(
          directory: directory,
          operation: operation,
          project: await ProjectManager.readProjectJson(directory),
        );
    Map<String, dynamic>? source;
    CloudProjectAssetIndex? assets;
    String? assetsFingerprint;
    temporary = await (await getTemporaryDirectory()).createTemp('cloud-save-');
    final snapshot = await Directory(p.join(temporary.path, 'snapshot'))
        .create();
    await ProjectFileOperations.exclusive(directory, () async {
      operation.check();
      final document = await ProjectManager.readProjectJson(directory);
      if ((field(document, 'cloudGroupId', 'cloud_group_id') ?? '')
              .toString()
              .isNotEmpty ||
          field(document, 'projectId', 'project_id') != localId ||
          field(document, 'cloudProjectId', 'cloud_project_id') != cloudId ||
          field(document, 'cloudDocumentRevision', 'cloud_document_revision') !=
              revision ||
          (ProjectManager.accountLibraryEnabled &&
              (document['libraryAccountId'] ?? document['cloudAccountId']) !=
                  operation.accountId)) {
        throw const CloudDownloadException(
          'LOCAL_WORK_CHANGED',
          'The project changed. Reopen it before syncing.',
        );
      }
      comments.validateProject(document);
      final index = await CloudProjectAssetIndex.read(directory);
      if (index.totalBytes > ProjectBundleLimits.extractedBytes ||
          index.paths.length + 2 > ProjectBundleLimits.entries) {
        throw const CloudDownloadException(
          'BUNDLE_TOO_LARGE',
          'The project has too many or oversized assets.',
        );
      }
      final fingerprint = ProjectCompatibilityService.cloudChangeFingerprint(
        document,
      );
      if (onlyIfChanged &&
          (expectedRevision == null || expectedRevision == revision) &&
          document['cloudChangeFingerprint'] == fingerprint &&
          document['cloudPublishedName'] == document['name']) {
        final digest = await index.fingerprint(useCache: true);
        if (document['cloudPublishedAssetsFingerprint'] == digest) {
          await index.saveBaseline(digest);
          return;
        }
      }
      onSaving?.call();
      final digest = await index.copyTo(snapshot, check: operation.check);
      final latest = await ProjectManager.readProjectJson(directory);
      if (fingerprint !=
              ProjectCompatibilityService.cloudChangeFingerprint(latest) ||
          document['name'] != latest['name']) {
        throw const CloudDownloadException(
          'LOCAL_WORK_CHANGED',
          'The project changed while preparing its cloud save.',
        );
      }
      await copyPortableProjectComments(
        source: directory,
        destination: snapshot,
        snapshot: comments,
      );
      await File(p.join(snapshot.path, 'project.json'))
          .writeAsString(jsonEncode(document));
      source = document;
      assets = index;
      assetsFingerprint = digest;
    });
    if (source == null) return false;
    operation.check();
    final document = source!;
    final bundle = File(
      await ProjectBundle.exportMixroomBundle(
        projectDir: snapshot,
        audioMode: BundleAudioMode.flacLossless,
        requireCurrentCompatibility: false,
        outputDirectory: temporary,
        audioEncodingCache: Directory(
          p.join(directory.path, '.cloud-audio-cache'),
        ),
      ),
    );
    operation.check();
    onPrepared?.call();
    final result = await service.uploadBundle(
      auth: operation.auth,
      bundleFile: bundle,
      projectId: localId as String,
      name: document['name'] as String,
      cloudProjectId: cloudId as String?,
      workspaceId: workspaceId ?? document['cloudWorkspaceId'] as String?,
      organizationId:
          organizationId ?? document['cloudOrganizationId'] as String?,
      expectedRevision: expectedRevision ?? revision as int?,
    );
    operation.check();
    await acknowledgeLegacyCloudUpload(
      directory: directory,
      snapshot: document,
      publication: result.project,
      operation: operation,
      assetsFingerprint: assetsFingerprint,
    );
    await assets!.saveBaseline(assetsFingerprint!);
    ProjectManager.notifyProjectLibraryChanged();
    final latest = await ProjectManager.readProjectJson(directory);
    operation.check();
    return !await assets!.isCurrent() ||
        document['name'] != latest['name'] ||
        ProjectCompatibilityService.cloudChangeFingerprint(document) !=
            ProjectCompatibilityService.cloudChangeFingerprint(latest);
  } finally {
    try {
      if (temporary != null && await temporary.exists()) {
        await temporary.delete(recursive: true);
      }
    } finally {
      release();
    }
  }
}
