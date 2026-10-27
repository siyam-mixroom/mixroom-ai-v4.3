import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:mixroom/config/app_api_config.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_share_capabilities.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';
import 'package:mixroom/models/cloud_owner_upload.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

part 'cloud_project_upload_client.dart';

class CloudProjectUploadResult {
  const CloudProjectUploadResult({
    required this.project,
    required this.storage,
  });

  final CloudProjectAccessItem project;
  final CloudProjectStorageSummary storage;
}

class CloudProjectDownloadResult {
  const CloudProjectDownloadResult({
    required this.project,
    required this.file,
    this.verified,
    this.operation,
    this.temporaryDirectory,
    this.ownsOperation = false,
  });

  final CloudProjectAccessItem project;
  final File file;
  final VerifiedCloudDownload? verified;
  final CloudDownloadOperation? operation;
  final Directory? temporaryDirectory;
  final bool ownsOperation;

  Future<void> cleanup() async {
    if (ownsOperation) operation?.dispose();
    final directory = temporaryDirectory;
    if (directory != null) {
      try {
        await directory.delete(recursive: true);
      } catch (_) {}
    }
  }
}

class CloudProjectApiException implements Exception {
  const CloudProjectApiException({
    required this.path,
    required this.statusCode,
    required this.body,
    required this.message,
  });

  final String path;
  final int statusCode;
  final String body;
  final String message;

  @override
  String toString() => 'Request $path failed ($statusCode): $body';
}

class CloudProjectService {
  CloudProjectService({
    http.Client? httpClient,
    this.authenticatedDownloadsEnabled =
        AppApiConfig.authenticatedCloudDownloadsEnabled,
    this.downloadGatewayUrl = AppApiConfig.cloudProjectDownloadGatewayUrl,
    this.viewerDownloadsEnabled = cloudProjectViewModeEnabled,
    this.editorOpeningEnabled = AppApiConfig.cloudProjectEditorOpeningEnabled,
    this.sharingEnabled = AppApiConfig.cloudProjectSharingEnabled,
    this.ownerUploadsEnabled = AppApiConfig.cloudProjectUploadSessionsEnabled,
    this.editorUploadsEnabled = AppApiConfig.cloudProjectEditorUploadsEnabled,
    this.editorAutoUploadsEnabled = AppApiConfig.cloudProjectEditorAutoUploadsEnabled,
    this.accessRefreshEnabled = AppApiConfig.cloudProjectAccessRefreshEnabled,
    this.uploadStorageOrigins = AppApiConfig.cloudProjectUploadStorageOrigins,
    this.invitationLinksEnabled =
        AppApiConfig.cloudProjectInvitationLinksEnabled,
    String? sharingApiBaseUrl,
    this.publicLinkBaseUrl = AppApiConfig.cloudProjectPublicLinkBaseUrl,
  }) : _httpClient = httpClient ?? http.Client(),
       sharingApiBaseUrl = sharingApiBaseUrl ?? AppApiConfig.apiBaseUrl;

  final http.Client _httpClient;
  final bool authenticatedDownloadsEnabled;
  final String downloadGatewayUrl;
  final bool viewerDownloadsEnabled;
  final bool editorOpeningEnabled;
  final bool sharingEnabled;
  final bool ownerUploadsEnabled;
  final bool editorUploadsEnabled;
  final bool editorAutoUploadsEnabled;
  final bool accessRefreshEnabled;
  final String uploadStorageOrigins;
  final bool invitationLinksEnabled;
  final String sharingApiBaseUrl;
  final String publicLinkBaseUrl;

  bool get sharingEntryEnabled =>
      sharingEnabled && authenticatedDownloadsEnabled && viewerDownloadsEnabled;
  bool get invitationEntryEnabled =>
      invitationLinksEnabled &&
      sharingEntryEnabled &&
      AppApiConfig.cloudProjectsEnabled;
  bool get editorEntryEnabled => editorOpeningEnabled && invitationEntryEnabled;
  bool get editorPublicationEnabled =>
      editorUploadsEnabled && ownerUploadsEnabled && editorEntryEnabled;
  bool get editorAutoPublicationEnabled =>
      editorAutoUploadsEnabled && editorPublicationEnabled;

  Future<CloudProjectAccessItem> resolveInvitation({
    required CloudDownloadOperation operation,
    required String groupId,
    required String projectId,
    String? shareToken,
  }) async {
    operation.check();
    if (!invitationEntryEnabled) {
      throw const CloudSharingException(
        'INVITATION_LINKS_DISABLED',
        'Project invitation links are temporarily disabled.',
      );
    }
    if (shareToken != null && !validCloudShareToken(shareToken)) {
      throw const CloudSharingException('INVALID_LINK', 'Invalid project link.');
    }
    final json = await _sharingRequest(
      operation,
      'GET',
      '/v1/cloud-projects/groups/${Uri.encodeComponent(groupId)}/members/${Uri.encodeComponent(projectId)}',
      query: editorEntryEnabled ? {'include_editor': 'true'} : null,
      shareToken: shareToken,
    );
    operation.check();
    return CloudInvitationProject.parse(
      json,
      operation.accountId,
      groupId,
      projectId,
      allowEditor: editorEntryEnabled,
    );
  }

  Future<CloudShareLinkResolution> resolveShareLink({required CloudDownloadOperation operation,required String token}) async {
    operation.check();
    if(!invitationEntryEnabled)throw const CloudSharingException('INVITATION_LINKS_DISABLED','Project links are disabled.');
    if(!validCloudShareToken(token))throw const CloudSharingException('INVALID_LINK','Invalid project link.');
    final json=await _sharingRequest(operation,'POST','/v1/cloud-projects/share/resolve',
      body:{'share_token':token,'include_editor':editorEntryEnabled});
    operation.check();
    final result=CloudShareLinkResolution.parse(json,operation.accountId,includeEditor:editorEntryEnabled);
    await CloudProjectShareCapabilities.instance.retain(operation,result,token);
    operation.check();
    return result;
  }

