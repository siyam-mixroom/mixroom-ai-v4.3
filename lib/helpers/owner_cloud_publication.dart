import 'package:mixroom/helpers/cloud_project_asset_index.dart';
import 'package:mixroom/helpers/cloud_project_asset_fingerprint.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:mixroom/helpers/project_library_paths.dart';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_operations.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/project_bundle_limits.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/project_comments_publication_handoff.dart';
import 'package:mixroom/helpers/project_comments_portability.dart';
import 'package:mixroom/helpers/project_comments_service.dart';
import 'package:mixroom/helpers/project_recent_history.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';
import 'package:mixroom/helpers/shared_cloud_cache_store.dart';
import 'package:mixroom/helpers/shared_cloud_draft_recovery.dart';
import 'package:mixroom/models/cloud_owner_upload.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/models/models.dart';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

/// A new Frozen destination. Current authority is refreshed from [source]
/// before initialization; this descriptor alone grants no publication access.
class CloudMemberCreation {
  const CloudMemberCreation({required this.source, required this.localProjectId});
  final CloudProjectAccessItem source;
  final String localProjectId;
  String projectId(String account) => frozenCloudProjectId(source.ownerUserId,
      source.groupId, account, localProjectId);
}

class OwnerPublicationResult {
  const OwnerPublicationResult(
    this.receipt, {
    required this.hasLocalChanges,
    required this.metadataRecovered,
    this.cacheRecord,
    this.knownCloudRevision,
    this.hasPluginPlaybackLimitations = false,
  });
  final OwnerUploadStatus receipt;
  final bool hasLocalChanges, metadataRecovered;
  final SharedCloudCacheRecord? cacheRecord;
  final int? knownCloudRevision;
  final bool hasPluginPlaybackLimitations;
}

/// Durable, account-bound owner saves. The journal is an intent and receipt,
/// never an authorization source. All publication is still checked by backend.
class OwnerCloudPublication {
  OwnerCloudPublication(this.service, {this.commentsService});
  final CloudProjectService service;
  final ProjectCommentsService? commentsService;
  static Future<Directory> _root(String account, String project) async =>
      Directory(
        p.join(
          (await ProjectManager.libraryDirectory()).path,
          '.cloud-publications',
          sha256.convert(utf8.encode(account)).toString(),
          sha256.convert(utf8.encode(project)).toString(),
        ),
      );
  static Future<bool> hasIntent(String account, String project) async =>
      (await _file(account, project)).exists();

  /// A verified replacement may advance the working base after initialization
  /// was rejected. Keep that old snapshot, but do not retry its obsolete base.
  /// A recorded receipt or any server session still takes the recovery path.
  Future<bool> _retireUninitializedReplacementIntent(
    Map<String, dynamic> intent,
    Directory directory,
    File journal,
    CloudDownloadOperation operation,
    SharedCloudCacheRecord? editor,
  ) async {
    Future<bool> hasNewerBinding() => ProjectFileOperations.exclusive(directory, () async {
      operation.check();
      final source = await ProjectManager.readProjectJson(directory);
      _validateSource(source, directory, intent['project_id'], operation,
          editor: editor);
      return source['projectId'] == intent['local_project_id'] &&
          source['cloudAccountId'] == operation.accountId &&
          (intent['group_id'] == '' || source['cloudGroupId'] == intent['group_id']) &&
          source['cloudDocumentRevision'] is int &&
          source['cloudDocumentRevision'] > intent['base_revision'];
    });
    if (!await hasNewerBinding()) return false;
    try {
      await service.ownerUploadRequest(
        operation: operation,
        projectId: intent['project_id'],
        operationId: intent['operation_id'],
        action: 'status',
        editor: editor != null,
      );
      return false;
    } on CloudSharingException catch (error) {
      if (error.code != 'SESSION_NOT_FOUND') rethrow;
    }
    // Recheck after the request. Never adopt a cloud listing's revision or
    // retire an initialized/uncertain operation merely because a request failed.
    if (!await hasNewerBinding()) return false;
    final retained = File(p.join(journal.parent.path, intent['operation_id'],
        'superseded-intent.json'));
    operation.check();
    if (await retained.exists()) {
      throw const CloudSharingException('INTENT_RECOVERY_REQUIRED',
          'The saved upload intent needs recovery. Local files are kept.');
    }
    operation.check();
    await journal.rename(retained.path);
    return true;
  }

  /// A directory move must not invalidate a prepared publication's binding.
  static Future<Directory> renameOwnerProject({
    required AuthService auth,
    required Directory directory,
    required String name,
    required String projectId,
    void Function()? requireWrite,
    Future<bool> Function(String proposedName)? onNameConflict,
  }) async {
    final accountId = auth.signedInUser?.userId;
    final generation = auth.sessionGeneration;
    void check() {
      if (auth.signedInUser?.userId != accountId || auth.sessionGeneration != generation) {
        throw const CloudDownloadException('CANCELLED', 'Cloud opening was cancelled. Please try again.');
      }
    }
    void Function()? release, releaseBinding, releaseLegacy;
    try {
      await ProjectFileOperations.waitForBackgroundSave(directory);
      check();
      // Same order as editor/Exit/library legacy publication. An unlinked
      // first upload may establish its cloud identity while this rename waits.
      releaseLegacy = await CloudProjectOperations.acquire(
        'legacy-publication', p.normalize(directory.absolute.path));
      check();
      final source = await ProjectManager.readProjectJson(directory);
      final cloudId = (source['cloudProjectId'] ?? source['cloud_project_id'] ?? '').toString();
      final localId = (source['projectId'] ?? source['project_id'] ?? '').toString();
      Object? ownerOf(Map<String, dynamic> document) =>
          document['libraryAccountId'] ?? document['cloudAccountId'] ?? document['cloud_account_id'];
      if (localId.isEmpty || projectId.isNotEmpty && projectId != cloudId ||
          cloudId.isNotEmpty && (accountId == null || accountId.isEmpty) ||
          (ProjectManager.accountLibraryEnabled || ownerOf(source) != null) && ownerOf(source) != accountId) {
        throw const CloudSharingException('LOCAL_WORK_CHANGED',
          'The local cloud association changed. Please reopen this project.');
      }
      release = await CloudProjectOperations.acquire((accountId ?? ''), cloudId.isEmpty ? localId : cloudId);
      releaseBinding = await CloudProjectOperations.acquire(
        'local-publication', p.normalize(directory.absolute.path));
      check();
      final latest = await ProjectManager.readProjectJson(directory);
      if ((latest['projectId'] ?? latest['project_id']) != localId ||
          (latest['cloudProjectId'] ?? latest['cloud_project_id'] ?? '') != cloudId ||
          ownerOf(latest) != ownerOf(source)) {
        throw const CloudSharingException('LOCAL_WORK_CHANGED',
          'The local cloud association changed. Please reopen this project.');
      }
      if (cloudId.isNotEmpty && await hasAnyIntent(cloudId) || await hasCreationIntentFor(directory)) {
        throw const CloudSharingException('INTENT_RECOVERY_REQUIRED',
          'Finish or recover the cloud save before renaming this project. Your work is kept.');
      }
      return await ProjectManager.renameProject(directory, name, requireWrite: () {
        check(); requireWrite?.call();
      }, onNameConflict: onNameConflict);
    } finally { releaseBinding?.call(); release?.call(); releaseLegacy?.call(); }
  }

  static Future<void> _recoverMovedBinding(Map<String, dynamic> intent,
      Directory directory, File journal, CloudDownloadOperation operation) async {
    final previous = intent['directory'];
    if (previous is! String || previous == p.normalize(directory.absolute.path) ||
        await Directory(previous).exists()) {
      return;
    }
    // This is recovery of the same intent, not permission to adopt another
    // local project. Ambiguous identities always keep the journal untouched.
    final matches = (await ProjectManager.listProjects()).where((project) =>
      project.projectId == intent['local_project_id'] &&
      project.cloudProjectId == intent['project_id'] &&
      project.cloudAccountId == operation.accountId &&
      (intent['group_id'] == '' || project.cloudGroupId == intent['group_id']) &&
      (project.cloudDocumentRevision == intent['base_revision'] ||
        (intent['receipt'] is Map && project.cloudDocumentRevision ==
          (intent['receipt']['publication'] as Map?)?['revision']))).toList();
    if (matches.length != 1 ||
        !p.equals(matches.single.dir.absolute.path, directory.absolute.path) ||
        SharedCloudCachePaths.isManaged(directory)) {
      return;
    }
    final repaired = {...intent, 'directory': p.normalize(directory.absolute.path)};
    _validateIntent(repaired, operation, directory, '${intent['project_id']}', journal.parent);
    await _save(journal, repaired, operation);
    intent['directory'] = repaired['directory'];
  }

