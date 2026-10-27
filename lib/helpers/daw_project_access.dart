import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';

const cloudProjectViewModeEnabled = bool.fromEnvironment(
  'CLOUD_PROJECT_VIEW_MODE_ENABLED',
  defaultValue: true,
);

enum DawProjectRole { owner, editor, viewer }

class ProjectAccessDenied implements Exception {
  const ProjectAccessDenied([this.message = 'This project is view only.']);
  final String message;
  @override
  String toString() => message;
}

/// Construct only from the authenticated authorization response, never from a
/// project file or listing. It contains no credentials and is not persisted.
class DawProjectAccessContext {
  DawProjectAccessContext.fromAuthorization({
    required AuthService auth,
    required Map<String, dynamic> authorization,
    required this.ownerDisplayName,
    this.cacheDirectory,
    this.localProjectId,
  }) : accountId = auth.signedInUser?.userId ?? '',
       sessionGeneration = auth.sessionGeneration,
       ownerId = _identifier(authorization['owner_user_id']),
       groupId = _identifier(authorization['group_id']),
       projectId = _identifier(authorization['project_id']),
       workspaceId = _identifier(authorization['workspace_id']),
       organizationId = _identifier(authorization['organization_id']),
       workspaceCanWrite = authorization['workspace_can_write'] != false,
       memberKind = authorization['member_kind'] is String ? authorization['member_kind'] as String : 'original',
       revision = authorization['revision'] is int
           ? authorization['revision'] as int
           : 0,
       role = switch (authorization['role']) {
         'owner' => DawProjectRole.owner,
         'editor' => DawProjectRole.editor,
         'viewer' => DawProjectRole.viewer,
         _ => throw const ProjectAccessDenied('Project access is unavailable.'),
       } {
    if (accountId.isEmpty ||
        ownerId.isEmpty ||
        groupId.isEmpty ||
        projectId.isEmpty ||
        (workspaceId.isEmpty != organizationId.isEmpty) ||
        (workspaceId.isNotEmpty && authorization['workspace_can_write'] is! bool) ||
        !{'original', 'frozen'}.contains(memberKind) ||
        revision < 1 ||
        (role == DawProjectRole.owner && ownerId != accountId) ||
        (role != DawProjectRole.owner && ownerId == accountId)) {
      throw const ProjectAccessDenied('Project access is unavailable.');
    }
  }

  final String accountId, ownerId, groupId, projectId, ownerDisplayName, memberKind;
  final String workspaceId, organizationId;
  final bool workspaceCanWrite;
  final int sessionGeneration, revision;
  final DawProjectRole role;
  final Directory? cacheDirectory;
  final String? localProjectId;

  /// Called only with the access registry's retained verified Viewer record.
  factory DawProjectAccessContext.fromRetainedViewerAccess({
    required AuthService auth,
    required String ownerId,
    required String groupId,
    required String projectId,
    required int revision,
    required String ownerDisplayName,
    required Directory directory,
    required String localProjectId,
  }) => DawProjectAccessContext.fromAuthorization(
    auth: auth,
    authorization: {
      'owner_user_id': ownerId,
      'group_id': groupId,
      'project_id': projectId,
      'revision': revision,
      'role': 'viewer',
    },
    ownerDisplayName: ownerDisplayName,
    cacheDirectory: directory,
    localProjectId: localProjectId,
  );

