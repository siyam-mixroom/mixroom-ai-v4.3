import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/daw_project_copy.dart';
import 'package:mixroom/helpers/project_account_mismatch.dart';
import 'package:mixroom/helpers/project_library_sync.dart';
import 'package:mixroom/helpers/project_comments_portability.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Existing platform seam; all files belong to this test operation.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'support/cloud_bundle_fixture.dart';
import 'support/cloud_download_fixture.dart';
import 'support/project_comments_fixture.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getTemporaryPath() async => '$root/tmp';
}

Future<Map<String, Object>> inventory(Directory source) async => {
  await for (final entity in source.list(recursive: true, followLinks: false))
    entity.path.substring(source.path.length): (
      (await entity.stat()).modified.microsecondsSinceEpoch,
      entity is File
          ? sha256.convert(await entity.readAsBytes()).toString()
          : 'directory',
    ),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late PathProviderPlatform paths;
  late AuthService auth;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    auth = downloadAuth();
    root = await Directory.systemTemp.createTemp('daw_independent_copy_');
    await Directory('${root.path}/tmp').create();
    paths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root.path);
    ProjectManager.setRootDirectoryForTesting(
      Directory('${root.path}/projects'),
    );
  });
  tearDown(() async {
    auth.dispose();
    ProjectManager.setRootDirectoryForTesting(null);
    PathProviderPlatform.instance = paths;
    await root.delete(recursive: true);
  });

  Future<(Directory, DawProjectAccessPolicy)> source({
    bool plugin = false,
    bool compatible = false,
    bool stale = false,
  }) async {
    final bundle = await createCloudBundle(
      root,
      plugin: plugin,
      compatible: compatible,
      stale: stale,
    );
    final directory = await ProjectBundleImport.importMixroomBundle(
      bundleFile: bundle,
      audioStrategy: ImportAudioStrategy.keepAsBundled,
    );
    final json = await ProjectManager.readProjectJson(directory);
    if (stale) json['tempoBpm'] = 134;
    json.addAll({
      'cloudAccountId': 'owner',
      'cloudGroupId': 'group',
      'cloudProjectId': 'shared',
      'cloudDocumentRevision': 3,
      'cloudRole': 'viewer',
      'familyId': 'family',
      'mixKind': 'original',
      'undoHistory': {'cloudProjectId': 'shared'},
    });
    await ProjectManager.writeProjectJson(directory, json);
    final access = DawProjectAccessPolicy.shared(
      DawProjectAccessContext.fromAuthorization(
        auth: auth,
        authorization: {
          'role': 'viewer',
          'owner_user_id': 'someone-else',
          'group_id': 'group',
          'project_id': 'shared',
          'revision': 3,
        },
        ownerDisplayName: 'Samuel',
      ),
      auth,
    );
    await access.validateProject(directory);
    addTearDown(access.dispose);
    for (final name in [
      '.mixroom_recovery',
      '.mixroom_undo',
      '.mixroom_versions',
    ]) {
      await Directory('${directory.path}/$name').create();
      await File('${directory.path}/$name/old.json')
          .writeAsString(jsonEncode(json));
    }
    return (directory, access);
  }

  test('canonical copy has new identity and no source associations or inherited histories', () async {
    final (directory, access) = await source(plugin: true, compatible: true);
    final before = await inventory(directory);
    final original = await ProjectManager.readProjectJson(directory);
    final copy = await saveIndependentDawProjectCopy(
      source: directory,
      access: access,
      maxProjects: 10,
      useCompatibleAudio: false,
    );
    final json = await ProjectManager.readProjectJson(copy);
    expect(json['projectId'], isNot(original['projectId']));
    expect(json.keys.any((key) => key.startsWith('cloud')), false);
    for (final key in [
      'familyId',
      'mixKind',
      'forkedFromProjectId',
      'undoHistory',
    ]) {
      expect(json.containsKey(key), false);
    }
    expect(json['master'], original['master']);
    for (final name in [
      '.mixroom_recovery',
      '.mixroom_undo',
      '.mixroom_versions',
    ]) {
      expect(await Directory('${copy.path}/$name').exists(), false);
    }
    expect(await inventory(directory), before);
  });
  test('account mismatch copy can enter normal cloud saving', () async {
    final (directory, _) = await source();
    final original = await ProjectManager.readProjectJson(directory);
    original['cloudAccountId'] = 'other-account';
    await ProjectManager.writeProjectJson(directory, original);
    await File('${directory.path}/comments.json').writeAsString('private');
    ProjectManager.bindLibraryAccount(() => 'owner');
    final operation = CloudDownloadOperation(auth);
    addTearDown(operation.dispose);

    final copy = await copyAccountMismatchProject(
      source: directory, operation: operation, maxProjects: 10,
    );
    final copied = await ProjectManager.readProjectJson(copy);
    expect(copied['libraryAccountId'], 'owner');
    expect(copied['cloudAccountId'], isNull);
    expect(await File('${copy.path}/comments.json').exists(), isFalse);
    final local = (await ProjectManager.listProjects())
        .singleWhere((project) => project.dir.path == copy.path);
    final service = CloudProjectService();
    addTearDown(service.close);
    final reachedCloudCreation = StateError('reached cloud creation');
    await expectLater(
      syncLibraryProject(
        auth: auth, service: service, local: local,
        beforePersonalCreation: () => throw reachedCloudCreation,
      ),
      throwsA(same(reachedCloudCreation)),
    );
  });
  test('rendered copy promotes WAV assets only to destination and preserves canonical plugin state', () async {
    final (directory, access) = await source(plugin: true, compatible: true);
    final before = await inventory(directory);
    final copy = await saveIndependentDawProjectCopy(
      source: directory,
      access: access,
      maxProjects: 10,
      useCompatibleAudio: true,
      cloudWorkspaceId: 'education', cloudOrganizationId: 'school',
    );
    final json = await ProjectManager.readProjectJson(copy);
    expect(json['cloudWorkspaceId'], 'education');
    expect(json['cloudOrganizationId'], 'school');
    expect(json['cloudProjectId'], isNull);
    for (final track in json['tracks'] as List) {
      expect(
        await File('${copy.path}/audio/${track['fileName']}').exists(),
        true,
      );
    }
    expect(
      (json['master'] as Map)['effects'],
      isNot(
        (await ProjectManager.readProjectJson(directory))['master']['effects'],
      ),
    );
    expect(await inventory(directory), before);
  });
  for (final stale in [false, true]) {
    test('missing or stale compatibility refuses a rendered copy', () async {
      final (directory, access) = await source(
        plugin: true,
        compatible: stale,
        stale: stale,
      );
      final before = await inventory(directory);
      await expectLater(
        saveIndependentDawProjectCopy(
          source: directory,
          access: access,
          maxProjects: 10,
          useCompatibleAudio: true,
        ),
        throwsStateError,
      );
      expect(await ProjectManager.listProjects(), hasLength(1));
      expect(await inventory(directory), before);
    });
  }
  test('canonical copy never marks stale renders as current', () async {
    final (directory, access) = await source(
      plugin: true,
      compatible: true,
      stale: true,
    );
    final before = await inventory(directory);
    final copy = await saveIndependentDawProjectCopy(
      source: directory,
      access: access,
      maxProjects: 10,
      useCompatibleAudio: false,
    );
    expect(await ProjectCompatibilityService.isCurrent(copy), false);
    expect(
      await ProjectCompatibilityService.directoryFor(copy).exists(),
      false,
    );
    final json = await ProjectManager.readProjectJson(copy);
    expect(ProjectCompatibilityService.inspect(json).needsPluginAudio, true);
    expect(json.keys.any((key) => key.startsWith('cloud')), false);
    expect(await inventory(directory), before);
    access.dispose();
  });
  test('copy limits and invalidated sessions create no destination', () async {
    final (directory, access) = await source();
    final before = await inventory(directory);
    await expectLater(
      saveIndependentDawProjectCopy(
        source: directory,
        access: access,
        maxProjects: 1,
        useCompatibleAudio: false,
      ),
      throwsStateError,
    );
    access.dispose();
    await expectLater(
      saveIndependentDawProjectCopy(
        source: directory,
        access: access,
        maxProjects: 10,
        useCompatibleAudio: false,
      ),
      throwsA(isA<ProjectAccessDenied>()),
    );
    expect(await ProjectManager.listProjects(), hasLength(1));
    expect(await inventory(directory), before);
  });
  test(
    'disposal while waiting for the source lock commits no late copy',
    () async {
      final (directory, access) = await source();
      final before = await inventory(directory);
      final entered = Completer<void>(), release = Completer<void>();
      final blocker = ProjectFileOperations.exclusive(directory, () async {
        entered.complete();
        await release.future;
      });
      await entered.future;
      final copying = saveIndependentDawProjectCopy(
        source: directory,
        access: access,
        maxProjects: 10,
        useCompatibleAudio: false,
      );
      final denied = expectLater(copying, throwsA(isA<ProjectAccessDenied>()));
      access.dispose();
      release.complete();
      await blocker;
      await denied;
      expect(await ProjectManager.listProjects(), hasLength(1));
      expect(await inventory(directory), before);
    },
  );
  test('failed asset promotion removes only its destination', () async {
    final (directory, access) = await source(plugin: true, compatible: true);
    // The manifest is current, but its projection references a missing render.
    final projection = File('${directory.path}/compatibility/project.json');
    final json =
        jsonDecode(await projection.readAsString()) as Map<String, dynamic>;
    (json['tracks'] as List).first['fileName'] =
        'compatibility/audio/absent.wav';
    await projection.writeAsString(jsonEncode(json));
    final before = await inventory(directory);
    await expectLater(
      saveIndependentDawProjectCopy(
        source: directory,
        access: access,
        maxProjects: 10,
        useCompatibleAudio: true,
      ),
      throwsA(anyOf(isA<StateError>(), isA<FileSystemException>())),
    );
    expect(await ProjectManager.listProjects(), hasLength(1));
    expect(await inventory(directory), before);
  });
  test('bundle export strips associations in main and compatibility JSON without changing source', () async {
    final (directory, _) = await source(plugin: true, compatible: true);
    final before = await inventory(directory);
    final output = await ProjectBundle.exportMixroomBundle(
      projectDir: directory,
      audioMode: BundleAudioMode.preserveAsIs,
      independent: true,
    );
    final archive = ZipDecoder().decodeBytes(await File(output).readAsBytes());
    for (final file in archive.files.where(
      (file) => file.name.endsWith('project.json'),
    )) {
      final json = jsonDecode(utf8.decode(file.content as List<int>)) as Map;
      expect(json.keys.any((key) => '$key'.startsWith('cloud')), false);
      expect(json.containsKey('undoHistory'), false);
      expect(json.containsKey('familyId'), false);
    }
    expect(await inventory(directory), before);
  });
  test(
    'rendered cloud copy retains discussion without inventing clip geometry',
    () async {
      final (directory, access) = await source(plugin: true, compatible: true);
      final json = await ProjectManager.readProjectJson(directory);
      final thread = ProjectCommentThread.fromJson({
        ...commentThreadJson(),
        'anchor': {
          'type': 'clip',
          'clipRef': 'clip-1',
          'sourcePosition': {'unit': 'microseconds', 'value': 10000},
        },
        'creationContext': {
          ...commentThread().creationContext.toJson(),
          'clipRef': 'clip-1',
        },
      });
      final snapshot = ProjectCommentsPortableSnapshot(
        source: directory,
        document: ProjectCommentsDocument(
          documentId: commentDocumentId,
          threads: [thread],
        ),
        sourceBinding: projectCommentsSourceBinding(json),
        requireCurrent: access.requireCurrentSession,
      );
      final before = await inventory(directory);
      final copy = await saveIndependentDawProjectCopy(
        source: directory,
        access: access,
        maxProjects: 10,
        useCompatibleAudio: true,
        commentsSnapshot: snapshot,
      );
      final state = (await const ProjectCommentsStore().load(copy)).state!;
      expect(
        state.document.threads.single.toJson()['locationUnavailable'],
        true,
      );
      expect(
        state.document.threads.single.anchor.toJson(),
        thread.anchor.toJson(),
      );
      expect(
        state.document.threads.single.creationContext.toJson(),
        thread.creationContext.toJson(),
      );
      expect(
        state.document.threads.single.messages.single.provenance,
        ProjectCommentProvenance.imported,
      );
      expect(await inventory(directory), before);
    },
  );
}
