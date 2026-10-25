import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:mixroom/config/app_api_config.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/audio_project_persistence.dart';
import 'package:mixroom/helpers/cloud_project_cache.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/daw_project_copy.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/project_undo_history_store.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';
import 'package:mixroom/helpers/shared_cloud_cache_store.dart';
import 'package:mixroom/helpers/shared_cloud_draft_recovery.dart';
import 'package:mixroom/helpers/shared_cloud_project_open.dart';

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
  late Directory root, library;
  late AuthService auth;
  late PathProviderPlatform prior;
  late File bundle;
  late CloudProjectService service;
  late SharedCloudCacheStore store;
  String role = 'editor';
  String? displayName;
  int revision = 5, status = 200, gets = 0, manifests = 0;
  Future<void> Function()? beforeGet;
  Object? manifestError;
  Map<String, Object?>? manifestErrorBody;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('editor_draft_');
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
    role = 'editor';
    revision = 5;
    status = 200;
    gets = 0;
    manifests = 0;
    beforeGet = null;
    manifestError = null;
    manifestErrorBody = null;
    service = CloudProjectService(
      authenticatedDownloadsEnabled: true,
      viewerDownloadsEnabled: true,
      editorOpeningEnabled: true,
      sharingEnabled: true,
      invitationLinksEnabled: true,
      downloadGatewayUrl: 'https://gateway.test',
      httpClient: DownloadTestClient((r) async {
        final bytes = await bundle.readAsBytes();
        final manifest = downloadManifest(bytes, {
          'role': role,
          'revision': revision,
          if (displayName != null) 'display_name': displayName,
          if (r.method == 'POST') 'project_id': r.url.pathSegments[5],
          if (r.method == 'POST' && r.url.pathSegments[5] != 'cp-1') 'member_kind': 'frozen',
        });
        if (r.method == 'POST') {
          manifests++;
          if (manifestError != null) throw manifestError!;
          return downloadJson(
            status == 200
                ? manifest
                : manifestErrorBody ?? {'code': 'ACCESS_DENIED'},
            status: status,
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
  Future<Directory> open({
    String projectId = 'cp-1',
    ProjectMeta? local,
    bool replace = false,
    int max = 10,
  }) async {
    final op = CloudDownloadOperation(auth);
    try {
      return await VerifiedCloudProjectCache(service).downloadAndCommit(
        auth: auth,
        cloud: downloadProject({'project_id': projectId, if (projectId != 'cp-1') 'member_kind': 'frozen'}),
        operation: op,
        audioStrategy: ImportAudioStrategy.keepAsBundled,
        local: local,
        maxProjects: max,
        replaceDraft: replace,
      );
    } finally {
      op.dispose();
    }
  }

  Future<SharedCloudOpenResult> reopen(
    Directory dir, {
    bool refresh = true,
    bool explicit = false,
    SharedDraftChoice choice = SharedDraftChoice.keepDevice,
    int max = 10,
  }) async {
    final op = CloudDownloadOperation(auth);
    try {
      return await SharedCloudProjectOpen(service).openCached(
        auth: auth,
        directory: dir,
        operation: op,
        maxProjects: max,
        refresh: refresh,
        explicitCloud: explicit,
        chooseDraft: () async => choice,
      );
    } finally {
      op.dispose();
    }
  }

  Future<void> edit(Directory dir, {int tempo = 126}) async {
    final rec = await store.readFor(dir, 'recipient');
    final policy = DawProjectAccessPolicy.shared(rec.context(auth), auth);
    try {
      await policy.validateProject(dir);
      final json = await ProjectManager.readProjectJson(dir);
      json['tempoBpm'] = tempo;
      await JsonAudioProjectPersistence(requireWrite: policy.requireSourceWrite)
          .saveProjectState(
            projectDir: dir,
            projectState: json,
            mode: AudioProjectSaveMode.checkpoint,
          );
    } finally {
      policy.dispose();
    }
  }

  Future<({Directory operation, Directory target})> interruptedReplacement(
    SharedCloudCacheRecord record, {
    bool commit = false,
    bool wrongIdentity = false,
  }) async {
    final operation = Directory(
      '${record.directory.parent.path}/.draft_recovery_v1/.replace_${sha256.convert(utf8.encode(record.key))}',
    );
    final stage = await ProjectManager.duplicateProject(
      record.directory,
      destinationRoot: Directory('${operation.path}/candidate'),
    );
    final json = await ProjectManager.readProjectJson(stage);
    final target = await ProjectManager.reserveProjectDirectory(
      name: json['name'],
    );
    await File('${operation.path}/.replacement.json').writeAsString(
      jsonEncode({
        'version': 1,
        'cache': record.toJson(),
        'target': target.path,
        'copy_id': wrongIdentity ? 'another-local-id' : json['projectId'],
      }),
      flush: true,
    );
    await record.directory.rename('${operation.path}/cache');
    if (commit) {
      await target.delete();
      await stage.rename(target.path);
    }
    return (operation: operation, target: target);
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
  test('cloud metadata rename preserves unsaved musical edits and their dirty state', () async {
    final directory = await open();
    await ProjectManager.mergeCloudPublication(directory, (current) async {
      current['tempoBpm'] = 137;
    }, requireWrite: () {});
    displayName = 'Renamed cloud title';
    final result = await reopen(directory);
    final document = await ProjectManager.readProjectJson(directory);
    expect(document['name'], displayName);
    expect(document['tempoBpm'], 137);
    expect(await result.record.hasLocalChanges(), true);
    expect(gets, 1);
  });
  test('cloud metadata rename preserves an explicit local title edit', () async {
    final directory = await open();
    final document = await ProjectManager.readProjectJson(directory);
    document['name'] = 'My device title';
    await ProjectManager.mergeCloudPublication(directory, (current) async {
      current['name'] = document['name'];
    }, requireWrite: () {});
    displayName = 'Renamed cloud title';
    final result = await reopen(directory);
    expect((await ProjectManager.readProjectJson(directory))['name'], 'My device title');
    expect(await result.record.hasLocalChanges(), true);
    expect(gets, 1);
  });
  test('verified MIDI placeholders retain a clean baseline across cached reopening', () async {
    bundle = await createCloudBundle(root, label: 'saved-midi', missingMidiRender: true);
    final dir = await open();
    final before = await ProjectManager.readProjectJson(dir);
    final midi = (before['tracks'] as List).singleWhere((track) => track['clipType'] == 'midi');
    expect(midi['fileName'], 'saved-midi-placeholder.wav');
    expect(await File('${dir.path}/audio/saved-midi-placeholder.wav').exists(), false);
    expect(await (await store.readFor(dir, 'recipient')).hasLocalChanges(), false);
    await reopen(dir);
    final after = await ProjectManager.readProjectJson(dir);
    expect(after['projectId'], before['projectId']);
    expect(after['tracks'], before['tracks']);
    expect(after['cloudDocumentRevision'], before['cloudDocumentRevision']);
    expect(await (await store.readFor(dir, 'recipient')).hasLocalChanges(), false);
    expect(gets, 1, reason: 'Clean cached reopening must not import again');
  });

  test('full-limit recovery replaces only the selected cache with an independent draft', () async {
    final dir = await open(max: 1);
    await edit(dir, tempo: 130);
    final record = await store.readFor(dir, 'recipient');
    final snapshot = await SharedCloudDraftRecovery.preserve(record);
    await edit(dir, tempo: 128);
    final result = await SharedCloudDraftRecovery.recoverReplacingCache(
      snapshot,
      record: record,
      store: store,
      maxProjects: 1,
      requireCurrent: () {},
    );
    expect(result.cleanupPending, false);
    expect(await dir.exists(), false);
    expect((await ProjectManager.listProjects()).length, 1);
    final json = await ProjectManager.readProjectJson(result.directory);
    expect(json['tempoBpm'], 130);
    expect(json['cloudGroupId'], isNull);
    expect(json['cloudProjectId'], isNull);
    expect(json['projectId'], isNot(record.localProjectId));
    expect(await snapshot.exists(), true);
    expect(await SharedCloudDraftRecovery.latest(record), isNotNull);
    await expectLater(
      store.readFor(dir, 'recipient'),
      throwsA(isA<CloudDownloadException>()),
    );
  });
  test(
    'failed recovery before commit retains the cache and private draft',
    () async {
      final dir = await open(max: 1);
      await edit(dir);
      final record = await store.readFor(dir, 'recipient');
      final snapshot = await SharedCloudDraftRecovery.preserve(record);
      await expectLater(
        SharedCloudDraftRecovery.recoverReplacingCache(
          Directory('${snapshot.path}-missing'),
          record: record,
          store: store,
          maxProjects: 1,
          requireCurrent: () {},
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(
        (await store.readFor(dir, 'recipient')).localProjectId,
        record.localProjectId,
      );
      expect((await ProjectManager.readProjectJson(dir))['tempoBpm'], 126);
      expect((await ProjectManager.listProjects()).length, 1);
      expect(await snapshot.exists(), true);
    },
  );
  test(
    'interrupted replacement restores the original cache before enumeration',
    () async {
      final dir = await open();
      await edit(dir);
      final record = await store.readFor(dir, 'recipient');
      final pending = await interruptedReplacement(record);
      expect(await dir.exists(), false);
      await store.recoverDraftReplacements('recipient', requireCurrent: () {});
      expect((await ProjectManager.readProjectJson(dir))['tempoBpm'], 126);
      expect(
        (await store.readFor(dir, 'recipient')).localProjectId,
        record.localProjectId,
      );
      expect(await pending.operation.exists(), false);
      expect(await pending.target.exists(), false);
    },
  );
  test(
    'committed replacement wins and is never deleted during recovery',
    () async {
      final dir = await open();
      await edit(dir);
      final record = await store.readFor(dir, 'recipient');
      final pending = await interruptedReplacement(record, commit: true);
      final copy = await ProjectManager.readProjectJson(pending.target);
      copy['tempoBpm'] = 132;
      await ProjectManager.writeProjectJson(pending.target, copy);
      await store.recoverIdentity(
        'recipient',
        record.verified.groupId,
        record.verified.projectId,
      );
      expect(
        (await ProjectManager.readProjectJson(pending.target))['tempoBpm'],
        132,
      );
      expect(await dir.exists(), false);
      expect((await ProjectManager.listProjects()).length, 1);
      expect(await pending.operation.exists(), false);
    },
  );
  test(
    'mismatched replacement outcome fails closed and keeps all evidence',
    () async {
      final dir = await open();
      final record = await store.readFor(dir, 'recipient');
      final pending = await interruptedReplacement(
        record,
        commit: true,
        wrongIdentity: true,
      );
      await expectLater(
        store.recoverDraftReplacements('recipient', requireCurrent: () {}),
        throwsA(isA<FormatException>()),
      );
      expect(await pending.target.exists(), true);
      expect(await Directory('${pending.operation.path}/cache').exists(), true);
      expect(await pending.operation.exists(), true);
    },
  );
  test(
    'replacement recovery is account scoped and cancellation retains evidence',
    () async {
      final dir = await open();
      final record = await store.readFor(dir, 'recipient');
      final pending = await interruptedReplacement(record);
      await store.recoverDraftReplacements(
        'other-account',
        requireCurrent: () {},
      );
      expect(await dir.exists(), false);
      await expectLater(
        store.recoverDraftReplacements(
          'recipient',
          requireCurrent: () {
            throw StateError('session changed');
          },
        ),
        throwsStateError,
      );
      expect(await pending.operation.exists(), true);
      await store.recoverDraftReplacements('recipient', requireCurrent: () {});
      expect(await dir.exists(), true);
    },
  );

  test('session invalidation after cache move retains a restorable pending operation', () async {
    final dir = await open(max: 1);
    final record = await store.readFor(dir, 'recipient');
    final snapshot = await SharedCloudDraftRecovery.preserve(record);
    final operation = Directory(
      '${record.directory.parent.path}/.draft_recovery_v1/.replace_${sha256.convert(utf8.encode(record.key))}',
    );
    await expectLater(
      SharedCloudDraftRecovery.recoverReplacingCache(
        snapshot,
        record: record,
        store: store,
        maxProjects: 1,
        requireCurrent: () {
          if (Directory('${operation.path}/cache').existsSync()) {
            throw StateError('account changed');
          }
        },
      ),
      throwsStateError,
    );
    expect(await dir.exists(), false);
    expect(await snapshot.exists(), true);
    await store.recoverDraftReplacements('recipient', requireCurrent: () {});
    expect(
      (await store.readFor(dir, 'recipient')).localProjectId,
      record.localProjectId,
    );
    expect((await ProjectManager.listProjects()).length, 1);
  });
  test('post-commit bookkeeping failure reports the winning recovered copy and retries cleanup', () async {
    final dir = await open(max: 1);
    final record = await store.readFor(dir, 'recipient');
    final snapshot = await SharedCloudDraftRecovery.preserve(record);
    final result = await SharedCloudDraftRecovery.recoverReplacingCache(
      snapshot,
      record: record,
      store: store,
      maxProjects: 1,
      requireCurrent: () {
        if (library.existsSync() &&
            library.listSync().whereType<Directory>().any(
              (entry) => File('${entry.path}/project.json').existsSync(),
            )) {
          throw StateError('session changed after commit');
        }
      },
    );
    expect(result.cleanupPending, true);
    expect(await result.directory.exists(), true);
    expect(await dir.exists(), false);
    await store.recoverDraftReplacements('recipient', requireCurrent: () {});
    expect(await result.directory.exists(), true);
    expect((await ProjectManager.listProjects()).length, 1);
  });

  test('denied explicit destination persists cache protection even before target discovery', () async {
    final dir = await open();
    status = 403;
    await expectLater(open(), throwsA(isA<CloudDownloadException>()));
    final retained = await reopen(dir, refresh: false);
    expect(retained.record.currentRole, 'none');
    expect(retained.record.isEditor, false);
    expect(retained.record.verified.revision, 5);
  });
  test('revocation after verified transfer cannot restore cached Editor access offline', () async {
    final dir = await open();
    revision = 6;
    beforeGet = () async {
      status = 403;
    };
    await expectLater(
      reopen(dir, explicit: true),
      throwsA(isA<CloudDownloadException>()),
    );
    final retained = await reopen(dir, refresh: false);
    expect(retained.record.currentRole, 'none');
    expect(retained.record.verified.revision, 5);
    expect(
      (await ProjectManager.readProjectJson(dir))['cloudDocumentRevision'],
      5,
    );
  });
  test('downgrade survives an import failure without changing draft publication provenance', () async {
    final dir = await open();
    revision = 6;
    bundle = File('${root.path}/invalid.mixroom');
    await bundle.writeAsBytes([1, 2, 3, 4]);
    beforeGet = () async {
      role = 'viewer';
    };
    await expectLater(reopen(dir, explicit: true), throwsA(anything));
    final retained = await reopen(dir, refresh: false);
    expect(retained.record.currentRole, 'viewer');
    expect(retained.record.isEditor, false);
    expect(retained.record.verified.revision, 5);
    expect((await ProjectManager.readProjectJson(dir))['tempoBpm'], 120);
  });

  test(
    'denial remains read-only when a retained pending import recovers',
    () async {
      final dir = await open();
      final record = await store.readFor(dir, 'recipient');
      await store.prepare(record);
      await store.recordAccessDenied(
        'recipient',
        'cp-1',
        'cp-1',
        requireCurrent: () {},
      );
      await store.recover(dir, 'recipient');
      final restored = await store.readFor(dir, 'recipient');
      expect(restored.currentRole, 'none');
      expect(restored.isEditor, false);
      expect(restored.verified.revision, 5);
    },
  );

  test(
    'legacy Viewer upgrade preserves assets lacking a recorded baseline',
    () async {
      role = 'viewer';
      final dir = await open();
      final original = await store.readFor(dir, 'recipient');
      expect(original.assetsFingerprint, isNull);
      await File('${dir.path}/audio/device-draft.wav').writeAsBytes([8, 9, 10]);
      role = 'editor';
      final upgraded = await reopen(dir);
      expect(upgraded.record.isEditor, true);
      expect(gets, 2);
      final snapshot = await SharedCloudDraftRecovery.latest(upgraded.record);
      expect(snapshot, isNotNull);
      expect(
        await File('${snapshot!.path}/audio/device-draft.wav').readAsBytes(),
        [8, 9, 10],
      );
    },
  );

  test('Editor entry is available; manifests still need explicit Editor parsing', () async {
    expect(AppApiConfig.cloudProjectEditorOpeningEnabled, true);
    expect(
      () => VerifiedCloudDownload.parse(
        downloadManifest([1], {'role': 'editor'}),
        downloadProject(),
        'recipient',
        allowViewer: true,
      ),
      throwsA(isA<CloudDownloadException>()),
    );
  });
  test('verified Editor opens with exact binding and owner-only capabilities blocked', () async {
    final dir = await open();
    final r = await store.readFor(dir, 'recipient');
    expect(r.isEditor, true);
    expect(SharedCloudCachePaths.isManaged(dir), true);
    final policy = DawProjectAccessPolicy.shared(r.context(auth), auth);
    await policy.validateProject(dir);
    expect(policy.canEdit, true);
    expect(policy.canReadHistory, false);
    expect(policy.canManageAccess, false);
    policy.dispose();
    expect(manifests, 3);
  });
  test(
    'local persistence and recovery retain imported revision and baseline',
    () async {
      final dir = await open();
      final r = await store.readFor(dir, 'recipient');
      await edit(dir);
      final reopened = await reopen(dir);
      expect(reopened.record.isEditor, true);
      expect(reopened.record.verified.revision, 5);
      expect(reopened.record.fingerprint, r.fingerprint);
      expect(await reopened.record.hasLocalChanges(), true);
      expect((await ProjectManager.readProjectJson(dir))['tempoBpm'], 126);
      expect(gets, 1);
    },
  );
  test('repeated and concurrent opening keeps one physical cache', () async {
    final dirs = await Future.wait([open(), open()]);
    expect(dirs[0].path, dirs[1].path);
    expect((await ProjectManager.listProjects()).length, 1);
    expect(gets, 1);
  });
  test(
    'new publication and final access refresh keep downloaded revision pinned',
    () async {
      beforeGet = () async {
        revision = 6;
      };
      final dir = await open();
      expect((await store.readFor(dir, 'recipient')).verified.revision, 5);
      expect(gets, 1);
    },
  );
  test('downgrade during transfer commits Viewer protection with pinned Editor receipt', () async {
    beforeGet = () async {
      role = 'viewer';
    };
    final dir = await open();
    final rec = await store.readFor(dir, 'recipient');
    expect(rec.verified.isEditor, true);
    expect(rec.currentRole, 'viewer');
    final p = DawProjectAccessPolicy.shared(rec.context(auth), auth);
    await p.validateProject(dir);
    expect(p.canEdit, false);
    p.dispose();
  });
  test(
    'revocation before import leaves no late editable association',
    () async {
      beforeGet = () async {
        status = 403;
      };
      await expectLater(open(), throwsA(isA<CloudDownloadException>()));
      expect(await ProjectManager.listProjects(), isEmpty);
    },
  );
  test('clean update replaces in place and consumes no extra slot', () async {
    final dir = await open(max: 1);
    final id = (await ProjectManager.readProjectJson(dir))['projectId'];
    revision = 6;
    bundle = await createCloudBundle(root, label: 'New revision');
    final result = await reopen(dir, max: 1);
    expect(result.record.verified.revision, 6);
    expect((await ProjectManager.readProjectJson(dir))['projectId'], id);
    expect((await ProjectManager.listProjects()).length, 1);
  });
  for (final choice in SharedDraftChoice.values) {
    test(
      'dirty newer cloud choice ${choice.name} preserves correct work',
      () async {
        final dir = await open();
        await edit(dir);
        revision = 6;
        bundle = await createCloudBundle(root, label: 'Latest');
        if (choice == SharedDraftChoice.cancel) {
          await expectLater(
            reopen(dir, choice: choice),
            throwsA(isA<CloudDownloadException>()),
          );
        } else {
          await reopen(dir, choice: choice);
        }
        final r = await store.readFor(dir, 'recipient');
        final json = await ProjectManager.readProjectJson(dir);
        final replaced =
            choice == SharedDraftChoice.takeCloud ||
            choice == SharedDraftChoice.keepBoth;
        expect(r.verified.revision, replaced ? 6 : 5);
        if (!replaced) expect(json['tempoBpm'], 126);
        expect(
          (await ProjectManager.listProjects()).length,
          choice == SharedDraftChoice.keepBoth ? 2 : 1,
        );
        if (replaced) {
          final recovery = Directory('${dir.parent.path}/.draft_recovery_v1');
          expect(await recovery.exists(), true);
        }
      },
    );
  }
  test(
    'asset-only changes are dirty and cannot be silently replaced',
    () async {
      final dir = await open();
      final file = File('${dir.path}/audio/tone.wav');
      await file.writeAsBytes([1, 2, 3]);
      revision = 6;
      await reopen(dir);
      expect(await file.readAsBytes(), [1, 2, 3]);
      expect((await store.readFor(dir, 'recipient')).verified.revision, 5);
    },
  );
  test(
    'downgrade changes access without stamping base or rewriting draft',
    () async {
      final dir = await open();
      await edit(dir);
      final source = await File('${dir.path}/project.json').readAsString();
      role = 'viewer';
      revision = 6;
      final result = await reopen(dir);
      expect(result.record.currentRole, 'viewer');
      expect(result.record.verified.revision, 5);
      expect(await File('${dir.path}/project.json').readAsString(), source);
      expect((await reopen(dir, refresh: false)).record.isEditor, false);
    },
  );
  test(
    'revoked explicit destination denies while On Device keeps read-only bytes',
    () async {
      final dir = await open();
      await edit(dir);
      status = 403;
      await expectLater(
        reopen(dir, explicit: true),
        throwsA(isA<CloudDownloadException>()),
      );
      final offline = await reopen(dir, refresh: false);
      expect(offline.record.currentRole, 'none');
      expect(offline.record.isEditor, false);
      expect(gets, 1);
    },
  );
  test('disabled delivery preserves retained Editor draft protection and blocks explicit entry', () async {
    final dir = await open();
    service.close();
    service = CloudProjectService(authenticatedDownloadsEnabled: false);
    expect((await reopen(dir)).record.isEditor, true);
    await expectLater(
      reopen(dir, explicit: true),
      throwsA(isA<CloudDownloadException>()),
    );
  });
  for (final error in [
    const SocketException('offline'),
    TimeoutException('offline'),
  ]) {
    test(
      'real manifest transport failure $error retains only verified local Edit access',
      () async {
        final dir = await open();
        await edit(dir);
        manifestError = error;
        expect((await reopen(dir)).record.isEditor, true);
        await expectLater(
          reopen(dir, explicit: true),
          throwsA(isA<CloudDownloadException>()),
        );
        expect(gets, 1);
      },
    );
  }
  for (final rejectedStatus in [302, 400]) {
    test(
      'redirect or malformed HTTP authorization $rejectedStatus cannot retain editable opening',
      () async {
        final dir = await open();
        status = rejectedStatus;
        manifestErrorBody = {};
        await expectLater(reopen(dir), throwsA(isA<CloudDownloadException>()));
        expect(gets, 1);
      },
    );
  }
  test(
    'malformed access never falls back to retained editable opening',
    () async {
      final dir = await open();
      role = 'admin';
      await expectLater(reopen(dir), throwsA(isA<CloudDownloadException>()));
      expect(gets, 1);
    },
  );
  test('Viewer upgrade requires a fresh verified snapshot', () async {
    role = 'viewer';
    final dir = await open();
    expect((await store.readFor(dir, 'recipient')).isEditor, false);
    role = 'editor';
    await reopen(dir);
    expect(gets, 2);
    expect((await store.readFor(dir, 'recipient')).isEditor, true);
  });
  test(
    'private recovery survives cache removal and respects account/copy limits',
    () async {
      final dir = await open();
      await edit(dir);
      final rec = await store.readFor(dir, 'recipient');
      final recovery = await SharedCloudDraftRecovery.preserve(rec);
      expect((await ProjectManager.listProjects()).length, 1);
      await dir.delete(recursive: true);
      await store.removeDeleted(dir, 'recipient');
      final op = CloudDownloadOperation(auth);
      try {
        await expectLater(
          SharedCloudDraftRecovery.recoverCopy(
            recovery,
            accountId: 'other',
            maxProjects: 10,
            requireCurrent: op.check,
          ),
          throwsA(isA<ProjectAccessDenied>()),
        );
        final copy = await SharedCloudDraftRecovery.recoverCopy(
          recovery,
          accountId: 'recipient',
          maxProjects: 10,
          requireCurrent: op.check,
          cloudWorkspaceId: 'education', cloudOrganizationId: 'school',
        );
        final json = await ProjectManager.readProjectJson(copy);
        expect(json['cloudWorkspaceId'], 'education');
        expect(json['cloudOrganizationId'], 'school');
        expect(json['tempoBpm'], 126);
        expect(json.containsKey('cloudGroupId'), false);
        expect(await File('${copy.path}/.draft.json').exists(), false);
        expect(await recovery.exists(), true);
      } finally {
        op.dispose();
      }
    },
  );
  test(
    'independent Editor copy strips cloud family and inherited history',
    () async {
      final dir = await open();
      await edit(dir);
      final rec = await store.readFor(dir, 'recipient');
      final p = DawProjectAccessPolicy.shared(rec.context(auth), auth);
      await p.validateProject(dir);
      try {
        final copy = await saveIndependentDawProjectCopy(
          source: dir,
          access: p,
          maxProjects: 10,
          useCompatibleAudio: false,
        );
        final json = await ProjectManager.readProjectJson(copy);
        expect(json['tempoBpm'], 126);
        expect(json.containsKey('cloudDocumentRevision'), false);
        expect(json.containsKey('undoHistory'), false);
      } finally {
        p.dispose();
      }
    },
  );
  test(
    'title-only changes retain the draft base and trigger a version choice',
    () async {
      final dir = await open();
      final json = await ProjectManager.readProjectJson(dir);
      json['name'] = 'Private title';
      await ProjectManager.writeProjectJson(dir, json);
      revision = 6;
      await reopen(dir);
      expect(
        (await ProjectManager.readProjectJson(dir))['name'],
        'Private title',
      );
      expect((await store.readFor(dir, 'recipient')).verified.revision, 5);
    },
  );
  test('retained refresh reduces access monotonically without changing content or baseline', () async {
    final dir = await open();
    await edit(dir);
    final original = await store.readFor(dir, 'recipient');
    final source = await File('${dir.path}/project.json').readAsString();
    await store.retainAccessCheck(original, 'viewer', requireCurrent: () {});
    await store.retainAccessCheck(original, 'editor', requireCurrent: () {});
    final viewer = await store.readFor(dir, 'recipient');
    expect(viewer.currentRole, 'viewer');
    expect(viewer.verified.revision, original.verified.revision);
    expect(viewer.fingerprint, original.fingerprint);
    expect(viewer.assetsFingerprint, original.assetsFingerprint);
    await store.retainAccessCheck(original, 'none', requireCurrent: () {});
    await store.retainAccessCheck(original, 'viewer', requireCurrent: () {});
    expect((await store.readFor(dir, 'recipient')).currentRole, 'none');
    final retainedOutput =
        Platform.environment['CLOUD_ACCESS_REFRESH_RETAINED_FIXTURES'];
    if (retainedOutput != null) {
      await Directory(retainedOutput).create(recursive: true);
      await store.file.copy('$retainedOutput/settled-none.json');
    }
    expect(await File('${dir.path}/project.json').readAsString(), source);
  });
  test('legacy Viewer denial survives refresh and restart without acquiring Editor provenance', () async {
    role = 'viewer';
    final dir = await open();
    final original = await store.readFor(dir, 'recipient');
    expect(original.accessRole, isNull);
    final source = await File('${dir.path}/project.json').readAsString();
    await store.retainAccessCheck(original, 'none', requireCurrent: () {});
    await store.retainAccessCheck(original, 'editor', requireCurrent: () {});
    await store.retainAccessCheck(original, 'viewer', requireCurrent: () {});
    final retained = await SharedCloudCacheStore(library)
        .readFor(dir, 'recipient');
    expect(retained.currentRole, 'none');
    expect(retained.hasEditorProvenance, false);
    expect(retained.toJson()['record_version'], 1);
    expect(retained.verified.revision, original.verified.revision);
    expect(await File('${dir.path}/project.json').readAsString(), source);
    final unsafe = {...retained.toJson(), 'access_role': 'editor'};
    expect(
      () => SharedCloudCacheRecord.parse(unsafe),
      throwsA(isA<CloudDownloadException>()),
    );
    final output =
        Platform.environment['CLOUD_ACCESS_REFRESH_RETAINED_FIXTURES'];
    if (output != null) {
      await Directory(output).create(recursive: true);
      await store.file.copy('$output/legacy-viewer-none.json');
    }
  });
  test('reduction during pending acknowledgement survives committed provenance recovery', () async {
    final dir = await open();
    await edit(dir);
    final previous = await store.readFor(dir, 'recipient');
    final next = SharedCloudCacheRecord(
      VerifiedCloudDownload(
        accountId: 'recipient',
        ownerId: 'owner',
        groupId: previous.verified.groupId,
        projectId: previous.verified.projectId,
        role: 'editor',
        revision: previous.verified.revision + 1,
        sizeBytes: previous.verified.sizeBytes,
        contentMd5: previous.verified.contentMd5,
        etag: previous.verified.etag,
      ),
      dir,
      previous.localProjectId,
      previous.fingerprint,
      previous.ownerDisplayName,
      previous.verifiedAt,
      accessRole: 'editor',
      accessVerifiedAt: previous.accessVerifiedAt,
      baselineTitle: previous.baselineTitle,
      assetsFingerprint: previous.assetsFingerprint,
      publicationId: 'cloud_project_upload#${'b' * 64}',
    );
    await store.file.writeAsString(
      jsonEncode({
        'version': 1,
        'records': {
          previous.key: {
            'current': previous.toJson(),
            'pending': next.toJson(),
            'pending_kind': 'publication',
          },
        },
      }),
    );
    await store.retainAccessCheck(previous, 'viewer', requireCurrent: () {});
    await store.retainAccessCheck(previous, 'editor', requireCurrent: () {});
    final retainedOutput =
        Platform.environment['CLOUD_ACCESS_REFRESH_RETAINED_FIXTURES'];
    if (retainedOutput != null) {
      await Directory(retainedOutput).create(recursive: true);
      await store.file.copy(
        '$retainedOutput/pending-viewer-acknowledgement.json',
      );
    }
    await store.recoverPublicationAcknowledgement(
      dir,
      'recipient',
      requireCurrent: () {},
    );
    final accepted = await store.readFor(dir, 'recipient');
    expect(accepted.currentRole, 'viewer');
    expect(accepted.verified.revision, next.verified.revision);
    expect((await ProjectManager.readProjectJson(dir))['tempoBpm'], 126);
  });
  test('permission refresh changes only registry access, never source or imported baseline', () async {
    final dir = await open();
    final original = await store.readFor(dir, 'recipient');
    final source = await File('${dir.path}/project.json').readAsString();
    await reopen(dir);
    final refreshed = await store.readFor(dir, 'recipient');
    expect(refreshed.fingerprint, original.fingerprint);
    expect(refreshed.assetsFingerprint, original.assetsFingerprint);
    expect(refreshed.verified.revision, original.verified.revision);
    expect(await File('${dir.path}/project.json').readAsString(), source);
  });
  test(
    'pending verified commit with changed assets remains blocked for recovery',
    () async {
      final dir = await open();
      final record = await store.readFor(dir, 'recipient');
      await store.prepare(record);
      await File('${dir.path}/audio/tone.wav').writeAsBytes([9]);
      await expectLater(
        store.recover(dir, 'recipient'),
        throwsA(isA<CloudDownloadException>()),
      );
      final data = jsonDecode(await store.file.readAsString());
      expect(data['records'][record.key]['pending'], isNotNull);
    },
  );
  for (final committed in [true, false]) {
    test(
      'pending import recovery ${committed ? 'resets' : 'retains'} the Editor draft undo baseline',
      () async {
        final dir = await open();
        final record = await store.readFor(dir, 'recipient');
        final json = await ProjectManager.readProjectJson(dir);
        const history = ProjectUndoHistoryStore();
        await history.save(
          projectDir: dir,
          undo: [
            ProjectUndoSnapshotRecord(
              id: 'private-tempo',
              description: 'Tempo',
              timestampMs: 1,
              before: {'tempoBpm': 120},
              after: {'tempoBpm': 126},
              command: {'type': 'tempo', 'before': 120, 'after': 126},
            ),
          ],
          redo: [],
        );
        final recovery = JsonAudioProjectPersistence.recoveryDirectoryFor(dir);
        await recovery.create(recursive: true);
        await File('${recovery.path}/private-state.json')
            .writeAsString(jsonEncode(json));
        final candidate = SharedCloudCacheRecord.parse({
          ...record.toJson(),
          'revision': 6,
        });
        await store.prepare(candidate);
        if (committed) {
          json['cloudDocumentRevision'] = 6;
          await ProjectManager.writeProjectJson(dir, json);
        }
        await store.recover(dir, 'recipient');
        expect(
          (await store.readFor(dir, 'recipient')).verified.revision,
          committed ? 6 : 5,
        );
        expect((await history.load(dir)).undo.length, committed ? 0 : 1);
        expect(await recovery.exists(), !committed);
      },
    );
  }
  test('private preservation is possible at a full copy limit but recovery respects the limit', () async {
    final dir = await open(max: 1);
    await edit(dir);
    final recovery = await SharedCloudDraftRecovery.preserve(
      await store.readFor(dir, 'recipient'),
    );
    final op = CloudDownloadOperation(auth);
    try {
      await expectLater(
        SharedCloudDraftRecovery.recoverCopy(
          recovery,
          accountId: 'recipient',
          maxProjects: 1,
          requireCurrent: op.check,
        ),
        throwsStateError,
      );
      expect(await recovery.exists(), true);
      expect((await ProjectManager.listProjects()).length, 1);
    } finally {
      op.dispose();
    }
  });
  test(
    'session replacement invalidates editing and late source persistence',
    () async {
      final dir = await open();
      final r = await store.readFor(dir, 'recipient');
      final p = DawProjectAccessPolicy.shared(r.context(auth), auth);
      await p.validateProject(dir);
      auth.debugPrimeSession(
        user: downloadUser('other'),
        tokens: downloadTokens(session: 'other'),
      );
      expect(p.canEdit, false);
      await expectLater(
        JsonAudioProjectPersistence(requireWrite: p.requireSourceWrite)
            .saveProjectState(
              projectDir: dir,
              projectState: {},
              mode: AudioProjectSaveMode.autosave,
            ),
        throwsA(isA<ProjectAccessDenied>()),
      );
      p.dispose();
    },
  );
  test(
    'private recovery keeps unfinished recording assets without a source write',
    () async {
      final dir = await open();
      final recording = File('${dir.path}/audio/unfinished.wav');
      await recording.writeAsBytes(cloudToneWav());
      final original = await File('${dir.path}/project.json').readAsString();
      final snapshot = await SharedCloudDraftRecovery.preserve(
        await store.readFor(dir, 'recipient'),
      );
      expect(
        await File('${snapshot.path}/audio/unfinished.wav').readAsBytes(),
        await recording.readAsBytes(),
      );
      expect(await File('${dir.path}/project.json').readAsString(), original);
    },
  );
  test(
    'latest private recovery selects only this account and cloud identity',
    () async {
      final dir = await open();
      final record = await store.readFor(dir, 'recipient');
      final first = await SharedCloudDraftRecovery.preserve(record);
      expect((await SharedCloudDraftRecovery.latest(record))!.path, first.path);
      await edit(dir, tempo: 130);
      final second = await SharedCloudDraftRecovery.preserve(record);
      expect(
        (await SharedCloudDraftRecovery.latest(record))!.path,
        second.path,
      );
    },
  );
  for (final scope in ['PROJECT_NOT_FOUND', 'GROUP_NOT_FOUND']) {
    test('$scope preserves source bytes and reduces only the authoritative cache scope', () async {
      final original = await open();
      final sibling = await open(projectId: 'frozen-1');
      final before = await File('${sibling.path}/project.json').readAsBytes();
      status = 404;
      manifestErrorBody = {'code': scope};
      expect((await reopen(original)).record.currentRole, 'none');
      expect((await reopen(sibling, refresh: false)).record.currentRole,
          scope == 'GROUP_NOT_FOUND' ? 'none' : 'editor');
      expect(await File('${sibling.path}/project.json').readAsBytes(), before);
      expect(gets, 2);
    });
  }
  test('unsupported registry record version cannot grant access', () async {
    final dir = await open();
    final contents = jsonDecode(await store.file.readAsString()) as Map;
    final row = (contents['records'] as Map).values.single as Map;
    (row['current'] as Map)['record_version'] = 999;
    await store.file.writeAsString(jsonEncode(contents));
    await expectLater(reopen(dir), throwsA(isA<CloudDownloadException>()));
  });
  test('removed-cache private work remains discoverable and recoverable for its account', () async {
    final dir = await open();
    final record = await store.readFor(dir, 'recipient');
    final json = await ProjectManager.readProjectJson(dir); json['tempoBpm'] = 126;
    await ProjectManager.writeProjectJson(dir, json);
    final snapshot = await SharedCloudDraftRecovery.preserve(record);
    await ProjectManager.deleteProject(dir); await store.removeDeleted(dir, 'recipient');
    final drafts = await SharedCloudDraftRecovery.orphaned(library, 'recipient', requireCurrent: () {});
    expect(drafts.single.directory.path, snapshot.path);
    expect(await SharedCloudDraftRecovery.orphaned(library, 'other', requireCurrent: () {}), isEmpty);
    await expectLater(SharedCloudDraftRecovery.recoverCopy(snapshot, accountId: 'recipient',
      maxProjects: 0, requireCurrent: () {}), throwsStateError);
    final copy = await SharedCloudDraftRecovery.recoverCopy(drafts.single.directory,
      accountId: 'recipient', maxProjects: 1, requireCurrent: () {});
    final copied = await ProjectManager.readProjectJson(copy);
    expect(copied['tempoBpm'], 126); expect(copied['cloudGroupId'], isNull);
    expect(await snapshot.exists(), true);
  });

}
