import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/cloud_project_family_preparation.dart';
import 'package:mixroom/helpers/cloud_project_asset_fingerprint.dart';
import 'package:mixroom/helpers/owner_cloud_publication.dart';
import 'package:mixroom/helpers/editor_exit_publication.dart';
import 'package:mixroom/helpers/project_comments_publication_handoff.dart';
import 'package:mixroom/helpers/project_comments_service.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/models/project_comments.dart';
import 'support/project_comments_fixture.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/project_recent_history.dart';
import 'package:mixroom/helpers/audio_project_persistence.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';
import 'package:mixroom/models/cloud_owner_upload.dart';
import 'package:mixroom/widgets/cloud_project_preparation_panel.dart';
import 'package:mixroom/widgets/cloud_project_share_entry.dart';

import 'support/cloud_download_fixture.dart';
import 'support/cloud_bundle_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root, project;
  late Map<String, dynamic> original;
  late CloudProjectService service;
  late DownloadTestClient client;
  late Map<String, dynamic>? session;
  late List<int> uploaded;
  var initialized = 0, completed = 0;
  Future<void> Function()? duringPut;
  var loseComplete = false;
  var completeOnAbort = false;
  String? initializeError, statusError;
  var publicationOwner = 'owner';
  var publicationRole = 'owner';
  late AuthService auth;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('owner-publication-test-');
    ProjectManager.setRootDirectoryForTesting(root);
    project = Directory('${root.path}/Original');
    await Directory('${project.path}/audio').create(recursive: true);
    await File('${project.path}/audio/tone.wav').writeAsBytes(cloudToneWav());
    original = {
      'projectId': 'local-id',
      'name': 'Original',
      'version': 1,
      'mixKind': 'original',
      'cloudProjectId': 'cp-1',
      'cloudDocumentRevision': 4,
      'tempoBpm': 120,
      'tracks': [
        {'fileName': 'tone.wav', 'rowIndex': 0},
      ],
      'familyId': 'local-family',
    };
    await ProjectManager.writeProjectJson(project, original);
    auth = downloadAuth();
    session = null;
    uploaded = [];
    initialized = 0;
    completed = 0;
    duringPut = null;
    loseComplete = false;
    completeOnAbort = false;
    initializeError = statusError = null;
    publicationOwner = publicationRole = 'owner';
    client = DownloadTestClient((request) async {
      expect(request.followRedirects, false);
      if (request.method == 'PUT') {
        expect(
          request.headers.keys.any((k) => k.toLowerCase() == 'authorization'),
          false,
        );
        expect(request.url.origin, 'https://objects.test');
        uploaded = await request.finalize().toBytes();
        expect(
          base64Encode(md5.convert(uploaded).bytes),
          session!['content_md5'],
        );
        await duringPut?.call();
        return http.StreamedResponse(const Stream.empty(), 200);
      }
      expect(request.headers['Authorization'], 'Bearer access');
      if (request.method == 'GET') {
        if (statusError != null) {
          return downloadJson({'code': statusError}, status: 503);
        }
        return session == null
            ? downloadJson({'code': 'SESSION_NOT_FOUND'}, status: 404)
            : downloadJson(session!);
      }
      if (request.url.path.endsWith('/complete') ||
          request.url.path.endsWith('/abort') && completeOnAbort) {
        if (session!['status'] != 'completed') {
          completed++;
          session!['status'] = 'completed';
          final publication = 'cloud_project_upload#${'a' * 64}';
          session!['publication'] = {
            'revision': session!['base_revision'] + 1,
            'size_bytes': session!['size_bytes'],
            'content_md5': session!['content_md5'],
            'etag': '"opaque"',
            'publication_id': publication,
          };
          session!['cloud_project'] = {
            'project_id': session!['project_id'],
            'user_id': publicationOwner,
            'owner_user_id': publicationOwner,
            'role': publicationRole,
            if (session!['workspace_id'] != null) 'workspace_id': session!['workspace_id'],
            if (session!['organization_id'] != null) 'organization_id': session!['organization_id'],
            'group_id': session!['group_id'],
            'member_kind': 'original',
            'status': 'active',
            'storage_mode': 's3_mixroom',
            'name': session!['name'],
            'document_revision': session!['base_revision'] + 1,
            'document_size_bytes': session!['size_bytes'],
            'document_upload_session_id': publication,
            if (session!['source_mode'] == 'create_original')
              'local_project_id': session!['local_project_id'],
          };
        }
        if (loseComplete) {
          loseComplete = false;
          return downloadJson({'code': 'UPLOAD_UNAVAILABLE'}, status: 503);
        }
        return downloadJson(session!);
      }
      if (request.url.path.endsWith('/abort')) {
        if (session!['status'] == 'pending') session!['status'] = 'aborted';
        return downloadJson(session!);
      }
      final body =
          jsonDecode((request as http.Request).body) as Map<String, dynamic>;
      initialized++;
      if (initializeError != null) {
        return downloadJson({'code': initializeError}, status: 409);
      }
      session ??= {
        'status': 'pending',
        'operation_id': body['operation_id'],
        'owner_user_id': publicationOwner,
        if (publicationRole == 'editor') 'uploader_user_id': 'owner',
        if (publicationRole == 'editor') 'uploader_role': publicationRole,
        if (body['workspace_id'] != null) 'workspace_id': body['workspace_id'],
        if (body['organization_id'] != null) 'organization_id': body['organization_id'],
        'project_id': body['source_mode'] == 'create_original'
            ? personalCloudProjectId('owner', body['local_project_id'])
            : 'cp-1',
        'group_id': body['source_mode'] == 'create_original'
            ? personalCloudProjectId('owner', body['local_project_id'])
            : 'cp-1',
        if (body.containsKey('source_mode')) 'source_mode': body['source_mode'],
        if (body.containsKey('local_project_id'))
          'local_project_id': body['local_project_id'],
        'base_revision': body['expected_revision'],
        'name': body['name'],
        'size_bytes': body['size_bytes'],
        'content_md5': body['content_md5'],
        'expires_at_epoch': 2000000000,
      };
      return downloadJson({
        ...session!,
        'upload_url': 'https://objects.test/staging?signature=secret',
        'upload_headers': {
          'content-type': 'application/octet-stream',
          'content-md5': session!['content_md5'],
        },
      });
    });
    service = CloudProjectService(
      httpClient: client,
      ownerUploadsEnabled: true,
      uploadStorageOrigins: 'https://objects.test',
      sharingApiBaseUrl: 'https://api.test/prod',
    );
  });
  tearDown(() async {
    service.close();
    auth.dispose();
    ProjectManager.setRootDirectoryForTesting(null);
    await root.delete(recursive: true);
  });
  Future<OwnerPublicationResult?> publish({bool changedOnly = false}) =>
      OwnerCloudPublication(service).publish(
        auth: auth,
        directory: project,
        cloudProjectId: 'cp-1',
        onlyIfChanged: changedOnly,
      );

  Future<OwnerPublicationResult?> create({bool explicit = true}) =>
      OwnerCloudPublication(service).publish(
        auth: auth,
        directory: project,
        cloudProjectId: personalCloudProjectId('owner', 'local-id'),
        createOriginal: explicit,
      );

  Future<void> makeLocal() async {
    original.remove('cloudProjectId');
    original.remove('cloudDocumentRevision');
    await ProjectManager.writeProjectJson(project, original);
  }

  Map<String, dynamic> publishedMetadata() {
    final archive = ZipDecoder().decodeBytes(uploaded);
    expect(archive.findFile('comments.json'), isNull);
    final meta = archive.findFile('meta.json')!;
    return jsonDecode(utf8.decode(meta.content as List<int>)) as Map<String, dynamic>;
  }

  test('workspace publication retains identity and scope through lost completion and later saves', () async {
    original.addAll({'cloudWorkspaceId': 'class-1', 'cloudOrganizationId': 'school-1'});
    await ProjectManager.writeProjectJson(project, original);
    loseComplete = true;
    final result = (await publish())!;
    expect(result.metadataRecovered, true);
    expect(result.receipt.project!.workspaceId, 'class-1');
    expect(result.receipt.project!.projectId, 'cp-1');
    expect(completed, 1);
    final accepted = await ProjectManager.readProjectJson(project);
    expect(accepted['cloudWorkspaceId'], 'class-1');
    expect(accepted['cloudOrganizationId'], 'school-1');
    expect(accepted['cloudGroupId'], 'cp-1');
    expect(accepted['cloudDocumentRevision'], 5);
    expect(await publish(changedOnly: true), isNull);
    expect(completed, 1);
  });

  test('workspace administrator preparation preserves actual project owner', () async {
    original.addAll({'cloudWorkspaceId': 'class-1', 'cloudOrganizationId': 'school-1'});
    await ProjectManager.writeProjectJson(project, original);
    publicationOwner = 'student'; publicationRole = 'editor';
    final descriptor = downloadProject({
      'user_id': 'student', 'owner_user_id': 'student', 'workspace_id': 'class-1',
      'organization_id': 'school-1', 'can_manage_access': true, 'can_write': true,
      'document_revision': 4,
    });
    final result = (await OwnerCloudPublication(service).publish(auth: auth,
      directory: project, cloudProjectId: 'cp-1', workspaceProject: descriptor))!;
    expect(result.metadataRecovered, true);
    expect(result.receipt.project!.ownerUserId, 'student');
    expect(result.receipt.project!.workspaceId, 'class-1');
    expect(result.receipt.json['uploader_role'], 'editor');
    expect((await ProjectManager.readProjectJson(project))['cloudProjectId'], 'cp-1');
  });

  test('workspace descriptor cannot prepare a project in another workspace', () async {
    original.addAll({'cloudWorkspaceId': 'class-1', 'cloudOrganizationId': 'school-1'});
    await ProjectManager.writeProjectJson(project, original);
    final descriptor = downloadProject({'user_id': 'student', 'workspace_id': 'other-class',
      'organization_id': 'school-1', 'can_manage_access': true, 'can_write': true});
    await expectLater(OwnerCloudPublication(service).publish(auth: auth,
      directory: project, cloudProjectId: 'cp-1', workspaceProject: descriptor),
      throwsA(isA<CloudSharingException>()));
    expect(initialized, 0);
  });

  test('first publication ships complete portable history and excludes private files', () async {
    await makeLocal();
    (original['tracks'] as List).first['clipId'] = 'stable-clip';
    await ProjectManager.writeProjectJson(project, original);
    final thread = commentThreadJson();
    thread['messages'] = [commentMessageJson(), commentMessageJson(id: 'reply', text: 'Reply 의견')];
    thread['status'] = 'resolved';
    thread['resolvedBy'] = 'local-author-1';
    thread['resolvedAtUtc'] = commentCreatedAt;
    final discussion = ProjectCommentsDocument(documentId: commentDocumentId,
      threads: [ProjectCommentThread.fromJson(thread)]);
    await const ProjectCommentsStore().update(project, (_) => ProjectCommentsState(
      document: discussion, device: const {'localHistorySource': true,
        'draftsByAuthor': {'account:owner': {'new': {'text': 'PRIVATE DRAFT'}}},
        'credential': 'PRIVATE CREDENTIAL'}));
    final before = await File('${project.path}/comments.json').readAsBytes();
    final fingerprint = ProjectCompatibilityService.cloudChangeFingerprint(original);
    final result = (await create())!;
    expect(result.metadataRecovered, true);
    expect(result.hasLocalChanges, false);
    final meta = publishedMetadata();
    expect(meta['bundleVersion'], 2);
    expect(meta['projectComments'], discussion.toJson());
    expect(jsonEncode(meta), isNot(contains('PRIVATE')));
    final canonical = jsonDecode(utf8.decode(ZipDecoder().decodeBytes(uploaded)
      .findFile('project.json')!.content as List<int>)) as Map<String, dynamic>;
    expect(ProjectCompatibilityService.cloudChangeFingerprint(canonical), fingerprint);
    expect(await File('${project.path}/comments.json').readAsBytes(), before);
  });

  test('retry retains the prepared discussion bytes while later local comments remain intact', () async {
    await makeLocal();
    await const ProjectCommentsStore().update(project, (_) => ProjectCommentsState(document: commentDocument()));
    duringPut = () async => throw TimeoutException('lost upload response');
    await expectLater(create(), throwsA(isA<TimeoutException>()));
    final frozen = List<int>.from(uploaded);
    final originalDiscussion = publishedMetadata()['projectComments'];
    await const ProjectCommentsStore().update(project, (_) => ProjectCommentsState(
      document: ProjectCommentsDocument(documentId: commentDocumentId,
        threads: [commentThread(id: 'later-comment')])));
    duringPut = null;
    expect((await create())!.metadataRecovered, true);
    expect(uploaded, frozen);
    expect(publishedMetadata()['projectComments'], originalDiscussion);
    expect((await const ProjectCommentsStore().load(project)).state!.document.threads.single.id, 'later-comment');
  });

  test('unreadable local annotations remain recoverable without failing music publication', () async {
    await makeLocal();
    const damaged = '{damaged comment input';
    await File('${project.path}/comments.json').writeAsString(damaged);
    final progress = <String>[];
    final result = await OwnerCloudPublication(service).publish(auth: auth,
      directory: project, cloudProjectId: personalCloudProjectId('owner', 'local-id'),
      createOriginal: true, onProgress: progress.add);
    expect(result!.metadataRecovered, true);
    expect(publishedMetadata().containsKey('projectComments'), false);
    expect(progress.any((value) => value.startsWith('Comments could not be included')), true);
    expect(await File('${project.path}/comments.json').readAsString(), damaged);
  });

  test('recovered first-publication receipt stays successful when comment bootstrap is unavailable', () async {
    SharedPreferences.setMockInitialValues({});
    await makeLocal();
    await const ProjectCommentsStore().update(
      project,
      (_) => ProjectCommentsState(
        document: commentDocument(),
        device: const {'localHistorySource': true},
      ),
    );
    final before = await File('${project.path}/comments.json').readAsBytes();
    var reads = 0;
    final comments = ProjectCommentsService(
      enabled: true,
      historyImportsEnabled: true,
      baseUrl: 'https://api.test',
      httpClient: DownloadTestClient((request) {
        reads++;
        return downloadJson({'code': 'COMMENTS_UNAVAILABLE'}, status: 503);
      }),
    );
    try {
      loseComplete = true;
      final publisher = OwnerCloudPublication(
        service,
        commentsService: comments,
      );
      final result = (await publisher.publish(
        auth: auth,
        directory: project,
        cloudProjectId: personalCloudProjectId('owner', 'local-id'),
        createOriginal: true,
      ))!;
      expect(result.metadataRecovered, true);
      await ProjectCommentsPublicationHandoff.afterPublication(
        auth: auth,
        sessionGeneration: auth.sessionGeneration,
        directory: project,
        localProjectId: 'local-id',
        publication: result.receipt.project!,
        service: comments,
      );
      expect(reads, 1);
      expect(initialized, 1);
      expect(completed, 1);
      expect(await File('${project.path}/comments.json').readAsBytes(), before);
      expect(
        (await ProjectManager.readProjectJson(
          project,
        ))['cloudDocumentRevision'],
        1,
      );
    } finally {
      comments.close();
    }
  });

  test('first publication attaches the existing Original without replacing work or family', () async {
    await makeLocal();
    final result = (await create())!;
    expect(result.receipt.revision, 1);
    expect(result.metadataRecovered, true);
    final json = await ProjectManager.readProjectJson(project);
    expect(json['projectId'], 'local-id');
    expect(json['familyId'], 'local-family');
    expect(json['cloudProjectId'], personalCloudProjectId('owner', 'local-id'));
    expect(json['cloudDocumentRevision'], 1);
    expect(await ProjectManager.listProjects(), hasLength(1));
  });

  test(
    'first publication retains edits made during PUT and the uploaded baseline',
    () async {
      await makeLocal();
      duringPut = () async {
        final current = await ProjectManager.readProjectJson(project);
        current['tempoBpm'] = 126;
        await ProjectManager.writeProjectJson(project, current);
      };
      final result = (await create())!;
      expect(result.hasLocalChanges, true);
      expect((await ProjectManager.readProjectJson(project))['tempoBpm'], 126);
      expect(
        (await ProjectManager.readProjectJson(
          project,
        ))['cloudDocumentRevision'],
        1,
      );
    },
  );

  test('lost creation completion returns the same winning receipt', () async {
    await makeLocal();
    loseComplete = true;
    expect((await create())!.metadataRecovered, true);
    expect(initialized, 1);
    expect(completed, 1);
  });

  test(
    'opening a missing replacement cannot choose first publication',
    () async {
      await makeLocal();
      await expectLater(
        create(explicit: false),
        throwsA(isA<CloudSharingException>()),
      );
      expect(initialized, 0);
    },
  );

  test(
    'publication rekeys Recent without advancing its DAW-open time',
    () async {
      await makeLocal();
      final history = ProjectRecentHistory(root);
      final opened = DateTime.utc(2026, 1, 2);
      await history.recordOpened(
        RecentProjectReference(
          kind: 'local',
          localProjectId: 'local-id',
          directory: project.absolute.path,
          openedAt: opened,
        ),
      );
      await create();
      final rows = await history.list('owner');
      expect(rows, hasLength(1));
      expect(rows.single.openedAt, opened);
      expect(
        rows.single.cloudProjectId,
        personalCloudProjectId('owner', 'local-id'),
      );
      expect(await history.list('other'), isEmpty);
    },
  );

  test(
    'retained creation journal protects the binding across accounts',
    () async {
      await makeLocal();
      duringPut = () async =>
          throw const CloudSharingException('UPLOAD_UNAVAILABLE', 'retry');
      await expectLater(create(), throwsA(isA<CloudSharingException>()));
      expect(await OwnerCloudPublication.hasCreationIntentFor(project), true);
      expect(
        await OwnerCloudPublication.hasCreationIntentFor(
          project,
          otherThanAccount: 'other',
        ),
        true,
      );
      expect(
        await OwnerCloudPublication.hasCreationIntentFor(
          project,
          otherThanAccount: 'owner',
        ),
        false,
      );
      duringPut = null;
      expect((await create())!.metadataRecovered, true);
      expect(initialized, 2);
      expect(completed, 1);
    },
  );

  test(
    'bundled demos and Frozen sources cannot create a cloud Original',
    () async {
      await makeLocal();
      for (final change in [
        {'bundledDemoAssetPath': 'assets/demo_projects/demo.mixroom'},
        {'mixKind': 'frozen'},
        {'cloud_workspace_id': 'workspace'},
        {'cloud_organization_id': 'organization'},
      ]) {
        await ProjectManager.writeProjectJson(project, {
          ...original,
          ...change,
        });
        await expectLater(create(), throwsA(isA<CloudSharingException>()));
      }
      expect(initialized, 0);
    },
  );

  test('an independent Demo copy is eligible without changing the bundled source', () async {
    await makeLocal();
    original['bundledDemoAssetPath']='assets/demo_projects/demo.mixroom';
    await ProjectManager.writeProjectJson(project,original);
    final copy=await ProjectManager.duplicateProject(project);
    final json=await ProjectManager.readProjectJson(copy);
    expect(json.containsKey('bundledDemoAssetPath'),false);
    final result=await OwnerCloudPublication(service).publish(auth:auth,directory:copy,
      cloudProjectId:personalCloudProjectId('owner',json['projectId']),createOriginal:true);
    expect(result!.metadataRecovered,true);expect(result.receipt.revision,1);
    expect((await ProjectManager.readProjectJson(project))['bundledDemoAssetPath'],original['bundledDemoAssetPath']);
    expect((await ProjectManager.readProjectJson(project))['cloudProjectId'],isNull);
  });

  test('opening recovery never initiates a pending first upload', () async {
    await makeLocal();
    duringPut=() async => throw const CloudSharingException('UPLOAD_UNAVAILABLE','retry');
    await expectLater(create(),throwsA(isA<CloudSharingException>()));
    final before=initialized;
    await expectLater(OwnerCloudPublication(service).publish(auth:auth,directory:project,
      cloudProjectId:personalCloudProjectId('owner','local-id'),createOriginal:true,recoverOnly:true),
      throwsA(isA<CloudSharingException>().having((error)=>error.code,'code','PUBLICATION_IN_PROGRESS')));
    expect(initialized,before);expect(completed,0);
    expect((await ProjectManager.readProjectJson(project))['cloudProjectId'],isNull);
  });

  test('committed creation with failed acknowledgement recovers while publication is disabled', () async {
    await makeLocal();
    duringPut=() async {
      final changed=await ProjectManager.readProjectJson(project);changed['projectId']='other-local';
      await ProjectManager.writeProjectJson(project,changed);
    };
    final first=(await create())!;expect(first.metadataRecovered,false);expect(first.receipt.revision,1);
    await ProjectManager.writeProjectJson(project,original);
    final disabled=CloudProjectService(httpClient:client,ownerUploadsEnabled:false,
      uploadStorageOrigins:'https://objects.test',sharingApiBaseUrl:'https://api.test/prod');
    final result=await OwnerCloudPublication(disabled).publish(auth:auth,directory:project,
      cloudProjectId:personalCloudProjectId('owner','local-id'),createOriginal:true,recoverOnly:true);
    expect(result!.metadataRecovered,true);expect(initialized,1);expect(completed,1);
    expect((await ProjectManager.readProjectJson(project))['cloudDocumentRevision'],1);
  });

  test(
    'publishes packaged snapshot and acknowledges identity/revision together',
    () async {
      final result = (await publish())!;
      expect(result.metadataRecovered, true);
      expect(result.hasLocalChanges, false);
      final json = await ProjectManager.readProjectJson(project);
      expect(json['cloudDocumentRevision'], 5);
      expect(json['cloudAccountId'], 'owner');
      expect(json['cloudGroupId'], 'cp-1');
      expect(json['familyId'], 'local-family');
      expect(json['cloudPublishedName'], 'Original');
      expect(
        json['cloudChangeFingerprint'],
        ProjectCompatibilityService.cloudChangeFingerprint(json),
      );
      expect(await OwnerCloudPublication.hasIntent('owner', 'cp-1'), false);
      expect(completed, 1);
    },
  );
  test('an explicit later device title change carries a rename intent', () async {
    original['cloudPublishedName'] = 'Original';
    original['name'] = 'New device title';
    await ProjectManager.writeProjectJson(project, original);
    await publish();
    final initializedRequest = client.requests.where((request) =>
        request.method == 'POST' && request.url.path.endsWith('/upload-sessions')).single;
    expect(jsonDecode((initializedRequest as http.Request).body)['rename_project'], true);
  });
  test('edits and rename during PUT remain dirty and intact', () async {
    duringPut = () async {
      final json = await ProjectManager.readProjectJson(project);
      json['tempoBpm'] = 126;
      json['name'] = 'New title';
      await ProjectManager.writeProjectJson(project, json);
    };
    final result = (await publish())!;
    expect(result.hasLocalChanges, true);
    final json = await ProjectManager.readProjectJson(project);
    expect(json['tempoBpm'], 126);
    expect(json['name'], 'New title');
    expect(json['cloudPublishedName'], 'Original');
    expect(json['cloudDocumentRevision'], 5);
  });
  test(
    'lost successful completion resolves status without republishing',
    () async {
      loseComplete = true;
      final result = (await publish())!;
      expect(result.metadataRecovered, true);
      expect(completed, 1);
      expect(client.requests.where((r) => r.method == 'GET').length, 2);
    },
  );
  test(
    'completed receipt survives failed acknowledgement and restart',
    () async {
      duringPut = () async {
        final json = await ProjectManager.readProjectJson(project);
        json['projectId'] = 'changed-binding';
        await ProjectManager.writeProjectJson(project, json);
      };
      final result = (await publish())!;
      expect(result.metadataRecovered, false);
      expect(await OwnerCloudPublication.hasIntent('owner', 'cp-1'), true);
      final json = await ProjectManager.readProjectJson(project);
      json['projectId'] = 'local-id';
      await ProjectManager.writeProjectJson(project, json);
      duringPut = null;
      expect((await publish())!.metadataRecovered, true);
      expect(initialized, 1);
      expect(completed, 1);
    },
  );
  test('stale queued persistence preserves acknowledged provenance and newer content', () async {
    await publish();
    final queued = {...original, 'tempoBpm': 128};
    await JsonAudioProjectPersistence().saveProjectState(
      projectDir: project,
      projectState: queued,
      mode: AudioProjectSaveMode.autosave,
    );
    final json = await ProjectManager.readProjectJson(project);
    expect(json['cloudDocumentRevision'], 5);
    expect(json['cloudGroupId'], 'cp-1');
    expect(json['tempoBpm'], 128);
    expect(json['cloudPublishedName'], 'Original');
    expect(
      json['cloudChangeFingerprint'] ==
          ProjectCompatibilityService.cloudChangeFingerprint(json),
      false,
    );
  });
  test('unchanged Auto snapshot stays quiet and repairs its asset baseline', () async {
    duringPut = () async {
      expect(ProjectManager.cloudProjectSyncInFlight.value, contains('cp-1'));
    };
    await publish();
    await File('${project.path}/.cloud-assets.json').delete();
    final activity = <Set<String>>[];
    void observe() => activity.add(Set.of(ProjectManager.cloudProjectSyncInFlight.value));
    ProjectManager.cloudProjectSyncInFlight.addListener(observe);
    addTearDown(() => ProjectManager.cloudProjectSyncInFlight.removeListener(observe));
    expect(await publish(changedOnly: true), null);
    expect(initialized, 1);
    expect(activity, isEmpty);
    expect(await File('${project.path}/.cloud-assets.json').exists(), true);
  });
  test('Share ignores a pending local checkpoint when live content is unchanged', () async {
    await ProjectManager.writeProjectJson(project, {...original, 'ui': {'sampleRate': 48000}});
    await publish();
    final saved = await ProjectManager.readProjectJson(project);
    final live = {...saved, 'lastOpenedAt': 123456, 'undoHistory': <String, dynamic>{},
      'ui': <String, dynamic>{...saved['ui'] as Map, 'desktopFollowPlayhead': true}};
    final before = await File('${project.path}/project.json').readAsString();
    expect(await OwnerCloudPublication.hasUnpublishedChanges(project, workingState: live), false);
    expect(await File('${project.path}/project.json').readAsString(), before);
    expect(initialized, 1);
    expect(completed, 1);
  });
  test('Share still detects unsaved content, title and assets against the accepted snapshot', () async {
    await publish();
    final saved = await ProjectManager.readProjectJson(project);
    expect(await OwnerCloudPublication.hasUnpublishedChanges(project,
      workingState: {...saved, 'tempoBpm': 126}), true);
    expect(await OwnerCloudPublication.hasUnpublishedChanges(project,
      workingState: {...saved, 'name': 'Unsaved title'}), true);
    await File('${project.path}/audio/tone.wav').writeAsBytes(cloudToneWav(frequencyHz: 330));
    expect(await OwnerCloudPublication.hasUnpublishedChanges(project, workingState: saved), true);
    expect(initialized, 1);
    expect(completed, 1);
  });
  test('Share refuses a live snapshot for another local project', () async {
    await publish();
    final saved = await ProjectManager.readProjectJson(project);
    await expectLater(OwnerCloudPublication.hasUnpublishedChanges(project,
      workingState: {...saved, 'projectId': 'different-local-project'}),
      throwsA(isA<CloudSharingException>().having((e) => e.code, 'code', 'LOCAL_WORK_CHANGED')));
  });
  test(
    'another account cannot replace a retained preparation intent',
    () async {
      final accountKey = sha256.convert(utf8.encode('previous-account'));
      final projectKey = sha256.convert(utf8.encode('cp-1'));
      final journal = File(
        '${root.path}/.cloud-publications/$accountKey/$projectKey/intent.json',
      );
      await journal.parent.create(recursive: true);
      // Presence must protect recovery even when this account cannot parse it.
      await journal.writeAsString('retained recovery evidence');
      final before = await File('${project.path}/project.json').readAsString();
      expect(await OwnerCloudPublication.hasIntent('owner', 'cp-1'), false);
      expect(await OwnerCloudPublication.hasAnyIntent('cp-1'), true);
      expect(
        await OwnerCloudPublication.hasAnyIntent('another-project'),
        false,
      );
      await expectLater(
        publish(),
        throwsA(
          isA<CloudSharingException>().having(
            (error) => error.code,
            'code',
            'OWNER_REQUIRED',
          ),
        ),
      );
      expect(client.requests, isEmpty);
      expect(await File('${project.path}/project.json').readAsString(), before);
      expect(await journal.readAsString(), 'retained recovery evidence');
      expect(await OwnerCloudPublication.hasIntent('owner', 'cp-1'), false);
      await journal.delete();
      expect(await OwnerCloudPublication.hasAnyIntent('cp-1'), false);
      await publish();
      expect(completed, 1);
    },
  );
  test(
    'a grouped Owner can publish alongside a retained Editor journal',
    () async {
      final accountKey = sha256.convert(utf8.encode('editor'));
      final projectKey = sha256.convert(utf8.encode('cp-1'));
      final journal = File(
        '${root.path}/.cloud-publications/$accountKey/$projectKey/intent.json',
      );
      await journal.parent.create(recursive: true);
      await journal.writeAsString('Editor recovery evidence');
      original.addAll({'cloudAccountId': 'owner', 'cloudGroupId': 'cp-1'});
      await ProjectManager.writeProjectJson(project, original);
      final result = (await publish())!;
      expect(result.metadataRecovered, true);
      expect(completed, 1);
      expect(await journal.readAsString(), 'Editor recovery evidence');
    },
  );
  test('pending bundle and operation survive upload failure', () async {
    service = CloudProjectService(
      httpClient: client,
      ownerUploadsEnabled: true,
      sharingApiBaseUrl: 'https://api.test',
    );
    await expectLater(publish(), throwsA(isA<CloudSharingException>()));
    expect(await OwnerCloudPublication.hasIntent('owner', 'cp-1'), true);
    final id = session!['operation_id'];
    service = CloudProjectService(
      httpClient: client,
      ownerUploadsEnabled: true,
      uploadStorageOrigins: 'https://objects.test',
      sharingApiBaseUrl: 'https://api.test',
    );
    await publish();
    expect(session!['operation_id'], id);
    expect(completed, 1);
  });
  test(
    'disabled publication still permits status and conditional abort',
    () async {
      service = CloudProjectService(
        httpClient: client,
        ownerUploadsEnabled: false,
        sharingApiBaseUrl: 'https://api.test',
      );
      final op = CloudDownloadOperation(auth);
      await expectLater(
        service.ownerUploadRequest(
          operation: op,
          projectId: 'cp-1',
          operationId: 'uuid',
          action: 'initialize',
        ),
        throwsA(isA<CloudSharingException>()),
      );
      await expectLater(
        service.ownerUploadRequest(
          operation: op,
          projectId: 'cp-1',
          operationId: 'uuid',
          action: 'status',
        ),
        throwsA(
          isA<CloudSharingException>().having(
            (e) => e.code,
            'code',
            'SESSION_NOT_FOUND',
          ),
        ),
      );
      op.dispose();
      expect(client.requests.length, 1);
    },
  );
  test('malformed receipt cannot establish a local acknowledgement', () async {
    await publish();
    final data = {...session!, 'owner_user_id': 'recipient'};
    expect(
      () => OwnerUploadStatus.parse(
        data,
        accountId: 'owner',
        projectId: 'cp-1',
        operationId: session!['operation_id'],
        baseRevision: 4,
        sizeBytes: session!['size_bytes'],
        md5: session!['content_md5'],
        name: 'Original',
      ),
      throwsA(isA<CloudSharingException>()),
    );
  });
  test('independent copy/export strips publication provenance', () async {
    await publish();
    final json = await ProjectManager.readProjectJson(project);
    ProjectManager.stripCloudSyncMetadata(json);
    expect(json.keys.any((k) => k.startsWith('cloud')), false);
    expect(json['familyId'], 'local-family');
  });
  test(
    'duplicating a published source cannot recover its old association',
    () async {
      await publish();
      final before = await ProjectManager.readProjectJson(project);
      for (final folder in ['.mixroom_recovery', '.mixroom_undo']) {
        await Directory('${project.path}/$folder').create();
        await File('${project.path}/$folder/old.json')
            .writeAsString(jsonEncode(before));
      }
      final projection = ProjectCompatibilityService.projectionFileFor(project);
      await projection.parent.create(recursive: true);
      await projection.writeAsString(jsonEncode(before));
      final copy = await ProjectManager.duplicateProject(project);
      final copied = await ProjectManager.readProjectJson(copy);
      expect(copied.keys.any((key) => key.startsWith('cloud')), false);
      expect(copied['projectId'], isNot(before['projectId']));
      final copiedProjection = jsonDecode(
        await ProjectCompatibilityService.projectionFileFor(copy)
            .readAsString(),
      ) as Map;
      expect(
        copiedProjection.keys.any((key) => key.toString().startsWith('cloud')),
        false,
      );
      expect(copiedProjection['projectId'], copied['projectId']);
      expect(await projection.readAsString(), jsonEncode(before));
      for (final folder in ['.mixroom_recovery', '.mixroom_undo']) {
        expect(await Directory('${copy.path}/$folder').exists(), false);
        expect(
          await File('${project.path}/$folder/old.json').readAsString(),
          jsonEncode(before),
        );
      }
      expect(await ProjectManager.readProjectJson(project), before);
    },
  );
  test(
    'asset changes during upload remain dirty without a JSON edit',
    () async {
      duringPut = () async =>
          File('${project.path}/audio/tone.wav')
              .writeAsBytes(cloudToneWav(frequencyHz: 330));
      final result = (await publish())!;
      expect(result.hasLocalChanges, true);
      expect(await OwnerCloudPublication.hasUnpublishedChanges(project), true);
      expect(result.metadataRecovered, true);
    },
  );
  test('concurrent saves serialize and reuse the acknowledged base', () async {
    final first = publish(), second = publish(changedOnly: true);
    expect((await first)!.metadataRecovered, true);
    expect(await second, null);
    expect(initialized, 1);
  });
  test('Owner publication registers busy activity until its final acknowledgement', () async {
    final entered = Completer<void>(), resume = Completer<void>();
    duringPut = () async { entered.complete(); await resume.future; };
    final pending = publish();
    await entered.future;
    final busy = ProjectManager.cloudProjectSyncInFlight.value.contains('cp-1');
    resume.complete();
    await pending;
    expect(busy, true);
    expect(ProjectManager.cloudProjectSyncInFlight.value.contains('cp-1'), false);
  });
  test('failed publication releases only its own sync activity', () async {
    ProjectManager.beginCloudProjectSync('cp-1');
    try {
      initializeError = 'REVISION_CONFLICT';
      await expectLater(publish(), throwsA(isA<CloudSharingException>()));
      expect(ProjectManager.cloudProjectSyncInFlight.value.contains('cp-1'), true);
    } finally {
      ProjectManager.endCloudProjectSync('cp-1');
    }
    expect(ProjectManager.cloudProjectSyncInFlight.value.contains('cp-1'), false);
  });
  test('verified newer Owner base retires only an uninitialized stale intent', () async {
    initializeError = 'REVISION_CONFLICT';
    await expectLater(publish(), throwsA(isA<CloudSharingException>()));
    final journal = (await root.list(recursive: true).where((f) =>
        f is File && f.path.endsWith('/intent.json')).toList()).single as File;
    final old = jsonDecode(await journal.readAsString()) as Map;
    final oldBundle = File(old['bundle'] as String);
    final bytes = await oldBundle.readAsBytes();
    await ProjectManager.writeProjectJson(project, {
      ...await ProjectManager.readProjectJson(project),
      'cloudAccountId': 'owner', 'cloudGroupId': 'cp-1',
      'cloudDocumentRevision': 5, 'tempoBpm': 126,
    });
    initializeError = null;
    final result = (await publish())!;
    expect(result.metadataRecovered, true);
    expect(result.receipt.revision, 6);
    expect(session!['base_revision'], 5);
    expect(session!['operation_id'], isNot(old['operation_id']));
    expect(completed, 1);
    expect(await oldBundle.readAsBytes(), bytes);
    final retained = File('${journal.parent.path}/${old['operation_id']}/superseded-intent.json');
    expect(jsonDecode(await retained.readAsString()), old);
  });
  test('unavailable status cannot retire a stale Owner intent', () async {
    initializeError = 'REVISION_CONFLICT';
    await expectLater(publish(), throwsA(isA<CloudSharingException>()));
    final journal = (await root.list(recursive: true).where((f) =>
        f is File && f.path.endsWith('/intent.json')).toList()).single as File;
    final before = await journal.readAsString();
    await ProjectManager.writeProjectJson(project, {
      ...await ProjectManager.readProjectJson(project),
      'cloudAccountId': 'owner', 'cloudGroupId': 'cp-1',
      'cloudDocumentRevision': 5,
    });
    statusError = 'UPLOAD_UNAVAILABLE';
    await expectLater(publish(), throwsA(isA<CloudSharingException>()));
    expect(await journal.readAsString(), before);
    expect(initialized, 1);
    expect(completed, 0);
  });
  test('unchanged Owner base keeps the same conflicted intent and bytes', () async {
    initializeError = 'REVISION_CONFLICT';
    await expectLater(publish(), throwsA(isA<CloudSharingException>()));
    final journal = (await root.list(recursive: true).where((f) =>
        f is File && f.path.endsWith('/intent.json')).toList()).single as File;
    final before = await journal.readAsString();
    await expectLater(publish(), throwsA(isA<CloudSharingException>()));
    expect(await journal.readAsString(), before);
    expect(initialized, 2);
    expect(completed, 0);
  });
  test('initialized Owner intent survives a newer local base', () async {
    service = CloudProjectService(
      httpClient: client, ownerUploadsEnabled: true,
      sharingApiBaseUrl: 'https://api.test',
    );
    await expectLater(publish(), throwsA(isA<CloudSharingException>()));
    final journal = (await root.list(recursive: true).where((f) =>
        f is File && f.path.endsWith('/intent.json')).toList()).single as File;
    final before = await journal.readAsString();
    final oldOperation = session!['operation_id'];
    await ProjectManager.writeProjectJson(project, {
      ...await ProjectManager.readProjectJson(project),
      'cloudAccountId': 'owner', 'cloudGroupId': 'cp-1',
      'cloudDocumentRevision': 5,
    });
    initializeError = 'UPLOAD_UNAVAILABLE';
    await expectLater(publish(), throwsA(isA<CloudSharingException>()));
    expect(await journal.readAsString(), before);
    expect(session!['operation_id'], oldOperation);
    expect(session!['status'], 'pending');
    expect(completed, 0);
    expect(await File((jsonDecode(before) as Map)['bundle']).exists(), true);
  });
  test(
    'logout before PUT result prevents late metadata acknowledgement',
    () async {
      duringPut = () async => auth.debugPrimeSession(
        user: downloadUser('recipient'),
        tokens: downloadTokens(session: 'recipient'),
      );
      await expectLater(publish(), throwsA(isA<CloudDownloadException>()));
      expect(
        (await ProjectManager.readProjectJson(
          project,
        ))['cloudDocumentRevision'],
        4,
      );
      expect(await OwnerCloudPublication.hasIntent('owner', 'cp-1'), true);
      expect(completed, 0);
      auth.debugPrimeSession(
        user: downloadUser('owner'),
        tokens: downloadTokens(),
      );
      duringPut = null;
      await publish();
      expect(completed, 1);
    },
  );
  test('redirecting PUT cannot publish or forward app credentials', () async {
    final redirectClient = DownloadTestClient((request) async {
      if (request.method == 'PUT') {
        expect(request.headers.containsKey('Authorization'), false);
        await request.finalize().drain<void>();
        return http.StreamedResponse(
          const Stream.empty(),
          307,
          headers: {'location': 'https://evil.test'},
        );
      }
      return client.send(request);
    });
    service = CloudProjectService(
      httpClient: redirectClient,
      ownerUploadsEnabled: true,
      uploadStorageOrigins: 'https://objects.test',
      sharingApiBaseUrl: 'https://api.test',
    );
    await expectLater(publish(), throwsA(isA<CloudSharingException>()));
    expect(completed, 0);
  });
  test('changing bundle bytes cannot retry an initialized intent', () async {
    service = CloudProjectService(
      httpClient: client,
      ownerUploadsEnabled: true,
      sharingApiBaseUrl: 'https://api.test',
    );
    await expectLater(publish(), throwsA(isA<CloudSharingException>()));
    final journals = await root
        .list(recursive: true)
        .where((e) => e is File && e.path.endsWith('intent.json'))
        .cast<File>()
        .toList();
    final intent = jsonDecode(await journals.single.readAsString()) as Map;
    expect(jsonEncode(intent).contains('signature'), false);
    expect(jsonEncode(intent).contains('Bearer'), false);
    await File(intent['bundle']).writeAsBytes([1, 2, 3]);
    service = CloudProjectService(
      httpClient: client,
      ownerUploadsEnabled: true,
      uploadStorageOrigins: 'https://objects.test',
      sharingApiBaseUrl: 'https://api.test',
    );
    await expectLater(
      publish(),
      throwsA(
        isA<CloudSharingException>().having(
          (e) => e.code,
          'code',
          'INTENT_RECOVERY_REQUIRED',
        ),
      ),
    );
    expect(completed, 0);
  });
  test('conditional cancellation releases a pending operation', () async {
    service = CloudProjectService(
      httpClient: client,
      ownerUploadsEnabled: true,
      sharingApiBaseUrl: 'https://api.test',
    );
    await expectLater(publish(), throwsA(isA<CloudSharingException>()));
    final result = await OwnerCloudPublication(service)
        .cancel(auth: auth, cloudProjectId: 'cp-1');
    expect(result!.status, 'aborted');
    expect(await OwnerCloudPublication.hasIntent('owner', 'cp-1'), false);
    expect(
      (await ProjectManager.readProjectJson(project))['cloudDocumentRevision'],
      4,
    );
  });
  test(
    'cancel cannot undo a completed publication awaiting acknowledgement',
    () async {
      duringPut = () async {
        final json = await ProjectManager.readProjectJson(project);
        json['projectId'] = 'changed';
        await ProjectManager.writeProjectJson(project, json);
      };
      expect((await publish())!.metadataRecovered, false);
      final result = await OwnerCloudPublication(service)
          .cancel(auth: auth, cloudProjectId: 'cp-1');
      expect(result!.completed, true);
      expect(await OwnerCloudPublication.hasIntent('owner', 'cp-1'), true);
    },
  );
  test(
    'wrong local cloud binding and Frozen sources never reserve storage',
    () async {
      for (final change in [
        {'mixKind': 'frozen'},
        {'cloudAccountId': 'recipient'},
        {'cloudProjectId': 'another'},
        {'cloudDocumentRevision': null},
        {'name': ' '},
        {'name': 'x' * 513},
      ]) {
        await ProjectManager.writeProjectJson(project, {
          ...original,
          ...change,
        });
        await expectLater(publish(), throwsA(isA<CloudSharingException>()));
        expect(initialized, 0);
      }
    },
  );
  test(
    'missing required audio stops before creating an upload intent',
    () async {
      await File('${project.path}/audio/tone.wav').delete();
      await expectLater(
        publish(),
        throwsA(
          isA<CloudSharingException>().having(
            (e) => e.code,
            'code',
            'MISSING_PROJECT_ASSET',
          ),
        ),
      );
      expect(initialized, 0);
      expect(await OwnerCloudPublication.hasIntent('owner', 'cp-1'), false);
      expect(await ProjectManager.readProjectJson(project), original);
    },
  );
  for (final damage in ['missing', 'malformed']) {
    test('local $damage project files fail before reservation with a safe packaging error', () async {
      final document = File('${project.path}/project.json');
      final audio = File('${project.path}/audio/tone.wav');
      final beforeAudio = await audio.readAsBytes();
      if (damage == 'missing') { await document.delete(); } else { await document.writeAsString('{broken'); }
      await expectLater(publish(), throwsA(isA<CloudSharingException>()
        .having((error) => error.code, 'code', damage == 'missing' ? 'LOCAL_SNAPSHOT_UNAVAILABLE' : 'INVALID_PROJECT_SNAPSHOT')
        .having((error) => error.message.contains(project.path), 'private path exposed', false)));
      expect(initialized, 0); expect(completed, 0);
      expect(await OwnerCloudPublication.hasIntent('owner', 'cp-1'), false);
      expect(await audio.readAsBytes(), beforeAudio);
      if (damage == 'malformed') expect(await document.readAsString(), '{broken');
    });
  }

  for (final container in ['tracks', 'rowEffects', 'trackGroups']) {
    for (final requireCompatibility in [false, true]) {
    test('preparation explains malformed $container without reserving storage (compatibility=$requireCompatibility)', () async {
      original[container] = <String, dynamic>{};
      await ProjectManager.writeProjectJson(project, original);
      final sourceBytes = await File('${project.path}/project.json').readAsBytes();
      final audioBytes = await File('${project.path}/audio/tone.wav').readAsBytes();
      await expectLater(
        OwnerCloudPublication(service).publish(auth: auth, directory: project,
          cloudProjectId: 'cp-1', requireCompatibility: requireCompatibility),
        throwsA(isA<CloudSharingException>()
          .having((error) => error.code, 'code', 'INVALID_PROJECT_SNAPSHOT')
          .having((error) => error.message, 'message',
            'This project contains unsupported or damaged data. Open and save it, then try sharing again. Your local work is kept.')),
      );
      expect(initialized, 0); expect(completed, 0); expect(uploaded, isEmpty);
      expect(await OwnerCloudPublication.hasIntent('owner', 'cp-1'), false);
      expect(await File('${project.path}/project.json').readAsBytes(), sourceBytes);
      expect(await File('${project.path}/audio/tone.wav').readAsBytes(), audioBytes);
    });
    }
  }

  for (final exiting in [false, true]) {
    test(
      'Owner canonical sync keeps unavailable FX without portable audio (exit=$exiting)',
      () async {
        original.addAll({
          'cloudAccountId': 'owner',
          'cloudGroupId': 'cp-1',
          'rowEffects': [
            {
              'row': 0,
              'effects': [
                {
                  'effectId': 'vst3:missing',
                  'pluginOrigin': 'third_party',
                  'stateBase64': 'saved-plugin-state',
                },
              ],
            },
          ],
        });
        await ProjectManager.writeProjectJson(project, original);
        if (exiting) {
          await publishSavedEditorProject(
            auth: auth,
            directory: project,
            service: service,
            accountId: auth.signedInUser!.userId,
            sessionGeneration: auth.sessionGeneration,
          );
        } else {
          expect((await publish())!.metadataRecovered, true);
        }
        expect(completed, 1);
        final shipped = jsonDecode(
          utf8.decode(
            ZipDecoder()
                .decodeBytes(uploaded)
                .findFile('project.json')!
                .content,
          ),
        ) as Map;
        expect(shipped['rowEffects'], original['rowEffects']);
        expect(
          (await ProjectManager.readProjectJson(
            project,
          ))['cloudDocumentRevision'],
          5,
        );
      },
    );
  }

  test('required compatibility accepts verified renders without changing canonical plugin state', () async {
    original['rowEffects'] = [{'row': 0, 'effects': [
      {'effectId': 'vst3:com.acme.delay', 'pluginOrigin': 'third_party', 'displayName': 'Acme Delay'},
    ]}];
    await ProjectManager.writeProjectJson(project, original);
    final dependencies = ProjectCompatibilityService.inspect(original).dependencies;
    final audio = ProjectCompatibilityService.audioDirectoryFor(project);
    await audio.create(recursive: true);
    await File('${audio.path}/render.wav').writeAsBytes(cloudToneWav());
    await ProjectCompatibilityService.writeCompatibleCopy(projectDir: project, sourceProject: original,
      artifacts: [for (final dependency in dependencies) ProjectCompatibilityArtifact(
        dependencyKey: dependency.key, fileName: 'compatibility/audio/render.wav',
        fingerprint: ProjectCompatibilityService.artifactFingerprint(original, dependency),
        replacementRows: [0], trackJson: {'fileName': 'compatibility/audio/render.wav', 'rowIndex': 0, 'clipType': 'audio'},
      )]);
    expect(await ProjectCompatibilityService.isCurrent(project), true);
    final result = await OwnerCloudPublication(service).publish(auth: auth, directory: project,
      cloudProjectId: 'cp-1', requireCompatibility: true);
    expect(result!.metadataRecovered, true);
    expect(initialized, 1); expect(completed, 1);
    expect((await ProjectManager.readProjectJson(project))['rowEffects'], original['rowEffects']);
    final playableBundle = List<int>.from(uploaded);
    final edited = await ProjectManager.readProjectJson(project);
    edited['tempoBpm'] = 126;
    await ProjectManager.writeProjectJson(project, edited);
    await expectLater(OwnerCloudPublication(service).publish(auth: auth, directory: project,
      cloudProjectId: 'cp-1', requireCompatibility: true, onlyIfChanged: true),
      throwsA(isA<CloudSharingException>().having((error) => error.code, 'code', 'COMPATIBILITY_REQUIRED')));
    expect(initialized, 1); expect(completed, 1);
    expect(uploaded, playableBundle);
    final retained = await ProjectManager.readProjectJson(project);
    expect(retained['tempoBpm'], 126);
    expect(retained['cloudDocumentRevision'], result.receipt.revision);
    expect(retained['rowEffects'], original['rowEffects']);
  });

  test('portable retry retires an unfinished source-only upload and can prepare a fresh one', () async {
    original['rowEffects'] = [{'row': 0, 'effects': [
      {'effectId': 'vst3:com.acme.delay', 'pluginOrigin': 'third_party'},
    ]}];
    await ProjectManager.writeProjectJson(project, original);
    duringPut = () async => throw StateError('connection interrupted');
    await expectLater(OwnerCloudPublication(service).publish(auth: auth, directory: project,
      cloudProjectId: 'cp-1'), throwsA(anything));
    expect(initialized, 1); expect(completed, 0);
    final retainedBundle = List<int>.from(uploaded);
    duringPut = null;
    statusError = 'UPLOAD_UNAVAILABLE';
    await expectLater(OwnerCloudPublication(service).publish(auth: auth, directory: project,
      cloudProjectId: 'cp-1', requireCompatibility: true), throwsA(isA<CloudSharingException>()));
    expect(await OwnerCloudPublication.hasIntent('owner', 'cp-1'), true);
    expect(session!['status'], 'pending');
    expect(initialized, 1); expect(completed, 0);
    statusError = null;
    await expectLater(OwnerCloudPublication(service).publish(auth: auth, directory: project,
      cloudProjectId: 'cp-1', requireCompatibility: true),
      throwsA(isA<CloudSharingException>().having((error) => error.code, 'code', 'COMPATIBILITY_REQUIRED')));
    expect(initialized, 1); expect(completed, 0);
    expect(uploaded, retainedBundle);
    expect(await OwnerCloudPublication.hasIntent('owner', 'cp-1'), false);
    expect((await ProjectManager.readProjectJson(project))['rowEffects'], original['rowEffects']);
    expect(session!['status'], 'aborted');
    // The fixture stores one operation; a new operation has no remote session.
    session = null;
    var preparations = 0;
    final result = await OwnerCloudPublication(service).publish(auth: auth, directory: project,
      cloudProjectId: 'cp-1', requireCompatibility: true, flush: () async {
        preparations++;
        final source = await ProjectManager.readProjectJson(project);
        await ProjectCompatibilityService.audioDirectoryFor(project).create(recursive: true);
        await File('${project.path}/compatibility/audio/render.wav').writeAsBytes(cloudToneWav());
        await ProjectCompatibilityService.writeCompatibleCopy(projectDir: project, sourceProject: source,
          artifacts: [for (final dependency in ProjectCompatibilityService.inspect(source).dependencies)
            ProjectCompatibilityArtifact(dependencyKey: dependency.key, fileName: 'compatibility/audio/render.wav',
              fingerprint: ProjectCompatibilityService.artifactFingerprint(source, dependency), replacementRows: [0],
              trackJson: {'fileName': 'compatibility/audio/render.wav', 'rowIndex': 0, 'clipType': 'audio'})]);
      });
    expect(preparations, 1);
    expect(result!.metadataRecovered, true);
    expect(initialized, 2); expect(completed, 1);
    expect(await ProjectCompatibilityService.isCurrent(project), true);
  });

  test('completion winning incompatible-intent abort preserves and recovers its receipt', () async {
    original['rowEffects'] = [{'row': 0, 'effects': [
      {'effectId': 'vst3:com.acme.delay', 'pluginOrigin': 'third_party'},
    ]}];
    await ProjectManager.writeProjectJson(project, original);
    duringPut = () async => throw StateError('connection interrupted');
    await expectLater(OwnerCloudPublication(service).publish(auth: auth, directory: project,
      cloudProjectId: 'cp-1'), throwsA(anything));
    final retainedBundle = List<int>.from(uploaded);
    duringPut = null;
    completeOnAbort = true;
    await expectLater(OwnerCloudPublication(service).publish(auth: auth, directory: project,
      cloudProjectId: 'cp-1', requireCompatibility: true),
      throwsA(isA<CloudSharingException>().having((error) => error.code, 'code', 'PUBLICATION_ACKNOWLEDGEMENT_PENDING')));
    expect(await OwnerCloudPublication.hasIntent('owner', 'cp-1'), true);
    expect(initialized, 1); expect(completed, 1);
    final recovered = await OwnerCloudPublication(service).publish(auth: auth, directory: project,
      cloudProjectId: 'cp-1', requireCompatibility: true);
    expect(recovered!.metadataRecovered, true);
    expect(initialized, 1); expect(completed, 1);
    expect(uploaded, retainedBundle);
    expect((await ProjectManager.readProjectJson(project))['cloudDocumentRevision'], 5);
  });

  test('first sharing accepts canonical plugin source without portable audio', () async {
    original['rowEffects'] = [{'row': 0, 'effects': [
      {'effectId': 'vst3:com.acme.delay', 'pluginOrigin': 'third_party', 'displayName': 'Acme Delay'},
    ]}];
    await ProjectManager.writeProjectJson(project, original);
    final operation = CloudDownloadOperation(auth);
    try {
      final result = await CloudProjectFamilyPreparation(service).prepare(auth: auth,
        original: project, cloudProjectId: 'cp-1', operation: operation, createOriginal: false);
      expect(result.hasPluginPlaybackLimitations, true);
      expect(initialized, 1); expect(completed, 1);
      expect(await OwnerCloudPublication.hasIntent('owner', 'cp-1'), false);
      expect((await ProjectManager.readProjectJson(project))['rowEffects'], original['rowEffects']);
      expect(await ProjectCompatibilityService.isCurrent(project), false);
    } finally { operation.dispose(); }
  });

  testWidgets('confirmed preparation continues to Share without closing or republishing', (tester) async {
    var acknowledged = false;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: CloudProjectShareEntry(
      auth: auth, isEnabled: () => true, resolve: (_) async => null,
      prepare: (onPrepared) => CloudProjectPreparationPanel(
        auth: auth, service: service, projectId: 'cp-1', directory: project,
        title: 'Original', startImmediately: true,
        onPublished: (result) async { acknowledged = result.metadataRecovered; },
        onPrepared: onPrepared,
      ),
      share: (accepted, playbackNotice, accessReady) => Column(children: [
        Text('Share accepted revision ${accepted.documentRevision}'),
        if (playbackNotice) const Text('Plugin playback notice'),
      ]),
    ))));
    await tester.pump();
    for (var i = 0; i < 300 && find.text('Share accepted revision 5').evaluate().isEmpty &&
        find.byKey(const ValueKey('cloud_preparation_error')).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(find.text('Share accepted revision 5'), findsOneWidget,
      reason: 'initialized=$initialized completed=$completed; visible text: ${tester.widgetList<Text>(find.byType(Text)).map((text) => text.data).join(' | ')}');
    expect(find.text('Plugin playback notice'), findsNothing);
    expect(acknowledged, true);
    expect(initialized, 1);
    expect(completed, 1);
    await tester.pumpAndSettle();
    expect(completed, 1);
    expect(find.byType(CloudProjectPreparationPanel), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('opening and closing preparation never initializes publication', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CloudProjectPreparationPanel(
            auth: auth,
            service: service,
            projectId: 'cp-1',
            directory: project,
            title: 'Original',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Prepare for sharing'), findsOneWidget);
    expect(initialized, 0);
    expect(
      await tester.runAsync(
        () => OwnerCloudPublication.hasIntent('owner', 'cp-1'),
      ),
      false,
    );
    await tester.pumpWidget(const SizedBox());
    expect(initialized, 0);
  });
  test('an already-moved Owner intent recovers its committed result without transfer', () async {
    original.addAll({'cloudAccountId': 'owner', 'cloudGroupId': 'cp-1'});
    await ProjectManager.writeProjectJson(project, original);
    duringPut = () async { project = await ProjectManager.renameProject(project, 'Renamed during upload'); };
    final first = (await publish())!;
    expect(first.metadataRecovered, false); expect(completed, 1);
    duringPut = null;
    expect((await publish())!.metadataRecovered, true);
    expect(initialized, 1); expect(completed, 1);
  });
  test('Owner directory rename rejects a retained uncertain intent without moving work', () async {
    duringPut = () async => throw TimeoutException('interrupted');
    await expectLater(publish(), throwsA(isA<TimeoutException>()));
    await expectLater(OwnerCloudPublication.renameOwnerProject(auth: auth, directory: project,
      name: 'Do not move', projectId: 'cp-1'), throwsA(isA<CloudSharingException>()));
    expect(await project.exists(), true);
    expect(await Directory('${root.path}/Do not move').exists(), false);
    expect(await OwnerCloudPublication.hasIntent('owner', 'cp-1'), true);
  });
  test('relocated intent refuses ambiguous local bindings and retains its receipt', () async {
    original.addAll({'cloudAccountId': 'owner', 'cloudGroupId': 'cp-1'});
    await ProjectManager.writeProjectJson(project, original);
    duringPut = () async { project = await ProjectManager.renameProject(project, 'Moved source'); };
    expect((await publish())!.metadataRecovered, false);
    final duplicate = await Directory('${root.path}/Ambiguous source').create();
    await File('${project.path}/project.json').copy('${duplicate.path}/project.json');
    duringPut = null;
    await expectLater(publish(), throwsA(isA<CloudSharingException>()));
    expect(initialized, 1); expect(completed, 1);
    expect(await OwnerCloudPublication.hasIntent('owner', 'cp-1'), true);
    expect((await ProjectManager.readProjectJson(project))['cloudDocumentRevision'], 4);
  });
  test('retained legacy asset scope is repaired only from its immutable snapshot', () async {
    duringPut = () async => throw TimeoutException('interrupted');
    await expectLater(publish(), throwsA(isA<TimeoutException>()));
    final journal = (await root.list(recursive: true).where((entry) =>
      entry is File && entry.path.endsWith('/intent.json')).toList()).cast<File>().single;
    final intent = jsonDecode(await journal.readAsString()) as Map<String, dynamic>;
    final snapshot = Directory('${journal.parent.path}/${intent['operation_id']}/snapshot');
    intent.remove('assets_fingerprint_scope');
    intent['assets_fingerprint'] = await cloudProjectAssetsFingerprint(snapshot);
    await journal.writeAsString(jsonEncode(intent));
    duringPut = null;
    expect((await publish())!.metadataRecovered, true);
    // Pending retry renews the PUT through identical initialization.
    expect(initialized, 2); expect(completed, 1);
    expect(session!['operation_id'], intent['operation_id']);
    expect(session!['content_md5'], intent['content_md5']);
    expect(await OwnerCloudPublication.hasUnpublishedChanges(project), false);
  });

}