  /// A retained intent protects its source even after an account switch. Its
  /// presence only blocks legacy writes; it never authorizes publication.
  static Future<bool> hasAnyIntent(String project) async {
    final root = Directory(
      p.join(
        (await ProjectManager.libraryDirectory()).path,
        '.cloud-publications',
      ),
    );
    if (!await root.exists()) {
      return false;
    }
    final projectKey = sha256.convert(utf8.encode(project)).toString();
    await for (final account in root.list(followLinks: false)) {
      if (account is Directory &&
          await File(p.join(account.path, projectKey, 'intent.json'))
              .exists()) {
        return true;
      }
    }
    return false;
  }

  /// Before cloud association exists, protect the physical local binding even
  /// across accounts (whose deterministic cloud IDs differ).
  static Future<bool> hasCreationIntentFor(
    Directory directory, {
    String? otherThanAccount,
    bool requireKnownAccount = false,
  }) async {
    final root = Directory(
      p.join(
        (await ProjectManager.libraryDirectory()).path,
        '.cloud-publications',
      ),
    );
    if (!root.existsSync()) return false;
    await for (final entry in root.list(recursive: true, followLinks: false)) {
      if (entry is! File || (p.basename(entry.path) != 'intent.json' && p.basename(entry.parent.path) != 'families')) continue;
      try {
        final data = decodeProjectLibraryMetadata(await entry.readAsString(), await ProjectManager.libraryDirectory());
        if (data is Map && data['version'] == 1 && data['members'] is List &&
            (otherThanAccount == null || data['account'] != otherThanAccount) &&
            (!requireKnownAccount || data['account'] is String && (data['account'] as String).trim().isNotEmpty) &&
            (data['directory'] == p.normalize(directory.absolute.path) ||
                (data['members'] as List).whereType<Map>().any((member) => member['directory'] == p.normalize(directory.absolute.path)))) {
          return true;
        }
        if (data is Map &&
            {'create_original', 'create_member'}.contains(data['source_mode']) &&
            data['directory'] == p.normalize(directory.absolute.path) &&
            (!requireKnownAccount || data['account_id'] is String && (data['account_id'] as String).trim().isNotEmpty) &&
            (otherThanAccount == null ||
                data['account_id'] != otherThanAccount)) {
          return true;
        }
      } on FormatException {
        // A malformed journal cannot authorize anything. Its own publication
        // path reports recovery required without discarding the evidence.
      }
    }
    return false;
  }

  static Future<Directory?> creationDirectoryFor(
    String account,
    String project,
  ) async {
    final file = await _file(account, project);
    if (!file.existsSync()) return null;
    try {
      final intent = decodeProjectLibraryMetadata(await file.readAsString(), await ProjectManager.libraryDirectory());
      if (intent is! Map || intent['source_mode'] != 'create_original') {
        return null;
      }
      final directory = intent['directory'],
          localId = intent['local_project_id'];
      if (intent['version'] != 3 ||
          intent['account_id'] != account ||
          intent['project_id'] != project ||
          directory is! String ||
          localId is! String ||
          project != personalCloudProjectId(account, localId) ||
          !p.isWithin(
            (await ProjectManager.libraryDirectory()).absolute.path,
            directory,
          )) {
        throw const FormatException();
      }
      return Directory(directory);
    } catch (_) {
      throw const CloudSharingException(
        'INTENT_RECOVERY_REQUIRED',
        'The first-publication intent needs recovery. Local files are kept.',
      );
    }
  }

  static Future<bool> hasUnpublishedChanges(Directory directory, {
    Map<String, dynamic>? workingState,
  }) =>
      ProjectFileOperations.exclusive(directory, () async {
        final source = await ProjectManager.readProjectJson(directory);
        if (workingState != null && workingState['projectId'] != source['projectId']) {
          throw const CloudSharingException('LOCAL_WORK_CHANGED',
              'The open project changed. Reopen it before sharing.');
        }
        final content = workingState ?? source;
        return source['cloudChangeFingerprint'] !=
                ProjectCompatibilityService.cloudChangeFingerprint(content) ||
            source['cloudPublishedName'] != content['name'] ||
            source['cloudPublishedAssetsFingerprint'] !=
                await _assetsFingerprint(directory);
      });
  static Future<File> _file(String account, String project) async =>
      File(p.join((await _root(account, project)).path, 'intent.json'));

