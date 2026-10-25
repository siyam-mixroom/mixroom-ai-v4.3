import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/cloud_project_operations.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/editor_exit_publication.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/cloud_project_asset_index.dart';
import 'package:mixroom/helpers/cloud_project_audio_encoding.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
// The public path-provider platform seam keeps all bundle files in this test.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'support/cloud_download_fixture.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final Directory root;
  @override
  Future<String?> getTemporaryPath() async => '${root.path}/tmp';
}

class _Uploads extends CloudProjectService {
  final started = <String, Completer<void>>{};
  final holds = <String, Completer<void>>{};
  final paths = <String>[];
  final tempos = <num>[];
  final expected = <int?>[];
  Object? failNext;
  final revisions = <String, int>{'cp-a': 4, 'cp-b': 4};

  Map<String, dynamic> remote(String id) => {
    'project_id': id,
    'local_project_id': id.substring(3),
    'user_id': 'owner',
    'name': 'Original',
    'group_id': '',
    'member_kind': '',
    'document_revision': revisions[id],
    'status': 'active',
    'storage_mode': 'blob_mixroom',
  };

  @override
  Future<CloudProjectAccessSnapshot> listProjects({
    required AuthService auth,
  }) async => CloudProjectAccessSnapshot.fromJson({
    'cloud_projects': revisions.keys.map(remote).toList(),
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
    final id = cloudProjectId!;
    paths.add(bundleFile.path);
    expected.add(expectedRevision);
    final began = started[id];
    if (began != null && !began.isCompleted) began.complete();
    final hold = holds.remove(id);
    await hold?.future;
    final failure = failNext;
    failNext = null;
    if (failure != null) throw failure;
    // A real transfer may read the file after another project starts exporting.
    final source = await ProjectBundle.readCanonicalProjectJsonFromBundle(
      bundleFile,
    );
    tempos.add(source!['tempoBpm'] as num);
    revisions[id] = expectedRevision! + 1;
    return CloudProjectUploadResult(
      project: CloudProjectAccessItem.fromJson(remote(id)),
      storage: CloudProjectStorageSummary.fromJson({}),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late AuthService auth;
  late _Uploads service;
  late List<Object> errors;
  late PathProviderPlatform priorPaths;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('pro178-publication-audit-');
    ProjectManager.setRootDirectoryForTesting(root);
    await Directory('${root.path}/tmp').create();
    priorPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root);
    auth = downloadAuth();
    service = _Uploads();
    errors = [];
  });
  tearDown(() async {
    service.close();
    auth.dispose();
    ProjectManager.setRootDirectoryForTesting(null);
    PathProviderPlatform.instance = priorPaths;
    await root.delete(recursive: true);
  });

  Future<Directory> project(String id, num tempo) async {
    final directory = await Directory('${root.path}/$id').create();
    await ProjectManager.writeProjectJson(directory, {
      'projectId': id,
      'name': 'Original',
      'cloudProjectId': 'cp-$id',
      'cloudAccountId': 'owner',
      'cloudDocumentRevision': 4,
      'tempoBpm': tempo,
      'tracks': [],
    });
    return directory;
  }

  Future<void> publish(Directory directory) =>
      publishSavedEditorProject(
        auth: auth,
        directory: directory,
        service: service,
        accountId: 'owner',
        sessionGeneration: auth.sessionGeneration,
      ).catchError((Object error) {
        errors.add(error);
      });

