import 'dart:io';

import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_cache.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/cloud_project_operations.dart';
import 'package:mixroom/helpers/legacy_cloud_publication.dart';
import 'package:mixroom/helpers/owner_cloud_publication.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/shared_cloud_cache_store.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:path/path.dart' as p;

/// Uses saved files and account-bound operations, never an editor or live graph.
Future<void> publishSavedEditorProject({
  required AuthService auth,
  required Directory directory,
  required CloudProjectService service,
  required String accountId,
  required int sessionGeneration,
  SharedCloudCacheRecord? editor,
  bool externalPluginHosting = false,
  List<CloudProjectAccessItem> fallbackProjects = const [],
  List<WorkspaceAccessItem> fallbackWorkspaces = const [],
  String defaultWorkspaceId = '',
}) async {
  if (auth.signedInUser?.userId != accountId ||
      auth.sessionGeneration != sessionGeneration) {
    return;
  }
  final operation = CloudDownloadOperation(auth);
  // An autosync started before Exit may still be publishing the same draft.
  // Wait only in this background operation, then read its acknowledged base.
  final release = await CloudProjectOperations.acquire(
    'legacy-publication',
    p.normalize(directory.absolute.path),
  );
  LegacyCloudCapture? capture;
  Directory? bundleDirectory;
  void Function()? releaseLegacySource;
  try {
    operation.check();
    final source = await ProjectManager.readProjectJson(directory);
    operation.check();
    final cloudId =
        (source['cloudProjectId'] ?? source['cloud_project_id'] ?? '')
            .toString();
    if (editor != null ||
        (source['cloudGroupId'] ?? '').toString().isNotEmpty ||
        cloudId.isNotEmpty &&
            await OwnerCloudPublication.hasAnyIntent(cloudId)) {
      await OwnerCloudPublication(service).publish(
        auth: auth,
        directory: directory,
        cloudProjectId: editor?.verified.projectId ?? cloudId,
        operation: operation,
        editor: editor,
        workspaceProject: editor == null ? fallbackProjects.where((project) =>
          project.projectId == cloudId && project.isWorkspaceProject &&
          project.ownerUserId != operation.accountId && project.canManageAccess).firstOrNull : null,
        automatic: editor != null,
        requireCompatibility:
            editor != null ||
            (source['cloudGroupId'] ?? '').toString().isNotEmpty,
        onlyIfChanged: true,
      );
    } else {
      if (cloudId.isEmpty &&
          await OwnerCloudPublication.hasCreationIntentFor(directory)) {
        return;
      }
      Object? localId(Map<String, dynamic> document) =>
          document['projectId'] ?? document['project_id'];
      Object? remoteId(Map<String, dynamic> document) =>
          document['cloudProjectId'] ?? document['cloud_project_id'];
      // Use the same publication lease as main's editor/library publisher.
      // The directory lease above also serializes older Exit operations.
      releaseLegacySource = await CloudProjectOperations.acquire(
        operation.accountId,
        (remoteId(source) ?? localId(source)).toString(),
      );
      operation.check();
      final latestSource = await ProjectManager.readProjectJson(directory);
      if (remoteId(latestSource) != remoteId(source) ||
          localId(latestSource) != localId(source)) {
        throw const CloudDownloadException(
          'LOCAL_WORK_CHANGED',
          'The local cloud association changed. Please reopen this project.',
        );
      }
      capture = await captureLegacyCloudProject(
        directory: directory,
        operation: operation,
        projectId: (localId(latestSource) ?? '').toString(),
        knownFingerprint: (latestSource['cloudChangeFingerprint'] ?? '')
            .toString(),
        publishedName: (latestSource['cloudPublishedName'] ?? '').toString(),
      );
      if (capture == null) return;
      final plan = await preflightLegacyCloudUpload(
        directory: directory,
        capture: capture,
        operation: operation,
        service: service,
        externalPluginHosting: externalPluginHosting,
        fallbackProjects: fallbackProjects,
        fallbackWorkspaces: fallbackWorkspaces,
        defaultWorkspaceId: defaultWorkspaceId,
      );
      if (plan == null) return;
      bundleDirectory = await Directory.systemTemp.createTemp(
        'mixroom_exit_upload_',
      );
      final bundle = File(
        await ProjectBundle.exportMixroomBundle(
          projectDir: capture.snapshot,
          outputDirectory: bundleDirectory,
          audioMode: BundleAudioMode.flacLossless,
          requireCurrentCompatibility: false,
          detachedCloudSource: plan.detached,
          audioEncodingCache: Directory(
            p.join(directory.path, '.cloud-audio-cache'),
          ),
          commentsSnapshot: capture.commentsFor(plan.detached, operation),
        ),
      );
      try {
        await plan.checkWorkingBinding(directory, operation);
        final result = await service.uploadBundle(
          auth: auth,
          bundleFile: bundle,
          projectId:
              (capture.source['projectId'] ?? capture.source['project_id'])
                  as String,
          name: capture.source['name'] as String,
          cloudProjectId: plan.cloudProjectId,
          workspaceId: plan.workspaceId.isEmpty ? null : plan.workspaceId,
          organizationId: plan.organizationId.isEmpty
              ? null
              : plan.organizationId,
          expectedRevision: plan.expectedRevision,
        );
        operation.check();
        await acknowledgeLegacyCloudUpload(
          directory: directory,
          snapshot: plan.source,
          publication: result.project,
          operation: operation,
          assetsFingerprint: capture.assetsFingerprint,
        );
        await capture.assets.saveBaseline(capture.assetsFingerprint);
      } finally {
        if (await bundle.exists()) await bundle.delete();
      }
    }
  } finally {
    try {
      await capture?.dispose();
    } finally {
      try {
        if (bundleDirectory != null && await bundleDirectory.exists()) {
          await bundleDirectory.delete(recursive: true);
        }
      } finally {
        operation.dispose();
        releaseLegacySource?.call();
        release();
        ProjectManager.notifyProjectLibraryChanged();
      }
    }
  }
}