  Future<OwnerPublicationResult?> publish({
    required AuthService auth,
    required Directory directory,
    required String cloudProjectId,
    CloudDownloadOperation? operation,
    Future<void> Function()? flush,
    void Function(String)? onProgress,
    void Function()? onPrepared,
    bool onlyIfChanged = false,
    bool automatic = false,
    bool requireCompatibility = false,
    SharedCloudCacheRecord? editor,
    CloudProjectAccessItem? workspaceProject,
    Future<void> Function(String role)? onAccessLost,
    bool createOriginal = false,
    bool recoverOnly = false,
    CloudMemberCreation? createMember,
    List<Map<String, String>>? requiredFrozen,
    Future<void> Function(OwnerUploadStatus)? acknowledgeCreatedMember,
    Future<void> Function(OwnerUploadStatus)? onAcknowledged,
  }) async {
    final op = operation ?? CloudDownloadOperation(auth);
    final ownsOperation = operation == null;
    final release = await CloudProjectOperations.acquire(
      op.accountId,
      cloudProjectId,
    );
    final releaseBinding = await CloudProjectOperations.acquire(
      'local-publication',
      p.normalize(directory.absolute.path),
    );
    int? knownCloudRevision;
    var saving = false;
    void beginSaving() {
      if (saving) return;
      saving = true;
      ProjectManager.beginCloudProjectSync(cloudProjectId);
    }
    try {
      op.check();
      final workspaceAdmin = workspaceProject != null && workspaceProject.ownerUserId != op.accountId;
      final isEditor = workspaceAdmin || editor != null || createMember != null && createMember.source.ownerUserId != op.accountId;
      if (createMember != null && (createOriginal || editor != null ||
          createMember.projectId(op.accountId) != cloudProjectId ||
          createMember.source.groupId.isEmpty ||
          !{'original', 'frozen'}.contains(createMember.source.memberKind))) {
        throw const CloudSharingException('INVALID_REQUEST', 'Invalid shared Frozen destination.');
      }
      if (createOriginal && isEditor) {
        throw const CloudSharingException(
          'UNSUPPORTED_PROJECT',
          'Recipient caches cannot create cloud Originals.',
        );
      }
      if (await hasCreationIntentFor(
        directory,
        otherThanAccount: op.accountId,
      )) {
        throw const CloudSharingException(
          'INTENT_RECOVERY_REQUIRED',
          'Sign in to the account that started this cloud save to finish it. Your work is kept.',
        );
      }
      if (automatic && (!isEditor || !service.editorAutoPublicationEnabled)) {
        throw const CloudSharingException(
          'PUBLICATION_DISABLED',
          'Editor Auto saving is disabled. Your device draft is kept.',
        );
      }
      final store = editor != null
          ? SharedCloudCacheStore(await ProjectManager.libraryDirectory())
          : null;
      if (editor != null) {
        await store!.recover(directory, op.accountId, requireCurrent: op.check);
        editor = await store.readFor(directory, op.accountId);
        if (editor.verified.projectId != cloudProjectId) {
          throw const CloudSharingException(
            'INVALID_REQUEST',
            'This draft belongs to another cloud project.',
          );
        }
      }
      if (SharedCloudCachePaths.isManaged(directory) && !isEditor) {
        throw const CloudSharingException(
          'OWNER_REQUIRED',
          'A Viewer source cannot be published.',
        );
      }
      final journal = await _file(op.accountId, cloudProjectId);
      if (!isEditor &&
          !await journal.exists() &&
          await hasAnyIntent(cloudProjectId)) {
        final source = await ProjectManager.readProjectJson(directory);
        if ((source['cloudGroupId'] ?? '').toString().isEmpty ||
            source['cloudAccountId'] != op.accountId) {
          throw const CloudSharingException(
            'OWNER_REQUIRED',
            'Sign in to the account that started this cloud save to recover it. Your local work is kept.',
          );
        }
        // A grouped Owner copy and another account's Editor draft have separate
        // journals. Its association still must pass the normal Owner boundary.
        _validateSource(source, directory, cloudProjectId, op);
      }
      final root = journal.parent;
      Map<String, dynamic>? intent;
      if (await journal.exists()) {
        beginSaving();
        try {
          intent = Map<String, dynamic>.from(
            decodeProjectLibraryMetadata(await journal.readAsString(), await ProjectManager.libraryDirectory()) as Map,
          );
        } catch (_) {
          throw const CloudSharingException(
            'INTENT_RECOVERY_REQUIRED',
            'The saved upload intent needs recovery. Local files are kept.',
          );
        }
        if (!automatic && editor == null && createMember == null &&
            intent['account_id'] == op.accountId && intent['project_id'] == cloudProjectId) {
          await _recoverMovedBinding(intent, directory, journal, op);
        }
        _validateIntent(
          intent,
          op,
          directory,
          cloudProjectId,
          root,
          editor: editor,
          workspaceProject: workspaceProject,
          memberCreation: createMember,
        );
        if (intent['assets_fingerprint_scope'] == null) {
          final snapshot = Directory(p.join(root.path, '${intent['operation_id']}', 'snapshot'));
          if (await File(p.join(snapshot.path, 'project.json')).exists() &&
              await cloudProjectAssetsFingerprint(snapshot) == intent['assets_fingerprint'] &&
              ProjectCompatibilityService.cloudChangeFingerprint(
                await ProjectManager.readProjectJson(snapshot)) == intent['fingerprint'] &&
              (await ProjectManager.readProjectJson(snapshot))['name'] == intent['name']) {
            // Retained immutable snapshot establishes the old hash's meaning;
            // changing local bookkeeping never changes initialized bytes.
            intent['assets_fingerprint'] = await _assetsFingerprint(snapshot);
            intent['assets_fingerprint_scope'] = 'all_assets_v1';
            await _save(journal, intent, op);
          }
        }
        if (workspaceProject == null && createMember == null && !recoverOnly &&
            !intent.containsKey('source_mode') && !intent.containsKey('receipt') &&
            await _retireUninitializedReplacementIntent(
                intent, directory, journal, op, editor)) {
          intent = null;
        }
      }
      if (intent == null) {
        if (recoverOnly) {
          throw const CloudSharingException(
            'INTENT_RECOVERY_REQUIRED',
            'The saved publication intent is unavailable. Local files are kept.',
          );
        }
        if (!(isEditor
            ? service.editorPublicationEnabled
            : service.ownerUploadsEnabled)) {
          throw const CloudSharingException(
            'PUBLICATION_DISABLED',
            'Cloud publication is disabled. Your work is kept.',
          );
        }
        if (editor != null && createMember == null) {
          editor = await _refreshEditorAccess(
            editor,
            op,
            store!,
            onAccessLost,
            requireEdit: true,
            onRevision: (revision) => knownCloudRevision = revision,
          );
        }
        if (createMember != null) {
          final access = await service.authorizeDownload(project: createMember.source, operation: op);
          if (access.effectiveOwnerId != createMember.source.ownerUserId ||
              access.groupId != createMember.source.groupId ||
              access.projectId != createMember.source.projectId ||
              access.role != (isEditor ? 'editor' : 'owner')) {
            throw const CloudSharingException('ACCESS_DENIED', 'Current Edit access is required to create a shared Frozen mix.');
          }
        }
        await flush?.call();
        op.check();
        onProgress?.call('Preparing a verified snapshot…');
        intent = await _prepare(
          directory,
          cloudProjectId,
          op,
          root,
          onlyIfChanged: onlyIfChanged,
          onSaving: beginSaving,
          requireCompatibility: requireCompatibility,
          editor: editor,
          workspaceProject: workspaceProject,
          creation: createOriginal,
          memberCreation: createMember,
          onProgress: onProgress,
        );
        if (intent == null) {
          return null;
        }
        if (requiredFrozen != null) intent['required_frozen'] = requiredFrozen;
        await _save(journal, intent, op);
      }
      final scopedSource = await ProjectManager.readProjectJson(directory);
      op.check();
      if ((scopedSource['cloudWorkspaceId'] ?? scopedSource['cloud_workspace_id'] ?? '') != (intent['workspace_id'] ?? '') ||
          (scopedSource['cloudOrganizationId'] ?? scopedSource['cloud_organization_id'] ?? '') != (intent['organization_id'] ?? '')) {
        throw const CloudSharingException('INTENT_RECOVERY_REQUIRED', 'The project workspace changed. Saved work is kept.');
      }
      final creation = intent['source_mode'] == 'create_original';
      final memberCreation = intent['source_mode'] == 'create_member';
      onPrepared?.call();
      OwnerUploadStatus parse(Map<String, dynamic> data) =>
          OwnerUploadStatus.parse(
            data,
            accountId: op.accountId,
            projectId: cloudProjectId,
            operationId: intent!['operation_id'],
            baseRevision: intent['base_revision'],
            sizeBytes: intent['size_bytes'],
            md5: intent['content_md5'],
            name: intent['name'],
            groupId: intent['group_id'],
            workspaceId: intent['workspace_id'] ?? '',
            organizationId: intent['organization_id'] ?? '',
            ownerId: isEditor ? intent['owner_id'] : null,
            uploaderRole: isEditor ? 'editor' : 'owner',
            memberKind: intent['member_kind'] ?? editor?.verified.memberKind ?? 'original',
            creationMemberSourceProjectId: memberCreation ? intent['source_project_id'] : null,
            creationLocalProjectId: creation || memberCreation
                ? intent['local_project_id']
                : null,
          );
      final bundle = File(intent['bundle']);
      OwnerUploadStatus? status;
      // Older journals omitted Frozen identity fields. Repair their receipt
      // from this operation's status, never by starting another publication.
      final hasRecordedReceipt = intent.containsKey('receipt');
      if (hasRecordedReceipt) {
        try {
          status = parse(Map<String, dynamic>.from(intent['receipt'] as Map));
          if (!status.completed) status = null;
        } on CloudSharingException catch (error) {
          if (error.code != 'INVALID_RESPONSE') rethrow;
        } on TypeError catch (_) {
          // Invalid retained representation still protects the committed intent.
        }
      }
      if (status == null) {
        onProgress?.call('Checking cloud save…');
        try {
          status = parse(
            await service.ownerUploadRequest(
              operation: op,
              projectId: cloudProjectId,
              operationId: intent['operation_id'],
              action: 'status',
              editor: isEditor,
            ),
          );
        } on CloudSharingException catch (e) {
          if (e.code != 'SESSION_NOT_FOUND') {
            rethrow;
          }
        }
      }
      if (hasRecordedReceipt && status?.completed != true) {
        throw const CloudSharingException(
          'PUBLICATION_ACKNOWLEDGEMENT_PENDING',
          'The recorded publication needs authoritative recovery. Your receipt, bundle and local work are kept. Retry to check the same operation.',
        );
      }
      if (status?.closed == true) {
        // A definitively closed intent cannot publish. Preserve the local base
        // and allow an explicit retry to capture a new snapshot next time.
        if (!automatic && !recoverOnly) await _cleanup(journal, intent, op);
        throw CloudSharingException(
          'SESSION_CLOSED',
          'The upload ${status!.status}. Your local work is kept. Retry to start a fresh save.',
        );
      }
      if (status?.completed != true) {
        op.check();
        if (recoverOnly) {
          throw const CloudSharingException(
            'PUBLICATION_IN_PROGRESS',
            'Finish Prepare for sharing or Retry before opening the cloud publication. Your local work is available on this device.',
          );
        }
        if (!(isEditor
            ? service.editorPublicationEnabled
            : service.ownerUploadsEnabled)) {
          throw const CloudSharingException(
            'PUBLICATION_DISABLED',
            'Cloud saving is disabled. Your device draft and upload intent are kept.',
          );
        }
        if (editor != null && !memberCreation) {
          editor = await _refreshEditorAccess(
            editor,
            op,
            store!,
            onAccessLost,
            requireEdit: true,
          );
        } else if (memberCreation) {
          final access = await service.authorizeDownload(project: createMember!.source, operation: op);
          if (access.effectiveOwnerId != createMember.source.ownerUserId ||
              access.groupId != createMember.source.groupId ||
              access.projectId != createMember.source.projectId ||
              access.role != (isEditor ? 'editor' : 'owner')) {
            throw const CloudSharingException('ACCESS_DENIED', 'Current Edit access is required to create a shared Frozen mix.');
          }
        }
        if (!await bundle.exists() ||
            await bundle.length() != intent['size_bytes'] ||
            base64Encode((await md5.bind(bundle.openRead()).first).bytes) !=
                intent['content_md5']) {
          throw const CloudSharingException(
            'INTENT_RECOVERY_REQUIRED',
            'The saved upload bundle is unavailable or changed. Local work is kept.',
          );
        }
        if (requireCompatibility) {
          // A retry keeps immutable upload bytes. A source-only intent from
          // an older save must not bypass the portable-sharing requirement.
          // Completed receipts above still recover without another upload.
          final snapshot = Directory(p.join(root.path, '${intent['operation_id']}', 'snapshot'));
          final source = await ProjectManager.readProjectJson(snapshot);
          if (ProjectCompatibilityService.inspect(source).needsPluginAudio &&
              !await ProjectCompatibilityService.isCurrent(snapshot)) {
            if (status != null) {
              final aborted = parse(await service.ownerUploadRequest(
                operation: op, projectId: cloudProjectId,
                operationId: intent['operation_id'], action: 'abort', editor: isEditor));
              if (aborted.completed) {
                // Completion may win the conditional abort. Recover that exact
                // receipt on retry rather than discarding or replacing it.
                intent['receipt'] = aborted.json;
                await _save(journal, intent, op);
                throw const CloudSharingException('PUBLICATION_ACKNOWLEDGEMENT_PENDING',
                  'The recorded publication needs authoritative recovery. Your receipt, bundle and local work are kept. Retry to check the same operation.');
              }
              if (!aborted.closed) {
                throw const CloudSharingException('INTENT_RECOVERY_REQUIRED',
                  'The saved upload intent needs recovery. Local files are kept.');
              }
            }
            // Status was authoritatively absent or the conditional abort
            // closed it. Retire obsolete immutable bytes so the next explicit
            // Retry runs flush/audio preparation and creates a fresh snapshot.
            await _cleanup(journal, intent, op);
            throw const CloudSharingException('COMPATIBILITY_REQUIRED',
              'Current compatible audio is required. Open this project with its plugins and prepare it first.');
          }
        }
        onProgress?.call('Reserving cloud storage…');
        status = parse(
          await service.ownerUploadRequest(
            operation: op,
            projectId: cloudProjectId,
            operationId: intent['operation_id'],
            action: 'initialize',
            editor: isEditor,
            payload: {
              for (final key in [
                'operation_id',
                'name',
                'size_bytes',
                'content_md5',
              ])
                key: intent[key],
              'expected_revision': intent['base_revision'],
              if (intent['workspace_id'] != null) 'workspace_id': intent['workspace_id'],
              if (intent['organization_id'] != null) 'organization_id': intent['organization_id'],
              if (intent['rename_project'] == true) 'rename_project': true,
              if (creation) 'source_mode': 'create_original',
              if (creation) 'local_project_id': intent['local_project_id'],
              if (memberCreation) ...{
                'source_mode': 'create_member', 'member_kind': 'frozen',
                'local_project_id': intent['local_project_id'], 'group_id': intent['group_id'],
                'source_project_id': intent['source_project_id'],
              },
              if (intent.containsKey('required_frozen')) 'required_frozen': intent['required_frozen'],
            },
          ),
        );
        if (!status.completed) {
          intent['group_id'] = status.groupId;
          await _save(journal, intent, op);
          onProgress?.call('Uploading verified snapshot…');
          await service.putOwnerBundle(
            operation: op,
            session: status,
            bundle: bundle,
            sizeBytes: intent['size_bytes'],
          );
          onProgress?.call('Publishing cloud revision…');
          try {
            status = parse(
              await service.ownerUploadRequest(
                operation: op,
                projectId: cloudProjectId,
                operationId: intent['operation_id'],
                action: 'complete',
                editor: isEditor,
              ),
            );
          } catch (_) {
            // A new operation guard is required after a timeout. This request
            // stays uncertain; the next same-account retry checks status first.
            op.check();
            status = parse(
              await service.ownerUploadRequest(
                operation: op,
                projectId: cloudProjectId,
                operationId: intent['operation_id'],
                action: 'status',
                editor: isEditor,
              ),
            );
            if (!status.completed) {
              rethrow;
            }
          }
        }
      }
      op.check();
      if (!status!.completed) {
        throw const CloudSharingException(
          'PUBLICATION_UNCONFIRMED',
          'Retry to confirm this cloud save. Your local work is kept.',
        );
      }
      // Persist success before attempting any local acknowledgement.
      intent['receipt'] = status.json;
      await _save(journal, intent, op);
      onProgress?.call('Recording the published revision…');
      final accepted = status;
      final record = intent;
      if (memberCreation && isEditor && workspaceProject == null) {
        var candidateChanged = true;
        try {
          await ProjectFileOperations.exclusive(directory, () async {
            op.check();
            _validateSource(await ProjectManager.readProjectJson(directory), directory, cloudProjectId, op,
                memberCreation: createMember,
                workspaceProject: workspaceProject, allowAcknowledgedCreation: true);
          });
          if (acknowledgeCreatedMember == null) throw const FormatException('Missing verified cache acknowledgement');
          // Content is committed and its receipt is durable. The existing
          // verified importer acquires this same cloud-identity queue itself.
          release();
          await acknowledgeCreatedMember(accepted);
          op.check();
          candidateChanged = await ProjectFileOperations.exclusive(directory, () async {
            final current = await ProjectManager.readProjectJson(directory);
            return current['projectId'] != record['local_project_id'] ||
                current['name'] != record['name'] ||
                ProjectCompatibilityService.cloudChangeFingerprint(current) != record['fingerprint'] ||
                await _assetsFingerprint(directory) != record['assets_fingerprint'];
          });
        } catch (_) {
          op.check();
          return OwnerPublicationResult(accepted, hasLocalChanges: true, metadataRecovered: false);
        }
        try { await _cleanup(journal, intent, op); } catch (_) {}
        return OwnerPublicationResult(accepted, hasLocalChanges: candidateChanged, metadataRecovered: true);
      }
      if (editor != null) {
        // Current permission is separate from the historical winning receipt.
        // Availability failures cannot turn an established publication into a
        // failed save. Confirmed denial is retained before acknowledgement.
        // The downloader cancels its request operation on availability failure.
        // Isolate that optional refresh from the already-committed publication,
        // while still propagating caller cancellation and session invalidation.
        final refresh = CloudDownloadOperation(auth);
        unawaited(op.aborted.then((_) => refresh.cancel()));
        try {
          op.check();
          editor = await _refreshEditorAccess(
            editor,
            refresh,
            store!,
            onAccessLost,
            requireEdit: false,
            onRevision: (revision) => knownCloudRevision = revision,
          );
          op.check();
        } catch (_) {
          op.check();
        } finally {
          refresh.dispose();
        }
        try {
          final current = await store!.readFor(directory, op.accountId);
          SharedCloudCacheRecord acknowledged;
          if (current.verified.revision >= accepted.revision!) {
            if (current.verified.revision == accepted.revision &&
                current.publicationId != accepted.publicationId &&
                (current.publicationId != null ||
                    current.verified.sizeBytes != record['size_bytes'] ||
                    current.verified.contentMd5 != record['content_md5'] ||
                    current.verified.etag !=
                        accepted.json['publication']['etag'])) {
              throw const FormatException();
            }
            acknowledged = current;
          } else {
            if (current.verified.revision != record['base_revision'] ||
                current.localProjectId != record['local_project_id']) {
              throw const FormatException();
            }
            final candidate = SharedCloudCacheRecord(
              VerifiedCloudDownload(
                accountId: op.accountId,
                groupId: accepted.groupId,
                projectId: cloudProjectId,
                revision: accepted.revision!,
                sizeBytes: record['size_bytes'],
                contentMd5: record['content_md5'],
                etag: accepted.json['publication']['etag'],
                ownerId: record['owner_id'],
                workspaceId: record['workspace_id'] ?? '',
                organizationId: record['organization_id'] ?? '',
                workspaceCanWrite: current.verified.workspaceCanWrite,
                role: 'editor',
                memberKind: current.verified.memberKind,
              ),
              directory.absolute,
              current.localProjectId,
              record['fingerprint'],
              current.ownerDisplayName,
              DateTime.now().toUtc().toIso8601String(),
              accessRole: current.currentRole,
              accessVerifiedAt: current.accessVerifiedAt,
              baselineTitle: record['name'],
              assetsFingerprint: record['assets_fingerprint'],
              assetsFingerprintScope: record['assets_fingerprint_scope'],
              publicationId: accepted.publicationId,
            );
            acknowledged = await store.acknowledgePublication(
              current,
              candidate,
              requireCurrent: op.check,
            );
          }
          final changed = await acknowledged.hasLocalChanges();
          op.check();
          try {
            await _cleanup(journal, intent, op);
          } catch (_) {}
          ProjectManager.notifyProjectLibraryChanged();
          return OwnerPublicationResult(
            accepted,
            hasLocalChanges: changed,
            metadataRecovered: true,
            cacheRecord: acknowledged,
            knownCloudRevision: knownCloudRevision,
          );
        } catch (_) {
          op.check();
          return OwnerPublicationResult(
            accepted,
            hasLocalChanges: true,
            metadataRecovered: false,
            knownCloudRevision: knownCloudRevision,
          );
        }
      }
      var changed = true;
      try {
        await ProjectManager.mergeCloudPublication(directory, (current) async {
          op.check();
          _validateSource(
            current,
            directory,
            cloudProjectId,
            op,
            creation: creation,
            memberCreation: createMember,
            workspaceProject: workspaceProject,
            allowAcknowledgedCreation: true,
          );
          if (current['projectId'] != record['local_project_id']) {
            throw const FormatException();
          }
          final group = (current['cloudGroupId'] ?? '').toString();
          if (group.isNotEmpty && group != accepted.groupId) {
            throw const FormatException();
          }
          final revision =
              (creation || memberCreation) &&
                  (current['cloudProjectId'] ??
                          current['cloud_project_id'] ??
                          '')
                      .toString()
                      .isEmpty
              ? 0
              : current['cloudDocumentRevision'];
          if (revision is! int || revision < record['base_revision']) {
            throw const FormatException();
          }
          if (revision > accepted.revision!) {
            // A subsequent verified import/publication is already newer.
            changed =
                current['cloudChangeFingerprint'] !=
                    ProjectCompatibilityService.cloudChangeFingerprint(
                      current,
                    ) ||
                current['cloudPublishedName'] != current['name'] ||
                current['cloudPublishedAssetsFingerprint'] != await _assetsFingerprint(directory);
            return;
          }
          if (revision != record['base_revision'] &&
              !(revision == accepted.revision &&
                  current['cloudPublicationId'] == accepted.publicationId)) {
            throw const FormatException();
          }
          final assetsChanged =
              await _assetsFingerprint(directory) !=
              record['assets_fingerprint'];
          op.check();
          current.addAll({
            'cloudAccountId': op.accountId,
            if (accepted.project!.workspaceId.isNotEmpty) 'cloudWorkspaceId': accepted.project!.workspaceId,
            if (accepted.project!.organizationId.isNotEmpty) 'cloudOrganizationId': accepted.project!.organizationId,
            'cloudGroupId': accepted.groupId,
            'cloudMemberKind': accepted.project!.memberKind,
            'cloudProjectId': cloudProjectId,
            'cloudDocumentRevision': accepted.revision,
            'cloudPublicationId': accepted.publicationId,
            'cloudPublishedName': record['name'],
            'cloudPublishedAssetsFingerprint': record['assets_fingerprint'],
            'cloudChangeFingerprint': record['fingerprint'],
            'cloudSourceFingerprint': record['fingerprint'],
            'cloudSyncedAt': DateTime.now().toUtc().toIso8601String(),
          });
          changed =
              assetsChanged ||
              ProjectCompatibilityService.cloudChangeFingerprint(current) !=
                  record['fingerprint'] ||
              current['name'] != record['name'];
        }, requireWrite: op.check);
      } catch (_) {
        op.check();
        return OwnerPublicationResult(
          accepted,
          hasLocalChanges: true,
          metadataRecovered: false,
        );
      }
      try {
        if (memberCreation) release();
        await onAcknowledged?.call(accepted);
        op.check();
      } catch (_) {
        op.check();
        return OwnerPublicationResult(accepted, hasLocalChanges: changed, metadataRecovered: false);
      }
      // Cleanup is not a cloud-save result. Retained completed journals are
      // safely re-acknowledged when deletion fails.
      try {
        await _cleanup(journal, intent, op);
      } catch (_) {}
      if (creation || memberCreation) {
        try {
          await ProjectRecentHistory(await ProjectManager.libraryDirectory())
              .associate(
                directory: directory,
                localProjectId: record['local_project_id'],
                accountId: op.accountId,
                cloudProjectId: cloudProjectId,
                groupId: accepted.groupId,
              );
        } catch (_) {
          /* History bookkeeping cannot undo a publication. */
        }
        ProjectManager.notifyProjectLibraryChanged();
      }
      unawaited(ProjectCommentsPublicationHandoff.afterPublication(
          auth: auth, sessionGeneration: op.generation, directory: directory,
          localProjectId: record['local_project_id'], publication: accepted.project!,
          service: commentsService));
      var pluginPlaybackLimitations = false;
      try {
        final current = await ProjectManager.readProjectJson(directory);
        pluginPlaybackLimitations =
            ProjectCompatibilityService.inspect(current).needsPluginAudio &&
            !await ProjectCompatibilityService.isCurrent(directory);
      } catch (_) {
        op.check();
        pluginPlaybackLimitations = true;
      }
      return OwnerPublicationResult(
        accepted,
        hasLocalChanges: changed,
        metadataRecovered: true,
        hasPluginPlaybackLimitations: pluginPlaybackLimitations,
      );
    } on CloudSharingException catch (error) {
      if (editor != null &&
          {
            'ACCESS_CHANGED',
            'ACCESS_DENIED',
            'EDITOR_REQUIRED',
            'SESSION_CLOSED',
          }.contains(error.code)) {
        try {
          await _refreshEditorAccess(
            editor,
            op,
            SharedCloudCacheStore(await ProjectManager.libraryDirectory()),
            onAccessLost,
            requireEdit: false,
          );
        } on CloudSharingException {
          op.check();
        }
      }
      rethrow;
    } finally {
      releaseBinding();
      release();
      if (ownsOperation) op.dispose();
      if (saving) ProjectManager.endCloudProjectSync(cloudProjectId);
    }
  }