  Future<CloudProjectLinkSettings> projectLinkSettings({required CloudDownloadOperation operation,required CloudProjectAccessItem project}) async {
    if(! _canManagePersonalProject(project,operation.accountId))throw const CloudSharingException('OWNER_REQUIRED','Only the Owner can manage links.');
    final json=await _sharingRequest(operation,'GET','/v1/cloud-projects/groups/${Uri.encodeComponent(project.groupId)}/link');
    return CloudProjectLinkSettings.parse(json,operation.accountId,project.groupId,Uri.parse(sharingApiBaseUrl), publicLinkBaseUrl: publicLinkBaseUrl);
  }

  Future<CloudProjectLinkSettings> changeProjectLink({required CloudDownloadOperation operation,required CloudProjectAccessItem project,
    required CloudProjectLinkSettings expected,required String operationId,String? generalAccess,bool? enabled,bool reset=false}) async {
    if(!_canManagePersonalProject(project,operation.accountId) || expected.groupId!=project.groupId || expected.ownerId!=operation.accountId)
      { throw const CloudSharingException('OWNER_REQUIRED','Only the Owner can manage links.'); }
    if(!invitationEntryEnabled)throw const CloudSharingException('INVITATION_LINKS_DISABLED','Project links are disabled.');
    final json=await _sharingRequest(operation,reset?'POST':'PATCH','/v1/cloud-projects/groups/${Uri.encodeComponent(project.groupId)}/link${reset?'/reset':''}',
      body:{'operation_id':operationId,'expected_link_version':expected.version,
        if(!reset)'general_access':generalAccess,if(!reset)'enabled':enabled});
    if(json['operation_id']!=operationId || !{'changed','unchanged'}.contains(json['outcome']))
      { throw const CloudSharingException('INVALID_RESPONSE','Invalid link outcome.'); }
    return CloudProjectLinkSettings.parse(json,operation.accountId,project.groupId,Uri.parse(sharingApiBaseUrl), publicLinkBaseUrl: publicLinkBaseUrl);
  }

  Future<CloudEditRequest?> myAccessRequest({required CloudDownloadOperation operation,required CloudProjectRequestTarget target}) async {
    final json=await _sharingRequest(operation,'GET','/v1/cloud-projects/groups/${Uri.encodeComponent(target.groupId)}/requests/me');
    if(json['group_id']!=target.groupId)throw const CloudSharingException('INVALID_RESPONSE','Invalid request status.');
    return json['request']==null?null:CloudEditRequest.parse(json['request'] as Map<String,dynamic>,target.groupId,
      requesterId:operation.accountId,ownerId:target.owner.userId);
  }

  Future<CloudEditRequestResult> requestProjectAccess({required CloudDownloadOperation operation,required CloudProjectRequestTarget target,
    required String shareToken,required String operationId}) async {
    if(!invitationEntryEnabled || !validCloudShareToken(shareToken))throw const CloudSharingException('INVITATION_LINKS_DISABLED','Project link access is unavailable.');
    final json=await _sharingRequest(operation,'POST','/v1/cloud-projects/groups/${Uri.encodeComponent(target.groupId)}/requests',
      body:{'operation_id':operationId,'kind':'access'},shareToken:shareToken);
    return CloudEditRequestResult.parse(json,group:target.groupId,operation:operationId,requester:operation.accountId,
      owner:target.owner.userId,kind:'access');
  }

  /// Prepare the accepted workspace snapshot without publishing local music.
  Future<CloudProjectAccessItem> prepareWorkspaceSharing({
    required CloudDownloadOperation operation,
    required CloudProjectAccessItem project,
    required String operationId,
  }) async {
    operation.check();
    if (!sharingEntryEnabled || !project.isWorkspaceProject || !project.canManageAccess) {
      throw const CloudSharingException('ACCESS_DENIED', 'Current workspace sharing authority is required.');
    }
    final json = await _sharingRequest(operation, 'POST',
      '/v1/cloud-projects/${Uri.encodeComponent(project.projectId)}/prepare-sharing',
      body: {'operation_id': operationId});
    operation.check();
    final group = CloudProjectGroupDescriptor.parse(_mapPayload(json['cloud_group']),
      operation.accountId, allowEditor: editorEntryEnabled);
    final ready = CloudInvitationProject.parse(json, operation.accountId, group.groupId,
      project.projectId, allowEditor: editorEntryEnabled);
    if (ready.workspaceId != project.workspaceId || ready.organizationId != project.organizationId ||
        ready.ownerUserId != project.ownerUserId || !canManageProjectAccess(ready, operation.accountId)) {
      throw const CloudSharingException('INVALID_RESPONSE', 'The workspace preparation returned a different project.');
    }
    return ready;
  }

  bool canInviteViewer(CloudProjectAccessItem project, String accountId) =>
      canManageProjectAccess(project, accountId) &&
      project.documentRevision > 0 &&
      RegExp(r'^cloud_project_upload#[0-9a-f]{64}$')
          .hasMatch(project.documentUploadSessionId);

  bool canManageProjectAccess(
    CloudProjectAccessItem project,
    String accountId,
  ) =>
      sharingEntryEnabled &&
      accountId.isNotEmpty &&
      validCloudProjectScope({'workspace_id': project.workspaceId, 'organization_id': project.organizationId}) &&
      (project.isWorkspaceProject ? project.canManageAccess : project.ownerUserId == accountId) &&
      project.isGrouped &&
      {'original', 'frozen'}.contains(project.memberKind) &&
      project.status == 'active' &&
      project.isBundleStorage;

