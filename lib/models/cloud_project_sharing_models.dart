import 'package:mixroom/models/entitlement_models.dart';

/// Discovery and invitation receipts are not permission contexts.
class CloudSharingException implements Exception {
  const CloudSharingException(
    this.code,
    this.message, {
    this.statusCode,
    this.retryAfterSeconds,
    this.retryable = false,
  });
  final String code, message;
  final int? statusCode, retryAfterSeconds;
  final bool retryable;
  @override
  String toString() => message;
}

Never _invalid() => throw const CloudSharingException(
  'INVALID_RESPONSE',
  'Project sharing returned invalid data. Please retry.',
);

String _id(Object? value) {
  if (value is! String ||
      value.isEmpty ||
      value != value.trim() ||
      value.length > 256 ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
    _invalid();
  }
  return value;
}

Map<String, dynamic> _map(Object? value) {
  if (value is! Map<String, dynamic>) _invalid();
  return value;
}

final _publicationId = RegExp(r'^cloud_project_upload#[0-9a-f]{64}$');

String _version(Object? value) {
  if (value is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(value)) {
    _invalid();
  }
  return value;
}

class CloudEditRequest {
  const CloudEditRequest({
    required this.id,
    required this.version,
    required this.cycle,
    required this.groupId,
    required this.ownerId,
    required this.requester,
    required this.status,
    this.kind = 'edit',
    this.grantedRole,
  });
  final String id, version, cycle, groupId, ownerId, status, kind;
  final String? grantedRole;
  final CloudProjectUserSummary requester;
  bool get pending => status == 'pending';
  factory CloudEditRequest.parse(
    Map<String, dynamic> json,
    String groupId, {
    String? requesterId,
    String? ownerId,
  }) {
    final requester = _map(json['requester']);
    _id(requester['user_id']);
    if (json['request_id'] is! String ||
        !RegExp(r'^cloud_project_edit_request#[0-9a-f]{64}$')
            .hasMatch(json['request_id']) ||
        json['request_cycle_id'] is! String ||
        !RegExp(r'^cloud_project_access_operation#[0-9a-f]{64}$')
            .hasMatch(json['request_cycle_id']) ||
        json['group_id'] != groupId ||
        !{'edit', 'access'}.contains(json['kind']) ||
        (json['granted_role'] != null &&
            !{'viewer', 'editor'}.contains(json['granted_role'])) ||
        !{
          'pending',
          'approved',
          'declined',
          'fulfilled',
          'closed',
        }.contains(json['status']) ||
        requester['username'] is! String ||
        requester['display_name'] is! String ||
        requester['available'] is! bool ||
        (requesterId != null && requester['user_id'] != requesterId) ||
        (ownerId != null && json['owner_user_id'] != ownerId) ||
        json['created_at'] is! String ||
        DateTime.tryParse(json['created_at']) == null ||
        json['updated_at'] is! String ||
        DateTime.tryParse(json['updated_at']) == null) {
      _invalid();
    }
    return CloudEditRequest(
      id: json['request_id'],
      version: _version(json['request_version']),
      cycle: json['request_cycle_id'],
      groupId: groupId,
      ownerId: _id(json['owner_user_id']),
      requester: CloudProjectUserSummary.fromJson(requester),
      status: json['status'],
      kind: json['kind'],
      grantedRole: json['granted_role'],
    );
  }
}

class CloudEditRequestPage {
  const CloudEditRequestPage(this.requests, this.nextCursor);
  final List<CloudEditRequest> requests;
  final String? nextCursor;
  factory CloudEditRequestPage.parse(
    Map<String, dynamic> json,
    String account,
    String group,
  ) {
    final rows = json['requests'], cursor = json['next_cursor'];
    if (json['group_id'] != group ||
        rows is! List ||
        rows.length > 100 ||
        (cursor != null &&
            (cursor is! String ||
                cursor.isEmpty ||
                cursor.length > 8192 ||
                !RegExp(r'^[\x21-\x7e]+$').hasMatch(cursor)))) {
      _invalid();
    }
    final result = rows
        .map((r) => CloudEditRequest.parse(_map(r), group, ownerId: account))
        .toList();
    if (result.any((r) => !r.pending) ||
        result.map((r) => r.id).toSet().length != result.length) {
      _invalid();
    }
    return CloudEditRequestPage(List.unmodifiable(result), cursor as String?);
  }
}

