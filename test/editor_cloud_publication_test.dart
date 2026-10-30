import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/audio_project_persistence.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_asset_fingerprint.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/owner_cloud_publication.dart';
import 'package:mixroom/helpers/editor_exit_publication.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/project_comments_cloud_store.dart';
import 'package:mixroom/helpers/project_comments_service.dart';
import 'package:mixroom/models/cloud_project_comments.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';
import 'package:mixroom/helpers/shared_cloud_cache_store.dart';
import 'package:mixroom/helpers/shared_cloud_draft_recovery.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';

import 'support/cloud_bundle_fixture.dart';
import 'support/cloud_download_fixture.dart';
import 'support/cloud_comments_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root, directory;
  late AuthService auth;
  late SharedCloudCacheStore store;
  late CloudProjectService service;
  late DownloadTestClient client;
  late SharedCloudCacheRecord record;
  Map<String, dynamic>? session;
  var revision = 4, role = 'editor', publications = 0;
  var accessStatus = 200, enabled = true, loseResponse = false;
  var autoEnabled = true;
  var laterPublication = false;
  var postCommitAccessTransportFailure = false;
  Future<void> Function()? duringPut;
  Future<void> Function()? duringPostCommitAccess;
  String? initializeError;
  late List<int> uploaded;

  CloudProjectService createService() => CloudProjectService(
    httpClient: client,
    authenticatedDownloadsEnabled: true,
    viewerDownloadsEnabled: true,
    editorOpeningEnabled: true,
    sharingEnabled: true,
    invitationLinksEnabled: true,
    ownerUploadsEnabled: true,
    editorUploadsEnabled: enabled,
    editorAutoUploadsEnabled: autoEnabled,
    downloadGatewayUrl: 'https://gateway.test',
    sharingApiBaseUrl: 'https://api.test/prod',
    uploadStorageOrigins: 'https://objects.test',
  );
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SharedPreferences.getInstance();
    root = await Directory.systemTemp.createTemp('editor-publication-');
    ProjectManager.setRootDirectoryForTesting(root);
    directory = Directory(
      '${SharedCloudCachePaths.accountRoot(root, 'recipient').path}/draft',
    );
    await Directory('${directory.path}/audio').create(recursive: true);
    await File('${directory.path}/audio/tone.wav').writeAsBytes(cloudToneWav());
    final json = <String, dynamic>{
      'projectId': 'local-id',
      'name': 'Original',
      'version': 1,
      'mixKind': 'original',
      'cloudProjectId': 'cp-1',
      'cloudAccountId': 'recipient',
      'cloudGroupId': 'cp-1',
      'cloudDocumentRevision': 4,
      'tempoBpm': 120,
      'tracks': [
        {'fileName': 'tone.wav', 'rowIndex': 0},
      ],
    };
    await ProjectManager.writeProjectJson(directory, json);
    record = SharedCloudCacheRecord(
      const VerifiedCloudDownload(
        accountId: 'recipient',
        ownerId: 'owner',
        role: 'editor',
        groupId: 'cp-1',
        projectId: 'cp-1',
        revision: 4,
        sizeBytes: 2,
        contentMd5: '1B2M2Y8AsgTpgAmY7PhCfg==',
        etag: '"old"',
      ),
      directory.absolute,
      'local-id',
      ProjectCompatibilityService.cloudChangeFingerprint(json),
      'Owner',
      DateTime.now().toUtc().toIso8601String(),
      accessRole: 'editor',
      accessVerifiedAt: DateTime.now().toUtc().toIso8601String(),
      baselineTitle: 'Original',
      assetsFingerprint: await cloudProjectAssetsFingerprint(
        directory,
        includeCompatibility: true,
      ),
    );
    store = SharedCloudCacheStore(root);
    await store.prepare(record);
    await store.complete(record);
    // Private Editor history must survive publication (import clears it).
    json['undoHistory'] = {'private': true};
    await ProjectManager.writeProjectJson(directory, json);
    await File('${directory.path}/private-recovery').writeAsString('keep');
    auth = downloadAuth()
      ..debugPrimeSession(
        user: downloadUser('recipient'),
        tokens: downloadTokens(),
      );
    session = null;
    revision = 4;
    role = 'editor';
    publications = 0;
    accessStatus = 200;
    enabled = true;
    autoEnabled = true;
    loseResponse = false;
    laterPublication = false;
    postCommitAccessTransportFailure = false;
    duringPut = null;
    duringPostCommitAccess = null;
    uploaded = [];
    initializeError = null;
    client = DownloadTestClient((request) async {
      if (request.url.host == 'gateway.test') {
        if (session?['status'] == 'completed') await duringPostCommitAccess?.call();
        if (postCommitAccessTransportFailure && session?['status'] == 'completed') {
          throw http.ClientException('Access-check transport unavailable');
        }
        return downloadJson(
          accessStatus == 200
              ? downloadManifest(
                  [1, 2],
                  {
                    'role': role,
                    'revision':
                        laterPublication && session?['status'] == 'completed'
                        ? revision + 1
                        : revision,
                  },
                )
              : {
                  'code': accessStatus == 503
                      ? 'DOWNLOAD_DEPENDENCY_FAILURE'
                      : 'ACCESS_DENIED',
                },
          status: accessStatus,
        );
      }
      if (request.method == 'PUT') {
        expect(
          request.headers.keys.any((k) => k.toLowerCase() == 'authorization'),
          false,
        );
        uploaded = await request.finalize().toBytes();
        expect(
          base64Encode(md5.convert(uploaded).bytes),
          session!['content_md5'],
        );
        await duringPut?.call();
        return http.StreamedResponse(const Stream.empty(), 200);
      }
      if (request.method == 'GET') {
        return session == null ||
                request.url.pathSegments.last != session!['operation_id']
            ? downloadJson({'code': 'SESSION_NOT_FOUND'}, status: 404)
            : downloadJson(session!);
      }
      if (request.url.path.endsWith('/abort')) {
        if (session!['status'] != 'completed') {
          session!['status'] = 'aborted';
        }
        return downloadJson(session!);
      }
      if (request.url.path.endsWith('/complete')) {
        if (session!['status'] != 'completed') {
          publications++;
          revision++;
          session!['status'] = 'completed';
          final publication =
              'cloud_project_upload#${publications.toString().padLeft(64, '0')}';
          session!['publication'] = {
            'revision': revision,
            'size_bytes': session!['size_bytes'],
            'content_md5': session!['content_md5'],
            'etag': '"new"',
            'publication_id': publication,
          };
          session!['cloud_project'] = {
            'project_id': 'cp-1',
            'user_id': 'owner',
            'owner_user_id': 'owner',
            'role': 'editor',
            'group_id': 'cp-1',
            'member_kind': 'original',
            'status': 'active',
            'storage_mode': 's3_mixroom',
            'name': session!['name'],
            'document_revision': revision,
            'document_size_bytes': session!['size_bytes'],
            'document_upload_session_id': publication,
          };
        }
        if (loseResponse) {
          loseResponse = false;
          return downloadJson({'code': 'UPLOAD_UNAVAILABLE'}, status: 503);
        }
        return downloadJson(session!);
      }
      final body = jsonDecode((request as http.Request).body) as Map;
      if (initializeError != null) {
        return downloadJson({'code': initializeError}, status: 409);
      }
      if (session?['operation_id'] != body['operation_id']) session = null;
      session ??= {
        'status': 'pending',
        'operation_id': body['operation_id'],
        'owner_user_id': 'owner',
        'uploader_user_id': 'recipient',
        'uploader_role': 'editor',
        'project_id': 'cp-1',
        'group_id': 'cp-1',
        'base_revision': body['expected_revision'],
        'name': body['name'],
        'size_bytes': body['size_bytes'],
        'content_md5': body['content_md5'],
        'expires_at_epoch': 2000000000,
      };
      return downloadJson({
        ...session!,
        'upload_url': 'https://objects.test/staging',
        'upload_headers': {
          'content-type': 'application/octet-stream',
          'content-md5': session!['content_md5'],
        },
      });
    });
    service = createService();
  });
  tearDown(() async {
    service.close();
    auth.dispose();
    ProjectManager.setRootDirectoryForTesting(null);
    await root.delete(recursive: true);
  });
  Future<OwnerPublicationResult?> publish({CloudDownloadOperation? operation}) => OwnerCloudPublication(service)
      .publish(
        auth: auth,
        directory: directory,
        cloudProjectId: 'cp-1',
        editor: record,
        operation: operation,
      );
  Future<void> edit([int tempo = 126]) async {
    final json = await ProjectManager.readProjectJson(directory);
    json['tempoBpm'] = tempo;
    await ProjectManager.writeProjectJson(directory, json);
  }

  Future<OwnerPublicationResult?> autoPublish() => OwnerCloudPublication(service).publish(
    auth: auth, directory: directory, cloudProjectId: 'cp-1', editor: record,
    onlyIfChanged: true, automatic: true,
  );
  for (final automatic in [false, true]) {
    test('Editor ${automatic ? 'Auto' : 'manual'} publication carries canonical comments without fetching updates', () async {
      final music = await ProjectManager.readProjectJson(directory);
      (music['tracks'] as List).first['clipId'] = 'stable-clip';
      await ProjectManager.writeProjectJson(directory, music);
      await edit();
      await File('${directory.path}/comments.json').writeAsString('UNTRUSTED SIDECAR');
      var commentReads = 0;
      final comments = ProjectCommentsService(enabled: true, baseUrl: 'https://comments.test',
        httpClient: DownloadTestClient((request) {
          commentReads++;
          expect(request.method, 'GET');
          final entries = cloudCommentEntries();
          final message = entries.last['message'] as Map<String, dynamic>;
          message['id'] = (message['id'] as String).replaceFirst('-root', '');
          return downloadJson(cloudCommentPage(binding: cloudCommentBinding(
            account: 'recipient', scope: 'shared'), entries: entries));
        }));
      final op = CloudDownloadOperation(auth);
      final reader = ProjectCommentsCloudReader(library: root, operation: op,
        target: CloudProjectCommentsTarget.fromProject(await ProjectManager.readProjectJson(directory),
          accountId: 'recipient', access: record.context(auth)), service: comments);
      try {
        final current = await reader.fetchAndCache();
        final result = (await (automatic ? autoPublish() : publish()))!;
        expect(result.metadataRecovered, true);
        expect(result.hasLocalChanges, false);
        final archive = ZipDecoder().decodeBytes(uploaded);
        final meta = jsonDecode(utf8.decode(archive.findFile('meta.json')!.content as List<int>)) as Map;
        expect(meta['bundleVersion'], 2);
        expect(meta['projectComments'], current.document.toJson());
        expect(jsonEncode(meta), isNot(contains('UNTRUSTED')));
        expect(archive.findFile('comments.json'), isNull);
        expect(commentReads, 1);
        expect(await File('${directory.path}/comments.json').readAsString(), 'UNTRUSTED SIDECAR');
      } finally { reader.dispose(); comments.close(); }
    });
  }

  test('background exit publishes a saved Editor draft without a live editor or native engine', () async {
    final json = await ProjectManager.readProjectJson(directory);
    json['tempoBpm'] = 143;
    await ProjectManager.writeProjectJson(directory, json);
    await publishSavedEditorProject(auth: auth, directory: directory, service: service,
      accountId: auth.signedInUser!.userId, sessionGeneration: auth.sessionGeneration, editor: record);
    expect(publications, 1);
    final saved = await ProjectManager.readProjectJson(directory);
    expect(saved['tempoBpm'], 143);
    expect(saved['cloudDocumentRevision'], 5);
    final bundle = ZipDecoder().decodeBytes(uploaded);
    final shipped = jsonDecode(utf8.decode(bundle.findFile('project.json')!.content)) as Map;
    expect(shipped['tempoBpm'], 143);
  });

  test('background exit refuses a changed account before reading or publishing', () async {
    await publishSavedEditorProject(auth: auth, directory: directory, service: service,
      accountId: 'different-account', sessionGeneration: auth.sessionGeneration, editor: record);
    expect(client.requests, isEmpty);
    expect(publications, 0);
  });

  test('verified newer Editor import retires an uninitialized stale intent', () async {
    await edit();
    initializeError = 'REVISION_CONFLICT';
    await expectLater(publish(), throwsA(isA<CloudSharingException>()));
    final journal = (await root.list(recursive: true).where((f) =>
        f is File && f.path.endsWith('/intent.json')).toList()).single as File;
    final old = jsonDecode(await journal.readAsString()) as Map;
    final oldBundle = File(old['bundle']);
    final bytes = await oldBundle.readAsBytes();
    // Materialize the accepted result of a verified Take Cloud import, then
    // edit that working copy. Neither a listing nor a request result sets it.
    final json = await ProjectManager.readProjectJson(directory);
    json['cloudDocumentRevision'] = 5;
    json['tempoBpm'] = 120;
    await File('${directory.path}/project.json').writeAsString(jsonEncode(json));
    record = SharedCloudCacheRecord.parse({
      ...record.toJson(), 'revision': 5,
      'fingerprint': ProjectCompatibilityService.cloudChangeFingerprint(json),
    });
    await store.prepare(record);
    await store.complete(record);
    revision = 5;
    initializeError = null;
    await edit(128);
    final result = (await publish())!;
    expect(result.metadataRecovered, true);
    expect(result.receipt.revision, 6);
    expect(session!['base_revision'], 5);
    expect(session!['operation_id'], isNot(old['operation_id']));
    expect(publications, 1);
    expect(await oldBundle.readAsBytes(), bytes);
    expect(await File('${journal.parent.path}/${old['operation_id']}/superseded-intent.json').exists(), true);
  });
  test('verified clean Editor cache skips initialization without JSON synced fields', () async {
    expect(await autoPublish(), isNull);
    expect(session, isNull);
    expect(publications, 0);
    expect(await OwnerCloudPublication.hasIntent('recipient', 'cp-1'), false);
  });
  test('Editor Auto publishes asset-only changes then skips unchanged checkpoints', () async {
    await File('${directory.path}/audio/tone.wav').writeAsBytes(cloudToneWav(frequencyHz: 330));
    final result = (await autoPublish())!;
    expect(result.hasLocalChanges, false);
    expect(publications, 1);
    expect(await autoPublish(), isNull);
    expect(publications, 1);
  });
  test('JSON baseline cannot suppress an actual Editor draft publication', () async {
    await edit();
    final json = await ProjectManager.readProjectJson(directory);
    json['cloudChangeFingerprint'] = ProjectCompatibilityService.cloudChangeFingerprint(json);
    json['cloudPublishedName'] = json['name'];
    json['cloudPublishedAssetsFingerprint'] = await cloudProjectAssetsFingerprint(directory);
    await File('${directory.path}/project.json').writeAsString(jsonEncode(json));
    expect((await autoPublish())!.metadataRecovered, true);
    expect(publications, 1);
  });
  test('Editor Auto gate does not disable manual publication', () async {
    autoEnabled = false;
    service.close(); service = createService();
    await edit();
    await expectLater(autoPublish(), throwsA(isA<CloudSharingException>().having((e) => e.code, 'code', 'PUBLICATION_DISABLED')));
    expect(session, isNull);
    expect((await publish())!.metadataRecovered, true);
  });
  test('closed Auto intent remains fixed until explicit recovery retires it', () async {
    await edit();
    duringPut = () async => throw TimeoutException('test interruption');
    await expectLater(autoPublish(), throwsA(isA<TimeoutException>()));
    final operationId = session!['operation_id'];
    session!['status'] = 'expired';
    duringPut = null;
    for (var i = 0; i < 2; i++) {
      await expectLater(autoPublish(), throwsA(isA<CloudSharingException>().having((e) => e.code, 'code', 'SESSION_CLOSED')));
      expect(await OwnerCloudPublication.hasIntent('recipient', 'cp-1'), true);
      expect(session!['operation_id'], operationId);
      expect(publications, 0);
    }
    await expectLater(publish(), throwsA(isA<CloudSharingException>().having((e) => e.code, 'code', 'SESSION_CLOSED')));
    expect(await OwnerCloudPublication.hasIntent('recipient', 'cp-1'), false);
    expect((await autoPublish())!.metadataRecovered, true);
    expect(session!['operation_id'], isNot(operationId));
  });

  for (final mode in ['manual', 'auto', 'exit', 'retry']) {
    for (final rendered in [false, true]) {
      test(
        'Editor $mode sync preserves unavailable plugin source (stale audio=$rendered)',
        () async {
          final source = await ProjectManager.readProjectJson(directory);
          final effect = {
            'effectId': 'vst3:unavailable',
            'pluginOrigin': 'third_party',
            'stateBase64': 'canonical-fx-state',
            'bypassed': false,
            'params': {'mix': .4},
          };
          source['rowEffects'] = [
            {
              'row': 0,
              'effects': [effect],
            },
          ];
          source['master'] = {
            'effects': {
              'effects': [effect],
            },
          };
          (source['tracks'] as List).add({
            'clipId': 'missing-midi',
            'clipType': 'midi',
            'fileName': 'absent-render.wav',
            'instrumentId': 'vst3:missing-synth',
            'instrumentOrigin': 'third_party',
            'hostedInstrumentStateB64': 'canonical-synth-state',
            'midiNotes': [
              {
                'id': 'note',
                'pitch': 60,
                'startBeat': 0,
                'lengthBeats': 4,
                'velocity': .8,
              },
            ],
          });
          source['rowStates'] = [
            {
              'row': 0,
              'automationLanes': [
                {
                  'targetId': 'fx:0:mix',
                  'points': [
                    {'x': 0, 'volume': .4},
                  ],
                },
              ],
            },
          ];
          source['tempoBpm'] = 126;
          await ProjectManager.writeProjectJson(directory, source);
          if (rendered) {
            const fileName = 'compatibility/audio/old.wav';
            final audio = File('${directory.path}/$fileName');
            await audio.parent.create(recursive: true);
            await audio.writeAsBytes(cloudToneWav());
            final inspected = ProjectCompatibilityService.inspect(source);
            await ProjectCompatibilityService.writeCompatibleCopy(
              projectDir: directory,
              sourceProject: source,
              referenceMixFileName: fileName,
              artifacts: [
                for (final dependency in inspected.dependencies)
                  ProjectCompatibilityArtifact(
                    dependencyKey: dependency.key,
                    fileName: fileName,
                    fingerprint:
                        ProjectCompatibilityService.artifactFingerprint(
                          source,
                          dependency,
                        ),
                  ),
              ],
            );
            expect(
              await ProjectCompatibilityService.isCurrent(directory),
              true,
            );
            source['tempoBpm'] = 127;
            await ProjectManager.writeProjectJson(directory, source);
            expect(
              await ProjectCompatibilityService.isCurrent(directory),
              false,
            );
          }
          if (mode == 'retry') {
            duringPut = () async =>
                throw TimeoutException('upload interrupted');
            await expectLater(autoPublish(), throwsA(isA<TimeoutException>()));
            expect(
              await OwnerCloudPublication.hasIntent('recipient', 'cp-1'),
              true,
            );
            duringPut = null;
          }
          if (mode == 'exit') {
            await publishSavedEditorProject(
              auth: auth,
              directory: directory,
              service: service,
              accountId: auth.signedInUser!.userId,
              sessionGeneration: auth.sessionGeneration,
              editor: record,
            );
          } else {
            final result = await (mode == 'auto' || mode == 'retry'
                ? autoPublish()
                : publish());
            expect(result!.metadataRecovered, true);
            expect(result.hasLocalChanges, false);
          }
          expect(publications, 1);
          expect(
            (await store.readFor(directory, 'recipient')).verified.revision,
            5,
          );
          final archive = ZipDecoder().decodeBytes(uploaded);
          final shipped = jsonDecode(
            utf8.decode(archive.findFile('project.json')!.content),
          ) as Map;
          for (final field in [
            'rowEffects',
            'master',
            'tracks',
            'rowStates',
            'tempoBpm',
          ]) {
            expect(
              shipped[field],
              source[field],
              reason: '$field must retain canonical source state',
            );
            expect(
              (await ProjectManager.readProjectJson(directory))[field],
              source[field],
            );
          }
          expect(
            archive.files.any((file) => file.name.startsWith('compatibility/')),
            false,
          );
          expect(
            await OwnerCloudPublication.hasIntent('recipient', 'cp-1'),
            false,
          );
        },
      );
    }
  }

  test('Editor publishes Owner-owned content and advances registry without clearing private history', () async {
    await edit();
    final result = (await publish())!;
    expect(result.metadataRecovered, true);
    expect(result.hasLocalChanges, false);
    expect(result.receipt.project!.ownerUserId, 'owner');
    expect(result.cacheRecord!.verified.revision, 5);
    final json = await ProjectManager.readProjectJson(directory);
    expect(json['tempoBpm'], 126);
    expect(json['undoHistory'], {'private': true});
    expect(
      await File('${directory.path}/private-recovery').readAsString(),
      'keep',
    );
    final bundle = File('${root.path}/uploaded.mixroom');
    await bundle.writeAsBytes(uploaded);
    final canonical = await ProjectBundle.readCanonicalProjectJsonFromBundle(
      bundle,
    );
    expect(canonical!['undoHistory'], isNull);
    expect(canonical['cloudGroupId'], isNull);
    expect(canonical['tempoBpm'], 126);
    expect(publications, 1);
  });
  test('content and asset edits during upload remain dirty; no follow-up publication', () async {
    duringPut = () async {
      await edit(132);
      await File('${directory.path}/audio/tone.wav')
          .writeAsBytes([...cloudToneWav(), 1]);
    };
    final result = (await publish())!;
    expect(result.hasLocalChanges, true);
    expect(result.cacheRecord!.verified.revision, 5);
    expect((await ProjectManager.readProjectJson(directory))['tempoBpm'], 132);
    expect(publications, 1);
  });
  test('consecutive manual saves use newly accepted base', () async {
    await publish();
    await edit();
    final result = (await publish())!;
    expect(result.receipt.revision, 6);
    expect(session!['base_revision'], 5);
    expect(publications, 2);
  });
  test('lost completion response resolves the same operation once', () async {
    loseResponse = true;
    expect((await publish())!.metadataRecovered, true);
    expect(publications, 1);
  });
  test('observed downgrade after successful save stays Viewer while baseline advances', () async {
    duringPut = () async {
      role = 'viewer';
    };
    final result = (await publish())!;
    expect(result.metadataRecovered, true);
    expect(result.cacheRecord!.currentRole, 'viewer');
    expect(result.cacheRecord!.verified.revision, 5);
    expect(await SharedCloudDraftRecovery.latest(record), isNotNull);
  });
  test(
    'later publication remains known while acknowledging the winning snapshot',
    () async {
      await edit();
      laterPublication = true;
      final result = (await publish())!;
      expect(result.metadataRecovered, true);
      expect(result.receipt.revision, 5);
      expect(result.knownCloudRevision, 6);
      expect(result.cacheRecord!.verified.revision, 5);
      expect(result.hasLocalChanges, false);
      expect(publications, 1);
      expect(
        (await ProjectManager.readProjectJson(directory))['tempoBpm'],
        126,
      );
    },
  );
  test(
    'revoked access preserves private work and initiates no upload',
    () async {
      await edit();
      accessStatus = 403;
      await expectLater(
        publish(),
        throwsA(
          isA<CloudSharingException>().having(
            (e) => e.code,
            'code',
            'ACCESS_DENIED',
          ),
        ),
      );
      expect((await store.readFor(directory, 'recipient')).currentRole, 'none');
      expect(await SharedCloudDraftRecovery.latest(record), isNotNull);
      expect(publications, 0);
      expect(client.requests.where((r) => r.method == 'PUT'), isEmpty);
    },
  );
  test(
    'newer current publication does not silently change the draft base',
    () async {
      revision = 5;
      await expectLater(
        publish(),
        throwsA(
          isA<CloudSharingException>().having(
            (e) => e.code,
            'code',
            'REVISION_CONFLICT',
          ),
        ),
      );
      expect(
        (await store.readFor(directory, 'recipient')).verified.revision,
        4,
      );
      expect(session, isNull);
    },
  );
  test(
    'disabled Editor gate does not create an intent or issue network writes',
    () async {
      enabled = false;
      service = createService();
      await expectLater(
        publish(),
        throwsA(
          isA<CloudSharingException>().having(
            (e) => e.code,
            'code',
            'PUBLICATION_DISABLED',
          ),
        ),
      );
      expect(client.requests, isEmpty);
      expect(await OwnerCloudPublication.hasIntent('recipient', 'cp-1'), false);
    },
  );
  test('post-commit access transport failure cannot cancel winning receipt acknowledgement', () async {
    postCommitAccessTransportFailure = true;
    final result = (await publish())!;
    expect(result.metadataRecovered, true);
    expect(result.receipt.revision, 5);
    expect((await ProjectManager.readProjectJson(directory))['cloudDocumentRevision'], 5);
    expect((await store.readFor(directory, 'recipient')).verified.revision, 5);
    expect(publications, 1);
    expect(await OwnerCloudPublication.hasIntent('recipient', 'cp-1'), false);
  });

  test('session replacement during post-commit refresh retains the receipt without late acknowledgement', () async {
    duringPostCommitAccess = () async {
      auth.debugPrimeSession(user: downloadUser('different-account'), tokens: downloadTokens());
    };
    await expectLater(publish(), throwsA(isA<CloudDownloadException>().having((e) => e.code, 'code', 'CANCELLED')));
    expect(publications, 1);
    expect((await ProjectManager.readProjectJson(directory))['cloudDocumentRevision'], 4);
    expect((await store.readFor(directory, 'recipient')).verified.revision, 4);
    expect(await OwnerCloudPublication.hasIntent('recipient', 'cp-1'), true);
  });

  test('explicit cancellation propagates to post-commit access refresh', () async {
    final operation = CloudDownloadOperation(auth);
    addTearDown(operation.dispose);
    duringPostCommitAccess = () async => operation.cancel();
    await expectLater(publish(operation: operation), throwsA(isA<CloudDownloadException>().having((e) => e.code, 'code', 'CANCELLED')));
    expect(publications, 1);
    expect((await ProjectManager.readProjectJson(directory))['cloudDocumentRevision'], 4);
    expect(await OwnerCloudPublication.hasIntent('recipient', 'cp-1'), true);
  });

  test('malformed uploader receipt never advances local provenance', () async {
    duringPut = () async {
      session!['uploader_user_id'] = 'other-account';
    };
    await expectLater(
      publish(),
      throwsA(
        isA<CloudSharingException>().having(
          (e) => e.code,
          'code',
          'INVALID_RESPONSE',
        ),
      ),
    );
    expect((await store.readFor(directory, 'recipient')).verified.revision, 4);
  });
  test('cloud commit survives changed local binding; disabled recovery reads the winning receipt', () async {
    duringPut = () async {
      final json = await ProjectManager.readProjectJson(directory);
      json['projectId'] = 'changed-binding';
      await ProjectManager.writeProjectJson(directory, json);
    };
    final published = (await publish())!;
    expect(published.metadataRecovered, false);
    expect(publications, 1);
    expect(await OwnerCloudPublication.hasIntent('recipient', 'cp-1'), true);
    final json = await ProjectManager.readProjectJson(directory);
    json['projectId'] = 'local-id';
    await ProjectManager.writeProjectJson(directory, json);
    enabled = false;
    postCommitAccessTransportFailure = true;
    service = createService();
    final puts = client.requests.where((r) => r.method == 'PUT').length;
    final recovered = (await publish())!;
    expect(recovered.metadataRecovered, true);
    expect(recovered.cacheRecord!.verified.revision, 5);
    expect(client.requests.where((r) => r.method == 'PUT').length, puts);
    expect(publications, 1);
  });
  for (final boundary in [2, 3, 4, 5, 6]) {
    test(
      'publication bookkeeping crash boundary $boundary retains draft and private history',
      () async {
        final candidate = SharedCloudCacheRecord(
          const VerifiedCloudDownload(
            accountId: 'recipient',
            ownerId: 'owner',
            role: 'editor',
            groupId: 'cp-1',
            projectId: 'cp-1',
            revision: 5,
            sizeBytes: 3,
            contentMd5: '1B2M2Y8AsgTpgAmY7PhCfg==',
            etag: '"new"',
          ),
          directory.absolute,
          record.localProjectId,
          record.fingerprint,
          record.ownerDisplayName,
          record.verifiedAt,
          accessRole: 'editor',
          accessVerifiedAt: record.accessVerifiedAt,
          baselineTitle: record.baselineTitle,
          assetsFingerprint: record.assetsFingerprint,
          publicationId: 'cloud_project_upload#${'a' * 64}',
        );
        await edit(132);
        var calls = 0;
        try {
          await store.acknowledgePublication(
            record,
            candidate,
            requireCurrent: () {
              if (++calls == boundary) {
                throw StateError('interrupted acknowledgement');
              }
            },
          );
        } on StateError {
          /* Simulated process stops at this production guard. */
        }
        await store.recover(directory, 'recipient');
        final current = await store.readFor(directory, 'recipient');
        expect(current.verified.revision, anyOf(4, 5));
        final json = await ProjectManager.readProjectJson(directory);
        expect(json['cloudDocumentRevision'], current.verified.revision);
        expect(json['tempoBpm'], 132);
        expect(json['undoHistory'], {'private': true});
        expect(
          await File('${directory.path}/private-recovery').readAsString(),
          'keep',
        );
        expect(await current.hasLocalChanges(), true);
      },
    );
  }
  test(
    'permission loss stays retained even when private recovery fails',
    () async {
      role = 'viewer';
      await expectLater(
        OwnerCloudPublication(service).publish(
          auth: auth,
          directory: directory,
          cloudProjectId: 'cp-1',
          editor: record,
          onAccessLost: (_) async {
            throw StateError('recovery failed');
          },
        ),
        throwsA(
          isA<CloudSharingException>().having(
            (e) => e.code,
            'code',
            'DRAFT_RECOVERY_REQUIRED',
          ),
        ),
      );
      expect(
        (await store.readFor(directory, 'recipient')).currentRole,
        'viewer',
      );
      expect(publications, 0);
    },
  );
  test('retryable authorization failure leaves draft access and provenance unchanged', () async {
    accessStatus = 503;
    await expectLater(publish(), throwsA(isA<CloudSharingException>()));
    expect((await store.readFor(directory, 'recipient')).currentRole, 'editor');
    expect((await store.readFor(directory, 'recipient')).verified.revision, 4);
    expect(publications, 0);
  });
  test(
    'recovery of a closed attempt still records current permission loss',
    () async {
      duringPut = () async {
        throw StateError('interrupted transfer');
      };
      await expectLater(publish(), throwsA(isA<StateError>()));
      session!['status'] = 'aborted';
      role = 'viewer';
      duringPut = null;
      await expectLater(
        publish(),
        throwsA(
          isA<CloudSharingException>().having(
            (e) => e.code,
            'code',
            'SESSION_CLOSED',
          ),
        ),
      );
      final retained = await store.readFor(directory, 'recipient');
      expect(retained.currentRole, 'viewer');
      expect(retained.verified.revision, 4);
      expect(publications, 0);
      expect(await SharedCloudDraftRecovery.latest(record), isNotNull);
    },
  );
  test('queued stale device saves preserve the accepted publication and newer draft', () async {
    final queued = await ProjectManager.readProjectJson(directory);
    final policy = DawProjectAccessPolicy.shared(record.context(auth), auth);
    addTearDown(policy.dispose);
    await policy.validateProject(directory);
    final accepted = (await publish())!.cacheRecord!;
    policy.acknowledgeRetainedContext(accepted.context(auth));
    queued['tempoBpm'] = 132;
    await JsonAudioProjectPersistence(requireWrite: policy.requireSourceWrite)
        .saveProjectState(
          projectDir: directory,
          projectState: queued,
          mode: AudioProjectSaveMode.autosave,
        );
    final json = await ProjectManager.readProjectJson(directory);
    expect(json['cloudDocumentRevision'], 5);
    expect(json['cloudPublicationId'], accepted.publicationId);
    expect(json['cloudGroupId'], 'cp-1');
    expect(json['tempoBpm'], 132);
    expect(json['undoHistory'], {'private': true});
    expect(
      await (await store.readFor(directory, 'recipient')).hasLocalChanges(),
      true,
    );
    expect(publications, 1);
  });
  test(
    'leaving before durable preparation makes no upload or retained intent',
    () async {
      final operation = CloudDownloadOperation(auth);
      addTearDown(operation.dispose);
      await expectLater(
        OwnerCloudPublication(service).publish(
          auth: auth,
          directory: directory,
          cloudProjectId: 'cp-1',
          editor: record,
          operation: operation,
          flush: () async {
            operation.cancel();
          },
        ),
        throwsA(isA<CloudDownloadException>()),
      );
      expect(session, isNull);
      expect(publications, 0);
      expect(await OwnerCloudPublication.hasIntent('recipient', 'cp-1'), false);
      expect(
        (await store.readFor(directory, 'recipient')).verified.revision,
        4,
      );
    },
  );
  test('account replacement stops a pending Editor save and same-account recovery reuses it', () async {
    duringPut = () async {
      auth.debugPrimeSession(
        user: downloadUser('other'),
        tokens: downloadTokens(),
      );
    };
    await expectLater(publish(), throwsA(isA<CloudDownloadException>()));
    final operationId = session!['operation_id'];
    expect(publications, 0);
    expect(await OwnerCloudPublication.hasIntent('recipient', 'cp-1'), true);
    expect((await store.readFor(directory, 'recipient')).verified.revision, 4);
    auth.debugPrimeSession(
      user: downloadUser('recipient'),
      tokens: downloadTokens(),
    );
    duringPut = null;
    final result = (await publish())!;
    expect(result.metadataRecovered, true);
    expect(session!['operation_id'], operationId);
    expect(publications, 1);
  });  test('stale optional compatibility files do not leave published draft dirty', () async {
    final stale = Directory('${directory.path}/compatibility');
    await stale.create();
    await File('${stale.path}/unused-render.wav').writeAsBytes(cloudToneWav());
    await edit();
    final result = (await publish())!;
    expect(result.metadataRecovered, true);
    final accepted = await store.readFor(directory, 'recipient');
    expect(await accepted.hasLocalChanges(), false, reason: 'No changes were made after the accepted publication');
  });

}