  bool _canManageOwnerProject(CloudProjectAccessItem project, String accountId) =>
      canManageProjectAccess(project, accountId) && project.ownerUserId == accountId;

  bool _canManagePersonalProject(CloudProjectAccessItem project, String accountId) =>
      _canManageOwnerProject(project, accountId) && !project.isWorkspaceProject;

  bool canRenameProject(CloudProjectAccessItem project, String accountId) =>
      accountId.isNotEmpty && project.ownerUserId == accountId &&
      project.status == 'active' &&
      (project.isGrouped ? canManageProjectAccess(project, accountId) : project.canWrite);

  Future<CloudProjectAccessItem> renameProject({
    required CloudDownloadOperation operation,
    required CloudProjectAccessItem project,
    required String name,
  }) async {
    operation.check();
    if (!canRenameProject(project, operation.accountId)) {
      throw const CloudSharingException('OWNER_REQUIRED', 'Only the Owner can rename a cloud project.');
    }
    if (!project.isGrouped) {
      final json = await _sharingRequest(operation, 'PUT',
        '/v1/cloud-projects/${Uri.encodeComponent(project.projectId)}',
        publication: true,
        body: {'name': name, 'expected_revision': project.documentRevision, 'expected_name': project.name});
      operation.check();
      final renamed = CloudProjectAccessItem.fromJson(json['cloud_project']);
      if (renamed.projectId != project.projectId || renamed.ownerUserId != operation.accountId || renamed.isGrouped) {
        throw const CloudSharingException('INVALID_RESPONSE', 'Invalid renamed cloud project.');
      }
      return renamed;
    }
    final json = await _sharingRequest(operation, 'PATCH',
      '/v1/cloud-projects/groups/${Uri.encodeComponent(project.groupId)}/members/${Uri.encodeComponent(project.projectId)}',
      body: {'name': name, 'expected_member_version': project.memberVersion});
    operation.check();
    return CloudInvitationProject.parse(json, operation.accountId, project.groupId, project.projectId);
  }

  Future<CloudProjectPeoplePage> listProjectAccess({
    required CloudDownloadOperation operation,
    required CloudProjectAccessItem project,
    String? cursor,
  }) async {
    operation.check();
    if (!sharingEntryEnabled) {
      throw const CloudSharingException(
        'SHARING_DISABLED',
        'Project sharing is temporarily unavailable.',
      );
    }
    if (!canManageProjectAccess(project, operation.accountId)) {
      throw const CloudSharingException(
        'OWNER_REQUIRED',
        'Only the project owner can manage access.',
      );
    }
    final json = await _sharingRequest(
      operation,
      'GET',
      '/v1/cloud-projects/groups/${Uri.encodeComponent(project.groupId)}/access',
      query: {'limit': '25', if (cursor != null) 'cursor': cursor},
    );
    operation.check();
    return CloudProjectPeoplePage.parse(
      json,
      accountId: operation.accountId,
      ownerId: project.ownerUserId,
      groupId: project.groupId,
    );
  }

  Future<CloudProjectRemovalResult> removeProjectAccess({
    required CloudDownloadOperation operation,
    required CloudProjectAccessItem project,
    required String recipientId,
    required String operationId,
    required String expectedGrantVersion,
  }) async {
    operation.check();
    if (!sharingEntryEnabled) {
      throw const CloudSharingException(
        'SHARING_DISABLED',
        'Project sharing is temporarily unavailable.',
      );
    }
    if (!canManageProjectAccess(project, operation.accountId)) {
      throw const CloudSharingException(
        'OWNER_REQUIRED',
        'Only the project owner can remove a collaborator.',
      );
    }
    if (recipientId == project.ownerUserId) {
      throw const CloudSharingException(
        'OWNER_GRANT_FIXED',
        'Owner access cannot be removed.',
      );
    }
    final json = await _sharingRequest(
      operation,
      'DELETE',
      '/v1/cloud-projects/groups/${Uri.encodeComponent(project.groupId)}/grants/${Uri.encodeComponent(recipientId)}',
      body: {
        'operation_id': operationId,
        'expected_grant_version': expectedGrantVersion,
      },
    );
    operation.check();
    return CloudProjectRemovalResult.parse(
      json,
      accountId: operation.accountId,
      ownerId: project.ownerUserId,
      groupId: project.groupId,
      recipientId: recipientId,
      expectedVersion: expectedGrantVersion,
    );
  }

  Future<CloudViewerRemovalResult> removeViewer({
    required CloudDownloadOperation operation,
    required CloudProjectAccessItem project,
    required String recipientId,
    required String operationId,
    required String expectedGrantVersion,
  }) => removeProjectAccess(
    operation: operation, project: project, recipientId: recipientId,
    operationId: operationId, expectedGrantVersion: expectedGrantVersion,
  );

  Future<CloudRoleChangeResult> changeProjectRole({required CloudDownloadOperation operation,
    required CloudProjectAccessItem project, required CloudProjectGrant grant, required String role, required String operationId}) async {
    operation.check();
    if (!canManageProjectAccess(project, operation.accountId)) throw const CloudSharingException('OWNER_REQUIRED','Only the owner can change access.');
    if (!{'viewer','editor'}.contains(role) || grant.recipient.userId == project.ownerUserId) throw const CloudSharingException('INVALID_REQUEST','Choose a collaborator’s View or Edit access.');
    if (role == 'editor' && !editorEntryEnabled) throw const CloudSharingException('UNSUPPORTED_ROLE','Edit access is unavailable in this build.');
    final json = await _sharingRequest(operation, 'PATCH', '/v1/cloud-projects/groups/${Uri.encodeComponent(project.groupId)}/grants/${Uri.encodeComponent(grant.recipient.userId)}',
      body: {'operation_id':operationId, 'expected_grant_version':grant.version, 'role':role});
    return CloudRoleChangeResult.parse(json, ownerId:project.ownerUserId, account:operation.accountId, group:project.groupId, recipient:grant.recipient.userId, operation:operationId, role:role);
  }