String _emailStatus(Map<String, dynamic> json) {
  final mail = _map(json['email_event']);
  if (!{'pending', 'skipped', 'not_queued'}.contains(mail['status']) ||
      (mail['status'] == 'skipped' && mail['reason'] != 'no_verified_email')) {
    _invalid();
  }
  return mail['status'];
}

class CloudRoleChangeResult {
  const CloudRoleChangeResult(this.outcome, this.role, this.version);
  final String outcome, role, version;
  factory CloudRoleChangeResult.parse(
    Map<String, dynamic> json, {
    required String account,
    String? ownerId,
    required String group,
    required String recipient,
    required String operation,
    required String role,
  }) {
    if (json['operation_id'] != operation ||
        json['group_id'] != group ||
        json['owner_user_id'] != (ownerId ?? account) ||
        json['recipient_user_id'] != recipient ||
        json['role'] != role ||
        !{'viewer', 'editor'}.contains(json['previous_role']) ||
        !{'changed', 'already_has_role'}.contains(json['outcome']) ||
        json['access_change_id'] is! String ||
        !RegExp(r'^cloud_project_access_operation#[0-9a-f]{64}$')
            .hasMatch(json['access_change_id'])) {
      _invalid();
    }
    final email = _emailStatus(json);
    if ((json['outcome'] == 'already_has_role') != (email == 'not_queued')) {
      _invalid();
    }
    return CloudRoleChangeResult(
      json['outcome'],
      role,
      _version(json['grant_version']),
    );
  }
}

class CloudEditRequestResult {
  const CloudEditRequestResult(this.request, this.outcome);
  final CloudEditRequest request;
  final String outcome;
  factory CloudEditRequestResult.parse(
    Map<String, dynamic> json, {
    required String group,
    required String operation,
    required String requester,
    required String owner,
    String? decision,
    String? cycle,
    String kind = 'edit',
    String? approvedRole,
  }) {
    if (json['operation_id'] != operation ||
        json['group_id'] != group ||
        !(decision == null
                ? {'requested', 'already_pending'}
                : {decision == 'approve' ? 'approved' : 'declined'})
            .contains(json['outcome'])) {
      _invalid();
    }
    final request = CloudEditRequest.parse(
      _map(json['request']),
      group,
      requesterId: requester,
      ownerId: owner,
    );
    if (request.kind != kind ||
        request.status !=
            (decision == null
                ? 'pending'
                : decision == 'approve'
                ? 'approved'
                : 'declined') ||
        (cycle != null && request.cycle != cycle)) {
      _invalid();
    }
    if (decision != null &&
        (json['role'] !=
            (decision == 'approve'
                ? (approvedRole ?? (kind == 'access' ? 'viewer' : 'editor'))
                : (kind == 'access' ? 'none' : 'viewer')))) {
      _invalid();
    }
    if (decision != null) _version(json['grant_version']);
    _emailStatus(json);
    return CloudEditRequestResult(request, json['outcome']);
  }
}

/// Scope is either personal or an explicit workspace and organization pair.
bool validCloudProjectScope(Map row) {
  final workspace = row['workspace_id'] ?? '';
  final organization = row['organization_id'] ?? '';
  final id = RegExp(r'^[A-Za-z0-9_-]{1,256}$');
  return workspace is String && organization is String &&
      (workspace.isEmpty && organization.isEmpty ||
       id.hasMatch(workspace) && id.hasMatch(organization)) &&
      (!row.containsKey('can_manage_access') || row['can_manage_access'] is bool);
}

