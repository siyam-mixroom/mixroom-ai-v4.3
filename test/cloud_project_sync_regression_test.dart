import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/audio_project_persistence.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/legacy_cloud_project_publication.dart';
import 'package:mixroom/helpers/cloud_project_asset_fingerprint.dart';
import 'package:mixroom/helpers/cloud_project_asset_index.dart';
import 'package:mixroom/helpers/cloud_project_audio_encoding.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/cloud_project_operations.dart';
import 'package:mixroom/helpers/cloud_sync_preferences.dart';
import 'package:mixroom/helpers/cognito_auth_client.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/project_device_storage.dart';
import 'package:mixroom/helpers/project_library_sync.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/models/auth_user_profile.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:path/path.dart' as p;

import 'support/cloud_bundle_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root, project;
  late AuthService auth;
  late _Service service;
  late PathProviderPlatform previousPaths;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('cloud-sync-regression-');
    previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root.path);
    ProjectManager.setRootDirectoryForTesting(root);
    ProjectManager.bindLibraryAccount(() => auth.signedInUser?.userId);
    auth = AuthService(restoreSessionOnInit: false);
    auth.debugPrimeSession(
      user: AuthUserProfile(
        userId: 'account',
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
    service = _Service();
    project = await ProjectManager.createNewProjectDir(name: 'Song');
    // Already-encoded audio exercises the complete upload path without a
    // platform encoder. Cache tests below cover source WAV conversion reuse.
    await File('${project.path}/audio/take.flac').writeAsBytes([1, 2, 3, 4]);
    final source = await ProjectManager.readProjectJson(project);
    source.addAll({
      'cloudProjectId': 'cloud',
      'cloudAccountId': 'account',
      'cloudDocumentRevision': 1,
      'cloudPublishedName': source['name'],
      'cloudPublishedAssetsFingerprint': await cloudProjectAssetsFingerprint(
        project,
        includeCompatibility: true,
        recordBaseline: true,
      ),
    });
    source['cloudChangeFingerprint'] =
        ProjectCompatibilityService.cloudChangeFingerprint(source);
    await ProjectManager.writeProjectJson(project, source);
  });
  tearDown(() async {
    auth.dispose();
    service.close();
    ProjectManager.setRootDirectoryForTesting(null);
    PathProviderPlatform.instance = previousPaths;
    await root.delete(recursive: true);
  });
  Future<ProjectMeta> local() async =>
      (await ProjectManager.listProjects()).single;
  Future<void> sync() async => syncLibraryProject(
    auth: auth,
    service: service,
    local: await local(),
    cloud: service.cloud,
  );

  test('new Personal capacity rejection precedes asset copying and bundling', () async {
    final directory = await ProjectManager.createNewProjectDir(name: 'New Personal');
    await File('${directory.path}/audio/take.flac').writeAsBytes([1, 2, 3, 4]);
    final meta = (await ProjectManager.listProjects()).singleWhere((p) => p.dir.path == directory.path);
    final before = await File('${directory.path}/project.json').readAsString();
    var checked = false;
    await expectLater(syncLibraryProject(auth: auth, service: service, local: meta,
      beforePersonalCreation: () {
        checked = true;
        throw const CloudSharingException('PROJECT_QUOTA_EXCEEDED', 'Full');
      }), throwsA(isA<CloudSharingException>()));
    expect(checked, isTrue);
    expect(service.uploads, 0);
    expect(await File('${directory.path}/project.json').readAsString(), before);
    expect(root.listSync().where((f) => f.path.contains('cloud-save-')), isEmpty);
    expect(await Directory('${directory.path}/.cloud-audio-cache').exists(), isFalse);
  });

  test('a stale unlinked listing cannot block an existing Personal autosave', () async {
    final saved = await ProjectManager.readProjectJson(project);
    final unlinked = Map<String, dynamic>.from(saved)..remove('cloudProjectId');
    await ProjectManager.writeProjectJson(project, unlinked);
    final stale = await local();
    await ProjectManager.writeProjectJson(project, saved);
    await File('${project.path}/audio/take.flac').writeAsBytes([5, 6, 7, 8]);
    await syncLibraryProject(auth: auth, service: service, local: stale, cloud: service.cloud,
      beforePersonalCreation: () => fail('Existing autosaves must bypass creation capacity'));
    expect(service.uploads, 1);
  });

  test('workspace member saves use the project destination, regardless of remembered location', () async {
    await CloudSyncPreferences.saveDefaultWorkspaceId('other-workspace');
    service.workspace = 'studio';
    service.owner = 'producer';
    final source = await ProjectManager.readProjectJson(project);
    source.addAll({
      'cloudWorkspaceId': 'studio',
      'cloudOrganizationId': 'org-studio',
    });
    await ProjectManager.writeProjectJson(project, source);
    await File('${project.path}/audio/take.flac').writeAsBytes([5, 6, 7, 8]);
    await sync();
    expect(service.uploads, 1);
    expect(service.uploadWorkspace, 'studio');
    expect(service.uploadOrganization, 'org-studio');
    expect(
      (await ProjectManager.readProjectJson(project))['cloudWorkspaceId'],
      'studio',
    );
  });

  test('library uploads recover a missing Academy destination from the cloud record', () async {
    service.workspace = 'academy';
    await File('${project.path}/audio/take.flac').writeAsBytes([5, 6, 7, 8]);
    await sync();
    expect(service.uploadWorkspace, 'academy');
    expect(service.uploadOrganization, 'org-studio');
    expect((await ProjectManager.readProjectJson(project))['cloudWorkspaceId'], 'academy');
  });

  test('an incomplete cloud listing preserves the saved Academy destination', () async {
    final listing = service.cloud;
    final source = await ProjectManager.readProjectJson(project);
    source['cloudWorkspaceId'] = 'academy';
    source['cloudOrganizationId'] = 'org-academy';
    await ProjectManager.writeProjectJson(project, source);
    await File('${project.path}/audio/take.flac').writeAsBytes([5, 6, 7, 8]);
    service.workspace = 'academy';
    await syncLibraryProject(auth: auth, service: service, local: await local(), cloud: listing);
    expect(service.uploadWorkspace, 'academy');
    expect(service.uploadOrganization, 'org-academy');
  });

  test('library save reads the revision after a queued editor publication completes', () async {
    final stale = await local();
    final release = await CloudProjectOperations.acquire('legacy-publication', p.normalize(project.absolute.path));
    addTearDown(release);
    final pending = syncLibraryProject(auth: auth, service: service, local: stale, cloud: service.cloud);
    final source = await ProjectManager.readProjectJson(project);
    source['cloudDocumentRevision'] = 2;
    await ProjectManager.writeProjectJson(project, source);
    service.revision = 2;
    release();
    await pending;
    expect(service.uploads, 0);
    expect((await ProjectManager.readProjectJson(project))['cloudDocumentRevision'], 2);
  });

  test('a queued unlinked editor snapshot preserves its Academy destination', () async {
    final directory = await ProjectManager.createNewProjectDir(name: 'Academy draft',
      cloudWorkspaceId: 'academy', cloudOrganizationId: 'org-academy');
    final snapshot = await ProjectManager.readProjectJson(directory);
    snapshot.remove('cloudWorkspaceId');
    snapshot.remove('cloudOrganizationId');
    snapshot['tempoBpm'] = 135;
    await JsonAudioProjectPersistence().saveProjectState(projectDir: directory,
      projectState: snapshot, mode: AudioProjectSaveMode.autosave);
    final saved = await ProjectManager.readProjectJson(directory);
    expect(saved['cloudWorkspaceId'], 'academy');
    expect(saved['cloudOrganizationId'], 'org-academy');
    expect(saved['tempoBpm'], 135);
  });

  test('new workspace destination is persisted before the project can be published', () async {
    final dir = await ProjectManager.createNewProjectDir(
      name: 'Studio draft',
      cloudWorkspaceId: 'studio',
      cloudOrganizationId: 'org-studio',
    );
    final source = await ProjectManager.readProjectJson(dir);
    expect(source['cloudWorkspaceId'], 'studio');
    expect(source['cloudOrganizationId'], 'org-studio');
    expect(source['libraryAccountId'], 'account');
    expect(source['cloudProjectId'], isNull);
    service.workspace = 'studio';
    await File('${dir.path}/audio/take.flac').writeAsBytes([1, 2, 3, 4]);
    final local = (await ProjectManager.listProjects()).singleWhere(
      (item) => item.dir.path == dir.path,
    );
    await syncLibraryProject(auth: auth, service: service, local: local,
      beforePersonalCreation: () => fail('Workspace creation must bypass Personal capacity'));
    expect(service.uploadWorkspace, 'studio');
    expect(service.uploadOrganization, 'org-studio');
  });

  test(
    'read-only workspace projects do not attempt a library upload',
    () async {
      service.workspace = 'studio';
      service.owner = 'producer';
      service.writable = false;
      await File('${project.path}/audio/take.flac').writeAsBytes([5, 6, 7, 8]);
      await expectLater(sync(), throwsA(isA<CloudDownloadException>().having(
        (error) => error.code, 'code', 'ACCESS_DENIED')));
      expect(service.uploads, 0);
    },
  );

  test('new personal projects do not inherit a previously selected studio destination', () async {
    await CloudSyncPreferences.saveDefaultWorkspaceId('studio');
    final dir = await ProjectManager.createNewProjectDir(
      name: 'Personal draft',
    );
    await File('${dir.path}/audio/take.flac').writeAsBytes([1, 2, 3, 4]);
    final projectMeta = (await ProjectManager.listProjects()).singleWhere(
      (item) => item.dir.path == dir.path,
    );
    await syncLibraryProject(auth: auth, service: service, local: projectMeta);
    expect(service.uploadWorkspace, isNull);
    expect(service.uploadOrganization, isNull);
    expect(
      (await ProjectManager.readProjectJson(dir))['cloudWorkspaceId'],
      isNull,
    );
  });

  test('validated rebase revision reaches upload while the disk baseline stays guarded', () async {
    service.revision = 3;
    final operation = CloudDownloadOperation(auth);
    addTearDown(operation.dispose);
    expect(
      await publishLegacyCloudProject(
        operation: operation,
        service: service,
        directory: project,
        expectedRevision: 3,
      ),
      false,
    );
    expect(service.uploads, 1);
    expect(
      (await ProjectManager.readProjectJson(project))['cloudDocumentRevision'],
      4,
    );
  });

  test('unchanged startup repairs a missing asset baseline without announcing a save', () async {
    await File('${project.path}/.cloud-assets.json').delete();
    final activity = <Set<String>>[];
    void observe() =>
        activity.add(Set.of(ProjectManager.cloudProjectSyncInFlight.value));
    ProjectManager.cloudProjectSyncInFlight.addListener(observe);
    addTearDown(
      () => ProjectManager.cloudProjectSyncInFlight.removeListener(observe),
    );
    await sync();
    expect(service.uploads, 0);
    expect(activity, isEmpty);
    expect(
      await hasUnsyncedDeviceChanges(
        await local(),
        'account',
        verifyAssetContents: false,
      ),
      false,
    );
  });

  test('a completed cloud save stays quiet after local opening metadata changes', () async {
    final initial = await ProjectManager.readProjectJson(project);
    initial['ui'] = {'horizontalScrollOffset': 0, 'selectedRow': 0};
    await ProjectManager.writeProjectJson(project, initial);
    await File('${project.path}/audio/take.flac').writeAsBytes([5, 6, 7, 8]);
    await sync();
    expect(service.uploads, 1);
    final saved = await ProjectManager.readProjectJson(project);
    final revision = saved['cloudDocumentRevision'];
    saved['lastOpenedAt'] = DateTime.now().millisecondsSinceEpoch;
    saved['ui'] = {'horizontalScrollOffset': 240, 'selectedRow': 1};
    saved['assistantChat'] = [];
    saved['undoHistory'] = [];
    await JsonAudioProjectPersistence().saveProjectState(
      projectDir: project,
      projectState: saved,
      mode: AudioProjectSaveMode.autosave,
    );
    final activity = <Set<String>>[];
    void observe() => activity.add(Set.of(ProjectManager.cloudProjectSyncInFlight.value));
    ProjectManager.cloudProjectSyncInFlight.addListener(observe);
    addTearDown(() => ProjectManager.cloudProjectSyncInFlight.removeListener(observe));
    // Re-read the persisted library, as startup does, rather than reusing metadata.
    for (var launch = 0; launch < 2; launch++) {
      expect(await hasUnsyncedDeviceChanges(await local(), 'account',
        verifyAssetContents: false), false);
      await sync();
    }
    expect(service.uploads, 1);
    expect(activity, isEmpty);
    expect((await ProjectManager.readProjectJson(project))['cloudDocumentRevision'], revision);
  });

  test('audio-only same-name changes upload once; unchanged library does no upload', () async {
    await sync();
    expect(service.uploads, 0);
    final before = await ProjectManager.readProjectJson(project);
    await File('${project.path}/audio/take.flac').writeAsBytes([5, 6, 7, 8]);
    expect(
      ProjectCompatibilityService.cloudChangeFingerprint(
        await ProjectManager.readProjectJson(project),
      ),
      before['cloudChangeFingerprint'],
    );
    expect(
      await hasUnsyncedDeviceChanges(
        await local(),
        'account',
        verifyAssetContents: false,
      ),
      true,
    );
    service.duringUpload = () async {
      expect(ProjectManager.cloudProjectSyncInFlight.value, contains('cloud'));
    };
    await sync();
    expect(
      ProjectManager.cloudProjectSyncInFlight.value,
      isNot(contains('cloud')),
    );
    expect(service.uploads, 1);
    expect(service.shippedAudio, [5, 6, 7, 8]);
    expect(
      await hasUnsyncedDeviceChanges(
        await local(),
        'account',
        verifyAssetContents: false,
      ),
      false,
    );
    await sync();
    expect(service.uploads, 1);
    expect(
      root.listSync().where((f) => f.path.contains('cloud-save-')),
      isEmpty,
    );
  });

  for (final workspace in ['', 'studio']) {
    test('editor saves retain the synced audio baseline: $workspace', () async {
      service.workspace = workspace;
      final source = await ProjectManager.readProjectJson(project);
      if (workspace.isNotEmpty) {
        source['cloudWorkspaceId'] = workspace;
        source['cloudOrganizationId'] = 'org-studio';
      }
      await ProjectManager.writeProjectJson(project, source);
      await File('${project.path}/audio/take.flac').writeAsBytes([5, 6, 7, 8]);
      await sync();
      final saved = await ProjectManager.readProjectJson(project);
      // The editor builds its musical snapshot independently of the asset index.
      final snapshot = {...source}..remove('cloudPublishedAssetsFingerprint');
      await JsonAudioProjectPersistence().saveProjectState(
        projectDir: project,
        projectState: snapshot,
        mode: AudioProjectSaveMode.autosave,
      );
      expect(
        (await ProjectManager.readProjectJson(
          project,
        ))['cloudDocumentRevision'],
        saved['cloudDocumentRevision'],
      );
      expect(
        await hasUnsyncedDeviceChanges(
          await local(),
          'account',
          requireVerifiedAssets: true,
        ),
        false,
      );
      await sync();
      expect(service.uploads, 1);
    });

    test(
      'a queued editor save keeps its first cloud association: $workspace',
      () async {
        service.workspace = workspace;
        final directory = await ProjectManager.createNewProjectDir(
          name: 'New song',
          cloudWorkspaceId: workspace,
          cloudOrganizationId: workspace.isEmpty ? null : 'org-studio',
        );
        await File('${directory.path}/audio/take.flac')
            .writeAsBytes([1, 2, 3, 4]);
        final snapshot = await ProjectManager.readProjectJson(directory);
        final meta = (await ProjectManager.listProjects()).singleWhere(
          (item) => item.dir.path == directory.path,
        );
        await syncLibraryProject(auth: auth, service: service, local: meta);
        final published = await ProjectManager.readProjectJson(directory);
        snapshot['tempoBpm'] = 142;
        await JsonAudioProjectPersistence().saveProjectState(
          projectDir: directory,
          projectState: snapshot,
          mode: AudioProjectSaveMode.autosave,
        );
        final current = await ProjectManager.readProjectJson(directory);
        for (final key in [
          'libraryAccountId',
          'cloudProjectId',
          'cloudAccountId',
          'cloudDocumentRevision',
          'cloudWorkspaceId',
          'cloudOrganizationId',
          'cloudPublishedAssetsFingerprint',
        ]) {
          expect(current[key], published[key], reason: key);
        }
        expect(current['tempoBpm'], 142);
        expect(
          await hasUnsyncedDeviceChanges(
            (await ProjectManager.listProjects()).singleWhere(
              (item) => item.dir.path == directory.path,
            ),
            'account',
          ),
          true,
        );
        await syncLibraryProject(
          auth: auth,
          service: service,
          local: (await ProjectManager.listProjects()).singleWhere(
            (item) => item.dir.path == directory.path,
          ),
          cloud: service.cloud,
        );
        expect(service.uploads, 2);
        expect(
          (await ProjectManager.readProjectJson(directory))['tempoBpm'],
          142,
        );
      },
    );
  }

  test('audio edited during upload stays pending and retries with the next revision', () async {
    await File('${project.path}/audio/take.flac').writeAsBytes([5, 6, 7, 8]);
    service.duringUpload = () async {
      await File('${project.path}/audio/take.flac').writeAsBytes([9, 8, 7, 6]);
    };
    await sync();
    expect(service.shippedAudio, [5, 6, 7, 8]);
    expect(
      await hasUnsyncedDeviceChanges(
        await local(),
        'account',
        verifyAssetContents: false,
      ),
      true,
    );
    service.duringUpload = null;
    await sync();
    expect(service.uploads, 2);
    expect(service.shippedAudio, [9, 8, 7, 6]);
    expect(
      await hasUnsyncedDeviceChanges(
        await local(),
        'account',
        requireVerifiedAssets: true,
      ),
      false,
    );
  });

  test(
    'missing and newer cloud revisions never overwrite or recreate a project',
    () async {
      await File('${project.path}/audio/take.flac').writeAsBytes([5, 6, 7, 8]);
      await expectLater(
        syncLibraryProject(auth: auth, service: service, local: await local()),
        throwsA(isA<CloudDownloadException>().having(
          (error) => error.code, 'code', 'PROJECT_NOT_FOUND')),
      );
      service.revision = 3;
      await expectLater(sync(), throwsA(isA<CloudSharingException>().having(
        (error) => error.code, 'code', 'REVISION_CONFLICT')));
      expect(service.uploads, 0);
    },
  );

  test(
    'editor upload reports newer local work so it can schedule the next save',
    () async {
      await File('${project.path}/audio/take.flac').writeAsBytes([5, 6, 7, 8]);
      service.duringUpload = () async {
        await File('${project.path}/audio/take.flac')
            .writeAsBytes([9, 8, 7, 6]);
      };
      final operation = CloudDownloadOperation(auth);
      try {
        expect(
          await publishLegacyCloudProject(
            operation: operation,
            service: service,
            directory: project,
          ),
          true,
        );
        service.duringUpload = null;
        expect(
          await publishLegacyCloudProject(
            operation: operation,
            service: service,
            directory: project,
          ),
          false,
        );
      } finally {
        operation.dispose();
      }
    },
  );

  test(
    'legacy project and cloud ID aliases still upload and acknowledge',
    () async {
      final source = await ProjectManager.readProjectJson(project);
      for (final names in [
        ('projectId', 'project_id'),
        ('cloudProjectId', 'cloud_project_id'),
        ('cloudDocumentRevision', 'cloud_document_revision'),
      ]) {
        source[names.$2] = source.remove(names.$1);
      }
      await File('${project.path}/project.json')
          .writeAsString(jsonEncode(source));
      await File('${project.path}/audio/take.flac').writeAsBytes([5, 6, 7, 8]);
      final operation = CloudDownloadOperation(auth);
      try {
        expect(
          await publishLegacyCloudProject(
            operation: operation,
            service: service,
            directory: project,
          ),
          false,
        );
      } finally {
        operation.dispose();
      }
      expect(service.uploads, 1);
      expect(
        (await ProjectManager.readProjectJson(
          project,
        ))['cloudDocumentRevision'],
        2,
      );
    },
  );

  test('account switch during upload prevents late acknowledgement and removes temporary bundle', () async {
    await File('${project.path}/audio/take.flac').writeAsBytes([5, 6, 7, 8]);
    service.duringUpload = () async {
      await auth.signOut();
    };
    await expectLater(sync(), throwsA(isA<CloudDownloadException>()));
    expect(
      (await ProjectManager.readProjectJson(project))['cloudDocumentRevision'],
      1,
    );
    expect(
      root.listSync().where((f) => f.path.contains('cloud-save-')),
      isEmpty,
    );
  });

  test('cached hashes detect same-size edits with restored mtime, additions and deletions', () async {
    final file = File('${project.path}/audio/take.flac');
    final modified = await file.lastModified();
    final first = await (await CloudProjectAssetIndex.read(project))
        .fingerprint(useCache: true);
    await file.writeAsBytes([9, 9, 9, 9]);
    await file.setLastModified(modified);
    final next = await (await CloudProjectAssetIndex.read(project))
        .fingerprint(useCache: true);
    expect(next, isNot(first));
    expect(
      next,
      await cloudProjectAssetsFingerprint(project, includeCompatibility: true),
    );
    final added = File('${project.path}/audio/new.flac');
    await added.writeAsBytes([1]);
    expect(
      await (await CloudProjectAssetIndex.read(project))
          .fingerprint(useCache: true),
      isNot(next),
    );
    await added.delete();
    expect(
      await (await CloudProjectAssetIndex.read(project))
          .fingerprint(useCache: true),
      next,
    );
  });

  test('snapshot refuses a source rewritten during copy', () async {
    final index = await CloudProjectAssetIndex.read(project);
    var changed = false;
    await expectLater(
      index.copyTo(
        Directory('${root.path}/snapshot'),
        check: () {
          if (changed) return;
          changed = true;
          File('${project.path}/audio/take.flac')
              .writeAsBytesSync([9, 8, 7, 6]);
        },
      ),
      throwsA(isA<FileSystemException>()),
    );
  });

  test(
    'logout metadata check is conservative when baseline is missing or damaged',
    () async {
      final current = await local();
      expect(
        await hasUnsyncedDeviceChanges(
          current,
          'account',
          verifyAssetContents: false,
        ),
        false,
      );
      await File('${project.path}/.cloud-assets.json').writeAsString('{broken');
      expect(
        await hasUnsyncedDeviceChanges(
          current,
          'account',
          verifyAssetContents: false,
        ),
        true,
      );
      await File('${project.path}/.cloud-assets.json').delete();
      expect(
        await hasUnsyncedDeviceChanges(
          current,
          'account',
          verifyAssetContents: false,
        ),
        true,
      );
      // A full verification still establishes content equality independently.
      expect(
        await hasUnsyncedDeviceChanges(
          current,
          'account',
          requireVerifiedAssets: true,
        ),
        false,
      );
    },
  );

  test('lossless encoding cache reuses unchanged audio, refreshes edits and rejects damaged entries', () async {
    final source = File('${project.path}/audio/source.wav')
      ..writeAsBytesSync([1, 2, 3]);
    final cache = Directory('${project.path}/.cloud-audio-cache');
    var encodes = 0;
    Future<File> encode() => cachedCloudAudioEncoding(
      source: source,
      cache: cache,
      convert: (output) async {
        encodes++;
        await File(output).writeAsBytes([42, ...await source.readAsBytes()]);
      },
    );
    final first = await encode();
    expect(await (await encode()).readAsBytes(), [42, 1, 2, 3]);
    expect(encodes, 1);
    await first.writeAsBytes([0]);
    expect(await (await encode()).readAsBytes(), [42, 1, 2, 3]);
    expect(encodes, 2);
    await source.writeAsBytes([3, 2, 1]);
    final replacement = await encode();
    expect(await replacement.readAsBytes(), [42, 3, 2, 1]);
    expect(encodes, 3);
    await pruneCloudAudioEncodings(cache, {
      replacement.uri.pathSegments.last.split('.').first,
    });
    expect(cache.listSync().whereType<File>().length, 2);
  });

  test(
    'encoding failure and edits during conversion cannot poison the cache',
    () async {
      final source = File('${project.path}/audio/source.wav')
        ..writeAsBytesSync([1, 2]);
      final cache = Directory('${project.path}/.cloud-audio-cache');
      await expectLater(
        cachedCloudAudioEncoding(
          source: source,
          cache: cache,
          convert: (output) async {
            await File(output).writeAsBytes([1]);
            await source.writeAsBytes([3, 4]);
          },
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(cache.listSync(), isEmpty);
    },
  );

  test('lossless cloud encoding benchmark', () async {
    final file = File('${project.path}/audio/source.wav');
    await file.writeAsBytes(cloudToneWav(duration: const Duration(minutes: 2)));
    final cache = Directory('${project.path}/.cloud-audio-cache');
    var conversions = 0;
    Future<File> encode() => cachedCloudAudioEncoding(
      source: file,
      cache: cache,
      convert: (output) async {
        conversions++;
        final result = await Process.run('ffmpeg', [
          '-nostdin',
          '-v',
          'error',
          '-y',
          '-i',
          file.path,
          '-c:a',
          'flac',
          output,
        ]);
        expect(result.exitCode, 0, reason: result.stderr.toString());
      },
    );
    final cold = Stopwatch()..start();
    await encode();
    cold.stop();
    final warm = Stopwatch()..start();
    final encoded = await encode();
    warm.stop();
    expect(conversions, 1);
    Future<String> pcmHash(File input) async {
      final result = await Process.run('ffmpeg', [
        '-nostdin',
        '-v',
        'error',
        '-i',
        input.path,
        '-f',
        'hash',
        '-hash',
        'sha256',
        '-',
      ]);
      expect(result.exitCode, 0, reason: result.stderr.toString());
      return result.stdout.toString().trim();
    }

    expect(await pcmHash(encoded), await pcmHash(file));
    stdout.writeln(
      '2-minute WAV: first lossless encoding/cache ${cold.elapsedMilliseconds} ms; '
      'cached reuse ${warm.elapsedMilliseconds} ms; PCM hashes match',
    );
  }, skip: !const bool.fromEnvironment('RUN_CLOUD_SYNC_BENCHMARK'));

  test('large asset hash benchmark', () async {
    final bytes = Uint8List(16 * 1024 * 1024);
    final random = Random(206);
    for (var n = 0; n < bytes.length; n++) {
      bytes[n] = random.nextInt(256);
    }
    for (var n = 0; n < 4; n++) {
      await File('${project.path}/audio/large-$n.flac').writeAsBytes(bytes);
    }
    final full = Stopwatch()..start();
    final expected = await cloudProjectAssetsFingerprint(
      project,
      includeCompatibility: true,
    );
    await cloudProjectAssetsFingerprint(project, includeCompatibility: true);
    full.stop();
    final cached = Stopwatch()..start();
    for (var n = 0; n < 2; n++) {
      expect(
        await (await CloudProjectAssetIndex.read(project))
            .fingerprint(useCache: true),
        expected,
      );
    }
    cached.stop();
    final logout = Stopwatch()..start();
    final index = await CloudProjectAssetIndex.read(project);
    await index.saveBaseline(expected);
    expect(await index.matchesBaseline(expected), true);
    logout.stop();
    // Timing is evidence, not a flaky CI threshold.
    stdout.writeln(
      '64 MiB assets: two full SHA passes ${full.elapsedMilliseconds} ms; '
      'two cached checks ${cached.elapsedMilliseconds} ms; logout metadata ${logout.elapsedMilliseconds} ms',
    );
  }, skip: !const bool.fromEnvironment('RUN_CLOUD_SYNC_BENCHMARK'));
}

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getTemporaryPath() async => path;
}

