import 'dart:convert';
import 'dart:io';

import 'package:mixroom/helpers/project_library_paths.dart';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_cache.dart';
import 'package:mixroom/helpers/cloud_project_operations.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/daw_project_copy.dart';
import 'package:mixroom/helpers/owner_cloud_publication.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/project_comments_portability.dart';
import 'package:mixroom/helpers/project_comments_publication_handoff.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';
import 'package:mixroom/models/cloud_owner_upload.dart';
import 'package:mixroom/models/project_comments.dart';

/// Discovery is bookkeeping only. The publication journal validates the
/// operation, and the target's authenticated download establishes usable access.
Future<Directory?> retainedSharedFrozenCandidate({
  required CloudDownloadOperation operation,
  required CloudProjectAccessItem sourceProject,
}) async {
  operation.check();
  final library = await ProjectManager.libraryDirectory();
  final accountKey = sha256.convert(utf8.encode(operation.accountId)).toString();
  final publications = Directory(p.join(library.path, '.cloud-publications', accountKey));
  final privateRoot = Directory(p.join(library.path, '.cloud-publications', 'member-candidates', accountKey));
  if (!await publications.exists()) return null;
  Directory? candidate;
  await for (final entry in publications.list(followLinks: false)) {
    if (entry is! Directory) continue;
    final file = File(p.join(entry.path, 'intent.json'));
    if (!await file.exists()) continue;
    final intent = decodeProjectLibraryMetadata(await file.readAsString(), library);
    operation.check();
    if (intent is! Map || intent['source_mode'] != 'create_member' ||
        intent['source_project_id'] != sourceProject.projectId) { continue; }
    final local = intent['local_project_id'], directory = intent['directory'];
    if (intent['version'] != 4 || intent['account_id'] != operation.accountId ||
        intent['group_id'] != sourceProject.groupId || intent['owner_id'] != sourceProject.ownerUserId ||
        intent['member_kind'] != 'frozen' || intent['base_revision'] != 0 ||
        intent['uploader_role'] != (sourceProject.ownerUserId == operation.accountId ? 'owner' : 'editor') ||
        local is! String || local.isEmpty || directory is! String ||
        intent['project_id'] != frozenCloudProjectId(sourceProject.ownerUserId, sourceProject.groupId, operation.accountId, local) ||
        p.basename(entry.path) != sha256.convert(utf8.encode(intent['project_id'])).toString() ||
        !p.equals(p.dirname(p.dirname(p.normalize(directory))), privateRoot.absolute.path) ||
        !RegExp(r'^[a-f0-9-]{36}$').hasMatch(p.basename(p.dirname(directory))) ||
        !p.isWithin(privateRoot.absolute.path, p.normalize(directory)) ||
        !p.isWithin(await privateRoot.resolveSymbolicLinks(), await Directory(directory).resolveSymbolicLinks()) ||
        (await ProjectManager.readProjectJson(Directory(directory)))['projectId'] != local) {
      throw const CloudSharingException('INTENT_RECOVERY_REQUIRED', 'The retained Frozen candidate needs recovery. Files are kept.');
    }
    if (candidate != null) {
      throw const CloudSharingException('INTENT_RECOVERY_REQUIRED', 'More than one Frozen candidate needs recovery. Files are kept.');
    }
    candidate = Directory(directory);
  }
  operation.check();
  return candidate;
}