  Future<SharedCloudCacheRecord> _refreshEditorAccess(
    SharedCloudCacheRecord record,
    CloudDownloadOperation operation,
    SharedCloudCacheStore store,
    Future<void> Function(String role)? onAccessLost, {
    required bool requireEdit,
    void Function(int revision)? onRevision,
  }) async {
    operation.check();
    final current = await store.readFor(record.directory, operation.accountId);
    String role;
    int? revision;
    var groupDeleted = false;
    try {
      final verified = await service.authorizeDownload(
        project: CloudProjectAccessItem.fromJson({
          'project_id': current.verified.projectId,
          'group_id': current.verified.groupId,
          'workspace_id': current.verified.workspaceId,
          'organization_id': current.verified.organizationId,
          'user_id': current.verified.effectiveOwnerId,
          'owner_user_id': current.verified.effectiveOwnerId,
          'member_kind': current.verified.memberKind,
          'status': 'active',
          'storage_mode': 'blob_mixroom',
          'name': current.baselineTitle,
        }),
        operation: operation,
      );
      if (verified.accountId != operation.accountId ||
          verified.groupId != current.verified.groupId ||
          verified.projectId != current.verified.projectId ||
          verified.effectiveOwnerId != current.verified.effectiveOwnerId ||
          !{'editor', 'viewer'}.contains(verified.role)) {
        throw const CloudSharingException(
          'INVALID_RESPONSE',
          'Current project access could not be verified. Your draft is kept.',
        );
      }
      role = verified.role;
      revision = verified.revision;
      onRevision?.call(verified.revision);
    } on CloudDownloadException catch (error) {
      if (!error.deniesAccess) {
        throw CloudSharingException(
          error.code,
          error.message,
          retryable:
              error.retryable ||
              {
                'DOWNLOAD_DEPENDENCY_FAILURE',
                'DOWNLOAD_UNAVAILABLE',
              }.contains(error.code),
        );
      }
      role = 'none';
      groupDeleted = error.code == 'GROUP_NOT_FOUND';
    }
    operation.check();
    // Receipt recovery cannot upgrade a previously observed downgrade. A fresh
    // verified import is the established boundary for restoring Editor access.
    if (current.currentRole != 'editor' && role == 'editor') {
      role = current.currentRole;
    }
    Object? recoveryError;
    if (role != 'editor' && current.currentRole == 'editor') {
      try {
        if (onAccessLost != null) {
          await onAccessLost(role);
        } else {
          await SharedCloudDraftRecovery.preserve(
            current,
            requireCurrent: operation.check,
          );
        }
      } catch (error) {
        recoveryError = error;
      }
    }
    operation.check();
    if (groupDeleted) {
      await store.recordGroupAccessDenied(operation.accountId, current.verified.groupId,
          requireCurrent: operation.check);
    }
    await store.retainAccessCheck(
      current,
      role,
      requireCurrent: operation.check,
    );
    final retained = await store.readFor(
      current.directory,
      operation.accountId,
    );
    role = retained.currentRole;
    if (recoveryError != null) {
      throw const CloudSharingException(
        'DRAFT_RECOVERY_REQUIRED',
        'Edit access changed. Private draft recovery needs attention; the source stays protected.',
      );
    }
    if (requireEdit && role != 'editor') {
      throw const CloudSharingException(
        'ACCESS_DENIED',
        'Edit access is no longer available. Your draft is kept; save an independent copy to continue editing.',
      );
    }
    if (requireEdit && revision != current.verified.revision) {
      throw const CloudSharingException(
        'REVISION_CONFLICT',
        'A newer cloud revision is available. Your device draft and its working base are kept.',
      );
    }
    return retained;
  }

