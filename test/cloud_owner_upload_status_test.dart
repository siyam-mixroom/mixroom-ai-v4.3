import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/models/cloud_owner_upload.dart';

void main() {
  for (final role in ['owner', 'editor']) {
    test('$role Frozen creation receipt survives journal serialization', () {
      const owner = 'owner',
          group = 'group-1',
          source = 'original-1',
          local = 'frozen-local';
      final account = role == 'owner' ? owner : 'recipient';
      final project = frozenCloudProjectId(owner, group, account, local);
      final publication = 'cloud_project_upload#${'a' * 64}';
      const checksum = 'AAAAAAAAAAAAAAAAAAAAAA==';
      final json = <String, dynamic>{
        'status': 'completed',
        'operation_id': 'operation',
        'owner_user_id': owner,
        'uploader_user_id': account,
        'uploader_role': role,
        'project_id': project,
        'group_id': group,
        'base_revision': 0,
        'size_bytes': 100,
        'content_md5': checksum,
        'name': 'Frozen',
        'expires_at_epoch': 2000000000,
        'source_mode': 'create_member',
        'local_project_id': local,
        'source_project_id': source,
        'member_kind': 'frozen',
        'publication': {
          'revision': 1,
          'size_bytes': 100,
          'content_md5': checksum,
          'etag': '"opaque"',
          'publication_id': publication,
        },
        'cloud_project': {
          'project_id': project,
          'group_id': group,
          'user_id': owner,
          'owner_user_id': owner,
          'role': role,
          'member_kind': 'frozen',
          'status': 'active',
          'storage_mode': 'blob_mixroom',
          'name': 'Frozen',
          'local_project_id': local,
          'source_project_id': source,
          'document_revision': 1,
          'document_size_bytes': 100,
          'document_upload_session_id': publication,
          'can_write': false,
        },
      };
      OwnerUploadStatus parse(Map<String, dynamic> data) =>
          OwnerUploadStatus.parse(
            data,
            accountId: account,
            projectId: project,
            operationId: 'operation',
            baseRevision: 0,
            sizeBytes: 100,
            md5: checksum,
            name: 'Frozen',
            groupId: group,
            ownerId: owner,
            uploaderRole: role,
            memberKind: 'frozen',
            creationLocalProjectId: local,
            creationMemberSourceProjectId: source,
          );
      final accepted = parse(json);
      expect(accepted.completed, true);
      expect(parse(accepted.json).publicationId, publication);
      expect(accepted.json['member_kind'], 'frozen');
      expect(accepted.json['source_project_id'], source);
      expect(accepted.json['cloud_project']['source_project_id'], source);
      final withSecrets = jsonDecode(jsonEncode(json)) as Map<String, dynamic>;
      withSecrets['credentials'] = 'excluded';
      withSecrets['cloud_project']['document_key'] = 'excluded';
      withSecrets['publication']['signed_url'] = 'excluded';
      expect(jsonEncode(parse(withSecrets).json), isNot(contains('excluded')));
      final wrongSource = jsonDecode(jsonEncode(json)) as Map<String, dynamic>;
      wrongSource['cloud_project']['source_project_id'] = 'another-source';
      expect(() => parse(wrongSource), throwsA(isA<Exception>()));
    });
  }
}