class CloudInvitationProject {
  static CloudProjectAccessItem parse(
    Map<String, dynamic> json,
    String accountId,
    String groupId,
    String projectId, {
    bool allowEditor = false,
  }) {
    final row = _map(json['cloud_project']);
    final owner = _id(row['user_id']);
    final profile = _map(row['owner_profile']);
    if (row['group_id'] != groupId ||
        row['project_id'] != projectId ||
        row['owner_user_id'] != owner ||
        profile['user_id'] != owner ||
        !(owner == accountId
            ? row['role'] == 'owner'
            : row['role'] == 'viewer' ||
                  allowEditor && row['role'] == 'editor') ||
        row['can_write'] != false ||
        !{'original', 'frozen'}.contains(row['member_kind']) ||
        row['status'] != 'active' ||
        row['storage_mode'] != 'blob_mixroom' ||
        !validCloudProjectScope(row) ||
        row['document_revision'] is! int ||
        (row['document_revision'] as int) < 1 ||
        row['document_size_bytes'] is! int ||
        (row['document_size_bytes'] as int) < 1 ||
        (row['document_size_bytes'] as int) > 5000000000 ||
        row['document_upload_session_id'] is! String ||
        !_publicationId.hasMatch(row['document_upload_session_id'] as String) ||
        row['name'] is! String ||
        (row['name'] as String).trim().isEmpty ||
        profile['username'] is! String ||
        profile['display_name'] is! String) {
      _invalid();
    }
    _id(groupId);
    _id(projectId);
    return CloudProjectAccessItem.fromJson(row);
  }
}

class CloudSharedProjectPage {
  const CloudSharedProjectPage(this.projects, this.nextCursor, {this.groups = const [], this.hiddenGroupIds = const {}});
  final List<CloudProjectAccessItem> projects;
  final String? nextCursor;
  final List<CloudProjectGroupDescriptor> groups;
  final Set<String> hiddenGroupIds;

  factory CloudSharedProjectPage.parse(
    Map<String, dynamic> json,
    String accountId, {
    bool allowEditor = false,
    bool allowMembers = false,
  }) {
    final rows = json['cloud_projects'];
    final cursor = json['next_cursor'];
    final hidden = json['hidden_group_ids'] ?? const [];
    if (hidden is! List || hidden.any((id) => id is! String || id.isEmpty)) _invalid();
    if (rows is! List ||
        rows.length > 100 ||
        (cursor != null &&
            (cursor is! String ||
                cursor.isEmpty ||
                cursor.length > 8192 ||
                !RegExp(r'^[\x21-\x7e]+$').hasMatch(cursor)))) {
      _invalid();
    }
    final projects = <CloudProjectAccessItem>[];
    for (final raw in rows) {
      final row = _map(raw);
      _id(row['project_id']);
      _id(row['group_id']);
      final owner = _id(row['user_id']);
      final profile = _map(row['owner_profile']);
      final revision = row['document_revision'];
      final size = row['document_size_bytes'];
      if (row['owner_user_id'] != owner ||
          profile['user_id'] != owner ||
          owner == accountId ||
          !(row['role'] == 'viewer' ||
              allowEditor && row['role'] == 'editor') ||
          row['can_write'] != false ||
          !(allowMembers ? {'original', 'frozen'} : {'original'}).contains(row['member_kind']) ||
          row['status'] != 'active' ||
          row['storage_mode'] != 'blob_mixroom' ||
          !validCloudProjectScope(row) ||
          row['name'] is! String ||
          (row['name'] as String).trim().isEmpty ||
          profile['username'] is! String ||
          profile['display_name'] is! String ||
          revision is! int ||
          revision < 1 ||
          size is! int ||
          size < 1 ||
          size > 5000000000 ||
          row['document_upload_session_id'] is! String ||
          !_publicationId.hasMatch(
            row['document_upload_session_id'] as String,
          )) {
        _invalid();
      }
      projects.add(CloudProjectAccessItem.fromJson(row));
    }
    return CloudSharedProjectPage(
      List.unmodifiable(projects),
      cursor as String?,
      hiddenGroupIds: Set<String>.unmodifiable(hidden.cast<String>()),
      groups: allowMembers && json['cloud_groups'] != null
          ? CloudProjectGroupPage.parse(json, accountId, allowEditor: allowEditor).groups : const [],
    );
  }
}