  test(
    'Exit publishes audio-only changes and records a reusable asset baseline',
    () async {
      final directory = await project('a', 120);
      final audio = await Directory('${directory.path}/audio').create();
      final file = File('${audio.path}/take.flac');
      await file.writeAsBytes([1, 2, 3, 4], flush: true);
      await publish(directory);
      expect(errors, isEmpty);
      final before = await ProjectManager.readProjectJson(directory);
      await file.writeAsBytes([4, 3, 2, 1], flush: true);
      await publish(directory);
      expect(errors, isEmpty);
      expect(
        service.paths,
        hasLength(2),
        reason: 'Unchanged project JSON must not hide an audio-only edit.',
      );
      final saved = await ProjectManager.readProjectJson(directory);
      expect(saved['cloudChangeFingerprint'], before['cloudChangeFingerprint']);
      final assets = await CloudProjectAssetIndex.read(directory);
      expect(
        saved['cloudPublishedAssetsFingerprint'],
        await assets.fingerprint(useCache: true),
      );
      expect(
        await assets.matchesBaseline(
          saved['cloudPublishedAssetsFingerprint'] as String,
        ),
        true,
      );
      await publish(directory);
      expect(
        service.paths,
        hasLength(2),
        reason: 'An unchanged project must not upload again.',
      );
    },
  );

  test(
    'Exit reuses main’s lossless audio encoding cache for later document edits',
    () async {
      final directory = await project('a', 120);
      final audio = await Directory('${directory.path}/audio').create();
      final source = File('${audio.path}/take.wav');
      await source.writeAsBytes([1, 2, 3, 4], flush: true);
      final cache = Directory('${directory.path}/.cloud-audio-cache');
      // Seed an already-confirmed encoding. A cache miss would call the native
      // codec, which this unit-test environment does not provide.
      final encoded = await cachedCloudAudioEncoding(
        source: source,
        cache: cache,
        convert: (output) async {
          await File(output).writeAsBytes([102, 76, 97, 67]);
        },
      );
      final before = await encoded.readAsBytes();
      await publish(directory);
      expect(errors, isEmpty);
      await ProjectManager.writeProjectJson(directory, {
        ...await ProjectManager.readProjectJson(directory),
        'tempoBpm': 143,
      });
      await publish(directory);
      expect(errors, isEmpty);
      expect(service.tempos, [120, 143]);
      expect(await encoded.readAsBytes(), before);
    },
  );

  test(
    'Exit shares main’s publication lease with library cloud saves',
    () async {
      final directory = await project('a', 120);
      final release = await CloudProjectOperations.acquire('owner', 'cp-a');
      final done = publish(directory);
      try {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(
          service.paths,
          isEmpty,
          reason: 'The library still owns this cloud revision.',
        );
        await ProjectManager.writeProjectJson(directory, {
          ...await ProjectManager.readProjectJson(directory),
          'cloudDocumentRevision': 5,
        });
        service.revisions['cp-a'] = 5;
      } finally {
        release();
        await done;
      }
      expect(errors, isEmpty);
      expect(service.expected, [5]);
    },
  );

  test(
    'audio changed during upload remains pending after the captured receipt',
    () async {
      final directory = await project('a', 120);
      final audio = await Directory('${directory.path}/audio').create();
      final file = File('${audio.path}/take.flac');
      await file.writeAsBytes([1, 2, 3, 4], flush: true);
      final began = service.started['cp-a'] = Completer<void>();
      final release = service.holds['cp-a'] = Completer<void>();
      final first = publish(directory);
      await began.future.timeout(const Duration(seconds: 10));
      try {
        await file.writeAsBytes([4, 3, 2, 1], flush: true);
      } finally {
        release.complete();
        await first;
      }
      expect(errors, isEmpty);
      final acknowledged = await ProjectManager.readProjectJson(directory);
      final current = await CloudProjectAssetIndex.read(directory);
      expect(
        await current.matchesBaseline(
          acknowledged['cloudPublishedAssetsFingerprint'] as String,
        ),
        false,
      );
      await publish(directory);
      expect(errors, isEmpty);
      expect(service.expected, [4, 5]);
    },
  );

