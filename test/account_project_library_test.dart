import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/audio_project_persistence.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/cognito_auth_client.dart';
import 'package:mixroom/models/auth_user_profile.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/cloud_project_asset_fingerprint.dart';
import 'package:mixroom/helpers/cloud_sync_preferences.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/project_device_storage.dart';
import 'package:mixroom/helpers/project_library_paths.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/project_recent_history.dart';
import 'package:mixroom/helpers/project_version_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  String? account;
  late PathProviderPlatform previousPaths;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('account-project-library-');
    previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root.path);
    ProjectManager.setRootDirectoryForTesting(root);
    account = 'account-a';
    ProjectManager.bindLibraryAccount(() => account);
  });
  tearDown(() async {
    ProjectManager.setRootDirectoryForTesting(null);
    PathProviderPlatform.instance = previousPaths;
    await root.delete(recursive: true);
  });

  test(
    'A to B to A preserves files and isolates offline projects and history',
    () async {
      final a = await ProjectManager.createNewProjectDir(name: 'Song');
      final id = await ProjectManager.ensureProjectId(a);
      final history = ProjectRecentHistory(root);
      await history.recordOpened(
        RecentProjectReference(
          kind: 'local',
          localProjectId: id,
          directory: a.absolute.path,
          openedAt: DateTime.now(),
          accountId: account,
        ),
      );
      expect(
        (await ProjectManager.readProjectJson(a))['libraryAccountId'],
        'account-a',
      );
      account = 'account-b';
      expect(await ProjectManager.listProjects(), isEmpty);
      expect(await history.list(account), isEmpty);
      final b = await ProjectManager.createNewProjectDir(name: 'Song');
      expect(a.path, isNot(b.path));
      expect((await ProjectManager.listProjects()).single.dir.path, b.path);
      account = null;
      expect(await ProjectManager.listProjects(), isEmpty);
      expect(await history.list(null), isEmpty);
      await expectLater(ProjectManager.createNewProjectDir(), throwsStateError);
      account = 'account-a';
      expect((await ProjectManager.listProjects()).single.dir.path, a.path);
      expect((await history.list(account)).single.localProjectId, id);
      expect(b.existsSync(), isTrue);
    },
  );

  Directory legacyProject(
    String name, [
    Map<String, dynamic> metadata = const {},
  ]) {
    final directory = Directory('${root.path}/$name')
      ..createSync(recursive: true);
    File('${directory.path}/project.json').writeAsStringSync(
      jsonEncode({
        'projectId': name,
        'name': name,
        'createdAt': 1,
        'lastOpenedAt': 2,
        ...metadata,
      }),
    );
    return directory;
  }

  test('migration silently assigns local-only work to the first signed-in account in place', () async {
    final loose = legacyProject('Old song', {
      'tempoBpm': 147,
      'undoHistory': ['kept'],
    });
    final before = await ProjectManager.readProjectJson(loose);
    final fingerprint = ProjectCompatibilityService.cloudChangeFingerprint(
      before,
    );
    final audio = File('${loose.path}/recording.wav')
      ..writeAsBytesSync([1, 2, 3]);
    final audioStamp = audio.statSync().modified;
    final versions = Directory('${loose.path}/.mixroom_versions')..createSync();
    File('${versions.path}/previous.mixroom').writeAsBytesSync([4, 5, 6]);
    final history = ProjectRecentHistory(root);
    await history.recordOpened(
      RecentProjectReference(
        kind: 'local',
        localProjectId: 'Old song',
        directory: loose.path,
        openedAt: DateTime.utc(2020),
      ),
    );
    account = null;
    expect(await ProjectManager.listProjects(), isEmpty);
    expect(await ProjectManager.readProjectJson(loose), before);
    account = 'account-a';
    final migrated = (await ProjectManager.listProjects()).single;
    expect(migrated.dir.path, loose.path);
    expect(migrated.libraryAccountId, 'account-a');
    expect(await ProjectManager.readProjectJson(loose), {
      ...before,
      'libraryAccountId': 'account-a',
    });
    expect(migrated.sourceFingerprint, fingerprint);
    expect(audio.readAsBytesSync(), [1, 2, 3]);
    expect(audio.statSync().modified, audioStamp);
    expect(File('${versions.path}/previous.mixroom').readAsBytesSync(), [
      4,
      5,
      6,
    ]);
    expect((await history.list(account)).single.localProjectId, 'Old song');
    final metadataStamp = File('${loose.path}/project.json')
        .statSync()
        .modified;
    await ProjectManager.listProjects();
    expect(
      File('${loose.path}/project.json').statSync().modified,
      metadataStamp,
    );
    expect(await ProjectManager.listProjects(includeUnassigned: true), isEmpty);
    account = 'account-b';
    expect(await ProjectManager.listProjects(), isEmpty);
    expect(await history.list(account), isEmpty);
    account = 'account-a';
    expect((await ProjectManager.listProjects()).single.projectId, 'Old song');
  });

  for (final metadata in [
    {'libraryAccountId': 'account-b'},
    {'cloudAccountId': 'account-b'},
    {'cloud_account_id': 'account-b'},
    {'libraryAccountId': '', 'cloudAccountId': 'account-b'},
    {'cloudProjectId': 'unknown-cloud'},
    {'cloud_project_id': 'unknown-cloud'},
    {'cloudGroupId': 'unknown-group'},
    {'cloud_group_id': 'unknown-group'},
    {'cloudOwnerId': 'account-b'},
    {'cloud_owner_id': 'account-b'},
  ]) {
    test(
      'migration preserves existing ownership or cloud linkage: $metadata',
      () async {
        final directory = legacyProject('Linked song', metadata);
        final before = await ProjectManager.readProjectJson(directory);
        expect(await ProjectManager.listProjects(), isEmpty);
        await ProjectManager.listProjects(includeUnassigned: true);
        expect(await ProjectManager.readProjectJson(directory), before);
        if (metadata['libraryAccountId'] == 'account-b' ||
            (!metadata.containsKey('libraryAccountId') &&
                metadata['cloudAccountId'] == 'account-b')) {
          account = 'account-b';
          expect(
            (await ProjectManager.listProjects()).single.projectId,
            'Linked song',
          );
        }
      },
    );
  }

  test('an interrupted migration keeps the first account after restart and another login', () async {
    legacyProject('First song');
    await ProjectManager.listProjects();
    // An unreadable or interrupted project can become available on a later run.
    final remaining = legacyProject('Remaining song');
    ProjectManager.setRootDirectoryForTesting(root);
    account = 'account-b';
    ProjectManager.bindLibraryAccount(() => account);
    expect(await ProjectManager.listProjects(), isEmpty);
    expect(
      (await ProjectManager.readProjectJson(remaining))['libraryAccountId'],
      'account-a',
    );
    account = 'account-a';
    expect(
      (await ProjectManager.listProjects()).map((item) => item.projectId),
      unorderedEquals(['First song', 'Remaining song']),
    );
  });

  test('migration retains every project above the Free local limit and keeps them editable', () async {
    for (var i = 0; i < ProjectManager.maxFreeProjects + 3; i++) {
      legacyProject('Legacy $i');
    }
    final projects = await ProjectManager.listProjects();
    expect(projects, hasLength(ProjectManager.maxFreeProjects + 3));
    expect(
      projects.every((project) => project.libraryAccountId == 'account-a'),
      true,
    );
    expect(
      await ProjectManager.canCreateNew(
        maxProjects: ProjectManager.maxFreeProjects,
      ),
      false,
    );
    final source = await ProjectManager.readProjectJson(projects.first.dir);
    source['tempoBpm'] = 151;
    await ProjectManager.writeProjectJson(projects.first.dir, source);
    expect(
      (await ProjectManager.readProjectJson(projects.first.dir))['tempoBpm'],
      151,
    );
    expect(
      await ProjectManager.listProjects(),
      hasLength(ProjectManager.maxFreeProjects + 3),
    );
  });

  test(
    'concurrent library reads do not divide legacy projects between accounts',
    () async {
      for (var i = 0; i < 4; i++) {
        legacyProject('Legacy $i');
      }
      final first = ProjectManager.listProjects();
      account = 'account-b';
      final second = ProjectManager.listProjects();
      final results = await Future.wait([first, second]);
      expect(results.first, hasLength(4));
      expect(results.last, isEmpty);
      expect(
        results.first.every(
          (project) => project.libraryAccountId == 'account-a',
        ),
        true,
      );
    },
  );

  for (final workspace in ['', 'education']) {
    test(
      'repairs ownership dropped by old editor saves inside the account folder: $workspace',
      () async {
        final directory = await ProjectManager.createNewProjectDir(
          name: 'Missing song',
          cloudWorkspaceId: workspace,
          cloudOrganizationId: workspace.isEmpty ? '' : 'academy',
        );
        final before = await ProjectManager.readProjectJson(directory);
        before.remove('libraryAccountId');
        if (workspace.isNotEmpty)
          before['cloudProjectId'] = 'existing-school-copy';
        final file = File('${directory.path}/project.json');
        await file.writeAsString(jsonEncode(before));
        account = 'account-b';
        expect(await ProjectManager.listProjects(), isEmpty);
        expect(await ProjectManager.readProjectJson(directory), before);
        account = 'account-a';
        expect(
          (await ProjectManager.listProjects()).single.dir.path,
          directory.path,
        );
        expect(await ProjectManager.readProjectJson(directory), {
          ...before,
          'libraryAccountId': 'account-a',
        });
        expect(
          await ProjectManager.listProjects(includeUnassigned: true),
          isEmpty,
        );
      },
    );
  }

  test(
    'account-folder recovery does not overwrite an existing owner',
    () async {
      final directory = await ProjectManager.createNewProjectDir(
        name: 'Known owner',
      );
      final document = await ProjectManager.readProjectJson(directory);
      document['libraryAccountId'] = 'account-b';
      await File('${directory.path}/project.json')
          .writeAsString(jsonEncode(document));
      expect(await ProjectManager.listProjects(), isEmpty);
      expect(await ProjectManager.readProjectJson(directory), document);
    },
  );

  test('private storage moves all files atomically and relocates retained references', () async {
    final old = Directory('${root.path}/Documents/mixroom_projects/Song')
      ..createSync(recursive: true);
    File('${old.path}/project.json').writeAsStringSync('{"projectId":"same"}');
    File('${old.path}/audio.wav').writeAsBytesSync([4, 5, 6]);
    File('${old.parent.path}/Exported.mixroom').writeAsBytesSync([7, 8]);
    final target = Directory('${root.path}/Support/mixroom_projects');
    await openPrivateProjectLibrary(old.parent, target);
    expect(File('${target.path}/Song/audio.wav').readAsBytesSync(), [4, 5, 6]);
    expect(
      File('${target.path}/Song/project.json').readAsStringSync(),
      '{"projectId":"same"}',
    );
    expect(relocateIosLibraryPath(old.path, target), '${target.path}/Song');
    expect(old.existsSync(), isFalse);
    expect(File('${old.parent.path}/Exported.mixroom').readAsBytesSync(), [
      7,
      8,
    ]);
    await openPrivateProjectLibrary(old.parent, target);
    expect(File('${target.path}/Song/audio.wav').existsSync(), isTrue);
  });

  test(
    'an account switch during duplication cancels before allocating a copy',
    () async {
      final original = await ProjectManager.createNewProjectDir(name: 'Song');
      final copying = ProjectManager.duplicateProject(original);
      account = 'account-b';
      await expectLater(copying, throwsStateError);
      expect(await ProjectManager.listProjects(), isEmpty);
      account = 'account-a';
      expect(
        (await ProjectManager.listProjects()).single.dir.path,
        original.path,
      );
    },
  );

  for (final switchAccount in [false, true]) {
    test(
      'restored versions retain their account: switch=$switchAccount',
      () async {
        final original = await ProjectManager.createNewProjectDir(name: 'Song');
        final before = await ProjectManager.readProjectJson(original);
        const store = ProjectVersionStore();
        final version = (await store.maybeCreateSnapshot(
          projectDir: original,
          reason: ProjectVersionReason.manualSave,
          minInterval: Duration.zero,
        ))!;
        final restoring = store.restoreVersionAsCopy(
          projectDir: original,
          versionId: version.id,
        );
        if (switchAccount) {
          account = 'account-b';
          await expectLater(restoring, throwsStateError);
          expect(await ProjectManager.listProjects(), isEmpty);
          account = 'account-a';
          expect(
            (await ProjectManager.listProjects()).single.dir.path,
            original.path,
          );
        } else {
          final restored = await restoring;
          expect(
            (await ProjectManager.readProjectJson(
              restored,
            ))['libraryAccountId'],
            'account-a',
          );
          account = 'account-b';
          expect(await ProjectManager.listProjects(), isEmpty);
        }
        expect(await ProjectManager.readProjectJson(original), before);
      },
    );
  }

  test('independent copies use the chosen location without retaining source cloud links', () async {
    final original = await ProjectManager.createNewProjectDir(name: 'Studio source',
      cloudWorkspaceId: 'studio', cloudOrganizationId: 'org-studio');
    final document = await ProjectManager.readProjectJson(original);
    document['cloudProjectId'] = 'source-cloud';
    document['cloudDocumentRevision'] = 8;
    await ProjectManager.writeProjectJson(original, document);
    final copy = await ProjectManager.duplicateProject(original,
      cloudWorkspaceId: 'education', cloudOrganizationId: 'org-education');
    final personal = await ProjectManager.duplicateProject(original);
    final copied = await ProjectManager.readProjectJson(copy);
    expect(copied['cloudWorkspaceId'], 'education');
    expect(copied['cloudOrganizationId'], 'org-education');
    expect(copied['cloudProjectId'], isNull);
    expect(copied['cloudDocumentRevision'], isNull);
    expect(copied['libraryAccountId'], 'account-a');
    expect((await ProjectManager.readProjectJson(personal))['cloudWorkspaceId'], isNull);
    expect(await ProjectManager.readProjectJson(original), document);
  });

  test(
    'import creates an independent identity in the receiving account',
    () async {
      final incoming = {
        'projectId': 'original',
        'name': 'Portable song',
        'libraryAccountId': 'account-a',
        'cloudProjectId': 'foreign-cloud',
        'cloudAccountId': 'account-a',
        'cloudGroupId': 'foreign-group',
        'tracks': [],
      };
      final bytes = utf8.encode(jsonEncode(incoming));
      final archive = Archive()
        ..addFile(ArchiveFile('project.json', bytes.length, bytes));
      final bundle = File('${root.path}/portable.mixroom')
        ..writeAsBytesSync(ZipEncoder().encode(archive));
      account = 'account-b';
      final imported = await ProjectBundleImport.importMixroomBundle(
        bundleFile: bundle,
        audioStrategy: ImportAudioStrategy.keepAsBundled,
        cloudWorkspaceId: 'education', cloudOrganizationId: 'org-education',
      );
      final source = await ProjectManager.readProjectJson(imported);
      expect(source['cloudWorkspaceId'], 'education');
      expect(source['cloudOrganizationId'], 'org-education');
      expect(source['libraryAccountId'], 'account-b');
      expect(source['projectId'], isNot('original'));
      expect(source.containsKey('cloudProjectId'), isFalse);
      expect(source.containsKey('cloudGroupId'), isFalse);
    },
  );

  test(
    'queued editor saves preserve library membership without dirtying music',
    () async {
      final directory = await ProjectManager.createNewProjectDir();
      final source = await ProjectManager.readProjectJson(directory);
      final fingerprint = ProjectCompatibilityService.cloudChangeFingerprint(
        source,
      );
      source.remove('libraryAccountId');
      expect(
        ProjectCompatibilityService.cloudChangeFingerprint(source),
        fingerprint,
      );
      await JsonAudioProjectPersistence().saveProjectState(projectDir: directory,
        projectState: source, mode: AudioProjectSaveMode.autosave);
      expect(
        (await ProjectManager.readProjectJson(directory))['libraryAccountId'],
        account,
      );
    },
  );

  test('cleanup detects local edits, changed audio, missing baselines and active sync', () async {
    final directory = await ProjectManager.createNewProjectDir();
    var source = await ProjectManager.readProjectJson(directory);
    source['cloudProjectId'] = 'cloud';
    source['cloudChangeFingerprint'] =
        ProjectCompatibilityService.cloudChangeFingerprint(source);
    source['cloudPublishedName'] = source['name'];
    await ProjectManager.writeProjectJson(directory, source);
    var project = (await ProjectManager.listProjects()).single;
    expect(await hasUnsyncedDeviceChanges(project, account!), isFalse);
    expect(
      await hasUnsyncedDeviceChanges(
        project,
        account!,
        requireVerifiedAssets: true,
      ),
      isTrue,
    );
    source['cloudPublishedAssetsFingerprint'] =
        await cloudProjectAssetsFingerprint(
          directory,
          includeCompatibility: true,
        );
    await ProjectManager.writeProjectJson(directory, source);
    project = (await ProjectManager.listProjects()).single;
    expect(
      await hasUnsyncedDeviceChanges(
        project,
        account!,
        requireVerifiedAssets: true,
      ),
      isFalse,
    );
    File('${directory.path}/audio/new.wav').writeAsBytesSync([9]);
    expect(
      await hasUnsyncedDeviceChanges(
        project,
        account!,
        requireVerifiedAssets: true,
      ),
      isTrue,
    );
    File('${directory.path}/audio/new.wav').deleteSync();
    source = await ProjectManager.readProjectJson(directory);
    source['tempoBpm'] = 143;
    await ProjectManager.writeProjectJson(directory, source);
    expect(await hasUnsyncedDeviceChanges(project, account!), isTrue);
  });

  test('cloud-sync preferences do not cross accounts', () async {
    await CloudSyncPreferences.saveDefaultWorkspaceId('studio-a');
    account = 'account-b';
    expect(await CloudSyncPreferences.loadDefaultWorkspaceId(), isEmpty);
    account = 'account-a';
    expect(await CloudSyncPreferences.loadDefaultWorkspaceId(), 'studio-a');
  });

  for (final (workspace, dirty) in [
    (false, false),
    (false, true),
    (true, false),
    (true, true),
  ]) {
    test(
      'Remove from Device workspace=$workspace ${dirty ? 'protects unsynced work' : 'clears local files and history, keeps cloud identity'}',
      () async {
        final auth = AuthService(restoreSessionOnInit: false);
        addTearDown(auth.dispose);
        auth.debugPrimeSession(
          user: AuthUserProfile(
            userId: account!,
            email: 'a@example.com',
            displayName: 'A',
            provider: AuthProviderType.email,
            emailVerified: true,
            createdAt: DateTime(2026),
          ),
          tokens: CognitoTokens(
            accessToken: 'access',
            idToken: 'id',
            refreshToken: 'refresh',
            expiresAtUtc: DateTime.now().toUtc().add(const Duration(hours: 1)),
          ),
        );
        final directory = await ProjectManager.createNewProjectDir(
          name: 'Device copy',
        );
        File('${directory.path}/audio/take.wav').writeAsBytesSync([1, 2, 3]);
        File('${directory.path}/comments.json')
            .writeAsStringSync('local history');
        Directory('${directory.path}/.mixroom_versions').createSync();
        File('${directory.path}/.mixroom_versions/previous.mixroom')
            .writeAsBytesSync([1, 2, 3]);
        Directory('${directory.path}/.cloud-audio-cache').createSync();
        File('${directory.path}/.cloud-audio-cache/encoding.flac')
            .writeAsBytesSync([4, 5, 6]);
        final source = await ProjectManager.readProjectJson(directory);
        source['cloudProjectId'] = 'cloud';
        source['cloudDocumentRevision'] = 1;
        source['cloudChangeFingerprint'] =
            ProjectCompatibilityService.cloudChangeFingerprint(source);
        source['cloudPublishedAssetsFingerprint'] =
            await cloudProjectAssetsFingerprint(
              directory,
              includeCompatibility: true,
            );
        if (dirty) source['tempoBpm'] = 150;
        await ProjectManager.writeProjectJson(directory, source);
        final project = (await ProjectManager.listProjects()).single;
        final service = _StorageService(
          workspace ? 'colleague' : account!,
          workspace: workspace ? 'studio' : '',
        );
        addTearDown(service.close);
        final removal = removeProjectFromDevice(
          auth: auth,
          service: service,
          project: project,
        );
        if (dirty) {
          await expectLater(removal, throwsStateError);
          expect(File('${directory.path}/audio/take.wav').readAsBytesSync(), [
            1,
            2,
            3,
          ]);
        } else {
          await removal;
          expect(directory.existsSync(), isFalse);
          expect(await ProjectManager.listProjects(), isEmpty);
          expect(
            Directory('${root.path}/.device-history').existsSync(),
            isFalse,
          );
          expect(
            (await service.listProjects(auth: auth))
                .cloudProjects
                .single
                .projectId,
            'cloud',
          );
        }
      },
    );
  }
}

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getTemporaryPath() async => path;
}

class _StorageService extends CloudProjectService {
  _StorageService(this.account, {this.workspace = ''});
  final String account;
  final String workspace;
  @override
  Future<CloudProjectAccessSnapshot> listProjects({
    required AuthService auth,
  }) async => CloudProjectAccessSnapshot(
    configurable: false,
    storage: CloudProjectStorageSummary.fromJson({}),
    cloudProjects: [
      CloudProjectAccessItem.fromJson({
        'project_id': 'cloud',
        'user_id': account,
        'workspace_id': workspace,
        'can_write': workspace.isEmpty,
        'name': 'Device copy',
        'status': 'active',
        'storage_mode': 'blob_mixroom',
        'document_revision': 1,
      }),
    ],
    summary: const CollaborationAccessSummary(
      organizationCount: 0,
      workspaceCount: 0,
      cloudProjectCount: 1,
    ),
  );
}