/// Discovery metadata; opening still requires authenticated verification.
class CloudProjectGroupDescriptor {
  const CloudProjectGroupDescriptor(this.groupId, this.originalProjectId,
      this.defaultProject, this.name, this.publishedMemberCount,
      this.groupVersion, this.preparationComplete, {this.status = 'active', this.publishedBytes});
  final String groupId, originalProjectId, name, groupVersion, status;
  final CloudProjectAccessItem defaultProject;
  final int publishedMemberCount;
  final int? publishedBytes;
  final bool preparationComplete;

  factory CloudProjectGroupDescriptor.parse(Map<String, dynamic> row,
      String accountId, {bool allowEditor = false}) {
    final group = _id(row['group_id']);
    final original = _id(row['original_project_id']);
    final projectId = _id(row['default_project_id']);
    final project = CloudInvitationProject.parse({'cloud_project': row['cloud_project']},
        accountId, group, projectId, allowEditor: allowEditor);
    if (row['owner_user_id'] != project.ownerUserId || row['role'] != project.discoveryRole ||
        row['name'] is! String || (row['name'] as String).trim().isEmpty ||
        row['published_member_count'] is! int || row['published_member_count'] < 1 ||
        row['preparation_complete'] is! bool || !{'preparing', 'active'}.contains(row['status']) ||
        (project.ownerUserId != accountId && row['status'] != 'active' &&
          !(project.isWorkspaceProject && project.canManageAccess && row['preparation_complete'] == true)) ||
        (project.memberKind == 'original' && original != projectId)) { _invalid(); }
    _version(row['group_version']);
    return CloudProjectGroupDescriptor(group, original, project, row['name'],
        row['published_member_count'], row['group_version'], row['preparation_complete'], status: row['status'],
        publishedBytes: row['published_bytes'] is int && row['published_bytes'] >= 0
            ? row['published_bytes'] as int : null);
  }
}

class CloudProjectMemberPage {
  const CloudProjectMemberPage(this.members, this.nextCursor);
  final List<CloudProjectAccessItem> members;
  final String? nextCursor;

  factory CloudProjectMemberPage.parse(Map<String, dynamic> json,
      String accountId, String groupId, {bool allowEditor = false}) {
    if (json['group_id'] != groupId || json['cloud_projects'] is! List ||
        (json['cloud_projects'] as List).length > 100) { _invalid(); }
    final members = <CloudProjectAccessItem>[];
    final ids = <String>{};
    for (final raw in json['cloud_projects']) {
      final row = _map(raw);
      final id = _id(row['project_id']);
      if (!ids.add(id)) { _invalid(); }
      _version(row['member_version']);
      members.add(CloudInvitationProject.parse({'cloud_project': row}, accountId,
          groupId, id, allowEditor: allowEditor));
    }
    final cursor = json['next_cursor'];
    if (cursor != null && (cursor is! String || cursor.isEmpty ||
        cursor.length > 8192 || !RegExp(r'^[\x21-\x7e]+$').hasMatch(cursor))) { _invalid(); }
    return CloudProjectMemberPage(List.unmodifiable(members), cursor);
  }
}

class CloudProjectGroupPage {
  const CloudProjectGroupPage(this.groups, this.nextCursor);
  final List<CloudProjectGroupDescriptor> groups;
  final String? nextCursor;

  factory CloudProjectGroupPage.parse(Map<String,dynamic> json, String accountId,
      {bool allowEditor = false, bool owned = false}) {
    if (json['cloud_groups'] is! List || (json['cloud_groups'] as List).length > 100) { _invalid(); }
    final groups = <CloudProjectGroupDescriptor>[];
    final ids = <String>{};
    for (final raw in json['cloud_groups']) {
      final group = CloudProjectGroupDescriptor.parse(_map(raw), accountId, allowEditor: allowEditor);
      if (!ids.add(group.groupId) || (owned && group.defaultProject.ownerUserId != accountId)) { _invalid(); }
      groups.add(group);
    }
    final cursor = json['next_cursor'];
    if (cursor != null && (cursor is! String || cursor.isEmpty || cursor.length > 8192 ||
        !RegExp(r'^[\x21-\x7e]+$').hasMatch(cursor))) { _invalid(); }
    return CloudProjectGroupPage(List.unmodifiable(groups), cursor);
  }
}