  test(
    'Exit waits for an existing legacy upload before reading its new receipt',
    () async {
      final directory = await project('a', 143);
      final release = await CloudProjectOperations.acquire(
        'legacy-publication',
        p.normalize(directory.absolute.path),
      );
      final done = publish(directory);
      try {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(
          service.paths,
          isEmpty,
          reason: 'A prior autosync still owns publication.',
        );
        await ProjectManager.writeProjectJson(directory, {
          ...await ProjectManager.readProjectJson(directory),
          'cloudDocumentRevision': 5,
        });
        service.revisions['cp-a'] = 5;
      } finally {
        release();
        await done;
      }
      expect(errors, isEmpty);
      expect(service.expected, [5]);
      expect(service.tempos, [143]);
    },
  );

  test('two Exit saves serialize cloud revisions while newer local edits remain writable', () async {
    final directory = await project('a', 120);
    final began = service.started['cp-a'] = Completer<void>();
    final release = service.holds['cp-a'] = Completer<void>();
    final first = publish(directory);
    await began.future.timeout(const Duration(seconds: 10));
    Future<void>? second;
    try {
      await ProjectManager.writeProjectJson(directory, {
        ...await ProjectManager.readProjectJson(directory),
        'tempoBpm': 143,
      });
      second = publish(directory);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(
        service.paths,
        hasLength(1),
        reason: 'The first upload has not acknowledged its revision.',
      );
    } finally {
      release.complete();
      await first;
      await second;
    }
    expect(errors, isEmpty);
    expect(service.expected, [4, 5]);
    expect(service.tempos, [120, 143]);
    final saved = await ProjectManager.readProjectJson(directory);
    expect(saved['tempoBpm'], 143);
    expect(saved['cloudDocumentRevision'], 6);
  });

  test(
    'failed upload releases its lease and removes only its private files',
    () async {
      final directory = await project('a', 143);
      service.failNext = const SocketException('offline');
      await publish(directory);
      expect(errors, hasLength(1));
      expect(errors.single, isA<SocketException>());
      final failedBundle = File(service.paths.single);
      expect(await failedBundle.parent.exists(), false);
      expect(
        (await ProjectManager.readProjectJson(directory))['tempoBpm'],
        143,
      );
      errors.clear();
      await publish(directory).timeout(const Duration(seconds: 10));
      expect(errors, isEmpty);
      expect(service.tempos, [143]);
      expect(
        (await ProjectManager.readProjectJson(
          directory,
        ))['cloudDocumentRevision'],
        5,
      );
    },
  );

  test(
    'account change while waiting for a prior upload cancels publication',
    () async {
      final directory = await project('a', 143);
      final release = await CloudProjectOperations.acquire(
        'legacy-publication',
        p.normalize(directory.absolute.path),
      );
      final done = publish(directory);
      try {
        await Future<void>.delayed(Duration.zero);
        auth.debugPrimeSession(
          user: downloadUser('different'),
          tokens: downloadTokens(),
        );
      } finally {
        release();
        await done;
      }
      expect(service.paths, isEmpty);
      expect(errors, hasLength(1));
      expect(
        (await ProjectManager.readProjectJson(
          directory,
        ))['cloudDocumentRevision'],
        4,
      );
    },
  );

  test(
    'same-title projects own separate bundles until their uploads finish',
    () async {
      final a = await project('a', 120), b = await project('b', 143);
      final beganA = service.started['cp-a'] = Completer<void>();
      final beganB = service.started['cp-b'] = Completer<void>();
      final releaseA = service.holds['cp-a'] = Completer<void>();
      final first = publish(a);
      await beganA.future.timeout(const Duration(seconds: 10));
      Future<void>? second;
      try {
        second = publish(b);
        await beganB.future.timeout(const Duration(seconds: 10));
        expect(
          service.paths.toSet(),
          hasLength(2),
          reason: 'The first upload must keep its own bundle bytes.',
        );
      } finally {
        releaseA.complete();
        await first;
        await second;
      }
      expect(errors, isEmpty);
      expect(service.tempos, unorderedEquals([120, 143]));
      for (final bundle in service.paths) {
        expect(await File(bundle).exists(), false);
      }
    },
  );
}