  Future<OwnerUploadStatus?> cancel({
    required AuthService auth,
    required String cloudProjectId,
    SharedCloudCacheRecord? editor,
  }) async {
    final op = CloudDownloadOperation(auth);
    final release = await CloudProjectOperations.acquire(
      op.accountId,
      cloudProjectId,
    );
    try {
      final file = await _file(op.accountId, cloudProjectId);
      if (!await file.exists()) {
        return null;
      }
      final intent = Map<String, dynamic>.from(
        decodeProjectLibraryMetadata(await file.readAsString(), await ProjectManager.libraryDirectory()) as Map,
      );
      final memberCreation = intent['source_mode'] == 'create_member';
      final capturedMember = memberCreation ? CloudMemberCreation(source: CloudProjectAccessItem.fromJson({
        'project_id': intent['source_project_id'], 'group_id': intent['group_id'], 'user_id': intent['owner_id'],
        'member_kind': 'original', 'status': 'active', 'storage_mode': 'blob_mixroom',
      }), localProjectId: intent['local_project_id']) : null;
      final isEditor = editor != null || intent['uploader_role'] == 'editor' &&
          (memberCreation || (intent['workspace_id'] ?? '').toString().isNotEmpty);
      _validateIntent(
        intent,
        op,
        Directory(intent['directory']),
        cloudProjectId,
        file.parent,
        editor: editor,
        memberCreation: capturedMember,
      );
      final raw = await service.ownerUploadRequest(
        operation: op,
        projectId: cloudProjectId,
        operationId: intent['operation_id'],
        action: 'abort',
        editor: isEditor,
      );
      final status = OwnerUploadStatus.parse(
        raw,
        accountId: op.accountId,
        projectId: cloudProjectId,
        operationId: intent['operation_id'],
        baseRevision: intent['base_revision'],
        sizeBytes: intent['size_bytes'],
        md5: intent['content_md5'],
        name: intent['name'],
        groupId: intent['group_id'],
        workspaceId: intent['workspace_id'] ?? '',
        organizationId: intent['organization_id'] ?? '',
        ownerId: isEditor ? intent['owner_id'] : null,
        uploaderRole: isEditor ? 'editor' : 'owner',
        memberKind: intent['member_kind'] ?? editor?.verified.memberKind ?? 'original',
        creationMemberSourceProjectId: memberCreation ? intent['source_project_id'] : null,
        creationLocalProjectId: intent['source_mode'] == 'create_original' || memberCreation
            ? intent['local_project_id']
            : null,
      );
      if (status.completed) {
        intent['receipt'] = status.json;
        await _save(file, intent, op);
      } else if (status.closed) {
        await _cleanup(file, intent, op);
      }
      return status;
    } finally {
      release();
      op.dispose();
    }
  }

