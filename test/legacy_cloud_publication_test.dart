import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mixroom/config/app_api_config.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/legacy_cloud_publication.dart';
import 'package:mixroom/helpers/cloud_project_asset_index.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/helpers/project_comment_anchor_resolver.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/models/project_comments.dart';
// The same temporary-download path seam used by family publication tests.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/cloud_bundle_fixture.dart';
import 'support/cloud_download_fixture.dart';
import 'support/project_comments_fixture.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final Directory root;
  @override
  Future<String?> getTemporaryPath() async => '${root.path}/downloads';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root, directory;
  late AuthService auth;
  late CloudDownloadOperation operation;
  late CloudProjectService service;
  late PathProviderPlatform priorPaths;
  late Map<String, dynamic> source;
  late List<Map<String, dynamic>> remoteProjects;
  late List<String> requests;
  late List<LegacyCloudCapture> captures;
  List<int>? remoteBundle;
  Future<void> Function()? duringList;
  const fixtureTimeout = Duration(seconds: 10);
  final legacyApi = Uri.parse(
    AppApiConfig.apiBaseUrl.trim().replaceAll(RegExp(r'/$'), ''),
  );
  String fixtureRequestPath(Uri uri) {
    final prefix = legacyApi.path;
    return uri.origin == legacyApi.origin && uri.path.startsWith('$prefix/v1/')
        ? uri.path.substring(prefix.length)
        : uri.path;
  }

  http.Response jsonResponse(Map<String, dynamic> value, [int status = 200]) =>
      http.Response(
        jsonEncode(value),
        status,
        headers: {'content-type': 'application/json'},
      );

  List<int> bundle(Map<String, dynamic> value) {
    final bytes = utf8.encode(jsonEncode(value));
    return ZipEncoder().encode(
      Archive()..addFile(ArchiveFile('project.json', bytes.length, bytes)),
    );
  }

  Map<String, dynamic> remote([Map<String, dynamic> fields = const {}]) => {
    'project_id': 'cp-1',
    'user_id': 'owner',
    'name': source['name'],
    'group_id': '',
    'member_kind': '',
    'document_revision': 4,
    'document_size_bytes': 2,
    'status': 'active',
    'storage_mode': 'blob_mixroom',
    ...fields,
  };

  Future<LegacyCloudCapture> capture() async {
    final value = await captureLegacyCloudProject(
      directory: directory,
      operation: operation,
    );
    expect(value, isNotNull);
    captures.add(value!);
    return value;
  }

  Future<LegacyCloudUploadPlan?> preflight(
    LegacyCloudCapture value, {
    List<CloudProjectAccessItem> fallbackProjects = const [],
    List<WorkspaceAccessItem> fallbackWorkspaces = const [],
    String defaultWorkspaceId = '',
  }) => preflightLegacyCloudUpload(
    directory: directory,
    capture: value,
    operation: operation,
    service: service,
    fallbackProjects: fallbackProjects,
    fallbackWorkspaces: fallbackWorkspaces,
    defaultWorkspaceId: defaultWorkspaceId,
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('legacy-capture-test-');
    await Directory('${root.path}/downloads').create();
    priorPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root);
    ProjectManager.setRootDirectoryForTesting(root);
    directory = await ProjectManager.createNewProjectDir(name: 'Original');
    await Directory('${directory.path}/audio').create(recursive: true);
    await File('${directory.path}/audio/tone.wav').writeAsBytes(cloudToneWav());
    source = {
      ...await ProjectManager.readProjectJson(directory),
      'cloudProjectId': 'cp-1',
      'cloudAccountId': 'owner',
      'cloudDocumentRevision': 4,
      'tempoBpm': 120,
      'tracks': [
        {
          'fileName': 'tone.wav',
          'clipType': 'audio',
          'clipId': 'clip-1',
          'rowIndex': 0,
          'offset': 0.0,
          'trimStartMs': 0,
          'trimEndMs': 50,
        },
      ],
    };
    await ProjectManager.writeProjectJson(directory, source);
    auth = downloadAuth();
    operation = CloudDownloadOperation(auth);
    captures = [];
    remoteProjects = [remote()];
    requests = [];
    remoteBundle = null;
    duringList = null;
    service = CloudProjectService(
      sharingApiBaseUrl: 'https://api.test',
      httpClient: MockClient((request) async {
        final requestPath = fixtureRequestPath(request.url);
        final legacyOrigin = request.url.origin == legacyApi.origin;
        requests.add('${request.method} $requestPath');
        if (request.method == 'GET' &&
            legacyOrigin &&
            requestPath == '/v1/cloud-projects/me') {
          await duringList?.call();
          return jsonResponse({
            'cloud_projects': remoteProjects,
            'workspaces': [],
          });
        }
        if (request.method == 'GET' &&
            legacyOrigin &&
            requestPath == '/v1/cloud-projects/cp-1/download') {
          return jsonResponse({
            'cloud_project': {
              ...remoteProjects.single,
              'download_url': 'https://objects.test/remote.mixroom',
            },
          });
        }
        if (request.method == 'GET' &&
            request.url == Uri.parse('https://objects.test/remote.mixroom')) {
          return remoteBundle == null
              ? jsonResponse({'code': 'NO_REMOTE'}, 503)
              : http.Response.bytes(remoteBundle!, 200);
        }
        throw StateError(
          'Unexpected request: ${request.method} ${request.url}',
        );
      }),
    );
  });

  tearDown(() async {
    for (final value in captures) {
      await value.dispose();
    }
    service.close();
    operation.dispose();
    auth.dispose();
    ProjectManager.setRootDirectoryForTesting(null);
    PathProviderPlatform.instance = priorPaths;
    await root.delete(recursive: true);
  });

  test('account-scoped capture rejects another account before modifying its project', () async {
    source['libraryAccountId'] = 'another-owner';
    await File('${directory.path}/project.json').writeAsString(jsonEncode(source));
    final before = await File('${directory.path}/project.json').readAsBytes();
    ProjectManager.bindLibraryAccount(() => operation.accountId);
    await expectLater(captureLegacyCloudProject(directory: directory, operation: operation),
      throwsA(isA<CloudDownloadException>().having((e) => e.code, 'code', 'ACCESS_DENIED')));
    expect(await File('${directory.path}/project.json').readAsBytes(), before);
    expect(requests, isEmpty);
  });

  test(
    'missing remote detaches only metadata and keeps newer work and comments',
    () async {
      (source['tracks'] as List).cast<Map>().single.remove('clipId');
      await ProjectManager.writeProjectJson(directory, source);
      await const ProjectCommentsStore().update(
        directory,
        (_) => ProjectCommentsState(document: commentDocument()),
      );
      final value = await capture();
      final privateBefore = await File('${value.snapshot.path}/project.json')
          .readAsString();
      final entered = Completer<void>(), released = Completer<void>();
      duringList = () async {
        entered.complete();
        await released.future.timeout(fixtureTimeout);
      };
      remoteProjects = [];
      final pending = preflight(value).timeout(fixtureTimeout);
      await entered.future.timeout(fixtureTimeout);
      await ProjectManager.writeProjectJson(directory, {
        ...source,
        'tempoBpm': 128,
        'name': 'Newer title',
        'undoHistory': {'keep': true},
      });
      final commentBefore = await File('${directory.path}/comments.json')
          .readAsBytes();
      released.complete();
      final result = (await pending)!;
      final current = await ProjectManager.readProjectJson(directory);
      expect(result.detached, isTrue);
      expect(result.cloudProjectId, isNull);
      expect(result.expectedRevision, isNull);
      expect(current['cloudProjectId'], isNull);
      expect(current['cloudDocumentRevision'], isNull);
      expect(current['tempoBpm'], 128);
      expect(current['name'], 'Newer title');
      expect(current['undoHistory'], {'keep': true});
      expect(
        await File('${directory.path}/comments.json').readAsBytes(),
        commentBefore,
      );
      expect(
        await File('${value.snapshot.path}/project.json').readAsString(),
        privateBefore,
      );
      expect(value.source['cloudProjectId'], 'cp-1');
      expect(result.source['cloudProjectId'], isNull);
      expect(result.source['tempoBpm'], 120);
      final discussion = value.commentsFor(true, operation);
      expect(discussion.source.absolute.path, value.snapshot.absolute.path);
      expect(discussion.document?.documentId, commentDocumentId);
      final privateAudio = await File('${value.snapshot.path}/audio/tone.wav')
          .readAsBytes();
      final exported = await ProjectBundle.exportMixroomBundle(
        projectDir: value.snapshot,
        audioMode: BundleAudioMode.preserveAsIs,
        detachedCloudSource: true,
        commentsSnapshot: discussion,
        outputDirectory: Directory('${root.path}/export'),
      );
      final archive = ZipDecoder().decodeBytes(
        await File(exported).readAsBytes(),
      );
      final canonical = jsonDecode(
        utf8.decode(archive.findFile('project.json')!.content),
      ) as Map;
      final meta = jsonDecode(
        utf8.decode(archive.findFile('meta.json')!.content),
      ) as Map;
      final expectedTracks =
          jsonDecode(jsonEncode(value.source['tracks'])) as List;
      final staleTracks =
          jsonDecode(jsonEncode(value.source['tracks'])) as List;
      normalizeCommentClipIdentities(
        expectedTracks,
        value.source['projectId'] as String,
        cloudProjectId: null,
      );
      normalizeCommentClipIdentities(
        staleTracks,
        value.source['projectId'] as String,
        cloudProjectId: 'cp-1',
      );
      expect(
        (canonical['tracks'] as List).single['clipId'],
        expectedTracks.single['clipId'],
      );
      expect(
        expectedTracks.single['clipId'],
        isNot(staleTracks.single['clipId']),
      );
      expect(canonical['cloudProjectId'], isNull);
      expect((meta['projectComments'] as Map)['documentId'], commentDocumentId);
      expect((meta['projectComments'] as Map)['threads'], isNotEmpty);
      expect(
        await File('${value.snapshot.path}/project.json').readAsString(),
        privateBefore,
      );
      expect(
        await File('${value.snapshot.path}/audio/tone.wav').readAsBytes(),
        privateAudio,
      );
      expect(requests, ['GET /v1/cloud-projects/me']);
    },
  );

  test(
    'new local project selects only its active default workspace without GET',
    () async {
      ProjectManager.stripCloudSyncMetadata(source);
      await ProjectManager.writeProjectJson(directory, source);
      final result = (await preflight(
        await capture(),
        defaultWorkspaceId: 'ws-default',
        fallbackWorkspaces: [
          WorkspaceAccessItem.fromJson({
            'workspace_id': 'ws-default',
            'organization_id': 'org-default',
            'status': 'active',
          }),
        ],
      ))!;
      expect(result.cloudProjectId, isNull);
      expect(result.workspaceId, 'ws-default');
      expect(result.organizationId, 'org-default');
      expect(requests, isEmpty);
    },
  );

  test(
    'missing remote workspace fields retain the eligible entitlement fallback',
    () async {
      final result = (await preflight(
        await capture(),
        fallbackProjects: [
          downloadProject({
            'group_id': '',
            'member_kind': '',
            'workspace_id': 'ws-1',
            'organization_id': 'org-1',
          }),
        ],
      ))!;
      expect(result.cloudProjectId, 'cp-1');
      expect(result.workspaceId, 'ws-1');
      expect(result.organizationId, 'org-1');
      expect(result.preflightWorkspaceId, '');
      expect(result.preflightOrganizationId, '');
      expect(result.expectedRevision, 4);
    },
  );

  test('a remote shared group refuses the legacy upload plan', () async {
    remoteProjects = [
      remote({'group_id': 'cp-1', 'member_kind': 'original'}),
    ];
    expect(await preflight(await capture()), isNull);
    expect(requests, ['GET /v1/cloud-projects/me']);
  });

  test(
    'identical canonical music rebases only the captured upload revision',
    () async {
      final value = await capture();
      remoteProjects = [
        remote({'document_revision': 5}),
      ];
      remoteBundle = bundle(value.source);
      final result = (await preflight(value))!;
      expect(result.expectedRevision, 5);
      expect(result.rebasedRevision, 5);
      expect(result.source['cloudDocumentRevision'], 4);
      expect(
        (await ProjectManager.readProjectJson(
          directory,
        ))['cloudDocumentRevision'],
        4,
      );
      expect(requests, [
        'GET /v1/cloud-projects/me',
        'GET /v1/cloud-projects/cp-1/download',
        'GET /remote.mixroom',
      ]);
    },
  );

  test(
    'numeric and legacy-string revision four match the remote without download',
    () async {
      for (final fields in [
        {'cloudDocumentRevision': '4'},
        {'cloudDocumentRevision': 4.0},
        {'cloud_document_revision': '4'},
      ]) {
        final local = {...source}
          ..remove('cloudDocumentRevision')
          ..remove('cloud_document_revision');
        local.addAll(fields);
        await File('${directory.path}/project.json')
            .writeAsString(jsonEncode(local));
        requests.clear();
        final result = (await preflight(await capture()))!;
        expect(result.expectedRevision, 4);
        expect(requests, ['GET /v1/cloud-projects/me']);
      }
    },
  );

  test('different remote music remains a revision conflict', () async {
    final value = await capture();
    remoteProjects = [
      remote({'document_revision': 5}),
    ];
    remoteBundle = bundle({...value.source, 'tempoBpm': 133});
    await expectLater(
      preflight(value),
      throwsA(
        isA<CloudSharingException>().having(
          (e) => e.code,
          'code',
          'REVISION_CONFLICT',
        ),
      ),
    );
    expect((await ProjectManager.readProjectJson(directory))['tempoBpm'], 120);
  });

  for (final workspace in ['', 'ws-1']) {
    test(
      'plugin sources reject divergent cloud edits (workspace=$workspace)',
      () async {
        source['master'] = {
          'effects': {
            'effects': [
              {
                'effectId': 'AudioUnit:Effects:com.acme.limiter',
                'pluginOrigin': 'third_party',
                'pluginState': 'canonical-plugin-state',
              },
            ],
          },
        };
        await ProjectManager.writeProjectJson(directory, source);
        final value = await capture();
        remoteProjects = [
          remote({
            'document_revision': 5,
            'workspace_id': workspace,
            'organization_id': workspace.isEmpty ? '' : 'org-1',
          }),
        ];
        remoteBundle = bundle({...value.source, 'tempoBpm': 133});
        await expectLater(
          preflight(value),
          throwsA(
            isA<CloudSharingException>().having(
              (e) => e.code,
              'code',
              'REVISION_CONFLICT',
            ),
          ),
        );
        expect(
          (await ProjectManager.readProjectJson(directory))['master'],
          source['master'],
        );
        remoteBundle = bundle(value.source);
        expect(
          (await preflight(value))!.expectedRevision,
          5,
          reason: 'Identical canonical music may still rebase a revision-only change.',
        );
      },
    );
  }

  test('unchanged music and published name do not create a capture', () async {
    await ProjectManager.prepareFirstPublicationClipIdentities(
      directory,
      requireWrite: operation.check,
    );
    final current = await ProjectManager.readProjectJson(directory);
    current['cloudPublishedAssetsFingerprint'] = await (await CloudProjectAssetIndex.read(directory)).fingerprint();
    await ProjectManager.writeProjectJson(directory, current);
    final value = await captureLegacyCloudProject(
      directory: directory,
      operation: operation,
      knownFingerprint: ProjectCompatibilityService.cloudChangeFingerprint(
        current,
      ),
      publishedName: current['name'] as String,
    );
    expect(value, isNull);
    expect(requests, isEmpty);
  });

  test(
    'newer live music during revision rebase defers the old capture',
    () async {
      final value = await capture();
      final privateBefore = await File('${value.snapshot.path}/project.json')
          .readAsBytes();
      remoteProjects = [
        remote({'document_revision': 5}),
      ];
      duringList = () async {
        await ProjectManager.writeProjectJson(directory, {
          ...value.source,
          'tempoBpm': 128,
          'name': 'Newer title',
        });
      };
      await expectLater(
        preflight(value),
        throwsA(
          isA<CloudSharingException>().having(
            (e) => e.code,
            'code',
            'LOCAL_WORK_CHANGED',
          ),
        ),
      );
      expect(
        (await ProjectManager.readProjectJson(directory))['tempoBpm'],
        128,
      );
      expect(
        await File('${value.snapshot.path}/project.json').readAsBytes(),
        privateBefore,
      );
      expect(requests, ['GET /v1/cloud-projects/me']);
    },
  );

  test(
    'replacement account cancels a held listing before stale-link detach',
    () async {
      final value = await capture();
      final entered = Completer<void>(), released = Completer<void>();
      duringList = () async {
        entered.complete();
        await released.future.timeout(fixtureTimeout);
      };
      remoteProjects = [];
      final before = await File('${directory.path}/project.json').readAsBytes();
      final pending = preflight(value).timeout(fixtureTimeout);
      final rejected = expectLater(
        pending,
        throwsA(
          isA<CloudDownloadException>().having(
            (e) => e.code,
            'code',
            'CANCELLED',
          ),
        ),
      );
      await entered.future.timeout(fixtureTimeout);
      auth.debugPrimeSession(
        user: downloadUser('replacement'),
        tokens: downloadTokens(session: 'replacement'),
      );
      released.complete();
      await rejected;
      expect(
        await File('${directory.path}/project.json').readAsBytes(),
        before,
      );
      expect(requests, ['GET /v1/cloud-projects/me']);
    },
  );

  test('missing local identity migrates once while a valid project_id alias survives', () async {
    for (final alias in [false, true]) {
      final before = {...source}
        ..remove('projectId')
        ..remove('project_id');
      if (alias) before['project_id'] = 'existing-alias-id';
      await File('${directory.path}/project.json')
          .writeAsString(jsonEncode(before));
      final value = await captureLegacyCloudProject(
        directory: directory,
        operation: operation,
        projectId: 'open-editor-id',
      );
      expect(value, isNotNull);
      captures.add(value!);
      final current = await ProjectManager.readProjectJson(directory);
      expect(
        value.source['projectId'] ?? value.source['project_id'],
        alias ? 'existing-alias-id' : 'open-editor-id',
      );
      expect(
        current['projectId'] ?? current['project_id'],
        alias ? 'existing-alias-id' : 'open-editor-id',
      );
      if (alias) expect(current['project_id'], 'existing-alias-id');
      expect(requests, isEmpty);
    }
  });

  test(
    'snake-case shared group refuses capture before changing the source',
    () async {
      await File('${directory.path}/project.json').writeAsString(
        jsonEncode({...source, 'cloud_group_id': 'shared-group'}),
      );
      final before = await File('${directory.path}/project.json').readAsBytes();
      final snapshotsBefore = Directory.systemTemp
          .listSync()
          .whereType<Directory>()
          .where(
            (d) => d.path.split('/').last.startsWith('mixroom_legacy_capture_'),
          )
          .map((d) => d.path)
          .toSet();
      await expectLater(
        captureLegacyCloudProject(directory: directory, operation: operation),
        throwsA(isA<CloudDownloadException>()),
      );
      final snapshotsAfter = Directory.systemTemp
          .listSync()
          .whereType<Directory>()
          .where(
            (d) => d.path.split('/').last.startsWith('mixroom_legacy_capture_'),
          )
          .map((d) => d.path)
          .toSet();
      expect(snapshotsAfter, snapshotsBefore);
      expect(
        await File('${directory.path}/project.json').readAsBytes(),
        before,
      );
      expect(requests, isEmpty);
    },
  );

  test(
    'captured project and audio stay immutable while working content advances',
    () async {
      final value = await capture();
      final privateJson = await File('${value.snapshot.path}/project.json')
          .readAsBytes();
      final privateAudio = await File('${value.snapshot.path}/audio/tone.wav')
          .readAsBytes();
      await ProjectManager.writeProjectJson(directory, {
        ...value.source,
        'tempoBpm': 127,
        'name': 'Newer work',
      });
      final result = (await preflight(value))!;
      expect(result.source['tempoBpm'], 120);
      expect(
        (await ProjectManager.readProjectJson(directory))['tempoBpm'],
        127,
      );
      expect(
        await File('${value.snapshot.path}/project.json').readAsBytes(),
        privateJson,
      );
      expect(
        sha256.convert(
          await File('${value.snapshot.path}/audio/tone.wav').readAsBytes(),
        ),
        sha256.convert(privateAudio),
      );
      await result.checkWorkingBinding(directory, operation);
      final latest = await ProjectManager.readProjectJson(directory);
      for (final change in [
        {'cloudProjectId': 'different-cloud'},
        {'cloud_account_id': 'different-account'},
        {'cloud_publication_id': 'different-receipt'},
      ]) {
        await ProjectManager.writeProjectJson(directory, {
          ...latest,
          ...change,
        });
        await expectLater(
          result.checkWorkingBinding(directory, operation),
          throwsA(
            isA<CloudDownloadException>().having(
              (e) => e.code,
              'code',
              'LOCAL_WORK_CHANGED',
            ),
          ),
        );
      }
    },
  );
}
