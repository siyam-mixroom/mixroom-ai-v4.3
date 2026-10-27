import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Use the path_provider platform seam already exercised by cache integration tests.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:http/http.dart' as http;
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_cache.dart';
import 'package:mixroom/helpers/cloud_project_family_preparation.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/owner_cloud_publication.dart';
import 'package:mixroom/helpers/shared_cloud_frozen_creation.dart';
import 'package:mixroom/helpers/shared_cloud_cache_store.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/models/cloud_owner_upload.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/helpers/project_comments_cloud_store.dart';
import 'package:mixroom/helpers/project_comments_controller.dart';
import 'package:mixroom/helpers/project_comments_publication_handoff.dart';
import 'package:mixroom/helpers/project_comments_service.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/models/cloud_project_comments.dart';
import 'package:mixroom/models/project_comments.dart';
import 'support/cloud_comments_fixture.dart';
import 'support/project_comments_fixture.dart';
import 'support/cloud_bundle_fixture.dart';
import 'support/cloud_download_fixture.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getTemporaryPath() async => '$path/downloads';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory library, original, frozen;
  late CloudProjectService service;
  late PathProviderPlatform priorPaths;
  late DownloadTestClient client;
  final sessions = <String, Map<String, dynamic>>{};
  final published = <String, Map<String, dynamic>>{};
  final initializations = <Map<String, dynamic>>[];
  final progress = <String>[];
  final bundles = <String, List<int>>{};
  List<int> downloadBytes = [];
  Map<String, dynamic> currentManifest = {};
  Map<String, dynamic>? statusOverride;
  var statusCode = 200;
  var failMember = false;
  var loseMemberResponse = false;
  var puts = 0;
  var completions = 0;
  Future<void> Function(String projectId)? afterCompletion;
  var callerRole = 'owner', callerAccount = 'owner';
  late String originalId, frozenId;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (_) async => null);
    library = await Directory.systemTemp.createTemp('cloud-family-test-');
    priorPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(library.path);
    await Directory('${library.path}/downloads').create();
    ProjectManager.setRootDirectoryForTesting(library);
    original = Directory('${library.path}/Original');
    frozen = Directory('${library.path}/Frozen');
    for (final directory in [original, frozen]) {
      await Directory('${directory.path}/audio').create(recursive: true);
      await File('${directory.path}/audio/tone.wav').writeAsBytes(cloudToneWav());
      await ProjectManager.writeProjectJson(directory, {
        'version': 1, 'projectId': directory == original ? 'original-local' : 'frozen-local',
        'name': directory == original ? 'Song' : 'Song (Frozen mix)', 'familyId': 'family-local',
        'mixKind': directory == original ? 'original' : 'frozen', 'tempoBpm': 120,
        'tracks': [{'fileName': 'tone.wav', 'rowIndex': 0}],
      });
    }
    originalId = personalCloudProjectId('owner', 'original-local');
    frozenId = frozenCloudProjectId('owner', originalId, 'owner', 'frozen-local');
    sessions.clear(); published.clear(); initializations.clear(); progress.clear();
    failMember = loseMemberResponse = false; puts = completions = 0;
    afterCompletion = null;
    callerRole = callerAccount = 'owner';
    bundles.clear(); statusOverride = null; statusCode = 200;
    client = DownloadTestClient((request) async {
      if (request.method == 'PUT') {
        puts++;
        expect(request.headers.keys.map((key) => key.toLowerCase()), isNot(contains('authorization')));
        final bytes = await request.finalize().toBytes();
        final session = sessions[request.url.pathSegments.last]!;
        bundles[session['operation_id']] = bytes;
        expect(base64Encode(md5.convert(bytes).bytes), session['content_md5']);
        return http.StreamedResponse(const Stream.empty(), 200);
      }
      if (request.url.path == '/prod/v1/cloud-projects/groups/$originalId') {
        final row = {...published[originalId]!, 'role': callerRole, 'can_write': false,
          'owner_profile': {'user_id': 'owner', 'username': 'owner', 'display_name': 'Owner'}};
        return downloadJson({'cloud_group': {'group_id': originalId,
          'original_project_id': originalId, 'default_project_id': originalId,
          'owner_user_id': 'owner', 'role': callerRole, 'name': 'Song',
          'group_version': 'a' * 64, 'published_member_count': published.length,
          'preparation_complete': true, 'status': 'active', 'cloud_project': row}});
      }
      if (request.url.path.endsWith('/downloads/content')) {
        return downloadContent(downloadBytes, currentManifest);
      }
      if (request.url.path.endsWith('/downloads')) {
        final project = published[request.url.pathSegments[5]]!;
        final completed = sessions.values.singleWhere((row) => row['project_id'] == project['project_id']);
        downloadBytes = bundles[completed['operation_id']]!;
        currentManifest = downloadManifest(downloadBytes, {
          'group_id': originalId, 'project_id': project['project_id'], 'member_kind': project['member_kind'],
          'revision': project['document_revision'], 'role': callerRole,
          if (project['workspace_id'] != null) 'workspace_id': project['workspace_id'],
          if (project['workspace_id'] != null) 'workspace_can_write': true,
          if (project['organization_id'] != null) 'organization_id': project['organization_id'],
        });
        return downloadJson(currentManifest);
      }
      final parts = request.url.pathSegments;
      final projectId = parts[3]; // configured /prod/v1/cloud-projects/{id}
      if (request.method == 'GET') {
        if (statusOverride != null) return downloadJson(statusOverride!, status: statusCode);
        return downloadJson(sessions[parts[5]] ?? {'code': 'SESSION_NOT_FOUND'},
            status: sessions.containsKey(parts[5]) ? 200 : 404);
      }
      if (parts.last == 'complete') {
        completions++;
        final session = sessions[parts[5]]!;
        if (session['source_mode'] == 'create_member' && failMember) {
          return downloadJson({'code': 'UPLOAD_UNAVAILABLE'}, status: 503);
        }
        session['status'] = 'completed';
        final publication = 'cloud_project_upload#${sha256.convert(utf8.encode(session['operation_id']))}';
        final kind = session['source_mode'] == 'create_member' ? 'frozen' : 'original';
        final row = {'project_id': projectId, 'group_id': originalId, 'user_id': 'owner',
          'owner_user_id': 'owner', 'role': callerRole, 'member_kind': kind, 'status': 'active',
          if (session['workspace_id'] != null) 'workspace_id': session['workspace_id'],
          if (session['organization_id'] != null) 'organization_id': session['organization_id'],
          'storage_mode': 'blob_mixroom', 'name': session['name'], 'local_project_id': session['local_project_id'],
          'document_revision': session['base_revision'] + 1, 'document_size_bytes': session['size_bytes'],
          'document_upload_session_id': publication,
          if (kind == 'frozen') 'source_project_id': session['source_project_id']};
        session['cloud_project'] = row; published[projectId] = row;
        session['publication'] = {'revision': session['base_revision'] + 1, 'size_bytes': session['size_bytes'],
          'content_md5': session['content_md5'], 'etag': '"frozen-etag"', 'publication_id': publication};
        await afterCompletion?.call(projectId);
        if (kind == 'frozen' && loseMemberResponse) {
          loseMemberResponse = false;
          return downloadJson({'code': 'UPLOAD_UNAVAILABLE'}, status: 503);
        }
        return downloadJson(session);
      }
      final body = jsonDecode((request as http.Request).body) as Map<String, dynamic>;
      initializations.add(Map.from(body));
      final session = sessions.putIfAbsent(body['operation_id'], () => {
        'status': 'pending', 'operation_id': body['operation_id'], 'project_id': projectId,
        'group_id': originalId, 'owner_user_id': 'owner', 'uploader_user_id': callerAccount, 'uploader_role': callerRole,
        'base_revision': body['expected_revision'], 'name': body['name'], 'size_bytes': body['size_bytes'],
        'content_md5': body['content_md5'], 'expires_at_epoch': 2000000000,
        for (final field in ['source_mode', 'local_project_id', 'source_project_id', 'member_kind', 'workspace_id', 'organization_id'])
          if (body.containsKey(field)) field: body[field],
      });
      return downloadJson({...session, 'upload_url': 'https://objects.test/staging/${body['operation_id']}',
        'upload_headers': {'content-type': 'application/octet-stream', 'content-md5': body['content_md5']}});
    });
    service = CloudProjectService(httpClient: client, ownerUploadsEnabled: true,
        authenticatedDownloadsEnabled: true, downloadGatewayUrl: 'https://gateway.test',
        viewerDownloadsEnabled: true, editorOpeningEnabled: true, editorUploadsEnabled: true,
        sharingEnabled: true, invitationLinksEnabled: true,
        sharingApiBaseUrl: 'https://api.test/prod', uploadStorageOrigins: 'https://objects.test');
  });
  tearDown(() async {
    service.close(); ProjectManager.setRootDirectoryForTesting(null);
    PathProviderPlatform.instance = priorPaths;
    await library.delete(recursive: true);
  });
  Future<OwnerPublicationResult> prepare({CloudShareAudioPreparation? prepareAudio}) async {
    final auth = downloadAuth(); final operation = CloudDownloadOperation(auth);
    try {
      final result = await CloudProjectFamilyPreparation(service).prepare(auth: auth, original: original,
          cloudProjectId: originalId, operation: operation, createOriginal: true, onProgress: progress.add,
          prepareAudio: prepareAudio);
      expect(result.metadataRecovered, true);
      return result;
    } finally { operation.dispose(); auth.dispose(); }
  }

  test('new workspace family retains its scope across Original, Frozen and recipient reopen', () async {
    await ProjectManager.mergeCloudPublication(original, (json) {
      json['cloudWorkspaceId'] = 'class-1'; json['cloudOrganizationId'] = 'school-1';
    }, requireWrite: () {});
    await prepare();
    expect(published.length, 2);
    for (final row in published.values) {
      expect(row['workspace_id'], 'class-1');
      expect(row['organization_id'], 'school-1');
      expect(row['user_id'], 'owner');
    }
    for (final directory in [original, frozen]) {
      final json = await ProjectManager.readProjectJson(directory);
      expect(json['cloudWorkspaceId'], 'class-1');
      expect(json['cloudOrganizationId'], 'school-1');
    }
    callerRole = 'editor'; callerAccount = 'editor';
    final auth = downloadAuth()..debugPrimeSession(user: downloadUser('editor'), tokens: downloadTokens());
    final operation = CloudDownloadOperation(auth);
    addTearDown(auth.dispose); addTearDown(operation.dispose);
    final directory = await VerifiedCloudProjectCache(service).downloadAndCommit(auth: auth,
      cloud: CloudProjectAccessItem.fromJson(published[originalId]!), operation: operation,
      audioStrategy: ImportAudioStrategy.keepAsBundled, maxProjects: 20);
    final record = await SharedCloudCacheStore(library).readFor(directory, 'editor');
    expect(record.verified.workspaceId, 'class-1');
    expect(record.verified.organizationId, 'school-1');
    expect(record.matchesDocument(await ProjectManager.readProjectJson(directory)), true);
  });

  for (final role in ['owner', 'editor']) {
    for (final live in [false, true]) {
      test('$role new Frozen packages ${live ? "live" : "cached"} canonical context without copying discussion identities', () async {
        await prepare();
        callerRole = callerAccount = role;
        final auth = downloadAuth()..debugPrimeSession(user: downloadUser(role), tokens: downloadTokens());
        final operation = CloudDownloadOperation(auth);
        addTearDown(auth.dispose); addTearDown(operation.dispose);
        final source = CloudProjectAccessItem.fromJson(published[originalId]!);
        final sourceDir = role == 'editor' ? await VerifiedCloudProjectCache(service).downloadAndCommit(
          auth: auth, cloud: source, operation: operation,
          audioStrategy: ImportAudioStrategy.keepAsBundled, maxProjects: 20) : original;
        final record = role == 'editor' ? await SharedCloudCacheStore(library).readFor(sourceDir, role) : null;
        final policy = record == null ? DawProjectAccessPolicy.local() : DawProjectAccessPolicy.shared(record.context(auth), auth);
        addTearDown(policy.dispose);
        await policy.validateProject(sourceDir);
        var gets = 0, posts = 0;
        final comments = ProjectCommentsService(enabled: true, createThreadsEnabled: true,
          historyImportsEnabled: true, baseUrl: 'https://comments.test',
          httpClient: DownloadTestClient((request) {
            if (request.method != 'GET') { posts++; return downloadJson({'code': 'OFFLINE'}, status: 503); }
            gets++;
            return downloadJson(cloudCommentPage(binding: {
              ...cloudCommentBinding(account: role, project: originalId, canonical: originalId, scope: 'shared'),
              'group_id': originalId}, entries: cloudCommentEntries(project: originalId)));
          }));
        addTearDown(comments.close);
        final reader = ProjectCommentsCloudReader(library: library, operation: CloudDownloadOperation(auth),
          target: CloudProjectCommentsTarget.fromProject(await ProjectManager.readProjectJson(sourceDir),
            accountId: role, access: record?.context(auth)), service: comments);
        final controller = ProjectCommentsController(directory: sourceDir, authorRef: role,
          authorDisplaySnapshot: const {'displayName': 'Member'}, originalLanguage: 'ko', cloudReader: reader);
        await controller.load();
        addTearDown(controller.dispose);
        final canonical = reader.canonicalDirectoryFor(reader.binding!);
        controller.composer.text = 'PRIVATE draft';
        await controller.flushDrafts();
        final journalBefore = await File('${canonical.path}/comments.json').readAsBytes();
        final current = controller.document;
        final unregister = live ? ProjectCommentsPublicationHandoff.register(auth: auth,
          controller: controller, service: comments, requireCurrent: operation.check) : () {};
        addTearDown(unregister);
        final reads = gets;
        final sourceBefore = await File('${sourceDir.path}/project.json').readAsBytes();
        // A downloaded/working annotation must never replace the canonical view.
        await File('${sourceDir.path}/comments.json').writeAsString('{damaged stale sidecar');
        final destination = await createSharedFrozenMix(auth: auth, service: service,
          sourceProject: source, sourceDirectory: sourceDir, access: policy,
          maxProjects: 20, operation: operation);
        expect(gets, reads, reason: 'Frozen publication does not fetch incoming discussion');
        expect(posts, 0);
        expect(await File('${canonical.path}/comments.json').readAsBytes(), journalBefore);
        final member = await ProjectManager.readProjectJson(destination);
        final session = sessions.values.singleWhere((s) => s['project_id'] == member['cloudProjectId']);
        final archive = ZipDecoder().decodeBytes(bundles[session['operation_id']]!);
        final meta = jsonDecode(utf8.decode(archive.findFile('meta.json')!.content as List<int>)) as Map;
        final packaged = ProjectCommentsDocument.fromJson(Map<String, Object?>.from(meta['projectComments']));
        expect(packaged.documentId, current.documentId);
        expect(packaged.threads.single.id, current.threads.single.id);
        expect(packaged.threads.single.memberRef, originalId);
        expect(packaged.threads.single.toJson()['locationUnavailable'], true);
        expect(packaged.threads.single.creationContext.toJson(), current.threads.single.creationContext.toJson());
        expect(jsonEncode(meta), isNot(contains('PRIVATE')));
        expect(archive.findFile('comments.json'), isNull);
        final loaded = await const ProjectCommentsStore().readSnapshot(destination);
        expect(loaded.state?.device['localHistorySource'], isNot(true));
        expect(member['cloudGroupId'], originalId);
        expect(member['cloudMemberKind'], 'frozen');
        if (role == 'editor') expect(await File('${sourceDir.path}/project.json').readAsBytes(), sourceBefore);
      });
    }
  }

  test('Frozen context from an unstaged local source stays source-labeled and is not reseeded', () async {
    await prepare();
    final thread = commentThreadJson()..remove('memberRef');
    final discussion = ProjectCommentsDocument(documentId: commentDocumentId,
      threads: [ProjectCommentThread.fromJson(thread)]);
    await const ProjectCommentsStore().update(original, (_) => ProjectCommentsState(
      document: discussion, device: const {'localHistorySource': true}));
    final before = await File('${original.path}/comments.json').readAsBytes();
    final auth = downloadAuth(); final op = CloudDownloadOperation(auth);
    final policy = DawProjectAccessPolicy.local();
    addTearDown(auth.dispose); addTearDown(op.dispose); addTearDown(policy.dispose);
    final destination = await createSharedFrozenMix(auth: auth, service: service,
      sourceProject: CloudProjectAccessItem.fromJson(published[originalId]!),
      sourceDirectory: original, access: policy, maxProjects: 20, operation: op);
    final member = await ProjectManager.readProjectJson(destination);
    final session = sessions.values.singleWhere((s) => s['project_id'] == member['cloudProjectId']);
    final archive = ZipDecoder().decodeBytes(bundles[session['operation_id']]!);
    final meta = jsonDecode(utf8.decode(archive.findFile('meta.json')!.content as List<int>)) as Map;
    final packaged = ProjectCommentsDocument.fromJson(Map<String, Object?>.from(meta['projectComments']));
    expect(packaged.documentId, discussion.documentId);
    expect(packaged.threads.single.id, discussion.threads.single.id);
    expect(packaged.threads.single.memberRef, originalId);
    expect(packaged.threads.single.toJson()['locationUnavailable'], true);
    expect(await File('${original.path}/comments.json').readAsBytes(), before);
    expect((await const ProjectCommentsStore().readSnapshot(destination)).state?.device['localHistorySource'], isNot(true));
  });

  test('an existing local Frozen publishes portable history and starts a recoverable handoff', () async {
    await prepare();
    final candidate = Directory('${library.path}/Local Frozen');
    await Directory('${candidate.path}/audio').create(recursive: true);
    await File('${candidate.path}/audio/tone.wav').writeAsBytes(cloudToneWav());
    await ProjectManager.writeProjectJson(candidate, {'projectId': 'local-frozen-with-comments',
      'mixKind': 'frozen', 'name': 'Local Frozen', 'tracks': [{'fileName': 'tone.wav'}]});
    await const ProjectCommentsStore().update(candidate, (_) => ProjectCommentsState(
      document: commentDocument(), device: const {'localHistorySource': true}));
    final before = await File('${candidate.path}/comments.json').readAsBytes();
    var reads = 0;
    final comments = ProjectCommentsService(enabled: true, historyImportsEnabled: true,
      baseUrl: 'https://comments.test', httpClient: DownloadTestClient((request) {
        reads++; return downloadJson({'code': 'COMMENTS_UNAVAILABLE'}, status: 503);
      }));
    addTearDown(comments.close);
    final auth = downloadAuth(); final op = CloudDownloadOperation(auth);
    addTearDown(auth.dispose); addTearDown(op.dispose);
    final creation = CloudMemberCreation(source: CloudProjectAccessItem.fromJson(published[originalId]!),
      localProjectId: 'local-frozen-with-comments');
    final result = (await OwnerCloudPublication(service, commentsService: comments).publish(
      auth: auth, directory: candidate, cloudProjectId: creation.projectId('owner'),
      createMember: creation, operation: op))!;
    await ProjectCommentsPublicationHandoff.afterPublication(auth: auth,
      sessionGeneration: op.generation, directory: candidate,
      localProjectId: creation.localProjectId, publication: result.receipt.project!, service: comments);
    expect(result.metadataRecovered, true);
    expect(reads, 1);
    final archive = ZipDecoder().decodeBytes(bundles[initializations.last['operation_id']]!);
    final meta = jsonDecode(utf8.decode(archive.findFile('meta.json')!.content as List<int>)) as Map;
    expect(meta['projectComments'], commentDocument().toJson());
    expect(await File('${candidate.path}/comments.json').readAsBytes(), before);
  });

  test('whole saved family publishes sequentially without moving folders or local identities', () async {
    await prepare();
    expect(initializations.map((row) => row['source_mode']), ['create_original', 'create_member']);
    expect(initializations.first['required_frozen'], [{'local_project_id': 'frozen-local', 'project_id': frozenId}]);
    final source = await ProjectManager.readProjectJson(original), member = await ProjectManager.readProjectJson(frozen);
    expect(source['cloudProjectId'], originalId); expect(member['cloudProjectId'], frozenId);
    expect(source['projectId'], 'original-local'); expect(member['projectId'], 'frozen-local');
    expect(source['familyId'], member['familyId']); expect(member['cloudMemberKind'], 'frozen');
    expect(await ProjectManager.listProjects(), hasLength(2));
  });
  test('sharing refuses plugin-dependent source without current compatible audio and retains plugin state', () async {
    for (final directory in [original, frozen]) {
      final source = await ProjectManager.readProjectJson(directory);
      source['rowEffects'] = [{'row': 0, 'effects': [
        {'effectId': 'vst3:missing', 'pluginOrigin': 'third_party', 'pluginState': 'canonical-state'},
      ]}];
      await ProjectManager.writeProjectJson(directory, source);
    }
    await expectLater(prepare(), throwsA(isA<CloudSharingException>().having(
      (error) => error.code, 'code', 'COMPATIBILITY_REQUIRED')));
    expect([initializations.length, puts, completions], [0, 0, 0]);
    for (final directory in [original, frozen]) {
      expect((await ProjectManager.readProjectJson(directory))['rowEffects'][0]['effects'][0]['pluginState'], 'canonical-state');
      expect(await ProjectCompatibilityService.isCurrent(directory), false);
    }
  });
  test('available audio preparation runs before packaging and is included in the shared bundle', () async {
    final source = await ProjectManager.readProjectJson(original);
    source['rowEffects'] = [{'row': 0, 'effects': [
      {'effectId': 'vst3:available', 'pluginOrigin': 'third_party', 'pluginState': 'canonical-state'},
    ]}];
    await ProjectManager.writeProjectJson(original, source);
    final prepared = <String>[];
    final result = await prepare(prepareAudio: (directory, operation, onProgress) async {
      operation.check();
      prepared.add(directory.path);
      if (directory != original) return;
      expect(initializations, isEmpty);
      onProgress('Preparing audio for sharing…');
      final audio = ProjectCompatibilityService.audioDirectoryFor(directory);
      await audio.create(recursive: true);
      await File('${audio.path}/render.wav').writeAsBytes(cloudToneWav());
      await ProjectCompatibilityService.writeCompatibleCopy(projectDir: directory, sourceProject: source,
        artifacts: [for (final dependency in ProjectCompatibilityService.inspect(source).dependencies)
          ProjectCompatibilityArtifact(dependencyKey: dependency.key, fileName: 'compatibility/audio/render.wav',
            fingerprint: ProjectCompatibilityService.artifactFingerprint(source, dependency), replacementRows: [0],
            trackJson: {'fileName': 'compatibility/audio/render.wav', 'rowIndex': 0, 'clipType': 'audio'})]);
    });
    expect(prepared, [original.path, frozen.path]);
    expect(result.hasPluginPlaybackLimitations, false);
    expect(await ProjectCompatibilityService.isCurrent(original), true);
    expect(progress, contains('Preparing audio for sharing…'));
    final bundle = File('${library.path}/uploaded.mixroom');
    await bundle.writeAsBytes(bundles[initializations.first['operation_id']]!);
    final imported = await ProjectBundle.readCanonicalProjectJsonFromBundle(bundle);
    expect(imported!['rowEffects'], source['rowEffects']);
    final contents = ZipDecoder().decodeBytes(bundles[initializations.first['operation_id']]!);
    expect(contents.files.map((entry) => entry.name), contains('compatibility/audio/render.wav'));
    expect(contents.files.singleWhere((entry) => entry.name == 'compatibility/audio/render.wav').content,
      cloudToneWav());
  });
  test('audio preparation failure prevents any source-only shared publication', () async {
    await expectLater(prepare(prepareAudio: (_, _, _) async {
      throw StateError('render failed');
    }), throwsStateError);
    expect([initializations.length, puts, completions], [0, 0, 0]);
    expect((await ProjectManager.readProjectJson(original))['cloudProjectId'], isNull);
  });
  test('a plugin-dependent Frozen member also requires portable audio', () async {
    final source = await ProjectManager.readProjectJson(frozen);
    source['rowEffects'] = [{'row': 0, 'effects': [
      {'effectId': 'vst3:missing', 'pluginOrigin': 'third_party'},
    ]}];
    await ProjectManager.writeProjectJson(frozen, source);
    await expectLater(prepare(), throwsA(isA<CloudSharingException>().having(
      (error) => error.code, 'code', 'COMPATIBILITY_REQUIRED')));
    // The independently committed Original remains recoverable. No broken
    // member is uploaded, and retry retains the publication journal.
    expect([initializations.length, puts, completions], [1, 1, 1]);
    expect((await ProjectManager.readProjectJson(frozen))['cloudProjectId'], isNull);
  });
  test('cancellation during optional audio preparation cannot start publication', () async {
    await expectLater(prepare(prepareAudio: (_, operation, _) async => operation.cancel()),
      throwsA(isA<CloudDownloadException>()));
    expect([initializations.length, puts, completions], [0, 0, 0]);
    expect((await ProjectManager.readProjectJson(original))['cloudProjectId'], isNull);
  });
  test('sharing stale plugin audio blocks publication and preserves newer source and saved artifacts', () async {
    final source = await ProjectManager.readProjectJson(original);
    source['rowEffects'] = [{'row': 0, 'effects': [
      {'effectId': 'vst3:unavailable', 'pluginOrigin': 'third_party', 'pluginState': 'canonical-state'},
    ]}];
    await ProjectManager.writeProjectJson(original, source);
    await ProjectCompatibilityService.audioDirectoryFor(original).create(recursive: true);
    await File('${original.path}/compatibility/audio/stale.wav').writeAsBytes(cloudToneWav());
    await ProjectCompatibilityService.writeCompatibleCopy(projectDir: original, sourceProject: source,
      artifacts: [for (final dependency in ProjectCompatibilityService.inspect(source).dependencies)
        ProjectCompatibilityArtifact(dependencyKey: dependency.key, fileName: 'compatibility/audio/stale.wav',
          fingerprint: ProjectCompatibilityService.artifactFingerprint(source, dependency), replacementRows: [0],
          trackJson: {'fileName': 'compatibility/audio/stale.wav', 'rowIndex': 0, 'clipType': 'audio'})]);
    source['tempoBpm'] = 126;
    await ProjectManager.writeProjectJson(original, source);
    await expectLater(prepare(), throwsA(isA<CloudSharingException>().having(
      (error) => error.code, 'code', 'COMPATIBILITY_REQUIRED')));
    expect([initializations.length, puts, completions], [0, 0, 0]);
    final canonical = await ProjectManager.readProjectJson(original);
    expect(canonical['tempoBpm'], 126);
    expect(canonical['rowEffects'], source['rowEffects']);
    expect(ProjectCompatibilityService.isPlayableOnThisDevice(sourceProject: canonical,
      usingCompatibleAudio: false, canHostExternalPlugins: false, hasPlugin: (_) => false), false);
    expect(ProjectCompatibilityService.isPlayableOnThisDevice(sourceProject: canonical,
      usingCompatibleAudio: false, canHostExternalPlugins: true, hasPlugin: (_) => true), true);
    expect(await File('${original.path}/compatibility/audio/stale.wav').exists(), true);
  });
  test('partial publication retains same immutable operation and original receipt across retry', () async {
    failMember = true;
    var preparations = 0;
    Future<void> prepareAudio(Directory _, CloudDownloadOperation operation, void Function(String) _) async {
      operation.check(); preparations++;
    }
    await expectLater(prepare(prepareAudio: prepareAudio), throwsA(isA<CloudSharingException>()));
    expect(preparations, 2);
    expect(published.keys, [originalId]);
    expect(progress.any((value) => value.startsWith('Publishing mix 1 of 2:')), true);
    expect(progress.last, startsWith('Publishing mix 2 of 2:'));
    final intent = initializations.last['operation_id'];
    failMember = false;
    await prepare(prepareAudio: prepareAudio);
    expect(preparations, 2); // Retained operations must reuse their captured bytes.
    expect(initializations.where((row) => row['source_mode'] == 'create_original'), hasLength(1));
    expect(initializations.where((row) => row['source_mode'] == 'create_member').map((row) => row['operation_id']).toSet(), {intent});
    expect(published.length, 2);
  });
  test('lost successful member completion resolves status without another publication', () async {
    loseMemberResponse = true;
    await prepare();
    expect(published.length, 2); expect(puts, 2);
    expect(initializations, hasLength(2));
  });
  test('family journal storage failure gives safe retry guidance before any upload', () async {
    final parent = Directory('${library.path}/.cloud-publications/${sha256.convert(utf8.encode('owner'))}');
    await parent.create(recursive: true);
    final obstruction = File('${parent.path}/families');
    await obstruction.writeAsString('synthetic path collision');
    final before = await File('${original.path}/project.json').readAsBytes();
    await expectLater(prepare(), throwsA(isA<CloudSharingException>()
      .having((error) => error.code, 'code', 'LOCAL_PREPARATION_UNAVAILABLE')
      .having((error) => error.message, 'message',
        'Sharing preparation could not be recorded on this device. Check available storage, then retry. Your local work and any completed publications are kept.')));
    expect([initializations.length, puts, completions], [0, 0, 0]);
    expect(await File('${original.path}/project.json').readAsBytes(), before);
    expect(await obstruction.readAsString(), 'synthetic path collision');
    expect(await OwnerCloudPublication.hasIntent('owner', originalId), false);
    await obstruction.delete();
    await prepare();
    expect([initializations.length, puts, completions], [2, 2, 2]);
  });
  test('family journal failure after commit retains the winning receipt and retry never republishes it', () async {
    final file = File('${library.path}/.cloud-publications/${sha256.convert(utf8.encode('owner'))}/families/${sha256.convert(utf8.encode(originalId))}.json');
    final obstruction = Directory('${file.path}.next');
    afterCompletion = (project) async {
      if (project == originalId) await obstruction.create();
    };
    final auth = downloadAuth(); final operation = CloudDownloadOperation(auth);
    try {
      final result = await CloudProjectFamilyPreparation(service).prepare(auth: auth, original: original,
          cloudProjectId: originalId, operation: operation, createOriginal: true);
      expect(result.metadataRecovered, false);
      expect(result.receipt.completed, true);
      expect([initializations.length, puts, completions], [1, 1, 1]);
      expect(published.keys, [originalId]);
      expect(await file.exists(), true);
      expect(await OwnerCloudPublication.hasIntent('owner', originalId), true);
      final journal = (await library.list(recursive: true).where((entry) => entry is File && entry.path.endsWith('intent.json')).toList()).cast<File>().single;
      final saved = jsonDecode(await journal.readAsString()) as Map<String, dynamic>;
      expect(saved['receipt']['status'], 'completed');
      final operationId = saved['operation_id'];
      final current = await ProjectManager.readProjectJson(original);
      current['tempoBpm'] = 126;
      await ProjectManager.writeProjectJson(original, current);
      afterCompletion = null;
      await obstruction.delete();
      await prepare();
      expect([initializations.length, puts, completions], [2, 2, 2]);
      expect(initializations.where((row) => row['source_mode'] == 'create_original').single['operation_id'], operationId);
      expect((await ProjectManager.readProjectJson(original))['tempoBpm'], 126);
      expect(await OwnerCloudPublication.hasIntent('owner', originalId), false);
    } finally { operation.dispose(); auth.dispose(); }
  });
  test('a different Frozen cloud association is rejected before the Original is published', () async {
    final json = await ProjectManager.readProjectJson(frozen); json['cloudProjectId'] = 'other-cloud';
    await ProjectManager.writeProjectJson(frozen, json);
    await expectLater(prepare(), throwsA(isA<CloudSharingException>()));
    expect(initializations, isEmpty);
  });
  for (final role in ['owner', 'editor']) {
    test('$role repairs an incomplete committed Frozen receipt without uploading again', () async {
      await prepare();
      callerRole = role; callerAccount = role == 'owner' ? 'owner' : 'editor';
      final candidate = Directory('${library.path}/candidate');
      await Directory('${candidate.path}/audio').create(recursive: true);
      await File('${candidate.path}/audio/tone.wav').writeAsBytes(cloudToneWav());
      await ProjectManager.writeProjectJson(candidate, {
        'projectId': 'new-frozen', 'name': 'New Frozen', 'mixKind': 'frozen', 'tempoBpm': 120,
        'tracks': [{'fileName': 'tone.wav', 'rowIndex': 0}],
      });
      final source = CloudProjectAccessItem.fromJson(published[originalId]!);
      final creation = CloudMemberCreation(source: source, localProjectId: 'new-frozen');
      final project = creation.projectId(callerAccount);
      final auth = downloadAuth()..debugPrimeSession(user: downloadUser(callerAccount), tokens: downloadTokens());
      final op = CloudDownloadOperation(auth);
      addTearDown(op.dispose); addTearDown(auth.dispose);
      final failed = await OwnerCloudPublication(service).publish(auth: auth, directory: candidate,
          cloudProjectId: project, operation: op, createMember: creation,
          acknowledgeCreatedMember: (_) async => throw const FormatException('interrupted local acknowledgement'),
          onAcknowledged: (_) async => throw const FormatException('interrupted local acknowledgement'));
      expect(failed!.metadataRecovered, false);
      final journal = (await library.list(recursive: true).where((entry) => entry is File && entry.path.endsWith('intent.json')).toList())
          .cast<File>().single;
      final intent = jsonDecode(await journal.readAsString()) as Map<String, dynamic>;
      (intent['receipt'] as Map).remove('member_kind');
      (intent['receipt'] as Map).remove('source_project_id');
      await journal.writeAsString(jsonEncode(intent));
      final before = [initializations.length, puts, completions];
      final current = await ProjectManager.readProjectJson(candidate);
      current['tempoBpm'] = 126; await ProjectManager.writeProjectJson(candidate, current);
      final disabled = CloudProjectService(httpClient: client,
          ownerUploadsEnabled: false, sharingApiBaseUrl: 'https://api.test/prod');
      final recovered = await OwnerCloudPublication(disabled).publish(auth: auth, directory: candidate,
          cloudProjectId: project, operation: op, createMember: creation, recoverOnly: true,
          acknowledgeCreatedMember: (_) async {}, onAcknowledged: (_) async {});
      expect(recovered!.metadataRecovered, true);
      expect([initializations.length, puts, completions], before);
      expect((await ProjectManager.readProjectJson(candidate))['tempoBpm'], 126);
      expect(await journal.exists(), false);
    });
  }
  test('Editor Frozen recovery imports as current Viewer with publication disabled and never writes its source', () async {
    await prepare(); callerRole = callerAccount = 'editor';
    final root = Directory('${library.path}/.cloud-publications/member-candidates/${sha256.convert(utf8.encode('editor'))}/11111111-1111-4111-8111-111111111111');
    final candidate = Directory('${root.path}/Frozen');
    await Directory('${candidate.path}/audio').create(recursive: true);
    await File('${candidate.path}/audio/tone.wav').writeAsBytes(cloudToneWav());
    await ProjectManager.writeProjectJson(candidate, {'projectId': 'candidate-local', 'name': 'Recovered mix',
      'mixKind': 'frozen', 'tracks': [{'fileName': 'tone.wav', 'rowIndex': 0}]});
    final source = CloudProjectAccessItem.fromJson(published[originalId]!);
    final creation = CloudMemberCreation(source: source, localProjectId: 'candidate-local');
    final auth = downloadAuth()..debugPrimeSession(user: downloadUser('editor'), tokens: downloadTokens());
    final op = CloudDownloadOperation(auth); addTearDown(op.dispose); addTearDown(auth.dispose);
    final publisher = OwnerCloudPublication(service);
    final committed = await publisher.publish(auth: auth, directory: candidate, cloudProjectId: creation.projectId('editor'),
      operation: op, createMember: creation, acknowledgeCreatedMember: (_) async => throw const FormatException());
    expect(committed!.metadataRecovered, false);
    final before = [initializations.length, puts, completions];
    final sourceBefore = await File('${original.path}/project.json').readAsBytes();
    callerRole = 'viewer';
    final disabled = CloudProjectService(httpClient: client, ownerUploadsEnabled: false, editorUploadsEnabled: false,
      authenticatedDownloadsEnabled: true, viewerDownloadsEnabled: true, sharingEnabled: true, invitationLinksEnabled: true,
      sharingApiBaseUrl: 'https://api.test/prod', downloadGatewayUrl: 'https://gateway.test');
    final policy = DawProjectAccessPolicy.blocked(); addTearDown(policy.dispose);
    await disabled.authorizeDownload(project: committed.receipt.project!, operation: op);
    final destination = await createSharedFrozenMix(auth: auth, service: disabled, sourceProject: source,
      sourceDirectory: original, access: policy, maxProjects: 10, operation: op, recoverOnly: true);
    final record = await SharedCloudCacheStore(library).readFor(destination, 'editor');
    expect(record.currentRole, 'viewer'); expect(record.verified.memberKind, 'frozen');
    expect(record.verified.revision, 1);
    expect(await File('${original.path}/project.json').readAsBytes(), sourceBefore);
    expect([initializations.length, puts, completions], before);
    expect(await root.exists(), false);
  });
  test('Retry resumes a pending Frozen intent with current write gates and the same immutable operation', () async {
    await prepare();
    final ungroupedLocal = await ProjectManager.readProjectJson(original);
    ungroupedLocal.remove('familyId');
    await ProjectManager.writeProjectJson(original, ungroupedLocal);
    final owned = Directory('${library.path}/.cloud-publications/member-candidates/${sha256.convert(utf8.encode('owner'))}/22222222-2222-4222-8222-222222222222');
    final candidate = Directory('${owned.path}/Frozen');
    await Directory('${candidate.path}/audio').create(recursive: true);
    await File('${candidate.path}/audio/tone.wav').writeAsBytes(cloudToneWav());
    await ProjectManager.writeProjectJson(candidate, {'projectId': 'pending-local', 'name': 'Pending Frozen', 'mixKind': 'frozen',
      'tracks': [{'fileName': 'tone.wav', 'rowIndex': 0}]});
    final source = CloudProjectAccessItem.fromJson(published[originalId]!);
    final creation = CloudMemberCreation(source: source, localProjectId: 'pending-local');
    final auth = downloadAuth(); final op = CloudDownloadOperation(auth); addTearDown(op.dispose); addTearDown(auth.dispose);
    failMember = true;
    await expectLater(OwnerCloudPublication(service).publish(auth: auth, directory: candidate,
        cloudProjectId: creation.projectId('owner'), operation: op, createMember: creation), throwsA(isA<CloudSharingException>()));
    final fixed = Map<String, dynamic>.from(initializations.last);
    final sourceBefore = await File('${original.path}/project.json').readAsBytes();
    failMember = false;
    final policy = DawProjectAccessPolicy.local(); addTearDown(policy.dispose);
    final destination = await createSharedFrozenMix(auth: auth, service: service, sourceProject: source, sourceDirectory: original,
      access: policy, maxProjects: 10, operation: op, recoverOnly: true);
    expect(initializations.last, fixed); expect(await owned.exists(), false);
    expect((await ProjectManager.readProjectJson(destination))['cloudDocumentRevision'], 1);
    final acknowledged = await ProjectManager.readProjectJson(original);
    expect(acknowledged, {...jsonDecode(utf8.decode(sourceBefore)) as Map<String, dynamic>, 'familyId': 'original-local'});
    expect((await ProjectManager.readProjectJson(destination))['familyId'], 'original-local');
  });
  for (final outcome in ['missing', 'pending', 'closed', 'mismatched', 'unavailable']) {
    test('a recorded Frozen commit retains all evidence when status is $outcome', () async {
      await prepare();
      final candidate = Directory('${library.path}/Retained');
      await candidate.create();
      await ProjectManager.writeProjectJson(candidate, {'projectId': 'retained', 'name': 'Retained', 'mixKind': 'frozen', 'tracks': []});
      final source = CloudProjectAccessItem.fromJson(published[originalId]!);
      final creation = CloudMemberCreation(source: source, localProjectId: 'retained');
      final auth = downloadAuth(); final op = CloudDownloadOperation(auth);
      addTearDown(op.dispose); addTearDown(auth.dispose);
      final publisher = OwnerCloudPublication(service);
      final result = await publisher.publish(auth: auth, directory: candidate, cloudProjectId: creation.projectId('owner'),
          createMember: creation, operation: op, onAcknowledged: (_) async => throw const FormatException());
      expect(result!.metadataRecovered, false);
      final journal = (await library.list(recursive: true).where((entry) => entry is File && entry.path.endsWith('intent.json')).toList()).cast<File>().single;
      final intent = jsonDecode(await journal.readAsString()) as Map<String, dynamic>;
      (intent['receipt'] as Map).remove('member_kind');
      await journal.writeAsString(jsonEncode(intent));
      final completed = sessions[intent['operation_id']]!;
      statusOverride = switch (outcome) {
        'missing' => {'code': 'SESSION_NOT_FOUND'},
        'unavailable' => {'code': 'UPLOAD_UNAVAILABLE'},
        'pending' => {...completed, 'status': 'pending'},
        'closed' => {...completed, 'status': 'conflicted'},
        _ => {...completed, 'name': 'Different snapshot'},
      };
      statusCode = outcome == 'missing' ? 404 : outcome == 'unavailable' ? 503 : 200;
      final before = [initializations.length, puts, completions];
      final localBefore = await File('${candidate.path}/project.json').readAsBytes();
      await expectLater(publisher.publish(auth: auth, directory: candidate, cloudProjectId: creation.projectId('owner'),
          createMember: creation, operation: op), throwsA(isA<CloudSharingException>()));
      expect([initializations.length, puts, completions], before);
      expect(await journal.exists(), true); expect(await File(intent['bundle']).exists(), true);
      expect(await File('${candidate.path}/project.json').readAsBytes(), localBefore);
    });
  }
}
