import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/audio_project_persistence.dart';
import 'package:mixroom/helpers/cloud_project_cache.dart';
import 'package:mixroom/helpers/cloud_project_import_context.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/project_device_storage.dart';
// Test the platform seam already provided by path_provider.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/cloud_bundle_fixture.dart';
import 'support/cloud_download_fixture.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getTemporaryPath() async => '$root/tmp';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$root/docs';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late PathProviderPlatform oldPaths;
  late AuthService auth;
  late File bundle;
  late CloudProjectService service;
  late VerifiedCloudProjectCache cache;
  int revision = 5;
  int manifests = 0;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('verified_cloud_cache_');
    await Directory('${root.path}/tmp').create();
    oldPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root.path);
    ProjectManager.setRootDirectoryForTesting(
      Directory('${root.path}/projects'),
    );
    auth = downloadAuth();
    revision = 5;
    manifests = 0;
    bundle = await createCloudBundle(root);
    service = CloudProjectService(
      authenticatedDownloadsEnabled: true,
      downloadGatewayUrl: 'https://gateway.test',
      httpClient: DownloadTestClient((r) async {
        final bytes = await bundle.readAsBytes();
        final manifest = downloadManifest(bytes, {'revision': revision});
        if (r.method == 'POST') {
          manifests++;
          return downloadJson(manifest);
        }
        return downloadContent(bytes, manifest);
      }),
    );
    cache = VerifiedCloudProjectCache(service);
  });
  tearDown(() async {
    service.close();
    auth.dispose();
    ProjectManager.setRootDirectoryForTesting(null);
    PathProviderPlatform.instance = oldPaths;
    await root.delete(recursive: true);
  });
  Future<Directory> open({
    ProjectMeta? local,
    int? maxProjects,
    Future<void> Function(Directory)? beforeUpdate,
  }) async {
    final operation = CloudDownloadOperation(auth);
    try {
      return await cache.downloadAndCommit(
        auth: auth,
        cloud: downloadProject({'document_revision': revision}),
        operation: operation,
        audioStrategy: ImportAudioStrategy.keepAsBundled,
        local: local,
        maxProjects: maxProjects,
        beforeUpdate: beforeUpdate,
      );
    } finally {
      operation.dispose();
    }
  }

  test(
    'first import commits tuple, bytes, revision and fingerprint together',
    () async {
      final dir = await open();
      final json = await ProjectManager.readProjectJson(dir);
      expect(json['cloudAccountId'], 'owner');
      expect(json['cloudGroupId'], 'cp-1');
      expect(json['cloudProjectId'], 'cp-1');
      expect(json['cloudDocumentRevision'], 5);
      expect(await hasUnsyncedDeviceChanges((await ProjectManager.listProjects()).single,
          'owner', verifyAssetContents: false), false);
      expect(
        json['cloudChangeFingerprint'],
        ProjectCompatibilityService.cloudChangeFingerprint(json),
      );
      expect(
        await File('${dir.path}/audio/tone.wav').readAsBytes(),
        cloudToneWav(),
      );
      expect(await Directory('${root.path}/tmp').list().toList(), isEmpty);
      expect(
        (await ProjectManager.listProjects()).single.cloudAccountId,
        'owner',
      );
    },
  );
  test('repeated and concurrent opens create one local project', () async {
    final results = await Future.wait([open(), open(), open()]);
    expect(results.map((d) => d.path).toSet().length, 1);
    expect(await ProjectManager.listProjects(), hasLength(1));
    expect(manifests, 1);
  });
  test(
    'newer publication updates in place and preserves family and local ID',
    () async {
      final dir = await open();
      final old = await ProjectManager.readProjectJson(dir);
      old['familyId'] = 'local-family';
      old['mixKind'] = 'original';
      await ProjectManager.writeProjectJson(dir, old);
      bundle = await createCloudBundle(root, label: 'Second revision');
      revision = 6;
      final updated = await open(
        local: (await ProjectManager.listProjects()).single,
        maxProjects: 1,
      );
      final json = await ProjectManager.readProjectJson(updated);
      expect(updated.path, dir.path);
      expect(json['projectId'], old['projectId']);
      expect(json['familyId'], 'local-family');
      expect(json['cloudDocumentRevision'], 6);
      expect(await hasUnsyncedDeviceChanges((await ProjectManager.listProjects()).single,
          'owner', verifyAssetContents: false), false);
      expect((json['tracks'] as List).single['label'], 'Second revision');
      expect(await ProjectManager.listProjects(), hasLength(1));
    },
  );
  test('work changed during download is kept with the old revision', () async {
    final dir = await open();
    final meta = (await ProjectManager.listProjects()).single;
    bundle = await createCloudBundle(root, label: 'Second revision');
    revision = 6;
    await expectLater(
      open(
        local: meta,
        beforeUpdate: (dir) async {
          final json = await ProjectManager.readProjectJson(dir);
          json['tempoBpm'] = 150;
          await ProjectManager.writeProjectJson(dir, json);
        },
      ),
      throwsA(isA<CloudDownloadException>()),
    );
    final kept = await ProjectManager.readProjectJson(dir);
    expect(kept['tempoBpm'], 150);
    expect(kept['cloudDocumentRevision'], 5);
    expect((kept['tracks'] as List).single['label'], 'First revision');
  });
  test(
    'account change before commit rolls back and creates no new association',
    () async {
      final dir = await open();
      final meta = (await ProjectManager.listProjects()).single;
      final oldJson = await File('${dir.path}/project.json').readAsString();
      bundle = await createCloudBundle(root, label: 'Second revision');
      revision = 6;
      await expectLater(
        open(
          local: meta,
          beforeUpdate: (_) async {
            auth.debugPrimeSession(
              user: downloadUser('other'),
              tokens: downloadTokens(session: 'other'),
            );
          },
        ),
        throwsA(isA<CloudDownloadException>()),
      );
      expect(await File('${dir.path}/project.json').readAsString(), oldJson);
      expect(
        await File('${dir.path}/audio/tone.wav').readAsBytes(),
        cloudToneWav(),
      );
    },
  );
  test('independent copies strip the tuple and metadata does not change fingerprints', () async {
    final dir = await open();
    final json = await ProjectManager.readProjectJson(dir);
    final signal = ProjectCompatibilityService.sourceFingerprint(json);
    final changes = ProjectCompatibilityService.cloudChangeFingerprint(json);
    ProjectManager.stripCloudSyncMetadata(json);
    expect(json.containsKey('cloudAccountId'), false);
    expect(json.containsKey('cloudGroupId'), false);
    expect(ProjectCompatibilityService.sourceFingerprint(json), signal);
    expect(ProjectCompatibilityService.cloudChangeFingerprint(json), changes);
    final copy = await ProjectManager.duplicateProject(dir);
    final copyJson = await ProjectManager.readProjectJson(copy);
    final exported = await ProjectBundle.exportMixroomBundle(
      projectDir: dir,
      audioMode: BundleAudioMode.preserveAsIs,
    );
    final exportedJson =
        (await ProjectBundle.readCanonicalProjectJsonFromBundle(
          File(exported),
        ))!;
    for (final independent in [copyJson, exportedJson]) {
      for (final field in [
        'cloudProjectId',
        'cloudAccountId',
        'cloudGroupId',
        'cloudDocumentRevision',
      ]) {
        expect(independent.containsKey(field), false, reason: field);
      }
    }
    expect(
      copyJson['projectId'],
      isNot((await ProjectManager.readProjectJson(dir))['projectId']),
    );
    expect((await ProjectManager.readProjectJson(dir))['cloudGroupId'], 'cp-1');
    expect(
      await File('${copy.path}/audio/tone.wav').readAsBytes(),
      cloudToneWav(),
    );
  });
  test('another account/group and bundled local ID cannot establish a cache association', () async {
    final dir = await open();
    final meta = (await ProjectManager.listProjects()).single;
    expect(matchesGroupedCloudCache(meta, downloadProject(), 'other'), false);
    expect(
      matchesGroupedCloudCache(
        meta,
        downloadProject({'group_id': 'different'}),
        'owner',
      ),
      false,
    );
    expect(
      matchesGroupedCloudCache(
        meta,
        downloadProject({
          'project_id': 'different',
          'local_project_id': meta.projectId,
        }),
        'owner',
      ),
      false,
    );
    expect(dir.existsSync(), true);
    final legacy = await ProjectManager.readProjectJson(dir);
    legacy.remove('cloudAccountId');
    legacy.remove('cloudGroupId');
    await ProjectManager.writeProjectJson(dir, legacy);
    revision = 6;
    await open(local: (await ProjectManager.listProjects()).single);
    final upgraded = await ProjectManager.readProjectJson(dir);
    expect(upgraded['cloudAccountId'], 'owner');
    expect(upgraded['cloudGroupId'], 'cp-1');
    expect(upgraded['cloudDocumentRevision'], 6);
    expect(upgraded['projectId'], legacy['projectId']);
    expect(await ProjectManager.listProjects(), hasLength(1));
  });
  for (final stale in [false, true]) {
    test(
      'plugin state preserved; ${stale ? 'stale renders blocked' : 'valid WAV projection opens'}',
      () async {
        bundle = await createCloudBundle(
          root,
          plugin: true,
          compatible: true,
          stale: stale,
        );
        final dir = await open();
        final json = await ProjectManager.readProjectJson(dir);
        expect(jsonEncode(json['master']), contains('canonical-plugin-state'));
        final native = await ProjectCompatibilityService.resolveForOpen(
          projectDir: dir,
          sourceProject: json,
          canHostExternalPlugins: true,
          hasPlugin: (_) => true,
        );
        expect(native.usingCompatibleAudio, false);
        expect(native.playableOnThisDevice, true);
        final missing = await ProjectCompatibilityService.resolveForOpen(
          projectDir: dir,
          sourceProject: json,
          canHostExternalPlugins: false,
          hasPlugin: (_) => false,
        );
        expect(missing.usingCompatibleAudio, !stale);
        expect(missing.playableOnThisDevice, !stale);
        if (!stale) {
          expect(missing.projectState['cloudGroupId'], 'cp-1');
          expect(
            await File('${dir.path}/compatibility/audio/master.wav')
                .readAsBytes(),
            cloudToneWav(),
          );
        }
      },
    );
  }
  test(
    'a late editor save cannot replace a newer grouped cache revision',
    () async {
      final dir = await open();
      final old = await ProjectManager.readProjectJson(dir);
      bundle = await createCloudBundle(root, label: 'Second revision');
      revision = 6;
      await open(local: (await ProjectManager.listProjects()).single);
      await expectLater(
        JsonAudioProjectPersistence().saveProjectState(
          projectDir: dir,
          projectState: old,
          mode: AudioProjectSaveMode.autosave,
        ),
        throwsStateError,
      );
      expect(
        (await ProjectManager.readProjectJson(dir))['cloudDocumentRevision'],
        6,
      );
    },
  );
  test('local save and recovery preserve verified association without listing data', () async {
    final dir = await open();
    final state = await ProjectManager.readProjectJson(dir);
    state.remove('cloudAccountId');
    state.remove('cloudGroupId');
    state['tempo'] = 144;
    final persistence = JsonAudioProjectPersistence();
    await persistence.saveProjectState(
      projectDir: dir,
      projectState: state,
      mode: AudioProjectSaveMode.autosave,
    );
    await File('${dir.path}/project.json').writeAsString('{damaged');
    final recovered = await persistence.loadProjectState(dir);
    expect(recovered.usedRecoveryBackup, true);
    expect(recovered.projectState['cloudAccountId'], 'owner');
    expect(recovered.projectState['cloudGroupId'], 'cp-1');
    expect(recovered.projectState['cloudDocumentRevision'], 5);
    expect(recovered.projectState['tempo'], 144);
  });
  test(
    'post-commit cleanup failure retains the new project and retries on open',
    () async {
      final dir = await open();
      final audio = ProjectManager.audioDir(dir);
      final outgoing = Directory(
        '${audio.path}${ProjectBundleImport.outgoingUpdateSuffix}',
      );
      final chmod = await Process.run('chmod', ['u-w', audio.path]);
      expect(chmod.exitCode, 0);
      addTearDown(() async {
        if (outgoing.existsSync()) {
          await Process.run('chmod', ['u+w', outgoing.path]);
        }
      });
      bundle = await createCloudBundle(
        root,
        label: 'Committed despite cleanup',
      );
      revision = 6;
      await open(local: (await ProjectManager.listProjects()).single);
      final json = await ProjectManager.readProjectJson(dir);
      expect(json['cloudDocumentRevision'], 6);
      expect(outgoing.existsSync(), true);
      await Process.run('chmod', ['u+w', outgoing.path]);
      await ProjectBundleImport.recoverInterruptedUpdate(dir);
      expect(outgoing.existsSync(), false);
      expect(
        (await ProjectManager.readProjectJson(dir))['cloudDocumentRevision'],
        6,
      );
    },
    skip: Platform.isWindows ? 'POSIX permission fixture' : false,
  );
  test(
    'failed first import leaves no partial project or verified association',
    () async {
      await bundle.writeAsString('not a zip');
      await expectLater(open(), throwsA(anything));
      expect(await ProjectManager.listProjects(), isEmpty);
      expect(await Directory('${root.path}/tmp').list().toList(), isEmpty);
    },
  );
  test(
    'first import still respects local limits before fetching bytes',
    () async {
      await ProjectManager.createNewProjectDir(name: 'Existing');
      await expectLater(
        open(maxProjects: 1),
        throwsA(isA<CloudDownloadException>()),
      );
      expect(manifests, 0);
    },
  );
  test('missing compatible assets keep canonical plugins and block incompatible opening', () async {
    bundle = await createCloudBundle(root, plugin: true);
    final dir = await open();
    final json = await ProjectManager.readProjectJson(dir);
    final missing = await ProjectCompatibilityService.resolveForOpen(
      projectDir: dir,
      sourceProject: json,
      canHostExternalPlugins: false,
      hasPlugin: (_) => false,
    );
    expect(missing.playableOnThisDevice, false);
    expect(jsonEncode(json['master']), contains('canonical-plugin-state'));
  });
  test(
    'dirty cached work requires a choice rather than a silent replacement',
    () async {
      final dir = await open();
      final json = await ProjectManager.readProjectJson(dir);
      json['tempoBpm'] = 165;
      await ProjectManager.writeProjectJson(dir, json);
      bundle = await createCloudBundle(root, label: 'Second revision');
      revision = 6;
      await expectLater(open(), throwsA(isA<CloudDownloadException>()));
      expect((await ProjectManager.readProjectJson(dir))['tempoBpm'], 165);
      expect(manifests, 1);
    },
  );
  test('completed cache stays readable and keeps its tuple when the transport is disabled', () async {
    final dir = await open();
    final json = await ProjectManager.readProjectJson(dir);
    final disabled = CloudProjectService(authenticatedDownloadsEnabled: false);
    expect(disabled.usesAuthenticatedDownload(downloadProject()), false);
    final meta = (await ProjectManager.listProjects()).single;
    expect(matchesGroupedCloudCache(meta, downloadProject(), 'owner'), true);
    expect(json['cloudDocumentRevision'], 5);
    expect(
      await File('${dir.path}/audio/tone.wav').readAsBytes(),
      cloudToneWav(),
    );
    disabled.close();
  });
  test('failed same-name import cleans only its reserved destination', () async {
    final library = await ProjectManager.libraryDirectory();
    final existing = await Directory('${library.path}/Owner Original').create();
    await File('${existing.path}/kept').writeAsString('existing project');
    final healthyCommitted = Completer<void>();
    CloudProjectImportContext context(String id, {bool fail = false}) => CloudProjectImportContext(
      verified: VerifiedCloudDownload(accountId: 'owner', ownerId: 'owner', groupId: id,
        projectId: id, role: 'owner', revision: 4, sizeBytes: 4,
        contentMd5: '1B2M2Y8AsgTpgAmY7PhCfg==', etag: '"verified"'),
      operation: CloudDownloadOperation(auth),
      beforeCommit: fail ? () async { await healthyCommitted.future; throw StateError('Interrupted import'); } : null);
    final failedContext = context('failed', fail: true), healthyContext = context('healthy');
    addTearDown(failedContext.operation.dispose); addTearDown(healthyContext.operation.dispose);
    final failed = ProjectBundleImport.importMixroomBundle(bundleFile: bundle,
      audioStrategy: ImportAudioStrategy.keepAsBundled, cloudContext: failedContext);
    final failedCheck = expectLater(failed, throwsStateError);
    late Directory healthy;
    try {
      healthy = await ProjectBundleImport.importMixroomBundle(bundleFile: bundle,
        audioStrategy: ImportAudioStrategy.keepAsBundled, cloudContext: healthyContext);
    } finally { healthyCommitted.complete(); }
    await failedCheck;
    expect(await File('${existing.path}/kept').readAsString(), 'existing project');
    expect((await ProjectManager.readProjectJson(healthy))['cloudProjectId'], 'healthy');
    expect((await library.list().where((e) => e is Directory && e.path.contains('Owner Original')).toList()), hasLength(2));
  });
  test('distinct same-name imports reserve independent folders and preserve canonical titles', () async {
    service.close();
    final bytes = await bundle.readAsBytes();
    service = CloudProjectService(authenticatedDownloadsEnabled:true, downloadGatewayUrl:'https://gateway.test',
      httpClient:DownloadTestClient((r) async {
        final id = r.method == 'POST' ? r.url.pathSegments[5] : r.headers['X-Mixroom-Download-Token']!;
        final manifest=downloadManifest(bytes, {'project_id':id,'group_id':id,'transfer_token':id});
        if(r.method=='POST') return downloadJson(manifest);
        return downloadContent(bytes,manifest);
      }));
    cache=VerifiedCloudProjectCache(service);
    Future<Directory> one(String id) async {
      final op=CloudDownloadOperation(auth);
      try { return await cache.downloadAndCommit(auth:auth, cloud:downloadProject({'project_id':id,'group_id':id}), operation:op,
        audioStrategy:ImportAudioStrategy.keepAsBundled); } finally {op.dispose();}
    }
    final result = await Future.wait<Object>([for (final id in ['first','second']) one(id).then<Object>((d)=>d).catchError((Object e)=>e)]);
    for (final dir in result.whereType<Directory>()) {
      expect((await ProjectManager.readProjectJson(dir))['name'], 'Owner Original');
    }
    expect(result.whereType<Directory>().map((d)=>d.path).toSet(),hasLength(2));
    expect((await ProjectManager.listProjects()).map((p)=>p.cloudProjectId).toSet(),{'first','second'});
  });

}