class CloudProjectDeletionResult {
  const CloudProjectDeletionResult(this.groupDeleted);
  final bool groupDeleted;
  factory CloudProjectDeletionResult.parse(Map<String, dynamic> json,
      String accountId, String groupId, String? projectId) {
    if (json['owner_user_id'] != accountId || json['group_id'] != groupId ||
        json['project_id'] != projectId || json['outcome'] != 'deleted' ||
        json['group_deleted'] is! bool || json['deletion_id'] is! String ||
        !RegExp(r'^cloud_project_deletion#[0-9a-f]{64}$').hasMatch(json['deletion_id']) ||
        (projectId == null && json['group_deleted'] != true)) { _invalid(); }
    return CloudProjectDeletionResult(json['group_deleted']);
  }
}

typedef CloudViewerInvitationResult = CloudProjectInvitationResult;

class CloudProjectInvitationResult {
  const CloudProjectInvitationResult({
    required this.invitationId,
    required this.recipient,
    required this.outcome,
    required this.emailStatus,
    this.role = 'viewer',
  });
  final String invitationId, outcome, emailStatus, role;
  final CloudProjectUserSummary recipient;

  factory CloudProjectInvitationResult.parse(
    Map<String, dynamic> json, {
    required String accountId,
    String? ownerId,
    required String groupId,
    required String projectId,
    String expectedRole = 'viewer',
    bool groupScoped = false,
  }) {
    final id = json['invitation_id'];
    final recipient = _map(json['recipient']);
    _id(recipient['user_id']);
    final mail = _map(json['email_event']);
    final outcome = json['outcome'];
    _id(json['project_id']);
    if (id is! String ||
        !RegExp(r'^cloud_project_invitation#[0-9a-f]{64}$').hasMatch(id) ||
        json['owner_user_id'] != (ownerId ?? accountId) ||
        json['group_id'] != groupId ||
        (!groupScoped && json['project_id'] != projectId) ||
        !{'viewer', 'editor'}.contains(expectedRole) ||
        json['role'] != expectedRole ||
        recipient['username'] is! String ||
        recipient['display_name'] is! String ||
        !{'granted', 'already_has_access'}.contains(outcome) ||
        (outcome == 'already_has_access' && mail['status'] != 'not_queued') ||
        (outcome == 'granted' &&
            !{'pending', 'skipped'}.contains(mail['status'])) ||
        (mail['status'] == 'skipped' &&
            mail['reason'] != 'no_verified_email')) {
      _invalid();
    }
    return CloudProjectInvitationResult(
      invitationId: id,
      recipient: CloudProjectUserSummary.fromJson(recipient),
      outcome: outcome as String,
      emailStatus: mail['status'] as String,
      role: expectedRole,
    );
  }
}

class CloudProjectGrant {
  const CloudProjectGrant({
    required this.recipient,
    required this.role,
    required this.version,
    required this.available,
  });
  final CloudProjectUserSummary recipient;
  final String role, version;
  final bool available;
  String get label => available ? recipient.label : 'Unavailable account';
}

class CloudProjectPeoplePage {
  const CloudProjectPeoplePage({
    required this.owner,
    required this.grants,
    required this.nextCursor,
  });
  final CloudProjectUserSummary owner;
  final List<CloudProjectGrant> grants;
  final String? nextCursor;

