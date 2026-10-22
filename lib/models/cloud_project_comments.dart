import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:uuid/uuid.dart';

String cloudCommentDocumentId(String canonicalProjectId) => const Uuid().v5(
  Namespace.url.value,
  'mixroom:project-comments:v1:$canonicalProjectId',
);

/// Opening hints identify the request, not ownership or cloud permission.
/// Shared recipients also require the existing verified editor opening context.
class CloudProjectCommentsTarget {
  CloudProjectCommentsTarget.fromProject(
    Map<String, dynamic> project, {
    required String accountId,
    DawProjectAccessContext? access,
  }) : projectId = _id(
         project['cloudProjectId'] ?? project['cloud_project_id'],
       ),
       groupId = (project['cloudGroupId'] ?? '').toString(),
       workspaceId =
           (project['cloudWorkspaceId'] ?? project['cloud_workspace_id'] ?? '')
               .toString(),
       organizationId =
           (project['cloudOrganizationId'] ??
                   project['cloud_organization_id'] ??
                   '')
               .toString(),
       ownerId = access?.ownerId {
    final storedAccount = (project['cloudAccountId'] ?? '').toString();
    if (accountId.isEmpty ||
        storedAccount.isNotEmpty && storedAccount != accountId ||
        access != null &&
            (access.accountId != accountId ||
                access.projectId != projectId ||
                access.groupId != groupId)) {
      throw const FormatException(
        'Comment project opening does not match this account.',
      );
    }
  }

  final String projectId, groupId, workspaceId, organizationId;
  final String? ownerId;

  void validate(CloudProjectCommentsBinding binding, String accountId) {
    if (binding.accountId != accountId ||
        binding.projectId != projectId ||
        groupId.isNotEmpty && binding.groupId != groupId ||
        ownerId != null && binding.ownerId != ownerId ||
        workspaceId.isNotEmpty && binding.workspaceId != workspaceId ||
        organizationId.isNotEmpty && binding.organizationId != organizationId ||
        (binding.scope == 'workspace') != workspaceId.isNotEmpty ||
        binding.scope != 'workspace' &&
            binding.ownerId != accountId &&
            ownerId == null ||
        groupId.isEmpty && binding.canonicalProjectId != projectId) {
      throw const FormatException(
        'The authorized discussion does not match this project.',
      );
    }
  }
}

/// Derived from a current authenticated comments response. Retained copies only
/// locate an account's cached data and never authorize an operation.
class CloudProjectCommentsBinding {
  CloudProjectCommentsBinding.fromJson(Map<String, dynamic> json)
    : accountId = _id(json['account_user_id']),
      projectId = _id(json['project_id']),
      canonicalProjectId = _id(json['canonical_project_id']),
      scope = _id(json['scope']),
      ownerId = json['owner_user_id'] == null
          ? null
          : _id(json['owner_user_id']),
      groupId = json['group_id'] == null ? null : _id(json['group_id']),
      workspaceId = json['workspace_id'] == null
          ? null
          : _id(json['workspace_id']),
      organizationId = json['organization_id'] == null
          ? null
          : _id(json['organization_id']) {
    if (!{'personal', 'shared', 'workspace'}.contains(scope) ||
        (scope == 'workspace'
            ? ownerId != null ||
                  groupId != null ||
                  workspaceId == null ||
                  organizationId == null ||
                  canonicalProjectId != projectId
            : ownerId == null ||
                  workspaceId != null ||
                  organizationId != null ||
                  (scope == 'shared') != (groupId != null) ||
                  scope == 'personal' && canonicalProjectId != projectId)) {
      throw const FormatException('Invalid comment project binding.');
    }
  }

  final String accountId, projectId, canonicalProjectId, scope;
  final String? ownerId, groupId, workspaceId, organizationId;
  String get documentId => cloudCommentDocumentId(canonicalProjectId);
  Map<String, Object?> get canonicalIdentity => {
    'canonical_project_id': canonicalProjectId,
    if (ownerId != null) 'owner_user_id': ownerId,
    if (workspaceId != null) 'workspace_id': workspaceId,
    if (organizationId != null) 'organization_id': organizationId,
  };
  Map<String, Object?> toJson() => {
    'account_user_id': accountId,
    'project_id': projectId,
    'canonical_project_id': canonicalProjectId,
    'scope': scope,
    if (ownerId != null) 'owner_user_id': ownerId,
    if (groupId != null) 'group_id': groupId,
    if (workspaceId != null) 'workspace_id': workspaceId,
    if (organizationId != null) 'organization_id': organizationId,
  };
}

class CloudProjectCommentsSnapshot {
  const CloudProjectCommentsSnapshot(
    this.binding,
    this.document,
    this.revision, {
    this.canPost = false,
    this.canReply = false,
    this.canResolve = false,
    this.canEdit = false,
    this.canMoveThread = false,
    this.canDelete = false,
    this.canModerate = false,
    this.canDeleteThread = false,
    this.canImport = false,
    this.authorProfiles = const {},
  });
  final CloudProjectCommentsBinding binding;
  final ProjectCommentsDocument document;
  final int revision;
  final bool canPost, canReply, canResolve, canEdit, canDelete, canImport;
  final bool canModerate, canDeleteThread, canMoveThread;

  /// Current presentation only. Not part of the portable discussion or grants.
  final Map<String, Map<String, Object?>> authorProfiles;
}

String _id(Object? value) {
  if (value is! String ||
      value.isEmpty ||
      value != value.trim() ||
      value.length > 256 ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
    throw const FormatException('Invalid comment project identifier.');
  }
  return value;
}