  Future<CloudEditRequest?> myEditRequest({required CloudDownloadOperation operation, required CloudProjectAccessItem project}) async {
    if (project.isWorkspaceProject) throw const CloudSharingException('UNSUPPORTED_ROLE', 'Workspace access is managed in Share project.');
    final json = await _sharingRequest(operation,'GET','/v1/cloud-projects/groups/${Uri.encodeComponent(project.groupId)}/requests/me');
    if (json['group_id'] != project.groupId) throw const CloudSharingException('INVALID_RESPONSE','Invalid request status.');
    if(json['request'] != null && json['request'] is! Map<String,dynamic>)throw const CloudSharingException('INVALID_RESPONSE','Invalid request status.');
    return json['request'] == null ? null : CloudEditRequest.parse(json['request'] as Map<String,dynamic>, project.groupId,
      requesterId:operation.accountId, ownerId:project.ownerUserId);
  }

  Future<CloudEditRequestResult> requestEditAccess({required CloudDownloadOperation operation, required CloudProjectAccessItem project,
    required String operationId, String? shareToken}) async {
    if (project.isWorkspaceProject || !editorEntryEnabled || !project.isGrouped || project.ownerUserId == operation.accountId || !{'original', 'frozen'}.contains(project.memberKind)) {
      throw const CloudSharingException('UNSUPPORTED_ROLE','Edit access requests are unavailable in this build.');
    }
    final json = await _sharingRequest(operation,'POST','/v1/cloud-projects/groups/${Uri.encodeComponent(project.groupId)}/requests',
      body:{'operation_id':operationId,'kind':'edit'},shareToken:shareToken);
    return CloudEditRequestResult.parse(json, group:project.groupId, operation:operationId, requester:operation.accountId, owner:project.ownerUserId);
  }

  Future<CloudEditRequestPage> listEditRequests({required CloudDownloadOperation operation, required CloudProjectAccessItem project,
    String? cursor}) async {
    if (!_canManagePersonalProject(project, operation.accountId)) throw const CloudSharingException('OWNER_REQUIRED','Only the owner can review requests.');
    final json = await _sharingRequest(operation,'GET','/v1/cloud-projects/groups/${Uri.encodeComponent(project.groupId)}/requests',
      query:{'limit':'25', if(cursor != null)'cursor':cursor});
    return CloudEditRequestPage.parse(json, operation.accountId, project.groupId);
  }

  Future<CloudEditRequestResult> decideEditRequest({required CloudDownloadOperation operation, required CloudProjectAccessItem project,
    required CloudEditRequest request, required String decision, required String operationId, String? role}) async {
    if (!_canManagePersonalProject(project, operation.accountId)) throw const CloudSharingException('OWNER_REQUIRED','Only the owner can review requests.');
    if (!{'approve','decline'}.contains(decision) || request.groupId != project.groupId || request.ownerId != operation.accountId) throw const CloudSharingException('INVALID_REQUEST','Choose Approve or Decline for this project.');
    if (decision == 'approve' && (role ?? (request.kind=='access'?'viewer':'editor'))=='editor' && !editorEntryEnabled) throw const CloudSharingException('UNSUPPORTED_ROLE','Edit access is unavailable in this build.');
    final json = await _sharingRequest(operation,'PATCH','/v1/cloud-projects/groups/${Uri.encodeComponent(project.groupId)}/requests/${Uri.encodeComponent(request.id)}',
      body:{'operation_id':operationId,'expected_request_version':request.version,'decision':decision, if(role!=null)'role':role});
    return CloudEditRequestResult.parse(json, group:project.groupId, operation:operationId, requester:request.requester.userId,
      owner:operation.accountId, decision:decision, cycle:request.cycle, kind:request.kind, approvedRole:role);
  }

  Future<void> setSharedProjectHidden({required CloudDownloadOperation operation,
    required String groupId, required bool hidden}) async {
    final json = await _sharingRequest(operation, hidden ? 'PUT' : 'DELETE',
      '/v1/cloud-projects/groups/${Uri.encodeComponent(groupId)}/visibility');
    operation.check();
    if (json['group_id'] != groupId || json['hidden'] != hidden) {
      throw const CloudSharingException('INVALID_RESPONSE', 'Invalid project visibility response.');
    }
  }

  Future<CloudSharedProjectPage> listSharedProjects({
    required CloudDownloadOperation operation,
    String? cursor,
    bool includeMembers = false,
  }) async {
    final includeEditor = editorEntryEnabled;
    final json = await _sharingRequest(
      operation,
      'GET',
      '/v1/cloud-projects/groups/me',
      query: {
        'view': 'shared',
        'include_workspace': 'true',
        'limit': '25',
        if (includeEditor) 'include_editor': 'true',
        if (includeMembers) 'include_members': 'true',
        if (cursor != null) 'cursor': cursor,
      },
    );
    operation.check();
    return CloudSharedProjectPage.parse(json, operation.accountId, allowEditor: includeEditor, allowMembers: includeMembers);
  }

  Future<CloudProjectGroupPage> listProjectGroups({
    required CloudDownloadOperation operation, required bool owned, String? cursor,
  }) async {
    final json = await _sharingRequest(operation, 'GET', '/v1/cloud-projects/groups/me', query: {
      'view': owned ? 'owned' : 'shared', 'include_workspace': 'true', 'include_members': 'true', 'limit': '25',
      if (editorEntryEnabled && !owned) 'include_editor': 'true',
      if (cursor != null) 'cursor': cursor,
    });
    operation.check();
    return CloudProjectGroupPage.parse(json, operation.accountId,
        allowEditor: editorEntryEnabled, owned: owned);
  }

