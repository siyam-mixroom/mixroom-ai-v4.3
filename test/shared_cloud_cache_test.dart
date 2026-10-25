import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_cache.dart';
import 'package:mixroom/helpers/cloud_project_import_context.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/cloud_project_share_capabilities.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/project_device_storage.dart';
import 'package:mixroom/helpers/cloud_project_asset_fingerprint.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/helpers/shared_cloud_cache_store.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';
import 'package:mixroom/helpers/shared_cloud_project_open.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/cloud_bundle_fixture.dart';
import 'support/pre_recipient_library_reader.dart';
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
  late Directory root, library;
  late PathProviderPlatform prior;
  late AuthService auth;
  late File bundle;
  late CloudProjectService service;
  late SharedCloudCacheStore store;
  int revision = 5, gets = 0;
  String memberKind = 'original';
  String? displayName;
  Future<void> Function()? beforeGet;
  Future<void> Function()? beforeManifest;
  int manifestStatus = 200;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('viewer_cache_');
    await Directory('${root.path}/tmp').create();
    library = Directory('${root.path}/projects');
    ProjectManager.setRootDirectoryForTesting(library);
    prior = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root.path);
    auth = downloadAuth()
      ..debugPrimeSession(
        user: downloadUser('recipient'),
        tokens: downloadTokens(),
      );
    bundle = await createCloudBundle(root);
    displayName = null;
    revision = 5;
    gets = 0; memberKind = 'original';
    beforeGet = null;
    beforeManifest = null;
    manifestStatus = 200;
    service = CloudProjectService(
      authenticatedDownloadsEnabled: true,
      viewerDownloadsEnabled: true,
      downloadGatewayUrl: 'https://gateway.test',
      httpClient: DownloadTestClient((r) async {
        final bytes = await bundle.readAsBytes();
        final manifest = downloadManifest(bytes, {
          'role': 'viewer',
          'revision': revision,
          if (displayName != null) 'display_name': displayName,
          'member_kind': memberKind,
        });
        if (r.method == 'POST') {
          await beforeManifest?.call();
          return downloadJson(
            manifestStatus == 200
                ? manifest
                : {'code': 'ACCESS_DENIED', 'message': 'Denied'},
            status: manifestStatus,
          );
        }
        gets++;
        await beforeGet?.call();
        return downloadContent(bytes, manifest);
      }),
    );
    store = SharedCloudCacheStore(library);
  });
  tearDown(() async {
    service.close();
    auth.dispose();
    PathProviderPlatform.instance = prior;
    ProjectManager.setRootDirectoryForTesting(null);
    await root.delete(recursive: true);
  });
  Future<Directory> open({ProjectMeta? local, int? maxProjects}) async {
    final operation = CloudDownloadOperation(auth);
    try {
      return await VerifiedCloudProjectCache(service).downloadAndCommit(
        auth: auth,
        cloud: downloadProject({'document_revision': revision, 'member_kind': memberKind}),
        operation: operation,
        audioStrategy: ImportAudioStrategy.keepAsBundled,
        local: local,
        maxProjects: maxProjects,
      );
    } finally {
      operation.dispose();
    }
  }

  test('Frozen registry provenance is versioned and cannot fall back to an Original reader', () async {
    memberKind = 'frozen';
    final directory = await open();
    final record = await store.readFor(directory, 'recipient');
    expect(record.verified.memberKind, 'frozen');
    expect(record.toJson()['record_version'], 3);
    final policy = DawProjectAccessPolicy.shared(record.context(auth), auth);
    await policy.validateProject(directory);
    expect(policy.canEdit, false); policy.dispose();
    final json = jsonDecode(await store.file.readAsString()) as Map;
    final current = ((json['records'] as Map).values.single as Map)['current'] as Map;
    current['record_version'] = 1;
    await store.file.writeAsString(jsonEncode(json));
    await expectLater(store.readFor(directory, 'recipient'), throwsA(isA<CloudDownloadException>()));
  });
  test(
    'verified recipient import is isolated and counted with ordinary projects',
    () async {
      final owner = await ProjectManager.createNewProjectDir(
        name: 'Owner project',
      );
      final dir = await open();
      expect(SharedCloudCachePaths.isManaged(dir), true);
      final projects = await ProjectManager.listProjects();
      expect(projects, hasLength(2));
      expect(await ProjectManager.canCreateNew(maxProjects: 2), false);
      // Root containers never look like ordinary projects to a flat reader.
      expect(await File('${store.root.path}/project.json').exists(), false);
      expect(await File('${dir.parent.path}/project.json').exists(), false);
      expect(await File('${owner.path}/project.json').exists(), true);
      final copy = await ProjectManager.duplicateProject(owner);
      final legacy = await PreRecipientLibraryReader.read(library);
      expect(legacy.map((p) => p.dir.path).toSet(), {owner.path, copy.path});
      expect(legacy.any((p) => SharedCloudCachePaths.isManaged(p.dir)), false);
      final record = await store.readFor(dir, 'recipient');
      expect(record.verified.revision, 5);
      expect(record.verified.effectiveOwnerId, 'owner');
      final context = record.context(auth);
      expect(context.revision, 5);
      expect(context.accountId, 'recipient');
      final raw = await store.file.readAsString();
      expect(raw, isNot(contains('transfer-secret')));
      expect(raw, isNot(contains('Bearer')));
    },
  );
  test(
    'concurrent/repeated recipient opens reuse one cache and fetch bytes once',
    () async {
      final dirs = await Future.wait([open(), open(), open()]);
      expect(dirs.map((d) => d.path).toSet(), hasLength(1));
      expect(await ProjectManager.listProjects(), hasLength(1));
      expect(gets, 1);
    },
  );
  test(
    'clean replacement retains identity and consumes no second slot',
    () async {
      final dir = await open();
      final original = await ProjectManager.readProjectJson(dir);
      bundle = await createCloudBundle(root, label: 'new revision');
      revision = 6;
      final updated = await open(
        local: (await ProjectManager.listProjects()).single,
        maxProjects: 1,
      );
      expect(updated.path, dir.path);
      final json = await ProjectManager.readProjectJson(dir);
      expect(json['projectId'], original['projectId']);
      expect(json['cloudDocumentRevision'], 6);
      expect((await store.readFor(dir, 'recipient')).verified.revision, 6);
      expect(await Directory('${dir.path}/.mixroom_versions').exists(), false);
    },
  );
  test('changed content during transfer stops replacement and retains Viewer protection', () async {
    final dir = await open();
    final meta = (await ProjectManager.listProjects()).single;
    revision = 6;
    beforeGet = () async {
      final json = await ProjectManager.readProjectJson(dir);
      json['tempoBpm'] = 126;
      await ProjectManager.writeProjectJson(dir, json);
    };
    await expectLater(
      open(local: meta),
      throwsA(isA<CloudDownloadException>()),
    );
    final json = await ProjectManager.readProjectJson(dir);
    expect(json['tempoBpm'], 126);
    expect(json['cloudDocumentRevision'], 5);
    expect((await store.readFor(dir, 'recipient')).verified.role, 'viewer');
  });
  test(
    'missing/corrupt access cannot fetch over or relabel an existing cache',
    () async {
      final dir = await open();
      final before = await File('${dir.path}/project.json').readAsString();
      await store.file.writeAsString('corrupt');
      revision = 6;
      await expectLater(open(), throwsA(isA<CloudDownloadException>()));
      expect(gets, 1);
      expect(await File('${dir.path}/project.json').readAsString(), before);
    },
  );
  test('another account and changed associations fail closed', () async {
    final dir = await open();
    await expectLater(
      store.readFor(dir, 'other'),
      throwsA(isA<CloudDownloadException>()),
    );
    final json = await ProjectManager.readProjectJson(dir);
    json['cloudGroupId'] = 'another-group';
    await ProjectManager.writeProjectJson(dir, json);
    await expectLater(
      store.readFor(dir, 'recipient'),
      throwsA(isA<CloudDownloadException>()),
    );
  });
  for (final committed in [false, true]) {
    test(
      'pending replacement recovery selects authoritative ${committed ? 'new' : 'old'} revision',
      () async {
        final dir = await open();
        final old = await ProjectManager.readProjectJson(dir);
        final next = {...old, 'cloudDocumentRevision': 6, 'tempoBpm': 130};
        final verified = (await store.readFor(dir, 'recipient')).verified;
        final candidate = SharedCloudCacheRecord.incoming(
          VerifiedCloudDownload(
            accountId: verified.accountId,
            groupId: verified.groupId,
            projectId: verified.projectId,
            ownerId: verified.ownerId,
            role: 'viewer',
            revision: 6,
            sizeBytes: verified.sizeBytes,
            contentMd5: verified.contentMd5,
            etag: verified.etag,
          ),
          dir,
          next,
          'Samuel',
        );
        await store.prepare(candidate);
        await File(
          '${dir.path}/${committed ? 'project.json' : ProjectBundleImport.incomingProjectJsonName}',
        ).writeAsString(jsonEncode(next));
        await expectLater(
          store.readFor(dir, 'recipient'),
          throwsA(isA<CloudDownloadException>()),
        );
        await store.recover(dir, 'recipient');
        expect(
          (await store.readFor(dir, 'recipient')).verified.revision,
          committed ? 6 : 5,
        );
        expect(
          (await ProjectManager.readProjectJson(dir))['tempoBpm'],
          committed ? 130 : old['tempoBpm'],
        );
      },
    );
  }
  test(
    'lost bookkeeping response is recovered without duplicate import',
    () async {
      final dir = await open();
      final record = await store.readFor(dir, 'recipient');
      await store.prepare(record);
      await store.recoverIdentity('recipient', 'cp-1', 'cp-1');
      expect((await open()).path, dir.path);
      expect(gets, 1);
    },
  );
  test(
    'remove from device removes only a successful local deletion binding',
    () async {
      final dir = await open();
      await expectLater(
        store.removeDeleted(dir, 'recipient'),
        throwsA(isA<CloudDownloadException>()),
      );
      await ProjectManager.deleteProject(dir);
      await store.removeDeleted(dir, 'recipient');
      expect(await ProjectManager.listProjects(), isEmpty);
      expect(jsonDecode(await store.file.readAsString())['records'], isEmpty);
    },
  );
  test('read-only Viewer downloads do not warn on logout and can be removed', () async {
    final dir = await open();
    final project = (await ProjectManager.listProjects()).single;
    expect((await store.readFor(dir, 'recipient')).assetsFingerprint, isNull);
    for (final verify in [false, true]) {
      expect(await hasUnsyncedDeviceChanges(project, 'recipient',
          verifyAssetContents: verify, requireVerifiedAssets: true), false);
    }
    final cleanup = _CleanupService();
    addTearDown(cleanup.close);
    await removeProjectFromDevice(auth: auth, service: cleanup, project: project);
    expect(dir.existsSync(), false);
    expect(jsonDecode(await store.file.readAsString())['records'], isEmpty);
    expect(cleanup.verifications, 1);
  });

  test('link-only Viewer removal preserves files without a capability and sends the retained token', () async {
    final dir = await open();
    final project = (await ProjectManager.listProjects()).single;
    final cleanup = _CleanupService()..requiredToken = 'sl1.${'a' * 43}.${'b' * 43}';
    addTearDown(cleanup.close);
    await expectLater(removeProjectFromDevice(auth: auth, service: cleanup,
        project: project), throwsA(isA<CloudSharingException>()));
    expect(dir.existsSync(), true);
    final operation = CloudDownloadOperation(auth);
    addTearDown(operation.dispose);
    await CloudProjectShareCapabilities.instance.retain(operation, CloudShareLinkResolution(
      target: CloudProjectRequestTarget(project.cloudGroupId!, project.cloudProjectId!,
        const CloudProjectUserSummary(userId: 'owner', username: 'owner', displayName: 'Owner')),
      reference: null), cleanup.requiredToken!);
    await removeProjectFromDevice(auth: auth, service: cleanup, project: project);
    expect(cleanup.receivedToken, cleanup.requiredToken);
    expect(dir.existsSync(), false);
    expect(jsonDecode(await store.file.readAsString())['records'], isEmpty);
  });

  test('Viewer downgrade keeps former Editor audio drafts protected', () async {
    final dir = await open();
    final source = await ProjectManager.readProjectJson(dir);
    final assets = await cloudProjectAssetsFingerprint(dir,
        includeCompatibility: true, recordBaseline: true);
    final registry = jsonDecode(await store.file.readAsString()) as Map;
    final record = ((registry['records'] as Map).values.single as Map)['current'] as Map;
    record.addAll(<String, dynamic>{'role': 'editor', 'record_version': 2, 'access_role': 'viewer',
      'access_verified_at': DateTime.now().toUtc().toIso8601String(),
      'baseline_title': source['name'], 'assets_fingerprint': assets,
      'assets_fingerprint_scope': 'all_assets_v1'});
    await store.file.writeAsString(jsonEncode(registry));
    await File('${dir.path}/audio/tone.wav').writeAsBytes([9, 8, 7]);
    final project = (await ProjectManager.listProjects()).single;
    expect((await store.readFor(dir, 'recipient')).hasEditorProvenance, true);
    for (final verify in [false, true]) {
      expect(await hasUnsyncedDeviceChanges(project, 'recipient',
          verifyAssetContents: verify, requireVerifiedAssets: true), true);
    }
    final cleanup = _CleanupService();
    addTearDown(cleanup.close);
    await expectLater(removeProjectFromDevice(auth: auth, service: cleanup,
        project: project), throwsStateError);
    expect(await File('${dir.path}/audio/tone.wav').readAsBytes(), [9, 8, 7]);
  });

  test('lost removal bookkeeping permits one fresh verified cache', () async {
    final dir = await open();
    final oldId = (await store.readFor(dir, 'recipient')).localProjectId;
    await ProjectManager.deleteProject(dir);
    // Simulate successful deletion followed by a failed registry write.
    final replacement = await open();
    expect(await ProjectManager.listProjects(), hasLength(1));
    expect(
      (await store.readFor(replacement, 'recipient')).localProjectId,
      isNot(oldId),
    );
    expect(gets, 2);
  });
  Future<SharedCloudOpenResult> reopen(
    Directory dir, {
    bool refresh = true,
  }) async {
    final operation = CloudDownloadOperation(auth);
    try {
      return await SharedCloudProjectOpen(service).openCached(
        auth: auth,
        directory: dir,
        operation: operation,
        maxProjects: 1,
        refresh: refresh,
      );
    } finally {
      operation.dispose();
    }
  }

  test('cached title follows verified metadata without redownload or revision change', () async {
    final directory = await open();
    final before = await store.readFor(directory, 'recipient');
    displayName = 'Renamed cloud title';
    final result = await reopen(directory);
    final document = await ProjectManager.readProjectJson(directory);
    expect(document['name'], displayName);
    expect(result.record.verified.revision, before.verified.revision);
    expect(result.record.fingerprint, before.fingerprint);
    expect(await result.record.hasLocalChanges(), false);
    expect(gets, 1);
  });
  test(
    'On Device access refresh never advances a dirty cache revision',
    () async {
      final dir = await open();
      final json = await ProjectManager.readProjectJson(dir);
      json['tempoBpm'] = 126;
      await ProjectManager.writeProjectJson(dir, json);
      revision = 6;
      final result = await reopen(dir);
      expect(result.record.verified.revision, 5);
      expect(result.warning, isNotNull);
      expect(gets, 1);
      final policy = DawProjectAccessPolicy.shared(
        result.record.context(auth),
        auth,
      );
      addTearDown(policy.dispose);
      await policy.validateProject(dir);
      expect(policy.canEdit, false);
      expect(policy.canWriteSource, false);
    },
  );
  test(
    'cached online opening selects the latest revision without listing',
    () async {
      final dir = await open();
      revision = 7;
      bundle = await createCloudBundle(root, label: 'latest');
      final result = await reopen(dir);
      expect(result.record.verified.revision, 7);
      expect(result.record.directory.path, dir.path);
      expect(await ProjectManager.listProjects(), hasLength(1));
      expect(gets, 2);
    },
  );
  test(
    'denied cloud access fetches nothing; explicit On Device retains View Only',
    () async {
      final dir = await open();
      final before = await File('${dir.path}/project.json').readAsBytes();
      manifestStatus = 403;
      await expectLater(open(), throwsA(isA<CloudDownloadException>()));
      final result = await reopen(dir);
      expect(result.warning, isNotNull);
      expect(result.record.verified.role, 'viewer');
      expect(gets, 1);
      expect(await File('${dir.path}/project.json').readAsBytes(), before);
    },
  );
  test(
    'delivery and Viewer entry disabled still require retained Viewer context',
    () async {
      final dir = await open();
      await store.prepare(await store.readFor(dir, 'recipient'));
      service.close();
      service = CloudProjectService(
        authenticatedDownloadsEnabled: false,
        viewerDownloadsEnabled: false,
      );
      final result = await reopen(dir);
      final policy = DawProjectAccessPolicy.shared(
        result.record.context(auth),
        auth,
      );
      addTearDown(policy.dispose);
      await policy.validateProject(dir);
      expect(policy.canEdit, false);
      expect(gets, 1);
      await store.file.delete();
      await expectLater(reopen(dir), throwsA(isA<CloudDownloadException>()));
    },
  );
  test('session replacement cancels refresh before cache update', () async {
    final dir = await open();
    revision = 6;
    beforeManifest = () async {
      auth.debugPrimeSession(
        user: downloadUser('other'),
        tokens: downloadTokens(session: 'other'),
      );
    };
    await expectLater(reopen(dir), throwsA(isA<CloudDownloadException>()));
    expect(gets, 1);
    expect((await store.readFor(dir, 'recipient')).verified.revision, 5);
  });
  test(
    'six-second refresh budget cancels late responses without import',
    () async {
      final dir = await open();
      revision = 6;
      final release = Completer<void>();
      beforeManifest = () => release.future;
      final result = await reopen(dir);
      expect(result.record.verified.revision, 5);
      release.complete();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(gets, 1);
      expect((await store.readFor(dir, 'recipient')).verified.revision, 5);
    },
  );
  test(
    'cache binding rejects a different local ID even with valid cloud JSON',
    () async {
      final dir = await open();
      final json = await ProjectManager.readProjectJson(dir);
      json['projectId'] = 'other-local-id';
      await ProjectManager.writeProjectJson(dir, json);
      await expectLater(
        reopen(dir, refresh: false),
        throwsA(isA<CloudDownloadException>()),
      );
    },
  );
  test(
    'registry version or missing record never grants local edit access',
    () async {
      final dir = await open();
      final original = await store.file.readAsString();
      for (final replacement in [
        {'version': 2, 'records': {}},
        {'version': 1, 'records': {}},
      ]) {
        await store.file.writeAsString(jsonEncode(replacement));
        await expectLater(reopen(dir), throwsA(isA<CloudDownloadException>()));
        expect(gets, 1);
      }
      await store.file.writeAsString(original);
      expect(
        (await reopen(dir, refresh: false)).record.verified.role,
        'viewer',
      );
    },
  );
  test('post-commit registry failure retains content and recovers its exact provenance', () async {
    final operation = CloudDownloadOperation(auth);
    addTearDown(operation.dispose);
    final downloaded = await service.downloadBundle(
      auth: auth,
      project: downloadProject(),
      operation: operation,
    );
    addTearDown(downloaded.cleanup);
    SharedCloudCacheRecord? candidate;
    await expectLater(
      ProjectBundleImport.importMixroomBundle(
        bundleFile: downloaded.file,
        audioStrategy: ImportAudioStrategy.keepAsBundled,
        managedCacheRoot: SharedCloudCachePaths.accountRoot(
          library,
          'recipient',
        ),
        cloudContext: CloudProjectImportContext(
          verified: downloaded.verified!,
          operation: operation,
          prepareCache: (directory, document) async {
            candidate = SharedCloudCacheRecord.incoming(
              downloaded.verified!,
              directory,
              document,
              'Samuel',
            );
            await store.prepare(candidate!);
          },
          commitCache: () async {
            throw const FileSystemException('Fixture registry failure');
          },
        ),
      ),
      throwsA(
        isA<CloudDownloadException>().having(
          (e) => e.code,
          'code',
          'CACHE_COMMITTED_ACCESS_PENDING',
        ),
      ),
    );
    expect(
      await File('${candidate!.directory.path}/project.json').exists(),
      true,
    );
    await expectLater(
      store.readFor(candidate!.directory, 'recipient'),
      throwsA(isA<CloudDownloadException>()),
    );
    await store.recoverIdentity('recipient', 'cp-1', 'cp-1');
    final restored = await store.readFor(candidate!.directory, 'recipient');
    expect(restored.verified.revision, 5);
    expect((await open()).path, candidate!.directory.path);
    expect(gets, 1);
  });
  test(
    'unresolvable pending import blocks opening and retains all files',
    () async {
      final dir = await open();
      final record = await store.readFor(dir, 'recipient');
      await store.prepare(record);
      final json = await ProjectManager.readProjectJson(dir);
      json['cloudDocumentRevision'] = 100;
      await ProjectManager.writeProjectJson(dir, json);
      final before = await File('${dir.path}/project.json').readAsBytes();
      await expectLater(reopen(dir), throwsA(isA<CloudDownloadException>()));
      expect(await File('${dir.path}/project.json').readAsBytes(), before);
      expect(
        jsonDecode(
          await store.file.readAsString(),
        )['records'][record.key]['pending'],
        isNotNull,
      );
      expect(gets, 1);
    },
  );
}

class _CleanupService extends CloudProjectService {
  int verifications = 0;
  String? requiredToken, receivedToken;
  @override
  Future<CloudProjectAccessItem> resolveInvitation({
    required CloudDownloadOperation operation, required String groupId,
    required String projectId, String? shareToken,
  }) async {
    operation.check();
    verifications++;
    receivedToken = shareToken;
    if (requiredToken != null && shareToken != requiredToken) {
      throw const CloudSharingException('ACCESS_DENIED', 'Link required');
    }
    return downloadProject({'group_id': groupId, 'project_id': projectId});
  }
}