  factory DawProjectAccessContext.fromRetainedSharedAccess({
    required AuthService auth,
    required String ownerId,
    required String groupId,
    required String projectId,
    required int revision,
    required String ownerDisplayName,
    required Directory directory,
    required String localProjectId,
    required String role,
    String memberKind = 'original',
    String workspaceId = '',
    String organizationId = '',
    bool workspaceCanWrite = true,
  }) {
    if (!{'viewer', 'editor'}.contains(role)) throw const ProjectAccessDenied();
    return DawProjectAccessContext.fromAuthorization(
      auth: auth,
      authorization: {
        'owner_user_id': ownerId,
        'group_id': groupId,
        'project_id': projectId,
        'revision': revision,
        'role': role,
        'member_kind': memberKind,
        if (workspaceId.isNotEmpty) ...{
          'workspace_id': workspaceId,
          'organization_id': organizationId,
          'workspace_can_write': workspaceCanWrite,
        },
      },
      ownerDisplayName: ownerDisplayName,
      cacheDirectory: directory,
      localProjectId: localProjectId,
    );
  }

  static String _identifier(Object? value) =>
      value is String ? value.trim() : '';
}

/// Sharing permission is independent of plugin compatibility. The editor
/// applies its existing compatibility gate only after this policy permits an
/// edit. Disabling entry points never changes a running Viewer into an Owner.
class DawProjectAccessPolicy {
  DawProjectAccessPolicy.blocked()
    : _context = null,
      _auth = null,
      _invalidated = true;
  DawProjectAccessPolicy.local()
    : _context = null,
      _auth = null,
      _validated = true;

  DawProjectAccessPolicy.shared(
    DawProjectAccessContext? context,
    AuthService auth,
  ) : _context = context,
      _auth = auth {
    if (context == null) {
      throw const ProjectAccessDenied('Project access is required.');
    }
    auth.addListener(_checkSession);
    _checkSession();
  }

  DawProjectAccessContext? _context;
  DawProjectAccessContext? get context => _context;
  AuthService? _auth;
  bool _validated = false;
  bool _invalidated = false;
  bool _writesFrozen = false;
  bool _workspaceWritesDenied = false;
  void Function()? onInvalidated;
  bool get isShared => context != null;
  bool get isViewer => context?.role == DawProjectRole.viewer || context?.workspaceCanWrite == false || _workspaceWritesDenied;
  bool get isValid => _validated && !_invalidated;
  bool get canEdit => isValid && !isViewer && !_writesFrozen;
  bool get canWriteSource => canEdit;
  bool get canReadHistory =>
      isValid && (context == null || context!.role == DawProjectRole.owner);
  bool get canManageAccess => isValid && !isViewer && context?.role == DawProjectRole.owner;

  /// First sharing can bind an already-open local owner editor. Only a fresh
  /// authorization supplies authority; the source retains its working base.
  Future<void> bindWorkspaceOwner(DawProjectAccessContext next, AuthService auth, Directory directory) async {
    if (!isValid || context != null || _auth != null || next.role != DawProjectRole.owner || next.workspaceId.isEmpty) {
      throw const ProjectAccessDenied('Workspace ownership could not be verified.');
    }
    _context = next;
    _auth = auth;
    _validated = false;
    auth.addListener(_checkSession);
    try {
      await validateProject(directory);
    } catch (_) {
      _invalidated = true;
      rethrow;
    }
  }

  void _checkSession() {
    final current = context;
    if (current == null) return;
    if (_auth?.signedInUser?.userId != current.accountId ||
        _auth?.sessionGeneration != current.sessionGeneration) {
      if (!_invalidated) {
        _invalidated = true;
        onInvalidated?.call();
      }
    }
  }