  Future<CloudProjectGroupDescriptor> resolveProjectGroup({
    required CloudDownloadOperation operation, required String groupId, String? shareToken,
  }) async {
    final json = await _sharingRequest(operation, 'GET',
        '/v1/cloud-projects/groups/${Uri.encodeComponent(groupId)}',
        query: editorEntryEnabled ? {'include_editor': 'true'} : null, shareToken: shareToken);
    operation.check();
    if (json['cloud_group'] is! Map<String, dynamic>) {
      throw const CloudSharingException('INVALID_RESPONSE', 'Invalid cloud group response.');
    }
    final group = CloudProjectGroupDescriptor.parse(json['cloud_group'], operation.accountId,
        allowEditor: editorEntryEnabled);
    if (group.groupId != groupId) throw const CloudSharingException('INVALID_RESPONSE', 'Invalid cloud group identity.');
    return group;
  }

  Future<CloudProjectMemberPage> listProjectMembers({
    required CloudDownloadOperation operation, required String groupId, String? cursor, String? shareToken,
  }) async {
    final json = await _sharingRequest(operation, 'GET',
        '/v1/cloud-projects/groups/${Uri.encodeComponent(groupId)}/members', query: {
          'limit': '25', if (editorEntryEnabled) 'include_editor': 'true', if (cursor != null) 'cursor': cursor,
        }, shareToken: shareToken);
    operation.check();
    return CloudProjectMemberPage.parse(json, operation.accountId, groupId, allowEditor: editorEntryEnabled);
  }

  Future<CloudProjectDeletionResult> deleteProjectMember({
    required CloudDownloadOperation operation, required CloudProjectAccessItem project,
    required String operationId, required String expectedVersion,
  }) async {
    if (!_canManageOwnerProject(project, operation.accountId)) {
      throw const CloudSharingException('OWNER_REQUIRED', 'Only the Owner can delete a shared mix.');
    }
    final json = await _sharingRequest(operation, 'DELETE',
        '/v1/cloud-projects/groups/${Uri.encodeComponent(project.groupId)}/members/${Uri.encodeComponent(project.projectId)}',
        body: {'operation_id': operationId, 'expected_member_version': expectedVersion});
    operation.check();
    return CloudProjectDeletionResult.parse(json, operation.accountId, project.groupId, project.projectId);
  }

  Future<CloudProjectDeletionResult> deleteProjectGroup({
    required CloudDownloadOperation operation, required CloudProjectGroupDescriptor group,
    required String operationId,
    String? expectedVersion,
  }) async {
    if (!_canManageOwnerProject(group.defaultProject, operation.accountId)) {
      throw const CloudSharingException('OWNER_REQUIRED', 'Only the Owner can delete a shared song.');
    }
    final json = await _sharingRequest(operation, 'DELETE',
        '/v1/cloud-projects/groups/${Uri.encodeComponent(group.groupId)}',
        body: {'operation_id': operationId, 'expected_group_version': expectedVersion ?? group.groupVersion});
    operation.check();
    return CloudProjectDeletionResult.parse(json, operation.accountId, group.groupId, null);
  }

  Future<CloudProjectInvitationResult> inviteProjectUser({
    required CloudDownloadOperation operation,
    required CloudProjectAccessItem project,
    required String operationId,
    required String recipient,
    required String role,
  }) async {
    operation.check();
    if (!{'viewer', 'editor'}.contains(role)) {
      throw const CloudSharingException('UNSUPPORTED_ROLE', 'Choose View or Edit access.');
    }
    if (role == 'editor' && !editorEntryEnabled) {
      throw const CloudSharingException('EDITOR_OPENING_DISABLED', 'Edit invitations are unavailable in this build.');
    }
    if (!canInviteViewer(project, operation.accountId)) {
      throw const CloudSharingException(
        'PUBLICATION_NOT_READY',
        'This project is not ready for sharing in this build.',
      );
    }
    final json = await _sharingRequest(
      operation,
      'POST',
      '/v1/cloud-projects/groups/${Uri.encodeComponent(project.groupId)}/grants',
      body: {
        'operation_id': operationId,
        'recipient': recipient,
        'role': role,
      },
    );
    operation.check();
    return CloudProjectInvitationResult.parse(
      json,
      accountId: operation.accountId,
      ownerId: project.ownerUserId,
      groupId: project.groupId,
      projectId: project.projectId,
      expectedRole: role,
      // Invitations govern the whole group. A Frozen row may differ from the
      // default member captured in a new or historical invitation receipt.
      groupScoped: project.memberKind == 'frozen',
    );
  }

  Future<CloudViewerInvitationResult> inviteViewer({
    required CloudDownloadOperation operation,
    required CloudProjectAccessItem project,
    required String operationId,
    required String recipient,
  }) => inviteProjectUser(
    operation: operation, project: project, operationId: operationId,
    recipient: recipient, role: 'viewer',
  );