/// Rendered candidate creation writes only to a private destination. The
/// established verified importer creates the usable local member after commit.
Future<Directory> createSharedFrozenMix({
  required AuthService auth, required CloudProjectService service,
  required CloudProjectAccessItem sourceProject, required Directory sourceDirectory,
  required DawProjectAccessPolicy access, required int maxProjects,
  required CloudDownloadOperation operation, void Function(String)? onProgress,
  bool recoverOnly = false,
}) async {
  final release = await CloudProjectOperations.acquire('frozen:${operation.accountId}', sourceProject.projectId);
  Directory? candidate, imported;
  try {
    operation.check();
    candidate = await retainedSharedFrozenCandidate(operation: operation, sourceProject: sourceProject);
    if (recoverOnly && candidate == null) {
      throw const CloudSharingException('INTENT_RECOVERY_REQUIRED', 'No matching Frozen recovery intent is available. Files are kept.');
    }
    CloudProjectGroupDescriptor? group;
    if (!recoverOnly) {
      access.requireSourceWrite();
      final verified = await service.authorizeDownload(project: sourceProject, operation: operation);
      if (!{'owner', 'editor'}.contains(verified.role) ||
          verified.projectId != sourceProject.projectId || verified.groupId != sourceProject.groupId ||
          verified.effectiveOwnerId != sourceProject.ownerUserId) {
        throw const CloudSharingException('ACCESS_DENIED', 'Current Edit access is required to create a shared Frozen mix.');
      }
      group = await service.resolveProjectGroup(operation: operation, groupId: verified.groupId);
      if (!group.preparationComplete || group.status != 'active') {
        throw const CloudSharingException('FAMILY_PREPARATION_INCOMPLETE', 'Finish the retained family preparation first.');
      }
    }
    final library = await ProjectManager.libraryDirectory();
    final privateRoot = Directory(p.join(library.path, '.cloud-publications', 'member-candidates',
        sha256.convert(utf8.encode(operation.accountId)).toString()));
    if (candidate == null) {
      await privateRoot.create(recursive: true);
      final owned = Directory(p.join(privateRoot.path, const Uuid().v4()));
      await owned.create();
      try {
        final source = await ProjectManager.readProjectJson(sourceDirectory);
        final comments = await ProjectCommentsPublicationHandoff.snapshotForPublication(
            directory: sourceDirectory, operation: operation, project: source,
            context: access.context, onUnavailable: () => onProgress?.call(
              'Comments could not be included in this bundle. The original discussion is kept.'));
        final needsRenderedAudio = ProjectCompatibilityService.inspect(source).needsPluginAudio;
        // This destination will join the same canonical discussion. Suppress
        // the independent-copy helper's sidecar fallback and identity remap.
        candidate = await saveIndependentDawProjectCopy(source: sourceDirectory, access: access,
            maxProjects: maxProjects, useCompatibleAudio: needsRenderedAudio, destinationRoot: owned,
            cloudWorkspaceId: sourceProject.workspaceId, cloudOrganizationId: sourceProject.organizationId,
            commentsSnapshot: ProjectCommentsPortableSnapshot(source: sourceDirectory, document: null,
              requireCurrent: comments.requireCurrent, sourceBinding: comments.sourceBinding));
        operation.check();
        access.requireSourceWrite();
        final json = await ProjectManager.readProjectJson(candidate);
        comments.validateProject(await ProjectManager.readProjectJson(sourceDirectory));
        // Portable context only: no private drafts and no local-history import
        // eligibility. Every inherited location belongs to a source member,
        // including local history awaiting its first cloud handoff.
        final discussion = comments.document;
        await copyPortableProjectComments(source: sourceDirectory, destination: candidate,
            localHistorySource: false,
            snapshot: ProjectCommentsPortableSnapshot(source: sourceDirectory,
              document: discussion?.withThreads(discussion.threads.map((thread) => ProjectCommentThread.fromJson({
                ...thread.toJson(), 'memberRef': thread.memberRef ?? sourceProject.projectId,
                'locationUnavailable': true,
              })).toList()),
              requireCurrent: comments.requireCurrent, sourceBinding: comments.sourceBinding));
        json['mixKind'] = ProjectManager.mixKindFrozen;
        json['name'] = ProjectManager.frozenMixDisplayName(group!.name, index: group.publishedMemberCount);
        await ProjectManager.writeProjectJson(candidate, json,
            requireWrite: () { operation.check(); access.requireSourceWrite(); });
      } catch (_) {
        if (await owned.exists()) await owned.delete(recursive: true);
        rethrow;
      }
    }
    final candidateJson = await ProjectManager.readProjectJson(candidate);
    final creation = CloudMemberCreation(source: sourceProject, localProjectId: candidateJson['projectId']);
    final projectId = creation.projectId(operation.accountId);
    Future<void> importReceipt(status) async {
      operation.check();
      imported = await VerifiedCloudProjectCache(service).downloadAndCommit(auth: auth,
          cloud: status.project!, operation: operation, audioStrategy: ImportAudioStrategy.keepAsBundled,
          maxProjects: maxProjects);
      if (sourceProject.ownerUserId == operation.accountId) {
        operation.check();
        await ProjectManager.mergeCloudPublication(sourceDirectory, (originalJson) async {
          operation.check();
          if (SharedCloudCachePaths.isManaged(sourceDirectory) ||
              originalJson['cloudAccountId'] != operation.accountId ||
              originalJson['cloudGroupId'] != sourceProject.groupId ||
              originalJson['cloudProjectId'] != sourceProject.projectId) {
            throw const CloudSharingException('INTENT_RECOVERY_REQUIRED', 'The Owner family binding changed. Your mix is kept.');
          }
          final familyId = originalJson['familyId'] ?? originalJson['projectId'];
          final originalId = sourceProject.memberKind == 'original' ? originalJson['projectId']
              : originalJson['forkedFromProjectId'] ?? originalJson['projectId'];
          if (sourceProject.memberKind == 'original') {
            originalJson['familyId'] = familyId;
            originalJson['mixKind'] = 'original';
          }
          await ProjectManager.mergeCloudPublication(imported!, (json) async {
            json['familyId'] = familyId; json['mixKind'] = 'frozen';
            json['forkedFromProjectId'] = originalId;
          }, requireWrite: operation.check);
        }, requireWrite: operation.check, skipIfUnchanged: true);
      }
    }
    final result = await OwnerCloudPublication(service).publish(auth: auth, directory: candidate,
        cloudProjectId: projectId, operation: operation, createMember: creation,
        // Completed outcomes are always checked before publication gates. A
        // retained pending intent may resume only with current source writes
        // and the existing publication entry gates; its immutable bytes stay fixed.
        recoverOnly: recoverOnly && !(access.canWriteSource &&
            (sourceProject.ownerUserId == operation.accountId
                ? service.ownerUploadsEnabled : service.editorPublicationEnabled)),
        onProgress: onProgress, acknowledgeCreatedMember: importReceipt,
        onAcknowledged: sourceProject.ownerUserId == operation.accountId ? importReceipt : null);
    if (result == null || !result.metadataRecovered) {
      throw const CloudSharingException('PUBLICATION_ACKNOWLEDGEMENT_PENDING',
          'Published; local member recovery needs Retry. Your candidate and receipt are kept.');
    }
    operation.check();
    if (imported == null) throw const CloudSharingException('CACHE_ACCESS_UNAVAILABLE', 'The new mix needs verified local recovery.');
    try {
      if (!result.hasLocalChanges && await candidate.parent.exists()) await candidate.parent.delete(recursive: true);
    } on FileSystemException {
      // The cloud commit and verified cache are established. Staging cleanup
      // cannot turn that result into a failed creation or start another save.
    }
    return imported!;
  } finally {
    release();
  }
}