  Future<void> validateProject(Directory directory) async {
    final current = context;
    if (current == null) return;
    _checkSession();
    if (_invalidated) {
      throw const ProjectAccessDenied('Project session changed.');
    }
    final json = await ProjectManager.readProjectJson(directory);
    _checkSession();
    if (_invalidated ||
        (SharedCloudCachePaths.isManaged(directory) &&
            !{
              DawProjectRole.viewer,
              DawProjectRole.editor,
            }.contains(current.role)) ||
        (current.cacheDirectory != null &&
            !p.equals(
              current.cacheDirectory!.absolute.path,
              directory.absolute.path,
            )) ||
        (current.localProjectId != null &&
            json['projectId'] != current.localProjectId) ||
        json['cloudAccountId'] != current.accountId ||
        json['cloudGroupId'] != current.groupId ||
        json['cloudProjectId'] != current.projectId ||
        (current.workspaceId.isNotEmpty &&
            ((json['cloudWorkspaceId'] ?? '') != current.workspaceId ||
             (json['cloudOrganizationId'] ?? '') != current.organizationId)) ||
        (json['cloudMemberKind'] ?? 'original') != current.memberKind ||
        json['cloudDocumentRevision'] != current.revision) {
      _invalidated = true;
      throw const ProjectAccessDenied(
        'Project access does not match this copy.',
      );
    }
    _validated = true;
  }

  void requireCurrentSession() {
    _checkSession();
    if (!isValid) throw const ProjectAccessDenied('Project session changed.');
  }

  void requireSourceWrite() {
    _checkSession();
    if (!canWriteSource) throw const ProjectAccessDenied();
  }

  /// Stop queued mutations before preserving work on confirmed permission loss.
  /// Session-valid inspection/copy remains available after the retained downshift.
  void freezeSourceWrites() {
    _writesFrozen = true;
  }

  /// A confirmed workspace reduction keeps the retained working base and
  /// ownership, and requires a fresh opening before editing can resume.
  void restrictWorkspaceWrites() {
    requireCurrentSession();
    if (context != null && context!.workspaceId.isEmpty) throw const ProjectAccessDenied();
    _workspaceWritesDenied = true;
    _writesFrozen = true;
  }

  /// A current permission reduction never substitutes the cloud's latest
  /// revision for the working base, nor waits for draft recovery to block edits.
  void reduceToViewer() {
    requireCurrentSession();
    final old = context;
    if (old == null || old.role == DawProjectRole.owner) {
      throw const ProjectAccessDenied();
    }
    _writesFrozen = true;
    _context = DawProjectAccessContext.fromRetainedSharedAccess(
      auth: _auth!, ownerId: old.ownerId, groupId: old.groupId,
      projectId: old.projectId, revision: old.revision,
      ownerDisplayName: old.ownerDisplayName, directory: old.cacheDirectory!,
      localProjectId: old.localProjectId!, role: 'viewer', memberKind: old.memberKind,
      workspaceId: old.workspaceId, organizationId: old.organizationId,
      workspaceCanWrite: old.workspaceCanWrite,
    );
  }

  void resumeSourceWritesAfterAcknowledgement() {
    requireCurrentSession();
    if (context?.role != DawProjectRole.editor) {
      throw const ProjectAccessDenied();
    }
    _writesFrozen = false;
  }

  /// Only the validated same-binding publication/cache path calls this. A
  /// historical receipt can advance the base, but can never upgrade permission.
  void acknowledgeRetainedContext(DawProjectAccessContext next) {
    requireCurrentSession();
    final old = context;
    if (old == null ||
        next.accountId != old.accountId ||
        next.sessionGeneration != old.sessionGeneration ||
        next.ownerId != old.ownerId ||
        next.groupId != old.groupId ||
        next.projectId != old.projectId ||
        next.workspaceId != old.workspaceId ||
        next.organizationId != old.organizationId ||
        (!old.workspaceCanWrite && next.workspaceCanWrite) ||
        next.memberKind != old.memberKind ||
        next.localProjectId != old.localProjectId ||
        next.cacheDirectory?.absolute.path !=
            old.cacheDirectory?.absolute.path ||
        next.revision < old.revision ||
        next.role == DawProjectRole.owner ||
        (old.role == DawProjectRole.viewer &&
            next.role != DawProjectRole.viewer)) {
      throw const ProjectAccessDenied(
        'Publication acknowledgement does not match this editor.',
      );
    }
    _context = next;
  }

  void dispose() {
    _auth?.removeListener(_checkSession);
    _invalidated = true;
  }
}
