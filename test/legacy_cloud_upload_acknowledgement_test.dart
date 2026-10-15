import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_cache.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/cloud_download_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root, directory;
  late AuthService auth;
  late CloudDownloadOperation operation;
  late Map<String, dynamic> snapshot;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('legacy-cloud-ack-');
    ProjectManager.setRootDirectoryForTesting(root);
    directory = await ProjectManager.createNewProjectDir(name: 'Original');
    snapshot = {...await ProjectManager.readProjectJson(directory),
      'cloudProjectId': 'cp-1', 'cloudDocumentRevision': 4, 'tempoBpm': 120};
    await ProjectManager.writeProjectJson(directory, snapshot);
    auth = downloadAuth();
    operation = CloudDownloadOperation(auth);
  });
  tearDown(() async {
    operation.dispose(); auth.dispose();
    ProjectManager.setRootDirectoryForTesting(null);
    await root.delete(recursive: true);
  });
  Future<void> acknowledge([Map<String, dynamic> fields = const {}]) =>
      acknowledgeLegacyCloudUpload(directory: directory, snapshot: snapshot,
        publication: downloadProject({'group_id': '', 'document_revision': 5,
          'local_project_id': snapshot['projectId'], ...fields}), operation: operation);

  test('confirmed upload acknowledges after editor disposal without replacing newer work', () async {
    final access = DawProjectAccessPolicy.local();
    access.dispose();
    expect(access.requireSourceWrite, throwsA(isA<ProjectAccessDenied>()));
    await ProjectManager.writeProjectJson(directory, {...snapshot,
      'tempoBpm': 128, 'name': 'Newer title', 'undoHistory': {'keep': true}});
    await acknowledge();
    final current = await ProjectManager.readProjectJson(directory);
    expect(current['cloudDocumentRevision'], 5);
    expect(current['cloudAccountId'], 'owner');
    expect(current['tempoBpm'], 128);
    expect(current['name'], 'Newer title');
    expect(current['undoHistory'], {'keep': true});
    expect(current['cloudPublishedName'], 'Original');
    expect(current['cloudChangeFingerprint'],
      ProjectCompatibilityService.cloudChangeFingerprint(snapshot));
    expect(current['cloudChangeFingerprint'], isNot(
      ProjectCompatibilityService.cloudChangeFingerprint(current)));
  });
  test('session replacement prevents late acknowledgement', () async {
    final before = await File('${directory.path}/project.json').readAsString();
    auth.debugPrimeSession(user: downloadUser('another'), tokens: downloadTokens(session: 'another'));
    await expectLater(acknowledge(), throwsA(isA<CloudDownloadException>()));
    expect(await File('${directory.path}/project.json').readAsString(), before);
  });
  for (final change in [
    {'projectId': 'different-local'},
    {'cloudProjectId': 'different-cloud'},
    {'cloudGroupId': 'cp-1'},
  ]) {
    test('changed binding blocks legacy acknowledgement: $change', () async {
      await ProjectManager.writeProjectJson(directory, {...snapshot, ...change});
      final before = await File('${directory.path}/project.json').readAsString();
      await expectLater(acknowledge(), throwsA(isA<CloudDownloadException>()));
      expect(await File('${directory.path}/project.json').readAsString(), before);
    });
  }
  test('an older receipt cannot lower an acknowledged revision', () async {
    await ProjectManager.writeProjectJson(directory, {...snapshot,
      'cloudDocumentRevision': 6, 'cloudChangeFingerprint': 'newer-baseline'});
    final before = await File('${directory.path}/project.json').readAsString();
    await acknowledge();
    expect(await File('${directory.path}/project.json').readAsString(), before);
  });
  test('shared and wrong-Owner responses cannot acknowledge legacy content', () async {
    final before = await File('${directory.path}/project.json').readAsString();
    for (final fields in [
      {'group_id': 'cp-1', 'member_kind': 'original'},
      {'user_id': 'another-owner'},
      {'local_project_id': 'another-local'},
    ]) {
      await expectLater(acknowledge(fields), throwsA(isA<CloudDownloadException>()));
      expect(await File('${directory.path}/project.json').readAsString(), before);
    }
  });
  test('ordinary workspace uploads preserve their scope', () async {
    await acknowledge({'workspace_id': 'workspace', 'organization_id': 'organization',
      'user_id': 'workspace-owner'});
    final current = await ProjectManager.readProjectJson(directory);
    expect(current['cloudWorkspaceId'], 'workspace');
    expect(current['cloudOrganizationId'], 'organization');
    expect(current['cloudDocumentRevision'], 5);
  });
  test('legacy project and cloud identity aliases remain supported', () async {
    snapshot['project_id'] = snapshot.remove('projectId');
    snapshot['cloud_project_id'] = snapshot.remove('cloudProjectId');
    snapshot['cloud_document_revision'] = snapshot.remove('cloudDocumentRevision');
    await File('${directory.path}/project.json').writeAsString(jsonEncode(snapshot));
    await acknowledge();
    final current = await ProjectManager.readProjectJson(directory);
    expect(current['project_id'], snapshot['project_id']);
    expect(current['cloudProjectId'], 'cp-1');
    expect(current['cloudDocumentRevision'], 5);
  });
  test('ordinary foreign-account copy fallback retains local work', () async {
    await ProjectManager.writeProjectJson(directory,
      {...snapshot, 'cloudAccountId': 'previous-owner', 'tempoBpm': 126});
    await acknowledge({'project_id': 'new-cloud-copy', 'document_revision': 1});
    final current = await ProjectManager.readProjectJson(directory);
    expect(current['cloudProjectId'], 'new-cloud-copy');
    expect(current['cloudAccountId'], 'owner');
    expect(current['tempoBpm'], 126);
    expect(current['cloudDocumentRevision'], 1);
  });
}
