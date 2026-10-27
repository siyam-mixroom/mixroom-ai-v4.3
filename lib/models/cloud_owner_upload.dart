import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';

String personalCloudProjectId(String accountId, String localProjectId) =>
    'personal-${sha1.convert(utf8.encode('$accountId:$localProjectId')).toString().substring(0, 24)}';

String frozenCloudProjectId(String ownerId, String groupId, String uploaderId, String localProjectId) =>
    personalCloudProjectId(ownerId, jsonEncode(['frozen', groupId, uploaderId, localProjectId]));

String ownerPublicationMessage(String code) => switch (code) {
  'EDITOR_PUBLICATION_DISABLED' =>
    'Editor cloud saving is temporarily disabled. Your device draft is kept.',
  'ACCESS_DENIED' => 'Edit access is no longer available. Your device draft is kept; save an independent copy.',
  'REVISION_CONFLICT' => 'The cloud project changed. Your local work is kept. Open latest, save a copy, or cancel.',
  'ACCOUNTING_NOT_READY' => 'Cloud storage accounting needs preparation. Your local work is kept; please contact support.',
  'PUBLICATION_DISABLED' =>
    'Cloud publication is temporarily disabled. Your local work is kept.',
  'OWNER_REQUIRED' => 'Only the owner can publish this project.',
  'AUTHENTICATION_REQUIRED' => 'Sign in again to continue this save.',
  'QUOTA_EXCEEDED' ||
  'STORAGE_LIMIT_EXCEEDED' ||
  'STORAGE_QUOTA_EXCEEDED' ||
  'PROJECT_QUOTA_EXCEEDED' => 'This save exceeds your cloud storage limit.',
  'ACCESS_CHANGED' =>
    'Project access changed. Retry this save to confirm its outcome.',
  'OPERATION_ID_CONFLICT' =>
    'This upload intent does not match its saved bundle. Your work is kept.',
  'UNSUPPORTED_PROJECT' => 'Only an authorized saved cloud Original can be prepared.',
  'SOURCE_ALREADY_EXISTS' => 'This cloud identity is already in use. Your local work is kept; open the existing cloud version or save an independent copy.',
  _ => 'Cloud publication could not be confirmed. Your work is kept. Retry to check its outcome.',
};

/// Safe server receipt; no storage identity or credentials are retained here.
class OwnerUploadStatus {
  OwnerUploadStatus._(
    this.json,
    this.status,
    this.groupId,
    this.publicationId,
    this.revision,
    this.project,
    this.uploadUrl,
    this.uploadHeaders,
  );
  final Map<String, dynamic> json;
  final String status, groupId, publicationId;
  final int? revision;
  final CloudProjectAccessItem? project;
  final Uri? uploadUrl;
  final Map<String, String> uploadHeaders;
  bool get completed => status == 'completed';
  bool get closed => !completed && status != 'pending';

