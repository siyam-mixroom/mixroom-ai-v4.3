import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_import_context.dart';
import 'package:mixroom/helpers/cloud_project_cache.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cloud_project_sharing_service_test.dart' show receipt;
import 'support/cloud_download_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('legacy rename checks ownership independently of sharing', () {
    final service = CloudProjectService(sharingEnabled: false);
    addTearDown(service.close);
    final project = downloadProject({'group_id': '', 'member_kind': '', 'can_write': true});
    expect(service.canRenameProject(project, 'owner'), true);
    expect(service.canRenameProject(project, 'recipient'), false);
    expect(service.canRenameProject(project, ''), false);
    expect(service.canRenameProject(downloadProject({'group_id': '', 'can_write': false}), 'owner'), false);
    expect(service.canRenameProject(downloadProject({'group_id': '', 'can_write': true, 'status': 'deleted'}), 'owner'), false);
  });

  test('rename sends the exact member identity and returns its new display title', () async {
    final auth = downloadAuth();
    addTearDown(auth.dispose);
    final operation = CloudDownloadOperation(auth);
    addTearDown(operation.dispose);
    final version = 'a' * 64;
    final project = downloadProject({'document_upload_session_id': receipt, 'member_version': version});
    final service = CloudProjectService(
      sharingEnabled: true, authenticatedDownloadsEnabled: true, viewerDownloadsEnabled: true,
      sharingApiBaseUrl: 'https://api.test',
      httpClient: DownloadTestClient((request) {
        expect(request.method, 'PATCH');
        expect(request.url.path, '/v1/cloud-projects/groups/cp-1/members/cp-1');
        expect(jsonDecode((request as http.Request).body), {'name': 'New title', 'expected_member_version': version});
        return downloadJson({'cloud_project': {
          'project_id': 'cp-1', 'group_id': 'cp-1', 'owner_user_id': 'owner',
          'user_id': 'owner', 'name': 'Original', 'display_name': 'New title',
          'status': 'active', 'role': 'owner', 'can_write': false, 'storage_mode': 'blob_mixroom',
          'document_revision': 4, 'document_size_bytes': 2, 'member_kind': 'original',
          'document_upload_session_id': receipt, 'member_version': 'b' * 64,
          'owner_profile': {'user_id': 'owner', 'username': 'owner', 'display_name': 'Owner', 'available': true},
        }});
      }),
    );
    addTearDown(service.close);
    final renamed = await service.renameProject(operation: operation, project: project, name: 'New title');
    expect(renamed.displayName, 'New title');
    expect(renamed.documentRevision, project.documentRevision);
  });

  test('cached Owner title follows cloud metadata and preserves later local title edits', () async {
    final root = await Directory.systemTemp.createTemp('owner_cloud_title_');
    ProjectManager.setRootDirectoryForTesting(root);
    addTearDown(() async { ProjectManager.setRootDirectoryForTesting(null); await root.delete(recursive: true); });
    final directory = await ProjectManager.createNewProjectDir(name: 'Original');
    await ProjectManager.mergeCloudPublication(directory, (current) async {
      current.addAll({'cloudProjectId': 'cp-1', 'cloudAccountId': 'owner',
        'cloudDocumentRevision': 4, 'cloudPublishedName': 'Original', 'tempoBpm': 137});
    }, requireWrite: () {});
    final auth = downloadAuth();
    addTearDown(auth.dispose);
    final operation = CloudDownloadOperation(auth);
    addTearDown(operation.dispose);
    final project = downloadProject({'display_name': 'Cloud title'});
    await refreshOwnerCloudTitle(directory: directory, cloud: project, operation: operation);
    var document = await ProjectManager.readProjectJson(directory);
    expect(document['name'], 'Cloud title');
    expect(document['cloudDocumentRevision'], 4);
    expect(document['tempoBpm'], 137);
    await ProjectManager.mergeCloudPublication(directory, (current) async {
      current['name'] = 'My device title';
    }, requireWrite: operation.check);
    await refreshOwnerCloudTitle(directory: directory,
      cloud: downloadProject({'display_name': 'Another cloud title'}), operation: operation);
    document = await ProjectManager.readProjectJson(directory);
    expect(document['name'], 'My device title');
    expect(document['cloudPublishedName'], 'Cloud title');
  });

  test('a renamed download imports its current title without changing content provenance', () {
    final auth = downloadAuth();
    addTearDown(auth.dispose);
    final operation = CloudDownloadOperation(auth);
    addTearDown(operation.dispose);
    final verified = VerifiedCloudDownload.parse(
      downloadManifest([1, 2], {'display_name': 'Cloud title'}), downloadProject(), 'owner');
    final document = <String, dynamic>{'name': 'Old bundled title', 'tracks': []};
    CloudProjectImportContext(verified: verified, operation: operation).apply(document);
    expect(document['name'], 'Cloud title');
    expect(document['cloudPublishedName'], 'Cloud title');
    expect(document['cloudDocumentRevision'], verified.revision);
  });
}