  static void _validateSource(
    Map source,
    Directory directory,
    String project,
    CloudDownloadOperation op, {
    SharedCloudCacheRecord? editor,
    CloudProjectAccessItem? workspaceProject,
    bool creation = false,
    bool allowAcknowledgedCreation = false,
    CloudMemberCreation? memberCreation,
  }) {
    final associated =
        (source['cloudProjectId'] ?? source['cloud_project_id'] ?? '')
            .toString();
    final validCreation =
        editor == null &&
        project ==
            (memberCreation == null ? personalCloudProjectId(op.accountId, '${source['projectId']}')
                : memberCreation.projectId(op.accountId)) &&
        (memberCreation == null || source['projectId'] == memberCreation.localProjectId && source['mixKind'] == 'frozen') &&
        (associated.isEmpty
            ? (source['cloudGroupId'] ?? '').toString().isEmpty &&
                  (source['cloudAccountId'] ?? '').toString().isEmpty &&
                  source['cloudDocumentRevision'] == null
            : allowAcknowledgedCreation &&
                  associated == project &&
                  source['cloudAccountId'] == op.accountId &&
                  source['cloudDocumentRevision'] is int &&
                  source['cloudDocumentRevision'] >= 1);
    final invalidWorkspace = workspaceProject != null && (
        !workspaceProject.isWorkspaceProject || !workspaceProject.canManageAccess ||
        !(workspaceProject.canWrite || workspaceProject.discoveryRole == 'editor') ||
        workspaceProject.status != 'active' || workspaceProject.projectId != project ||
        workspaceProject.workspaceId != (source['cloudWorkspaceId'] ?? '') ||
        workspaceProject.organizationId != (source['cloudOrganizationId'] ?? ''));
    if (invalidWorkspace || (editor == null
            ? SharedCloudCachePaths.isManaged(directory)
            : !SharedCloudCachePaths.isManaged(directory) ||
                  !editor.matchesDocument(
                    Map<String, dynamic>.from(source),
                    requireFingerprint: false,
                  ) ||
                  editor.verified.accountId != op.accountId) ||
        (source['mixKind'] == 'frozen' && memberCreation == null &&
            (editor?.verified.memberKind ?? source['cloudMemberKind']) != 'frozen') ||
        (creation &&
            (source['bundledDemoAssetPath'] ?? '').toString().isNotEmpty) ||
        (source['compatibility'] is Map &&
            source['compatibility']['variant'] == 'audio') ||
        (creation || memberCreation != null ? !validCreation : associated != project) ||
        !validCloudProjectScope({
          'workspace_id': source['cloudWorkspaceId'] ?? source['cloud_workspace_id'],
          'organization_id': source['cloudOrganizationId'] ?? source['cloud_organization_id'],
        }) ||
        (editor != null && ((source['cloudWorkspaceId'] ?? '') != editor.verified.workspaceId ||
          (source['cloudOrganizationId'] ?? '') != editor.verified.organizationId)) ||
        ((source['cloudAccountId'] ?? '').toString().isNotEmpty &&
            source['cloudAccountId'] != op.accountId) ||
        source['projectId'] is! String ||
        (source['projectId'] as String).isEmpty ||
        source['name'] is! String ||
        (source['name'] as String).trim().isEmpty ||
        (source['name'] as String).trim() != source['name'] ||
        (source['name'] as String).runes.length > 512 ||
        (!creation && memberCreation == null &&
            (source['cloudDocumentRevision'] is! int ||
                source['cloudDocumentRevision'] < 1))) {
      throw const CloudSharingException(
        'UNSUPPORTED_PROJECT',
        'Open and save the exact associated cloud Original before preparing it.',
      );
    }
  }