  static OwnerUploadStatus parse(
    Map<String, dynamic> json, {
    required String accountId,
    required String projectId,
    required String operationId,
    required int baseRevision,
    required int sizeBytes,
    required String md5,
    required String name,
    String? groupId,
    String workspaceId = '',
    String organizationId = '',
    String? ownerId,
    String uploaderRole = 'owner',
    String? creationLocalProjectId,
    String? creationMemberSourceProjectId,
    String memberKind = 'original',
  }) {
    Never invalid() => throw const CloudSharingException(
      'INVALID_RESPONSE',
      'The cloud upload returned invalid data. Your local work is kept.',
    );
    String text(Map data, String key) {
      final v = data[key];
      if (v is! String || v.isEmpty || v.length > 4096) invalid();
      return v;
    }

    final status = text(json, 'status');
    final group = text(json, 'group_id');
    if (!validCloudProjectScope(json) ||
        (json['workspace_id'] ?? '') != workspaceId ||
        (json['organization_id'] ?? '') != organizationId ||
        !{
          'pending',
          'completed',
          'aborted',
          'expired',
          'conflicted',
        }.contains(status) ||
        text(json, 'owner_user_id') != (ownerId ?? accountId) ||
        !{'owner', 'editor'}.contains(uploaderRole) ||
        (uploaderRole == 'owner'
            ? (ownerId ?? accountId) != accountId
            : ownerId == null || ownerId == accountId) ||
        (json.containsKey('uploader_user_id')
            ? json['uploader_user_id'] != accountId
            : uploaderRole != 'owner') ||
        (json.containsKey('uploader_role')
            ? json['uploader_role'] != uploaderRole
            : uploaderRole != 'owner') ||
        text(json, 'project_id') != projectId ||
        text(json, 'operation_id') != operationId ||
        !{'original', 'frozen'}.contains(memberKind) ||
        (creationLocalProjectId == null
            ? json.containsKey('source_mode') || baseRevision < 1
            : creationMemberSourceProjectId != null
            ? baseRevision != 0 || memberKind != 'frozen' || groupId == null ||
                  json['source_mode'] != 'create_member' || json['member_kind'] != 'frozen' ||
                  json['local_project_id'] != creationLocalProjectId ||
                  json['source_project_id'] != creationMemberSourceProjectId ||
                  projectId != frozenCloudProjectId(ownerId ?? accountId, groupId, accountId, creationLocalProjectId)
            : uploaderRole != 'owner' || memberKind != 'original' ||
                  baseRevision != 0 ||
                  json['source_mode'] != 'create_original' ||
                  json['local_project_id'] != creationLocalProjectId ||
                  projectId !=
                      personalCloudProjectId(
                        accountId,
                        creationLocalProjectId,
                      ) ||
                  group != projectId) ||
        json['base_revision'] != baseRevision ||
        json['size_bytes'] != sizeBytes ||
        json['content_md5'] != md5 ||
        json['name'] != name ||
        (json.containsKey('member_kind') && json['member_kind'] != memberKind) ||
        (json.containsKey('source_project_id') &&
            (creationMemberSourceProjectId == null || json['source_project_id'] != creationMemberSourceProjectId)) ||
        (groupId != null && groupId.isNotEmpty && groupId != group) ||
        json['expires_at_epoch'] is! int ||
        !RegExp(r'^[A-Za-z0-9_-]{1,256}$').hasMatch(group)) {
      invalid();
    }
    try {
      if (base64Decode(md5).length != 16) invalid();
    } catch (_) {
      invalid();
    }
    CloudProjectAccessItem? project;
    String publication = '';
    int? revision;
    if (status == 'completed') {
      final cp = json['cloud_project'], receipt = json['publication'];
      if (cp is! Map<String, dynamic> || receipt is! Map<String, dynamic>) {
        invalid();
      }
      publication = text(receipt, 'publication_id');
      revision = baseRevision + 1;
      if (!RegExp(r'^cloud_project_upload#[0-9a-f]{64}$')
              .hasMatch(publication) ||
          receipt['revision'] != revision ||
          receipt['size_bytes'] != sizeBytes ||
          receipt['content_md5'] != md5 ||
          !RegExp(r'^"[^"\r\n]+"$').hasMatch(text(receipt, 'etag')) ||
          cp['project_id'] != projectId ||
          cp['user_id'] != (ownerId ?? accountId) ||
          cp['owner_user_id'] != (ownerId ?? accountId) ||
          cp['role'] != uploaderRole ||
          cp['group_id'] != group ||
          cp['member_kind'] != memberKind ||
          cp['status'] != 'active' ||
          cp['document_revision'] != revision ||
          cp['document_size_bytes'] != sizeBytes ||
          cp['document_upload_session_id'] != publication ||
          cp['name'] != name ||
          (creationLocalProjectId != null &&
              cp['local_project_id'] != creationLocalProjectId) ||
          (creationMemberSourceProjectId != null &&
              cp['source_project_id'] != creationMemberSourceProjectId) ||
          (cp.containsKey('source_project_id') &&
              (cp['source_project_id'] is! String ||
                  !RegExp(r'^[A-Za-z0-9_-]{1,256}$').hasMatch(cp['source_project_id']))) ||
          !{'s3_mixroom', 'blob_mixroom'}.contains(cp['storage_mode']) ||
          !validCloudProjectScope(cp) ||
          (cp['workspace_id'] ?? '') != workspaceId ||
          (cp['organization_id'] ?? '') != organizationId) {
        invalid();
      }
      project = CloudProjectAccessItem.fromJson(cp);
    }
    Uri? url;
    final headers = <String, String>{};
    if (json.containsKey('upload_url')) {
      if (status != 'pending' ||
          json['upload_url'] is! String ||
          json['upload_headers'] is! Map) {
        invalid();
      }
      url = Uri.tryParse(json['upload_url']);
      if (url == null ||
          url.scheme != 'https' ||
          url.host.isEmpty ||
          url.userInfo.isNotEmpty ||
          url.hasFragment) {
        invalid();
      }
      for (final entry in (json['upload_headers'] as Map).entries) {
        if (entry.key is! String || entry.value is! String) invalid();
        final key = (entry.key as String).toLowerCase();
        if (!{
              'content-type',
              'content-md5',
              'x-amz-server-side-encryption',
            }.contains(key) ||
            (entry.value as String).contains(RegExp(r'[\r\n]'))) {
          invalid();
        }
        headers[key] = entry.value;
      }
      if (headers['content-md5'] != md5 ||
          headers['content-type'] != 'application/octet-stream' ||
          (headers.containsKey('x-amz-server-side-encryption') &&
              headers['x-amz-server-side-encryption'] != 'AES256')) {
        invalid();
      }
    }
    // Whitelist only; never serialize an initialization URL into a journal.
    final safe = <String, dynamic>{
      for (final key in [
        'status',
        'workspace_id',
        'organization_id',
        'operation_id',
        'owner_user_id',
        'uploader_user_id',
        'uploader_role',
        'project_id',
        'group_id',
        'base_revision',
        'size_bytes',
        'content_md5',
        'name',
        'expires_at_epoch',
        'cloud_project',
        'publication',
        'source_mode',
        'local_project_id',
        'member_kind',
        'source_project_id',
      ])
        if (json.containsKey(key)) key: json[key],
    };
    if (project != null) {
      final cp = json['cloud_project'] as Map<String, dynamic>;
      safe['cloud_project'] = {
        for (final key in [
          'project_id',
          'user_id',
          'owner_user_id',
          'role',
          'group_id',
          'member_kind',
          'status',
          'storage_mode',
          'name',
          'document_revision',
          'document_size_bytes',
          'document_upload_session_id',
          'created_at',
          'updated_at',
          'local_project_id',
          'source_project_id',
          'can_write',
        ])
          if (cp.containsKey(key)) key: cp[key],
      };
      final receipt = json['publication'] as Map<String, dynamic>;
      safe['publication'] = {
        for (final key in [
          'revision',
          'size_bytes',
          'content_md5',
          'etag',
          'publication_id',
        ])
          key: receipt[key],
      };
    }
    return OwnerUploadStatus._(
      safe,
      status,
      group,
      publication,
      revision,
      project,
      url,
      Map.unmodifiable(headers),
    );
  }
}
