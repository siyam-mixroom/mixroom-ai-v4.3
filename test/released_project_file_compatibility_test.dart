import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/cloud_open_resolver.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/models/entitlement_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('current reader preserves old saved work and unknown base without duplicates', () async {
    final output = Platform.environment['RELEASED_LOCAL_PROJECT_JSON'];
    final bytes = output == null ? utf8.encode(jsonEncode({
      'projectId': 'Owner', 'name': 'Owner', 'createdAt': 1767225600000,
      'tempoBpm': 132, 'cloudProjectId': 'cp-1',
    })) : await File(output).readAsBytes();
    final root = await Directory.systemTemp.createTemp('released_local_reopen_');
    ProjectManager.setRootDirectoryForTesting(root);
    addTearDown(() async {
      ProjectManager.setRootDirectoryForTesting(null); await root.delete(recursive: true);
    });
    final directory = await Directory('${root.path}/Owner').create();
    final file = File('${directory.path}/project.json'); await file.writeAsBytes(bytes);
    final before = await file.stat();
    final first = await ProjectManager.listProjects();
    expect(first, hasLength(1));
    expect(first.single.cloudProjectId, 'cp-1');
    expect(first.single.cloudDocumentRevision, isNull);
    expect(first.single.cloudAccountId, isNull);
    expect(first.single.cloudGroupId, isNull);
    final cloud = CloudProjectAccessItem.fromJson({
      'project_id': 'cp-1', 'group_id': 'cp-1', 'user_id': 'owner',
      'owner_user_id': 'owner', 'member_kind': 'original', 'role': 'owner',
      'status': 'active', 'storage_mode': 'blob_mixroom',
      'document_revision': 6, 'can_write': false,
    });
    expect(resolveLocalOpenAction(project: first.single, cloud: cloud), LocalOpenAction.askUser);
    final document = await ProjectManager.readProjectJson(directory);
    expect(document['tempoBpm'], 132);
    expect(document['projectId'], first.single.projectId);
    expect(document['cloudDocumentRevision'], isNull);
    expect(document['cloudGroupId'], isNull);
    expect(await file.readAsBytes(), bytes);
    expect((await file.stat()).modified, before.modified);
    expect((await ProjectManager.listProjects()).single.projectId, first.single.projectId);
  });
}