  static void _validateIntent(
    Map<String, dynamic> intent,
    CloudDownloadOperation op,
    Directory dir,
    String project,
    Directory root, {
    SharedCloudCacheRecord? editor,
    CloudProjectAccessItem? workspaceProject,
    CloudMemberCreation? memberCreation,
  }) {
    final id = intent['operation_id'], bundle = intent['bundle'];
    final creation = intent['source_mode'] == 'create_original';
    final member = intent['source_mode'] == 'create_member';
    if ((intent.containsKey('source_mode') && !creation && !member) ||
        (member && (memberCreation == null || editor != null || intent['version'] != 4 ||
            intent['base_revision'] != 0 || intent['member_kind'] != 'frozen' ||
            intent['group_id'] != memberCreation.source.groupId || intent['owner_id'] != memberCreation.source.ownerUserId ||
            intent['source_project_id'] != memberCreation.source.projectId ||
            intent['uploader_role'] != (memberCreation.source.ownerUserId == op.accountId ? 'owner' : 'editor') ||
            intent['local_project_id'] != memberCreation.localProjectId || project != memberCreation.projectId(op.accountId))) ||
        (creation && editor != null) ||
        (!member && (editor == null
            ? (creation
                  ? intent['version'] != 3 ||
                        intent['base_revision'] != 0 ||
                        project !=
                            personalCloudProjectId(
                              op.accountId,
                              '${intent['local_project_id']}',
                            )
                  : intent['version'] != 1)
            : intent['version'] != 2 ||
                  intent['uploader_role'] != 'editor' ||
                  intent['owner_id'] != editor.verified.effectiveOwnerId ||
                  intent['group_id'] != editor.verified.groupId)) ||
        (workspaceProject != null && (workspaceProject.projectId != project ||
          !workspaceProject.isWorkspaceProject || !workspaceProject.canManageAccess ||
          workspaceProject.workspaceId != (intent['workspace_id'] ?? '') ||
          workspaceProject.organizationId != (intent['organization_id'] ?? '') ||
          (intent['uploader_role'] == 'editor' && intent['owner_id'] != workspaceProject.ownerUserId))) ||
        !validCloudProjectScope(intent) ||
        (editor != null && ((intent['workspace_id'] ?? '') != editor.verified.workspaceId ||
          (intent['organization_id'] ?? '') != editor.verified.organizationId)) ||
        intent['account_id'] != op.accountId ||
        intent['project_id'] != project ||
        intent['directory'] != p.normalize(dir.absolute.path) ||
        id is! String ||
        !RegExp(r'^[a-f0-9-]{36}$').hasMatch(id) ||
        intent['local_project_id'] is! String ||
        (editor != null &&
            intent['local_project_id'] != editor.localProjectId) ||
        intent['base_revision'] is! int ||
        intent['base_revision'] < (creation || member ? 0 : 1) ||
        intent['size_bytes'] is! int ||
        intent['size_bytes'] <= 0 ||
        intent['size_bytes'] > ProjectBundleLimits.compressedBytes ||
        intent['name'] is! String ||
        intent['fingerprint'] is! String ||
        intent['content_md5'] is! String ||
        (intent['assets_fingerprint_scope'] != null && intent['assets_fingerprint_scope'] != 'all_assets_v1') ||
        bundle is! String ||
        !p.isWithin(
          p.join(root.path, id),
          p.normalize(File(bundle).absolute.path),
        )) {
      throw const CloudSharingException(
        'INTENT_RECOVERY_REQUIRED',
        'The upload intent does not match this local project. Files are retained.',
      );
    }
  }