class _Service extends CloudProjectService {
  int uploads = 0, revision = 1;
  String workspace = '', owner = 'account';
  String? uploadWorkspace, uploadOrganization;
  bool writable = true;
  List<int>? shippedAudio;
  Future<void> Function()? duringUpload;
  @override
  Future<CloudProjectAccessSnapshot> listProjects({required AuthService auth}) async =>
      CloudProjectAccessSnapshot(cloudProjects: [cloud],
        summary: CollaborationAccessSummary.fromJson({}), configurable: true,
        storage: CloudProjectStorageSummary.fromJson({}));
  CloudProjectAccessItem get cloud => CloudProjectAccessItem.fromJson({
    'project_id': 'cloud',
    'user_id': owner,
    'workspace_id': workspace,
    'organization_id': workspace.isEmpty ? '' : 'org-studio',
    'can_write': writable,
    'name': 'Song',
    'status': 'active',
    'storage_mode': 'blob_mixroom',
    'document_revision': revision,
  });
  @override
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
    expect(expectedRevision, cloudProjectId == null ? null : revision);
    uploads++;
    uploadWorkspace = workspaceId;
    uploadOrganization = organizationId;
    final archive = ZipDecoder().decodeBytes(await bundleFile.readAsBytes());
    shippedAudio = archive.findFile('audio/take.flac')!.content;
    expect(
      archive.findFile('audio/take.flac')!.compression,
      CompressionType.none,
    );
    final source = jsonDecode(
      utf8.decode(archive.findFile('project.json')!.content),
    );
    expect(source['cloudProjectId'], isNull);
    await duringUpload?.call();
    revision++;
    return CloudProjectUploadResult(
      project: cloud,
      storage: CloudProjectStorageSummary.fromJson({}),
    );
  }
}