  factory CloudProjectPeoplePage.parse(
    Map<String, dynamic> json, {
    required String accountId,
    String? ownerId,
    required String groupId,
  }) {
    final owner = _map(json['owner_profile']);
    final rows = json['grants'];
    final cursor = json['next_cursor'];
    if (json['group_id'] != groupId ||
        json['owner_user_id'] != (ownerId ?? accountId) ||
        owner['user_id'] != (ownerId ?? accountId) ||
        owner['username'] is! String ||
        owner['display_name'] is! String ||
        rows is! List ||
        rows.length > 100 ||
        (cursor != null &&
            (cursor is! String ||
                cursor.isEmpty ||
                cursor.length > 8192 ||
                !RegExp(r'^[\x21-\x7e]+$').hasMatch(cursor)))) {
      _invalid();
    }
    final grants = <CloudProjectGrant>[];
    final seen = <String>{};
    for (final raw in rows) {
      final row = _map(raw), recipient = _map(row['recipient']);
      final userId = _id(recipient['user_id']);
      if (userId == (ownerId ?? accountId) ||
          !seen.add(userId) ||
          recipient['username'] is! String ||
          recipient['display_name'] is! String ||
          recipient['available'] is! bool ||
          !{'viewer', 'editor'}.contains(row['role']) ||
          row['grant_version'] is! String ||
          !RegExp(r'^[0-9a-f]{64}$').hasMatch(row['grant_version'] as String)) {
        _invalid();
      }
      grants.add(
        CloudProjectGrant(
          recipient: CloudProjectUserSummary.fromJson(recipient),
          role: row['role'] as String,
          version: row['grant_version'] as String,
          available: recipient['available'] as bool,
        ),
      );
    }
    return CloudProjectPeoplePage(
      owner: CloudProjectUserSummary.fromJson(owner),
      grants: List.unmodifiable(grants),
      nextCursor: cursor as String?,
    );
  }
}

typedef CloudViewerRemovalResult = CloudProjectRemovalResult;

class CloudProjectRemovalResult {
  const CloudProjectRemovalResult({
    required this.removalId,
    required this.outcome,
    required this.emailStatus,
  });
  final String removalId, outcome, emailStatus;
  factory CloudProjectRemovalResult.parse(
    Map<String, dynamic> json, {
    required String accountId,
    String? ownerId,
    required String groupId,
    required String recipientId,
    required String expectedVersion,
  }) {
    final id = json['removal_id'],
        mail = _map(json['email_event']),
        outcome = json['outcome'];
    if (id is! String ||
        !RegExp(r'^cloud_project_removal#[0-9a-f]{64}$').hasMatch(id) ||
        json['owner_user_id'] != (ownerId ?? accountId) ||
        json['group_id'] != groupId ||
        json['recipient_user_id'] != recipientId ||
        json['expected_grant_version'] != expectedVersion ||
        !{'removed', 'already_removed'}.contains(outcome) ||
        (outcome == 'already_removed' && mail['status'] != 'not_queued') ||
        (outcome == 'removed' &&
            !{'pending', 'skipped'}.contains(mail['status'])) ||
        (mail['status'] == 'skipped' &&
            mail['reason'] != 'no_verified_email')) {
      _invalid();
    }
    return CloudProjectRemovalResult(
      removalId: id,
      outcome: outcome as String,
      emailStatus: mail['status'] as String,
    );
  }
}

/// Link settings and destinations are discovery, never DAW authorization.
class CloudProjectLinkSettings {
  const CloudProjectLinkSettings({
    required this.groupId,
    required this.ownerId,
    required this.version,
    required this.generalAccess,
    required this.enabled,
    required this.hasLink,
    required this.configured,
    this.shareUrl,
  });
  final String groupId, ownerId, version, generalAccess;
  final bool enabled, hasLink, configured;
  final Uri? shareUrl;
  factory CloudProjectLinkSettings.parse(
    Map<String, dynamic> data,
    String account,
    String group,
    Uri apiBase, {
    String publicLinkBaseUrl = 'https://www.mixroom.ai',
  }) {
    final raw = data['share_url'];
    final uri = raw is String ? Uri.tryParse(raw) : null;
    final brandedRaw = data['branded_share_url'];
    final branded = brandedRaw is String ? Uri.tryParse(brandedRaw) : null;
    // The optional branded address must carry exactly the already-validated
    // legacy capability. Never trust an arbitrary host or a different token.
    final publicBase = Uri.tryParse(publicLinkBaseUrl);
    if (data['group_id'] != group ||
        data['owner_user_id'] != account ||
        !{'restricted', 'anyone'}.contains(data['general_access']) ||
        data['enabled'] is! bool ||
        data['has_link'] is! bool ||
        data['configured'] is! bool ||
        (data['general_access'] == 'anyone' && data['enabled'] != true) ||
        (raw != null &&
            (uri == null ||
                uri.scheme != 'https' ||
                uri.origin != apiBase.origin ||
                uri.userInfo.isNotEmpty ||
                uri.hasFragment ||
                uri.path !=
                    '${apiBase.path.replaceFirst(RegExp(r'/$'), '')}/v1/cloud-projects/share/open' ||
                uri.queryParametersAll.length != 1 ||
                uri.queryParametersAll['token']?.length != 1 ||
                !validCloudShareToken(uri.queryParameters['token']))) ||
        (uri != null &&
            (data['enabled'] != true || data['has_link'] != true)) ||
        (brandedRaw != null &&
            (uri == null || branded == null || publicBase == null ||
                publicBase.scheme != 'https' || publicBase.host.isEmpty ||
                publicBase.userInfo.isNotEmpty || publicBase.hasQuery ||
                publicBase.hasFragment || !{'', '/'}.contains(publicBase.path) ||
                brandedRaw !=
                    '${publicBase.origin}/share#${uri.queryParameters['token']}'))) {
      _invalid();
    }
    return CloudProjectLinkSettings(
      groupId: group,
      ownerId: account,
      version: _version(data['link_version']),
      generalAccess: data['general_access'],
      enabled: data['enabled'],
      hasLink: data['has_link'],
      configured: data['configured'],
      shareUrl: branded ?? uri,
    );
  }
}