  Future<Map<String, dynamic>> _sharingRequest(
    CloudDownloadOperation operation,
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, dynamic>? body,
    bool publication = false,
    String? shareToken,
  }) async {
    operation.check();
    if (!publication && !sharingEntryEnabled) {
      throw const CloudSharingException(
        'SHARING_DISABLED',
        'Project sharing is temporarily unavailable.',
      );
    }
    final base = Uri.tryParse(sharingApiBaseUrl.trim());
    if (base == null ||
        base.scheme != 'https' ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment) {
      throw const CloudSharingException(
        'SHARING_UNAVAILABLE',
        'Project sharing is not configured.',
      );
    }
    final uri = base.replace(
      path: '${base.path.replaceFirst(RegExp(r'/$'), '')}$path',
      queryParameters: query,
    );
    try {
      final authorized = operation.auth.authorizedRequest((token) async {
        operation.check();
        final request =
            http.AbortableRequest(method, uri, abortTrigger: operation.aborted)
              ..followRedirects = false
              ..headers.addAll({
                'Authorization': 'Bearer $token',
                'Accept': 'application/json',
                if (body != null) 'Content-Type': 'application/json',
                if(shareToken!=null) 'X-Mixroom-Share-Token':shareToken,
              });
        if (body != null) request.body = jsonEncode(body);
        final streamed = await _httpClient.send(request);
        try {
          operation.check();
        } catch (_) {
          await streamed.stream.listen(null).cancel();
          rethrow;
        }
        final bytes = <int>[];
        await for (final chunk in streamed.stream) {
          operation.check();
          bytes.addAll(chunk);
          if (bytes.length > 1024 * 1024) {
            throw const CloudSharingException(
              'INVALID_RESPONSE',
              'Project sharing returned invalid data. Please retry.',
            );
          }
        }
        operation.check();
        return http.Response.bytes(
          bytes,
          streamed.statusCode,
          headers: streamed.headers,
        );
      });
      final response =
          await Future.any<http.Response>([
            authorized,
            operation.aborted.then<http.Response>(
              (_) => throw const CloudDownloadException(
                'CANCELLED',
                'Project sharing was cancelled.',
              ),
            ),
          ]).timeout(
            const Duration(seconds: 20),
            onTimeout: () {
              operation.cancel(retryable: publication);
              throw const CloudSharingException(
                'SHARING_UNAVAILABLE',
                'The request timed out. Retry to confirm its outcome.',
                retryable: true,
              );
            },
          );
      operation.check();
      if (response.statusCode != 200) {
        String code = response.statusCode == 401
            ? 'AUTHENTICATION_REQUIRED'
            : 'SHARING_UNAVAILABLE';
        try {
          final error = jsonDecode(response.body);
          if (error is Map &&
              error['code'] is String &&
              RegExp(r'^[A-Z_]{1,64}$').hasMatch(error['code'] as String)) {
            code = error['code'];
          }
        } catch (_) {}
        throw CloudSharingException(
          code,
          publication
              ? ownerPublicationMessage(code)
              : switch (code) {
                  'AUTHENTICATION_REQUIRED' =>
                    'Please sign in again to use project sharing.',
                  'OWNER_REQUIRED' =>
                    'Only the project owner can manage access.',
                  'LINK_CHANGED' => 'Link settings changed. Refresh and confirm again.',
                  'INVALID_LINK' => 'This project link is no longer available.',
                  'LINK_DISABLED' => 'This project link is disabled.',
                  'LINK_NOT_CONFIGURED' => 'Project links are not configured.',
                  'LINK_CONFIGURATION_CHANGED' => 'Project link configuration changed. Please contact support.',
                  'REQUEST_NOT_APPLICABLE' => 'Current access does not need this request. Refresh access.',
                  'REQUEST_PENDING' => 'An access request is already pending.',
                  'ACCESS_CHANGED' =>
                    'This person’s access changed. Refresh and confirm again.',
                  'UNSUPPORTED_ROLE' =>
                    'This access action is unavailable on this server. Try again after the sharing service is updated.',
                  'OWNER_GRANT_FIXED' => 'Owner access cannot be removed.',
                  'REMOVAL_STATE_INVALID' => 'The removal could not be confirmed. Refresh the people list.',
                  'RECIPIENT_NOT_FOUND' =>
                    'No account found. Check the username or verified email.',
                  'RECIPIENT_AMBIGUOUS' =>
                    'Use the recipient’s unique username.',
                  'PUBLICATION_NOT_READY' => 'This project needs a verified cloud publication before sharing.',
                  'EXISTING_ACCESS_DIFFERS' => 'This account already has a different access role. Change it in People in this Project.',
                  'REQUEST_CHANGED' => 'This request changed. Refresh and confirm again.',
                  'VIEWER_REQUIRED' => 'Only a current Viewer can request Edit access. Refresh access or reopen the project.',
                  'RECIPIENT_UNAVAILABLE' => 'This account cannot receive Edit access.',
                  'NOT_FOUND' => 'This action is unavailable on this server. An update may be required.',
                  'RATE_LIMITED' =>
                    'Too many sharing requests. Please wait before retrying.',
                  'INVALID_CURSOR' =>
                    'The project list expired. Refresh to load it again.',
                  'INVALID_REQUEST' => 'Enter a valid username or email.',
                  'SHARING_DISABLED' =>
                    'Project sharing is temporarily disabled.',
                  'OPERATION_ID_CONFLICT' ||
                  'INVITATION_STATE_INVALID' ||
                  'IDENTITY_CHANGED' =>
                    'The invitation changed. Start a new invitation.',
                  _ => 'Project sharing is unavailable. Please retry.',
                },
          statusCode: response.statusCode,
          retryable: response.statusCode == 429 || response.statusCode >= 500,
          retryAfterSeconds: int.tryParse(
            response.headers['retry-after'] ?? '',
          ),
        );
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) throw const FormatException();
      return decoded;
    } on FormatException {
      throw CloudSharingException(
        'INVALID_RESPONSE',
        publication
            ? 'Cloud publication returned invalid data. Retry this save.'
            : 'Project sharing returned invalid data. Please retry.',
      );
    } on CloudSharingException {
      rethrow;
    } on CloudDownloadException {
      rethrow;
    } catch (_) {
      operation.check();
      throw CloudSharingException(
        publication ? 'UPLOAD_UNAVAILABLE' : 'SHARING_UNAVAILABLE',
        publication
            ? 'Cloud save could not be confirmed. Retry the same save.'
            : 'Project sharing is unavailable. Retry to confirm its outcome.',
        retryable: true,
      );
    }
  }

  bool usesAuthenticatedDownload(CloudProjectAccessItem project) =>
      authenticatedDownloadsEnabled && project.isGrouped;

  Future<String?> retainedShareToken(CloudDownloadOperation operation,CloudProjectAccessItem project) =>
    invitationEntryEnabled && project.ownerUserId != operation.accountId ? CloudProjectShareCapabilities.instance.read(operation,project.groupId,project.projectId,project.ownerUserId) : Future.value(null);

  Future<VerifiedCloudDownload> authorizeDownload({
    required CloudProjectAccessItem project,
    required CloudDownloadOperation operation,
  }) async {
    if (!usesAuthenticatedDownload(project)) {
      throw const CloudDownloadException(
        'DOWNLOADS_DISABLED',
        'Authenticated cloud downloads are disabled.',
      );
    }
    return AuthenticatedCloudDownloader(
      _httpClient,
      downloadGatewayUrl,
      viewerEnabled: viewerDownloadsEnabled,
      editorEnabled: editorEntryEnabled,
      shareToken:await retainedShareToken(operation,project),
    ).authorize(project, operation);
  }

  void close() {
    _httpClient.close();
  }

  Future<CloudProjectAccessSnapshot> listProjects({
    required AuthService auth,
  }) async {
    final operation = CloudDownloadOperation(auth);
    try {
      final json = await _getAuthed(auth, '/v1/cloud-projects/me');
      operation.check();
      return CloudProjectAccessSnapshot.fromJson(json);
    } finally {
      operation.dispose();
    }
  }

  Future<CloudProjectUploadResult> uploadBundle({
    required AuthService auth,
    required File bundleFile,
    required String projectId,
    required String name,
    String? cloudProjectId,
    String? workspaceId,
    String? organizationId,
    int? expectedRevision,
  }) async {
    final sizeBytes = await bundleFile.length();
    try {
      return await _uploadBundleWithSize(
        auth: auth,
        bundleFile: bundleFile,
        projectId: projectId,
        name: name,
        sizeBytes: sizeBytes,
        cloudProjectId: cloudProjectId,
        workspaceId: workspaceId,
        organizationId: organizationId,
        expectedRevision: expectedRevision,
      );
    } on CloudProjectApiException catch (error) {
      if (!_isForeignCloudProjectError(error) ||
          (cloudProjectId ?? '').trim().isEmpty) {
        rethrow;
      }
      return _uploadBundleWithSize(
        auth: auth,
        bundleFile: bundleFile,
        projectId: projectId,
        name: name,
        sizeBytes: sizeBytes,
        workspaceId: workspaceId,
        organizationId: organizationId,
      );
    }
  }

  Future<CloudProjectUploadResult> _uploadBundleWithSize({
    required AuthService auth,
    required File bundleFile,
    required String projectId,
    required String name,
    required int sizeBytes,
    String? cloudProjectId,
    String? workspaceId,
    String? organizationId,
    int? expectedRevision,
  }) async {
    final initPayload = await _postAuthed(
      auth,
      '/v1/cloud-projects/me',
      body: <String, dynamic>{
        if ((cloudProjectId ?? '').trim().isNotEmpty)
          'project_id': cloudProjectId!.trim(),
        if ((workspaceId ?? '').trim().isNotEmpty)
          'workspace_id': workspaceId!.trim(),
        if ((organizationId ?? '').trim().isNotEmpty)
          'organization_id': organizationId!.trim(),
        'local_project_id': projectId,
        'name': name,
        'size_bytes': sizeBytes,
        if (expectedRevision != null) 'expected_revision': expectedRevision,
      },
    );
    final initProject = _mapPayload(initPayload['cloud_project']);
    final resolvedCloudProjectId = (initProject['project_id'] ?? '')
        .toString()
        .trim();
    final uploadUrl = (initProject['upload_url'] ?? '').toString();
    if (uploadUrl.isEmpty) {
      throw StateError('Cloud upload URL was not returned.');
    }
    final uploadHeaders = _stringMap(initProject['upload_headers'] as Object?);
    await _putFileToSignedUrl(
      uploadUrl: uploadUrl,
      headers: uploadHeaders,
      file: bundleFile,
      sizeBytes: sizeBytes,
    );

    final completePayload = await _postAuthed(
      auth,
      '/v1/cloud-projects/${Uri.encodeComponent(resolvedCloudProjectId.isEmpty ? projectId : resolvedCloudProjectId)}/complete',
    );
    return CloudProjectUploadResult(
      project: CloudProjectAccessItem.fromJson(
        completePayload['cloud_project'],
      ),
      storage: CloudProjectStorageSummary.fromJson(initPayload['storage']),
    );
  }

  bool _isForeignCloudProjectError(CloudProjectApiException error) {
    return error.statusCode == 403 &&
        error.message.toLowerCase().contains('belongs to another account');
  }

  Future<CloudProjectDownloadResult> downloadBundle({
    required AuthService auth,
    required CloudProjectAccessItem project,
    CloudDownloadOperation? operation,
  }) async {
    if (project.isGrouped &&
        project.ownerUserId != auth.signedInUser?.userId &&
        (!authenticatedDownloadsEnabled || !viewerDownloadsEnabled)) {
      throw const CloudDownloadException(
        'VIEWER_DOWNLOADS_DISABLED',
        'Viewer downloads are disabled.',
      );
    }
    if (usesAuthenticatedDownload(project)) {
      final guard = operation ?? CloudDownloadOperation(auth);
      try {
        final result = await AuthenticatedCloudDownloader(
          _httpClient,
          downloadGatewayUrl,
          viewerEnabled: viewerDownloadsEnabled,
          editorEnabled: editorEntryEnabled,
          shareToken:await retainedShareToken(guard,project),
        ).download(project, guard);
        return CloudProjectDownloadResult(
          project: project.withPublication(
            result.verified.revision,
            result.verified.sizeBytes,
          ),
          file: result.file,
          verified: result.verified,
          operation: guard,
          temporaryDirectory: result.directory,
          ownsOperation: operation == null,
        );
      } catch (_) {
        if (operation == null) guard.dispose();
        rethrow;
      }
    }
    final payload = await _getAuthed(
      auth,
      '/v1/cloud-projects/${Uri.encodeComponent(project.projectId)}/download',
    );
    final detail = _mapPayload(payload['cloud_project']);
    final downloadUrl = (detail['download_url'] ?? '').toString();
    if (downloadUrl.isEmpty) {
      throw StateError('Cloud download URL was not returned.');
    }
    final tempDir = await getTemporaryDirectory();
    final safeName = _safeFileStem(
      project.name.isEmpty ? project.projectId : project.name,
    );
    final file = File(
      p.join(
        tempDir.path,
        'mixroom_cloud_${project.projectId}_$safeName.mixroom',
      ),
    );
    await _downloadSignedUrl(downloadUrl: downloadUrl, file: file);
    return CloudProjectDownloadResult(
      project: CloudProjectAccessItem.fromJson(detail),
      file: file,
    );
  }

  Future<void> deleteProject({
    required AuthService auth,
    required String projectId,
  }) async {
    await _deleteAuthed(
      auth,
      '/v1/cloud-projects/${Uri.encodeComponent(projectId)}',
    );
  }

  Future<Map<String, dynamic>> _getAuthed(AuthService auth, String path) async {
    final response = await auth.authorizedRequest(
      (token) => _httpClient
          .get(
            _buildUri(path),
            headers: <String, String>{
              'Authorization': 'Bearer $token',
              'Accept': 'application/json',
            },
          )
          .timeout(Duration(seconds: AppApiConfig.requestTimeoutSeconds)),
      expireSessionOnAuthFailure: false,
    );
    return _decode(path: path, response: response);
  }

  Future<Map<String, dynamic>> _postAuthed(
    AuthService auth,
    String path, {
    Map<String, dynamic>? body,
  }) async {
    final response = await auth.authorizedRequest(
      (token) => _httpClient
          .post(
            _buildUri(path),
            headers: <String, String>{
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode(body ?? const <String, dynamic>{}),
          )
          .timeout(Duration(seconds: AppApiConfig.requestTimeoutSeconds)),
      expireSessionOnAuthFailure: false,
    );
    return _decode(path: path, response: response);
  }

  Future<Map<String, dynamic>> _deleteAuthed(
    AuthService auth,
    String path,
  ) async {
    final response = await auth.authorizedRequest(
      (token) => _httpClient
          .delete(
            _buildUri(path),
            headers: <String, String>{
              'Authorization': 'Bearer $token',
              'Accept': 'application/json',
            },
          )
          .timeout(Duration(seconds: AppApiConfig.requestTimeoutSeconds)),
      expireSessionOnAuthFailure: false,
    );
    return _decode(path: path, response: response);
  }

  Future<void> _putFileToSignedUrl({
    required String uploadUrl,
    required Map<String, String> headers,
    required File file,
    required int sizeBytes,
  }) async {
    final request = http.StreamedRequest('PUT', Uri.parse(uploadUrl));
    request.contentLength = sizeBytes;
    request.headers.addAll(headers);
    final responseFuture = _httpClient.send(request);
    await file.openRead().pipe(request.sink);
    final response = await responseFuture.timeout(const Duration(minutes: 10));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final body = await response.stream.bytesToString();
      throw StateError('Cloud upload failed (${response.statusCode}): $body');
    }
  }

  Future<void> _downloadSignedUrl({
    required String downloadUrl,
    required File file,
  }) async {
    final request = http.Request('GET', Uri.parse(downloadUrl));
    final response = await _httpClient
        .send(request)
        .timeout(const Duration(minutes: 10));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final body = await response.stream.bytesToString();
      throw StateError('Cloud download failed (${response.statusCode}): $body');
    }
    await file.parent.create(recursive: true);
    final sink = file.openWrite();
    try {
      await response.stream.pipe(sink);
    } finally {
      await sink.close();
    }
  }

  Map<String, dynamic> _decode({
    required String path,
    required http.Response response,
  }) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      var message = response.body;
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['error'] != null) {
          message = decoded['error'].toString();
        }
      } catch (_) {
        // Keep the raw response body for malformed error payloads.
      }
      throw CloudProjectApiException(
        path: path,
        statusCode: response.statusCode,
        body: response.body,
        message: message,
      );
    }
    final decoded = jsonDecode(response.body);
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) {
      return decoded.map((key, value) => MapEntry(key.toString(), value));
    }
    throw StateError('Request $path returned invalid response payload.');
  }

  Uri _buildUri(String path) {
    final base = AppApiConfig.apiBaseUrl.trim().replaceAll(RegExp(r'/$'), '');
    return Uri.parse('$base$path');
  }

  Map<String, dynamic> _mapPayload(Object? raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) {
      return raw.map((key, value) => MapEntry(key.toString(), value));
    }
    return <String, dynamic>{};
  }

  Map<String, String> _stringMap(Object? raw) {
    if (raw is! Map) return const <String, String>{};
    return raw.map((key, value) => MapEntry(key.toString(), value.toString()));
  }

  String _safeFileStem(String raw) {
    final cleaned = raw.trim().replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_');
    return cleaned.isEmpty ? 'MixroomProject' : cleaned;
  }
}