  static Future<Map<String, dynamic>?> _prepare(
    Directory dir,
    String project,
    CloudDownloadOperation op,
    Directory root, {
    required bool onlyIfChanged,
    required void Function() onSaving,
    required bool requireCompatibility,
    SharedCloudCacheRecord? editor,
    CloudProjectAccessItem? workspaceProject,
    bool creation = false,
    CloudMemberCreation? memberCreation,
    void Function(String)? onProgress,
  }) async {
    final id = const Uuid().v4();
    // The operation directory and server operation ID are the same UUID.
    final output = Directory(p.join(root.path, id));
    final snapshot = Directory(p.join(output.path, 'snapshot'));
    Map<String, dynamic>? source;
    String? snapshotAssets;
    Future<Map<String, dynamic>> readSource() async {
      op.check();
      if (!await File(p.join(dir.path, 'project.json')).exists()) {
        throw const CloudSharingException('LOCAL_SNAPSHOT_UNAVAILABLE',
          'The project could not be packaged. Check the project files and available device storage, then try again. Your local work is kept.');
      }
      return ProjectManager.readProjectJson(dir);
    }
    try {
      // Capture outside the file lock: an open controller may be finishing a
      // posted comment. Same-family candidates carry portable context only;
      // pre-existing local members retain their own eligible history.
      await ProjectManager.prepareFirstPublicationClipIdentities(dir, requireWrite: op.check);
      final comments = await ProjectCommentsPublicationHandoff.snapshotForPublication(
            directory: dir,
            operation: op,
            project: await ProjectFileOperations.exclusive(dir, readSource),
            context: editor?.context(op.auth),
            onUnavailable: () => onProgress?.call(
              'Comments could not be included in this bundle. The original discussion is kept.',
            ),
          );
      await ProjectFileOperations.exclusive(dir, () async {
        source = await readSource();
        comments.validateProject(source!);
        _validateSource(
          source!,
          dir,
          project,
          op,
          editor: editor,
          workspaceProject: workspaceProject,
          creation: creation,
          memberCreation: memberCreation,
        );
        if (requireCompatibility &&
            ProjectCompatibilityService.inspect(source!).needsPluginAudio &&
            !await ProjectCompatibilityService.isCurrent(dir)) {
          throw const CloudSharingException(
            'COMPATIBILITY_REQUIRED',
            'Current compatible audio is required. Open this project with its plugins and prepare it first.',
          );
        }
        final fingerprint = ProjectCompatibilityService.cloudChangeFingerprint(
          source!,
        );
        final assets = await CloudProjectAssetIndex.read(dir);
        if (onlyIfChanged &&
            (editor?.fingerprint ?? source!['cloudChangeFingerprint']) ==
                fingerprint &&
            (editor?.baselineTitle ?? source!['cloudPublishedName']) ==
                source!['name'] &&
            (editor?.assetsFingerprint ??
                    source!['cloudPublishedAssetsFingerprint']) ==
                await assets.fingerprint(useCache: true)) {
          await assets.saveBaseline(
            editor?.assetsFingerprint ??
                source!['cloudPublishedAssetsFingerprint'] as String,
          );
          return;
        }
        onSaving();
        await snapshot.create(recursive: true);
        if (assets.totalBytes > ProjectBundleLimits.extractedBytes ||
            assets.paths.length + 2 > ProjectBundleLimits.entries) {
          throw const CloudSharingException('BUNDLE_TOO_LARGE',
              'The project has too many or oversized assets.');
        }
        snapshotAssets = await assets.copyTo(snapshot, check: op.check);
        await assets.saveBaseline(snapshotAssets!);
        op.check();
        final latest = await ProjectManager.readProjectJson(dir);
        if (fingerprint !=
                ProjectCompatibilityService.cloudChangeFingerprint(latest) ||
            source!['name'] != latest['name']) {
          throw const CloudSharingException(
            'LOCAL_WORK_CHANGED',
            'Your local project changed while preparing. Retry.',
          );
        }
        final packaged = Map<String, dynamic>.from(source!);
        await copyPortableProjectComments(
          source: dir, destination: snapshot, snapshot: comments,
        );
        if (editor != null) packaged.remove('undoHistory');
        await File(p.join(snapshot.path, 'project.json'))
            .writeAsString(jsonEncode(packaged), flush: true);
        if (editor != null) {
          final projection = ProjectCompatibilityService.projectionFileFor(
            snapshot,
          );
          if (await projection.exists()) {
            final json = Map<String, dynamic>.from(
              jsonDecode(await projection.readAsString()),
            );
            json.remove('undoHistory');
            await projection.writeAsString(jsonEncode(json), flush: true);
          }
        }
      });
      if (!await snapshot.exists()) {
        return null;
      }
      op.check();
      final bundle = File(
        await ProjectBundle.exportMixroomBundle(
          projectDir: snapshot,
          audioMode: BundleAudioMode.preserveAsIs,
          requireCurrentCompatibility: requireCompatibility,
          outputDirectory: output,
        ),
      );
      op.check();
      final size = await bundle.length();
      if (size <= 0 || size > ProjectBundleLimits.compressedBytes) {
        throw const CloudSharingException(
          'BUNDLE_TOO_LARGE',
          'The project bundle is too large.',
        );
      }
      final input = InputFileStream(bundle.path);
      try {
        final archive = ZipDecoder().decodeStream(input);
        if (archive.length > ProjectBundleLimits.entries ||
            archive.fold<int>(0, (n, f) => n + f.size) >
                ProjectBundleLimits.extractedBytes) {
          throw const CloudSharingException(
            'BUNDLE_TOO_LARGE',
            'The project contains too many or oversized assets.',
          );
        }
        final shipped = archive.files
            .where((f) => f.isFile)
            .map((f) => f.name)
            .toSet();
        for (final track
            in (source!['tracks'] as List? ?? []).whereType<Map>()) {
          if (ClipKindWire.fromWire(track['clipType']?.toString()) ==
              ClipKind.midi) {
            continue;
          }
          final fileName = '${track['fileName'] ?? ''}'.trim();
          if (fileName.isNotEmpty &&
              !shipped.contains('audio/${p.basename(fileName)}')) {
            throw const CloudSharingException(
              'MISSING_PROJECT_ASSET',
              'An audio asset required by this snapshot is missing. Your local work is kept.',
            );
          }
        }
      } finally {
        input.closeSync();
      }
      final canonical = await ProjectBundle.readCanonicalProjectJsonFromBundle(
        bundle,
      );
      if (canonical == null) {
        throw const FormatException('Missing bundled source');
      }
      final digest = base64Encode(
        (await md5.bind(bundle.openRead()).first).bytes,
      );
      op.check();
      return {
        'version': memberCreation != null ? 4 : creation
            ? 3
            : editor == null
            ? 1
            : 2,
        if (creation) 'source_mode': 'create_original',
        if (memberCreation != null) ...{
          'source_mode': 'create_member', 'member_kind': 'frozen',
          'source_project_id': memberCreation.source.projectId,
          'owner_id': memberCreation.source.ownerUserId,
          'uploader_role': memberCreation.source.ownerUserId == op.accountId ? 'owner' : 'editor',
        },
        if (memberCreation == null) 'member_kind': editor?.verified.memberKind ?? source!['cloudMemberKind'] ?? 'original',
        if (editor != null) 'owner_id': editor.verified.effectiveOwnerId,
        if (editor != null) 'uploader_role': 'editor',
        if (workspaceProject != null && workspaceProject.ownerUserId != op.accountId) ...{
          'owner_id': workspaceProject.ownerUserId, 'uploader_role': 'editor',
        },
        'account_id': op.accountId,
        if ((source!['cloudWorkspaceId'] ?? source!['cloud_workspace_id'] ?? '').toString().isNotEmpty) 'workspace_id': source!['cloudWorkspaceId'] ?? source!['cloud_workspace_id'],
        if ((source!['cloudOrganizationId'] ?? source!['cloud_organization_id'] ?? '').toString().isNotEmpty) 'organization_id': source!['cloudOrganizationId'] ?? source!['cloud_organization_id'],
        'project_id': project,
        'group_id': memberCreation?.source.groupId ?? (creation ? project : source!['cloudGroupId'] ?? ''),
        'local_project_id': source!['projectId'],
        'directory': p.normalize(dir.absolute.path),
        'operation_id': id,
        'base_revision': creation || memberCreation != null ? 0 : source!['cloudDocumentRevision'],
        'fingerprint': ProjectCompatibilityService.cloudChangeFingerprint(
          canonical,
        ),
        'name': canonical['name'],
        if (editor == null && !creation && memberCreation == null &&
            source!['cloudPublishedName'] is String &&
            source!['cloudPublishedName'] != canonical['name'])
          'rename_project': true,
        'assets_fingerprint': snapshotAssets!,
        'assets_fingerprint_scope': 'all_assets_v1',
        'size_bytes': size,
        'content_md5': digest,
        'bundle': bundle.absolute.path,
      };
    } catch (error) {
      // No session has been initialized at this boundary. Cleanup failure must
      // not hide why local packaging failed or imply an uncertain cloud commit.
      try {
        if (await output.exists()) await output.delete(recursive: true);
      } catch (_) {}
      if (error is FileSystemException) {
        throw const CloudSharingException('LOCAL_SNAPSHOT_UNAVAILABLE',
          'The project could not be packaged. Check the project files and available device storage, then try again. Your local work is kept.');
      }
      if (error is FormatException || error is TypeError) {
        // Persisted containers can contain valid JSON with unsupported shapes.
        // This catch is confined to local packaging, before initialization;
        // retained receipts and network outcomes keep their recovery behavior.
        throw const CloudSharingException('INVALID_PROJECT_SNAPSHOT',
          'This project contains unsupported or damaged data. Open and save it, then try sharing again. Your local work is kept.');
      }
      rethrow;
    }
  }

  static Future<String> _assetsFingerprint(Directory directory) =>
      cloudProjectAssetsFingerprint(directory, includeCompatibility: true,
        useCache: true, recordBaseline: true);

  static Future<void> _save(
    File journal,
    Map<String, dynamic> intent,
    CloudDownloadOperation op,
  ) async {
    op.check();
    await journal.parent.create(recursive: true);
    final tmp = File('${journal.path}.tmp');
    await tmp.writeAsString(jsonEncode(intent), flush: true);
    op.check();
    await tmp.rename(journal.path);
  }

  static Future<void> _cleanup(
    File journal,
    Map<String, dynamic> intent,
    CloudDownloadOperation op,
  ) async {
    op.check();
    // Remove the immutable bundle only after its result has been acknowledged
    // or the server definitively closed it without publication.
    final output = Directory(
      p.join(journal.parent.path, intent['operation_id']),
    );
    if (await output.exists()) {
      await output.delete(recursive: true);
    }
    op.check();
    if (await journal.exists()) {
      await journal.delete();
    }
  }
}