bool validCloudShareToken(Object? token) =>
    token is String &&
    RegExp(r'^sl1\.[A-Za-z0-9_-]{43}\.[A-Za-z0-9_-]{43}$').hasMatch(token);

class CloudProjectRequestTarget {
  const CloudProjectRequestTarget(this.groupId, this.projectId, this.owner);
  final String groupId, projectId;
  final CloudProjectUserSummary owner;
}

class CloudShareLinkResolution {
  const CloudShareLinkResolution({
    this.project,
    required this.target,
    required this.reference,
    this.request,
  });
  final CloudProjectAccessItem? project;
  final CloudProjectRequestTarget target;
  final Map<String, dynamic>? reference;
  final CloudEditRequest? request;
  bool get needsAccess => project == null;
  factory CloudShareLinkResolution.parse(
    Map<String, dynamic> data,
    String account, {
    required bool includeEditor,
  }) {
    if (data['state'] == 'authorized') {
      final raw = _map(data['cloud_project']);
      final project = CloudInvitationProject.parse(
        {'cloud_project': raw},
        account,
        _id(raw['group_id']),
        _id(raw['project_id']),
        allowEditor: includeEditor,
      );
      final ref = _map(data['link_reference']);
      if (!validCloudLinkReference(ref)) _invalid();
      return CloudShareLinkResolution(
        project: project,
        target: CloudProjectRequestTarget(
          project.groupId,
          project.projectId,
          project.ownerProfile,
        ),
        reference: Map.unmodifiable(ref),
      );
    }
    if (data['state'] != 'access_required' ||
        data['requestable'] != true ||
        !data.keys.every(const {
          'state', 'group_id', 'project_id', 'owner_user_id',
          'owner_profile', 'requestable', 'request',
        }.contains)) {
      _invalid();
    }
    final group = _id(data['group_id']),
        project = _id(data['project_id']),
        owner = _id(data['owner_user_id']);
    if (owner == account) _invalid();
    final profile = CloudProjectUserSummary.fromJson(
      _map(data['owner_profile']),
    );
    if (profile.userId != owner) _invalid();
    return CloudShareLinkResolution(
      target: CloudProjectRequestTarget(group, project, profile),
      reference: null,
      request: data['request'] == null
          ? null
          : CloudEditRequest.parse(
              _map(data['request']),
              group,
              requesterId: account,
              ownerId: owner,
            ),
    );
  }
}

bool validCloudLinkReference(Object? raw) =>
    raw is Map &&
    raw.length == 2 &&
    raw['locator_id'] is String &&
    RegExp(r'^cloud_project_share_link#[0-9a-f]{64}$')
        .hasMatch(raw['locator_id']) &&
    raw['generation'] is int &&
    raw['generation'] > 0;
