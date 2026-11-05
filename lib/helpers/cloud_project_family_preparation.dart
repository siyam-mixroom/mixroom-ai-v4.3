import 'dart:convert';
import 'dart:io';

import 'package:mixroom/helpers/project_library_paths.dart';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_operations.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/owner_cloud_publication.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/helpers/project_family.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/cloud_project_asset_fingerprint.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';
import 'package:mixroom/models/cloud_owner_upload.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';

typedef CloudShareAudioPreparation = Future<void> Function(
  Directory directory, CloudDownloadOperation operation, void Function(String) onProgress);

/// Explicit, sequential preparation. Individual publication journals retain
/// immutable bundles and winning receipts; this file binds the saved inventory.
class CloudProjectFamilyPreparation {
  CloudProjectFamilyPreparation(this.service);
  final CloudProjectService service;

  static Future<bool> hasPending(Directory directory, String account, String projectId) async {
    final file = File(p.join((await ProjectManager.libraryDirectory()).path, '.cloud-publications',
        sha256.convert(utf8.encode(account)).toString(), 'families', '${sha256.convert(utf8.encode(projectId))}.json'));
    if (!await file.exists()) return false;
    final raw = decodeProjectLibraryMetadata(await file.readAsString(), await ProjectManager.libraryDirectory());
    if (raw is! Map || raw['version'] != 1 || raw['account'] != account || raw['project'] != projectId ||
        raw['directory'] != p.normalize(directory.absolute.path) || raw['members'] is! List || raw['completed'] is! List) {
      throw const CloudSharingException('INTENT_RECOVERY_REQUIRED', 'The retained family preparation needs recovery. Files are kept.');
    }
    return raw['receipt'] == null || (raw['members'] as List).any((member) =>
        member is! Map || !(raw['completed'] as List).contains(member['project']));
  }

  Future<OwnerPublicationResult> prepare({
    required AuthService auth, required Directory original, required String cloudProjectId,
    required CloudDownloadOperation operation, required bool createOriginal,
    CloudProjectAccessItem? workspaceProject,
    Future<void> Function()? flush, void Function(String)? onProgress,
    void Function(String)? onActiveMember,
    CloudShareAudioPreparation? prepareAudio,
  }) async {
    final releaseSource = await CloudProjectOperations.acquire(
      'legacy-publication', p.normalize(original.absolute.path));
    void Function()? release;
    try {
      operation.check();
      release = await CloudProjectOperations.acquire('family:${operation.accountId}', cloudProjectId);
      operation.check();
      final library = await ProjectManager.libraryDirectory();
      final root = Directory(p.join(library.path, '.cloud-publications',
          sha256.convert(utf8.encode(operation.accountId)).toString(), 'families'));
      final file = File(p.join(root.path, '${sha256.convert(utf8.encode(cloudProjectId))}.json'));
      Map<String, dynamic> intent;
      if (await file.exists()) {
        final raw = decodeProjectLibraryMetadata(await file.readAsString(), await ProjectManager.libraryDirectory());
        if (raw is! Map || raw['version'] != 1 || raw['account'] != operation.accountId ||
            raw['project'] != cloudProjectId || raw['directory'] != p.normalize(original.absolute.path) ||
            raw['members'] is! List || (raw['members'] as List).length > 128 || raw['completed'] is! List) {
          throw const CloudSharingException('INTENT_RECOVERY_REQUIRED', 'The retained family preparation needs recovery. Its files are kept.');
        }
        intent = Map<String, dynamic>.from(raw);
      } else {
        onActiveMember?.call(cloudProjectId);
        await flush?.call();
        operation.check();
        if (SharedCloudCachePaths.isManaged(original)) {
          throw const CloudSharingException('OWNER_REQUIRED', 'Only the Owner can prepare a local family.');
        }
        final projects = await ProjectManager.listProjects();
        final originals = projects.where((row) => p.equals(row.dir.absolute.path, original.absolute.path)).toList();
        if (originals.length != 1 || projectIsFrozenMix(originals.single) || originals.single.bundledDemoAssetPath != null) {
          throw const CloudSharingException('UNSUPPORTED_PROJECT', 'Open and save the family Original first.');
        }
        final source = await ProjectManager.readProjectJson(original);
        final boundCloudId = (source['cloudProjectId'] ?? source['cloud_project_id'] ?? '').toString();
        if (createOriginal && boundCloudId.isNotEmpty) {
          if (boundCloudId != cloudProjectId) {
            throw const CloudSharingException('LOCAL_WORK_CHANGED',
              'The local cloud association changed. Please reopen this project.');
          }
          createOriginal = false;
        }
        final owner = workspaceProject?.ownerUserId ?? operation.accountId;
        final workspace = (source['cloudWorkspaceId'] ?? '').toString();
        final organization = (source['cloudOrganizationId'] ?? '').toString();
        final storedGroup = '${source['cloudGroupId'] ?? ''}';
        final groupId = createOriginal || storedGroup.isEmpty ? cloudProjectId : storedGroup;
        final family = projectFamilyId(originals.single);
        final frozen = projects.where((row) => !SharedCloudCachePaths.isManaged(row.dir) &&
            projectIsFrozenMix(row) && family != null && projectFamilyId(row) == family).toList();
        if (frozen.length > 128) {
          throw const CloudSharingException('INVALID_REQUEST', 'This family exceeds the supported preparation inventory.');
        }
        final members = <Map<String, dynamic>>[];
        for (final member in frozen) {
          operation.check();
          final json = await ProjectManager.readProjectJson(member.dir);
          final associated = '${json['cloudProjectId'] ?? ''}';
          if ((json['cloudWorkspaceId'] ?? '') != workspace || (json['cloudOrganizationId'] ?? '') != organization) {
            if (associated.isNotEmpty || (json['cloudWorkspaceId'] ?? '').toString().isNotEmpty ||
                (json['cloudOrganizationId'] ?? '').toString().isNotEmpty) {
              throw const CloudSharingException('UNSUPPORTED_PROJECT', 'A saved family member has a different workspace. Its content is kept.');
            }
            if (workspace.isNotEmpty) {
              await ProjectManager.mergeCloudPublication(member.dir, (current) {
                if ((current['cloudProjectId'] ?? '').toString().isNotEmpty) throw const CloudSharingException('LOCAL_WORK_CHANGED', 'The family destination changed.');
                current['cloudWorkspaceId'] = workspace;
                current['cloudOrganizationId'] = organization;
              }, requireWrite: operation.check);
            }
          }
          final target = associated.isEmpty
              ? frozenCloudProjectId(owner, groupId, operation.accountId, member.projectId) : associated;
          if (associated.isNotEmpty && (json['cloudAccountId'] != operation.accountId ||
              json['cloudGroupId'] != groupId || json['cloudMemberKind'] != 'frozen')) {
            throw const CloudSharingException('UNSUPPORTED_PROJECT', 'A saved Frozen mix has a different cloud association. Its content is kept.');
          }
          members.add({'directory': p.normalize(member.dir.absolute.path), 'local_id': member.projectId,
              'project': target, 'base': associated.isEmpty ? 0 : json['cloudDocumentRevision']});
        }
        members.sort((a, b) => (a['project'] as String).compareTo(b['project']));
        intent = {'version': 1, 'account': operation.accountId, 'project': cloudProjectId,
            'group': groupId, 'directory': p.normalize(original.absolute.path), 'local_id': source['projectId'],
            'workspace_id': workspace, 'organization_id': organization, 'owner_id': owner,
            'create_original': createOriginal, 'members': members, 'completed': <String>[]};
        await _save(file, intent, operation);
      }
      final currentOriginal = await ProjectManager.readProjectJson(original);
      if ((currentOriginal['cloudWorkspaceId'] ?? '') != (intent['workspace_id'] ?? '') ||
          (currentOriginal['cloudOrganizationId'] ?? '') != (intent['organization_id'] ?? '') ||
          (intent['owner_id'] ?? operation.accountId) != (workspaceProject?.ownerUserId ?? operation.accountId)) {
        throw const CloudSharingException('INTENT_RECOVERY_REQUIRED', 'The family workspace changed. Saved work is kept.');
      }
      if (currentOriginal['projectId'] != intent['local_id'] ||
          intent['create_original'] is! bool || intent['group'] is! String) {
        throw const CloudSharingException('INTENT_RECOVERY_REQUIRED', 'The family binding changed. Saved work is kept.');
      }
      OwnerUploadStatus? originalReceipt;
      if (intent['receipt'] is Map<String, dynamic>) {
        final receipt = intent['receipt'] as Map<String, dynamic>;
        originalReceipt = OwnerUploadStatus.parse(receipt, accountId: operation.accountId,
            projectId: cloudProjectId, operationId: receipt['operation_id'], baseRevision: receipt['base_revision'],
            sizeBytes: receipt['size_bytes'], md5: receipt['content_md5'], name: receipt['name'], groupId: intent['group'],
            workspaceId: intent['workspace_id'] ?? '', organizationId: intent['organization_id'] ?? '',
            ownerId: intent['owner_id'],
            uploaderRole: (intent['owner_id'] ?? operation.accountId) == operation.accountId ? 'owner' : 'editor',
            creationLocalProjectId: receipt['source_mode'] == 'create_original' ? intent['local_id'] : null);
      } else {
        final result = await OwnerCloudPublication(service).publish(auth: auth, directory: original,
            cloudProjectId: cloudProjectId, operation: operation, workspaceProject: workspaceProject, createOriginal: intent['create_original'],
            // Share canonical source; prepared audio is optional.
            flush: () async {
              await flush?.call();
              operation.check();
              await prepareAudio?.call(original, operation, (value) => onProgress?.call(value));
              operation.check();
            },
            onProgress: (value) => onProgress?.call('Publishing mix 1 of ${(intent['members'] as List).length + 1}: $value'),
            onAcknowledged: (receipt) async {
              intent['receipt'] = receipt.json;
              await _save(file, intent, operation);
            },
            requiredFrozen: [for (final member in intent['members'])
              {'local_project_id': member['local_id'] as String, 'project_id': member['project'] as String}]);
        if (result == null) throw const CloudSharingException('PUBLICATION_UNCONFIRMED', 'The Original publication could not be confirmed. Retry this preparation.');
        if (!result.metadataRecovered) return result;
        originalReceipt = result.receipt;
        intent['receipt'] = originalReceipt.json;
        await _save(file, intent, operation);
      }
      final completed = List<String>.from(intent['completed']);
      for (final raw in intent['members']) {
        operation.check();
        if (raw is! Map || raw['directory'] is! String || raw['local_id'] is! String || raw['base'] is! int ||
            (raw['base'] == 0 && raw['project'] != frozenCloudProjectId(intent['owner_id'] ?? operation.accountId, intent['group'], operation.accountId, raw['local_id'])) ||
            !p.isWithin(library.absolute.path, raw['directory'])) {
          throw const CloudSharingException('INTENT_RECOVERY_REQUIRED', 'A retained family member has an invalid binding. Files are kept.');
        }
        if (completed.contains(raw['project'])) continue;
        final directory = Directory(raw['directory']);
        final json = await ProjectManager.readProjectJson(directory);
        if (json['projectId'] != raw['local_id'] || json['mixKind'] != 'frozen') {
          throw const CloudSharingException('LOCAL_WORK_CHANGED', 'A saved family member changed identity. Its content is kept.');
        }
        if (raw['base'] > 0 && (json['cloudProjectId'] != raw['project'] || json['cloudGroupId'] != intent['group'] ||
            json['cloudAccountId'] != operation.accountId || json['cloudDocumentRevision'] != raw['base'])) {
          throw const CloudSharingException('LOCAL_WORK_CHANGED', 'A family member advanced its working base during preparation. Its work is kept.');
        }
        final memberNumber = completed.length + 2;
        final memberTotal = (intent['members'] as List).length + 1;
        onProgress?.call('Publishing mix $memberNumber of $memberTotal…');
        onActiveMember?.call(raw['project']);
        final result = await OwnerCloudPublication(service).publish(auth: auth, directory: directory,
            cloudProjectId: raw['project'], operation: operation,
            workspaceProject: workspaceProject == null ? null : CloudProjectAccessItem.fromJson({
              'project_id': raw['project'], 'user_id': intent['owner_id'],
              'workspace_id': intent['workspace_id'], 'organization_id': intent['organization_id'],
              'can_manage_access': true, 'can_write': true, 'status': 'active',
              'document_revision': raw['base'],
            }),
            flush: () async {
              await prepareAudio?.call(directory, operation, (value) => onProgress?.call(value));
              operation.check();
            },
            createMember: raw['base'] == 0 ? CloudMemberCreation(source: originalReceipt.project!, localProjectId: raw['local_id']) : null,
            onProgress: (value) => onProgress?.call('Publishing mix $memberNumber of $memberTotal: $value'),
            onAcknowledged: (receipt) async {
              if (!completed.contains(raw['project'])) completed.add(raw['project']);
              intent['completed'] = completed;
              await _save(file, intent, operation);
            });
        if (result == null || !result.metadataRecovered) {
          throw const CloudSharingException('FAMILY_PREPARATION_PENDING', 'Published members are kept. A Frozen mix still needs publication or local acknowledgement; retry preparation.');
        }
        if (!completed.contains(raw['project'])) completed.add(raw['project']);
        intent['completed'] = completed;
        await _save(file, intent, operation);
      }
      operation.check();
      try { await file.delete(); } on FileSystemException { /* all publications and acknowledgements are established */ }
      final latest = await ProjectManager.readProjectJson(original);
      final dirty = latest['cloudChangeFingerprint'] != ProjectCompatibilityService.cloudChangeFingerprint(latest) ||
          latest['cloudPublishedName'] != latest['name'] ||
          latest['cloudPublishedAssetsFingerprint'] != await cloudProjectAssetsFingerprint(original, includeCompatibility: true);
      var pluginPlaybackLimitations = await _needsPluginAudio(original, latest);
      for (final member in intent['members']) {
        final directory = Directory(member['directory']);
        pluginPlaybackLimitations = await _needsPluginAudio(directory) || pluginPlaybackLimitations;
      }
      operation.check();
      return OwnerPublicationResult(originalReceipt, hasLocalChanges: dirty, metadataRecovered: true,
        hasPluginPlaybackLimitations: pluginPlaybackLimitations);
    } finally {
      release?.call();
      releaseSource();
    }
  }

  static Future<bool> _needsPluginAudio(Directory directory, [Map<String, dynamic>? source]) async {
    try {
      return ProjectCompatibilityService.inspect(source ?? await ProjectManager.readProjectJson(directory)).needsPluginAudio &&
          !await ProjectCompatibilityService.isCurrent(directory);
    } catch (_) {
      // Optional playback guidance cannot turn a committed save into failure.
      return true;
    }
  }

  static Future<void> _save(File file, Map<String, dynamic> intent, CloudDownloadOperation operation) async {
    try {
      await ProjectFileOperations.exclusive(file.parent, () async {
        operation.check();
        await file.parent.create(recursive: true);
        final next = File('${file.path}.next');
        await next.writeAsString(jsonEncode(intent), flush: true);
        operation.check();
        await next.rename(file.path);
      });
    } on FileSystemException {
      operation.check();
      // This write also records completed members. Never imply that an upload
      // failed or discard a winning receipt when local bookkeeping fails.
      throw const CloudSharingException('LOCAL_PREPARATION_UNAVAILABLE',
        'Sharing preparation could not be recorded on this device. Check available storage, then retry. Your local work and any completed publications are kept.');
    }
  }
}
