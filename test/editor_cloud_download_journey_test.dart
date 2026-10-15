import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_cache.dart';
import 'package:mixroom/helpers/shared_cloud_cache_store.dart';
import 'package:mixroom/helpers/shared_cloud_project_open.dart';
import 'package:mixroom/helpers/shared_cloud_access_refresh.dart';
import 'package:mixroom/helpers/shared_cloud_draft_recovery.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/shared_cloud_frozen_creation.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/owner_cloud_publication.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';
import 'package:mixroom/models/entitlement_models.dart';
// Test the platform seam already provided by path_provider.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/cloud_bundle_fixture.dart';
import 'support/cloud_download_fixture.dart';

class _NetworkHttpOverrides extends HttpOverrides {}

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getTemporaryPath() async => '$path/tmp';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$path/docs';
}

class _FixtureAuth extends AuthService {
  _FixtureAuth(this.bearer, {this.account = 'editor'})
    : super(restoreSessionOnInit: false) {
    debugPrimeSession(
      user: downloadUser(account),
      tokens: downloadTokens(access: bearer),
    );
  }
  final String bearer, account;
  @override
  Future<List<String>> getRequestTokenCandidates({
    bool forceRefresh = false,
  }) async => [bearer];
}

/// Injected test transport maps the validated HTTPS gateway origin to the local
/// Workers runtime. Production code still requires HTTPS and rejects redirects.
class _LoopbackTransport extends http.BaseClient {
  _LoopbackTransport(this.gateway, this.backend, this.client);
  final Uri gateway, backend;
  final http.Client client;
  Future<void> Function()? beforeGet;
  int contentRequests = 0, uploadInitializations = 0;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    expect(
      request.url.origin,
      anyOf(
        'https://worker.test',
        'https://api.test',
        'https://objects.example',
      ),
    );
    if (request.method == 'POST' && request.url.path.endsWith('/upload-sessions')) uploadInitializations++;
    final upstream = request.url.host == 'worker.test' ? gateway : backend;
    if (request.method == 'GET' && request.url.host == 'worker.test') {
      contentRequests++;
      final hook = beforeGet;
      beforeGet = null;
      await hook?.call();
    }
    final mapped =
        http.AbortableRequest(
            request.method,
            upstream.replace(path: request.url.path, query: request.url.query),
            abortTrigger: request is http.Abortable
                ? request.abortTrigger
                : null,
          )
          ..followRedirects = request.followRedirects
          ..headers.addAll(request.headers);
    mapped.bodyBytes = await request.finalize().toBytes();
    return client.send(mapped);
  }

  @override
  void close() => client.close();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final mode in ['opening', 'manual', 'auto', 'refresh', 'sharing', 'family', 'family-rendered']) {
    final family = mode.startsWith('family');
    final renderedFamily = mode == 'family-rendered';
    final manual = mode == 'manual' || mode == 'auto' || mode == 'sharing' || family, automatic = mode == 'auto';
    test(
      family
          ? 'real Editor Frozen creation (${renderedFamily ? 'valid/missing renders' : 'plugin-free'}) → verified publication → surviving-family delivery'
          : mode == 'sharing'
          ? 'real Editor invitation → opted-in discovery → publication → safe removal'
          : mode == 'refresh'
          ? 'real manifest refresh → retained access reduction → private draft → unchanged source'
          : automatic
          ? 'real Editor Auto publication → acknowledgement → unchanged checkpoint → Owner/Viewer delivery'
          : manual
          ? 'real Editor manual publication → acknowledgement → Owner/Viewer delivery'
          : 'real Editor resolution → verified revision → local draft → downgrade/rollback',
      () async {
        SharedPreferences.setMockInitialValues({});
        final root = await Directory.systemTemp.createTemp(
          'owner_app_journey_',
        );
        await Directory('${root.path}/tmp').create();
        final originalPaths = PathProviderPlatform.instance;
        PathProviderPlatform.instance = _Paths(root.path);
        ProjectManager.setRootDirectoryForTesting(
          Directory('${root.path}/projects'),
        );
        addTearDown(() async {
          ProjectManager.setRootDirectoryForTesting(null);
          PathProviderPlatform.instance = originalPaths;
          await root.delete(recursive: true);
        });
        final firstBundle = await createCloudBundle(
          root,
          plugin: !manual || renderedFamily,
          compatible: !manual || renderedFamily,
        );
        final secondBundle = await createCloudBundle(
          root,
          label: 'Second revision',
          plugin: !manual || renderedFamily,
          compatible: !manual || renderedFamily,
        );
        final node = Platform.environment['DOWNLOAD_TEST_NODE'] ?? 'node';
        final harness = await Process.start(
          node,
          ['test/app-fixture.js'],
          workingDirectory:
              '${Directory.current.path}/cloudflare/cloud-project-downloads-worker',
          environment: {
            ...Platform.environment,
            'OWNER_DOWNLOAD_BUNDLE': firstBundle.path,
            'OWNER_DOWNLOAD_EDITOR_OPENING': 'true',
            'OWNER_DOWNLOAD_EDITOR_PUBLICATION': manual ? 'true' : 'false',
            'OWNER_DOWNLOAD_OWNER_ONLY': 'false',
            'OWNER_DOWNLOAD_REAL_INVITATIONS': 'true',
            'OWNER_DOWNLOAD_FAMILIES': family ? 'true' : 'false',
          },
        );
        final stderr = StringBuffer();
        final errorSubscription = harness.stderr
            .transform(utf8.decoder)
            .listen(stderr.write);
        final ready = Completer<Map<String, dynamic>>();
        final output = harness.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen((line) {
              if (!ready.isCompleted) {
                try {
                  ready.complete(jsonDecode(line) as Map<String, dynamic>);
                } catch (_) {}
              }
            });
        harness.exitCode.then((code) {
          if (!ready.isCompleted) {
            ready.completeError(StateError('Fixture failed $code: $stderr'));
          }
        });
        addTearDown(() async {
          harness.kill();
          await harness.exitCode.timeout(const Duration(seconds: 15));
          await output.cancel();
          await errorSubscription.cancel();
        });
        final info = await ready.future.timeout(const Duration(seconds: 30));
        final client = IOClient(_NetworkHttpOverrides().createHttpClient(null));
        addTearDown(client.close);
        Future<void> control(String path, [Map<String, dynamic>? body]) async {
          final response = await client.post(
            Uri.parse('${info['backend']}/control/$path'),
            body: jsonEncode(body ?? {}),
          );
          expect(response.statusCode, 200, reason: response.body);
        }

        final auth = _FixtureAuth((info['bearers'] as Map)['editor'] as String);
        addTearDown(auth.dispose);
        final transport = _LoopbackTransport(
          Uri.parse(info['gateway'] as String),
          Uri.parse(info['backend'] as String),
          IOClient(_NetworkHttpOverrides().createHttpClient(null)),
        );
        final service = CloudProjectService(
          httpClient: transport,
          authenticatedDownloadsEnabled: true,
          viewerDownloadsEnabled: true,
          sharingEnabled: true,
          invitationLinksEnabled: true,
          editorOpeningEnabled: true,
          ownerUploadsEnabled: manual,
          editorUploadsEnabled: manual,
          editorAutoUploadsEnabled: automatic,
          accessRefreshEnabled: mode == 'refresh',
          uploadStorageOrigins: 'https://objects.example',
          sharingApiBaseUrl: 'https://api.test',
          downloadGatewayUrl: 'https://worker.test',
        );
        addTearDown(service.close);
        final operation = CloudDownloadOperation(auth);
        addTearDown(operation.dispose);
        if (mode == 'sharing' || family) {
          final owner = _FixtureAuth((info['bearers'] as Map)['owner'] as String, account: 'owner');
          addTearDown(owner.dispose);
          final ownerOperation = CloudDownloadOperation(owner);
          try {
            final state = await client.get(Uri.parse('${info['backend']}/control/state'));
            final descriptor = CloudProjectAccessItem.fromJson(jsonDecode(state.body)['cloud_projects'][0]);
            await service.inviteProjectUser(operation: ownerOperation, project: descriptor,
              recipient: '@editor', role: 'editor', operationId: 'editor-sharing-invite');
            await service.inviteViewer(operation: ownerOperation, project: descriptor,
              recipient: '@recipient', operationId: 'editor-sharing-viewer');
          } finally { ownerOperation.dispose(); }
          final discovered = await service.listSharedProjects(operation: operation);
          expect(discovered.projects.single.discoveryRole, 'editor');
        } else {
          await control('grant-editor');
        }
        final descriptor = await service.resolveInvitation(
          operation: operation,
          groupId: 'cp-1',
          projectId: 'cp-1',
        );
        expect(descriptor.ownerUserId, 'owner');
        expect(descriptor.canWrite, false);
        transport.beforeGet = () => control('publish', {
          'bundle_path': secondBundle.path,
          'operation_id': 'editor-newer',
        });
        final dir = await VerifiedCloudProjectCache(service).downloadAndCommit(
          auth: auth,
          cloud: descriptor,
          operation: operation,
          audioStrategy: ImportAudioStrategy.keepAsBundled,
        );
        final store = SharedCloudCacheStore(
          await ProjectManager.libraryDirectory(),
        );
        var record = await store.readFor(dir, 'editor');
        expect(record.isEditor, true);
        expect(record.verified.revision, 6);
        var json = await ProjectManager.readProjectJson(dir);
        expect((json['tracks'] as List).single['label'], 'First revision');
        if (family) {
          final policy = DawProjectAccessPolicy.shared(record.context(auth), auth);
          addTearDown(policy.dispose);
          await policy.validateProject(dir);
          var sourceBefore = await File('${dir.path}/project.json').readAsString();
          final frozen = await createSharedFrozenMix(auth: auth, service: service, sourceProject: descriptor,
              sourceDirectory: dir, access: policy, maxProjects: 3, operation: operation);
          expect(await File('${dir.path}/project.json').readAsString(), sourceBefore);
          var frozenRecord = await store.readFor(frozen, 'editor');
          expect(frozenRecord.verified.memberKind, 'frozen');
          expect(frozenRecord.isEditor, true);
          if (renderedFamily) {
            final beforeRequests = transport.uploadInitializations;
            final stale = await ProjectManager.readProjectJson(dir);
            expect(jsonEncode(stale['master']), contains('canonical-plugin-state'));
            stale['tempoBpm'] = 130;
            await ProjectManager.writeProjectJson(dir, stale);
            sourceBefore = await File('${dir.path}/project.json').readAsString();
            await expectLater(createSharedFrozenMix(auth: auth, service: service, sourceProject: descriptor,
                sourceDirectory: dir, access: policy, maxProjects: 3, operation: operation), throwsStateError);
            expect(transport.uploadInitializations, beforeRequests);
            expect(await File('${dir.path}/project.json').readAsString(), sourceBefore);
          }
          final memberId = frozenRecord.verified.projectId;
          final working = await ProjectManager.readProjectJson(frozen);
          working['tempoBpm'] = 126;
          await ProjectManager.writeProjectJson(frozen, working);
          final accepted = await OwnerCloudPublication(service).publish(auth: auth, directory: frozen,
              cloudProjectId: memberId, editor: frozenRecord, operation: operation);
          expect(accepted!.metadataRecovered, true);
          frozenRecord = await store.readFor(frozen, 'editor');
          expect(frozenRecord.verified.revision, 2);
          final owner = _FixtureAuth((info['bearers'] as Map)['owner'] as String, account: 'owner');
          addTearDown(owner.dispose);
          final ownerOperation = CloudDownloadOperation(owner);
          addTearDown(ownerOperation.dispose);
          final group = await service.resolveProjectGroup(operation: ownerOperation, groupId: 'cp-1');
          expect(group.publishedMemberCount, 2);
          final members = await service.listProjectMembers(operation: ownerOperation, groupId: 'cp-1');
          final original = members.members.singleWhere((row) => row.projectId == 'cp-1');
          await service.deleteProjectMember(operation: ownerOperation, project: original,
              operationId: 'delete-original', expectedVersion: original.memberVersion);
          final surviving = await service.resolveProjectGroup(operation: ownerOperation, groupId: 'cp-1');
          expect(surviving.defaultProject.projectId, memberId);
          expect(surviving.publishedMemberCount, 1);
          for (final account in ['owner', 'recipient']) {
            final recipient = _FixtureAuth((info['bearers'] as Map)[account] as String, account: account);
            final guard = CloudDownloadOperation(recipient);
            try {
              final member = await service.resolveInvitation(operation: guard, groupId: 'cp-1', projectId: memberId);
              final downloaded = await service.downloadBundle(auth: recipient, project: member, operation: guard);
              try {
                expect(downloaded.verified!.revision, 2);
                expect(downloaded.verified!.memberKind, 'frozen');
                expect(downloaded.verified!.effectiveOwnerId, 'owner');
                expect(await downloaded.file.length(), downloaded.verified!.sizeBytes);
              } finally { await downloaded.cleanup(); }
            } finally { guard.dispose(); recipient.dispose(); }
          }
          expect(await File('${dir.path}/project.json').readAsString(), sourceBefore);
          return;
        }
        if (mode == 'refresh') {
          final refresh = SharedCloudAccessRefresh(service, auth);
          addTearDown(refresh.dispose);
          final beforeGets = transport.contentRequests;
          final latest = await refresh.refresh(record);
          expect(latest.outcome, SharedAccessRefreshOutcome.verified);
          expect(latest.publication!.revision, 7);
          expect(record.verified.revision, 6);
          final policy = DawProjectAccessPolicy.shared(record.context(auth), auth);
          addTearDown(policy.dispose);
          await policy.validateProject(dir);
          json['tempoBpm'] = 126;
          await ProjectManager.writeProjectJson(dir, json, requireWrite: policy.requireSourceWrite);
          final before = await File('${dir.path}/project.json').readAsString();
          await control('downgrade-editor');
          final loss = await refresh.refresh(record);
          expect(loss.publication!.role, 'viewer');
          policy.reduceToViewer();
          await store.retainAccessCheck(record, 'viewer', requireCurrent: policy.requireCurrentSession);
          final retained = await store.readFor(dir, 'editor');
          final recovery = await SharedCloudDraftRecovery.preserve(retained);
          expect((await ProjectManager.readProjectJson(recovery))['tempoBpm'], 126);
          await control('grant-editor');
          final upgrade = await refresh.refresh(record);
          expect(upgrade.publication!.role, 'editor');
          expect(await store.retainAccessCheck(record, 'editor', requireCurrent: policy.requireCurrentSession), 'viewer');
          expect(policy.canEdit, false);
          await control('revoke-editor');
          expect((await refresh.refresh(record)).outcome, SharedAccessRefreshOutcome.denied);
          await store.retainAccessCheck(record, 'none', requireCurrent: policy.requireCurrentSession);
          expect((await store.readFor(dir, 'editor')).currentRole, 'none');
          expect(await File('${dir.path}/project.json').readAsString(), before);
          expect(transport.contentRequests, beforeGets);
          expect(transport.uploadInitializations, 0);
          return;
        }
        if (manual) {
          final latest = await SharedCloudProjectOpen(service).openCached(
            auth: auth,
            directory: dir,
            operation: operation,
            maxProjects: 1,
          );
          record = latest.record;
          json = await ProjectManager.readProjectJson(dir);
          json['tempoBpm'] = 126;
          await ProjectManager.writeProjectJson(dir, json);
          final accepted = (await OwnerCloudPublication(service).publish(
            auth: auth,
            directory: dir,
            cloudProjectId: 'cp-1',
            editor: record,
            automatic: automatic,
            onlyIfChanged: automatic,
          ))!;
          expect(accepted.metadataRecovered, true);
          expect(accepted.hasLocalChanges, false);
          expect(accepted.receipt.revision, 8);
          expect(accepted.cacheRecord!.verified.revision, 8);
          if (automatic) {
            final count = transport.uploadInitializations;
            expect(await OwnerCloudPublication(service).publish(
              auth: auth, directory: dir, cloudProjectId: 'cp-1',
              editor: accepted.cacheRecord, automatic: true, onlyIfChanged: true,
            ), isNull);
            expect(transport.uploadInitializations, count);
          }
          final originalId = record.localProjectId;
          for (final account in ['owner', 'recipient']) {
            final recipient = _FixtureAuth(
              (info['bearers'] as Map)[account] as String,
              account: account,
            );
            addTearDown(recipient.dispose);
            final downloadOperation = CloudDownloadOperation(recipient);
            try {
              final descriptor = downloadProject({'document_revision': 8});
              final result = await service.downloadBundle(
                auth: recipient,
                project: descriptor,
                operation: downloadOperation,
              );
              try {
                expect(result.verified!.revision, 8);
                expect(result.verified!.effectiveOwnerId, 'owner');
                final document =
                    await ProjectBundle.readCanonicalProjectJsonFromBundle(
                      result.file,
                    );
                expect(document!['tempoBpm'], 126);
              } finally {
                await result.cleanup();
              }
            } finally {
              downloadOperation.dispose();
            }
          }
          await control('disable-publication');
          final before = (await ProjectManager.readProjectJson(
            dir,
          ))['cloudDocumentRevision'];
          await expectLater(
            OwnerCloudPublication(service).publish(
              auth: auth,
              directory: dir,
              cloudProjectId: 'cp-1',
              editor: accepted.cacheRecord,
            ),
            throwsA(isA<CloudSharingException>()),
          );
          expect(
            (await ProjectManager.readProjectJson(
              dir,
            ))['cloudDocumentRevision'],
            before,
          );
          await control('restore-backend');
          await control('enable-publication');
          if (mode == 'sharing') {
            final owner = _FixtureAuth((info['bearers'] as Map)['owner'] as String, account: 'owner');
            addTearDown(owner.dispose);
            final ownerOperation = CloudDownloadOperation(owner);
            try {
              final state = await client.get(Uri.parse('${info['backend']}/control/state'));
              final descriptor = CloudProjectAccessItem.fromJson(jsonDecode(state.body)['cloud_projects'][0]);
              final people = await service.listProjectAccess(operation: ownerOperation, project: descriptor);
              final grant = people.grants.singleWhere((g) => g.recipient.userId == 'editor');
              await service.removeProjectAccess(operation: ownerOperation, project: descriptor,
                recipientId: 'editor', operationId: 'editor-sharing-remove', expectedGrantVersion: grant.version);
            } finally { ownerOperation.dispose(); }
            expect((await service.listSharedProjects(operation: operation)).projects, isEmpty);
          } else {
            await control('revoke-editor');
          }
          await expectLater(
            OwnerCloudPublication(service).publish(
              auth: auth,
              directory: dir,
              cloudProjectId: 'cp-1',
              editor: accepted.cacheRecord,
            ),
            throwsA(isA<CloudSharingException>()),
          );
          final retained = await store.readFor(dir, 'editor');
          expect(retained.currentRole, 'none');
          expect(retained.localProjectId, originalId);
          expect(retained.verified.revision, 8);
          return;
        }
        final policy = DawProjectAccessPolicy.shared(
          record.context(auth),
          auth,
        );
        addTearDown(policy.dispose);
        await policy.validateProject(dir);
        expect(policy.canEdit, true);
        expect(policy.canReadHistory, false);
        json['tempoBpm'] = 126;
        await ProjectManager.writeProjectJson(
          dir,
          json,
          requireWrite: policy.requireSourceWrite,
        );
        final opening = SharedCloudProjectOpen(service);
        var result = await opening.openCached(
          auth: auth,
          directory: dir,
          operation: operation,
          maxProjects: 1,
          chooseDraft: () async => SharedDraftChoice.keepDevice,
        );
        expect(result.record.verified.revision, 6);
        expect((await ProjectManager.readProjectJson(dir))['tempoBpm'], 126);
        await control('disable');
        result = await opening.openCached(
          auth: auth,
          directory: dir,
          operation: operation,
          maxProjects: 1,
        );
        expect(result.record.isEditor, true);
        expect(result.warning, isNotNull);
        await control('restore-backend');
        await control('enable');
        await opening.openCached(
          auth: auth,
          directory: dir,
          operation: operation,
          maxProjects: 1,
          chooseDraft: () async => SharedDraftChoice.takeCloud,
        );
        record = await store.readFor(dir, 'editor');
        expect(record.verified.revision, 7);
        expect(record.isEditor, true);
        expect((await ProjectManager.listProjects()).single.dir.path, dir.path);
        expect(
          await Directory('${dir.parent.path}/.draft_recovery_v1').exists(),
          true,
        );
        await control('downgrade-editor');
        result = await opening.openCached(
          auth: auth,
          directory: dir,
          operation: operation,
          maxProjects: 1,
        );
        expect(result.record.currentRole, 'viewer');
        expect(result.record.verified.revision, 7);
        await control('disable');
        result = await opening.openCached(
          auth: auth,
          directory: dir,
          operation: operation,
          maxProjects: 1,
        );
        expect(result.record.isEditor, false);
        await control('enable');
        await control('revoke-editor');
        final before = transport.contentRequests;
        await expectLater(
          service.resolveInvitation(
            operation: operation,
            groupId: 'cp-1',
            projectId: 'cp-1',
          ),
          throwsA(isA<CloudSharingException>()),
        );
        result = await opening.openCached(
          auth: auth,
          directory: dir,
          operation: operation,
          maxProjects: 1,
        );
        expect(result.record.currentRole, 'none');
        expect(transport.contentRequests, before);
        final state = await client.get(
          Uri.parse('${info['backend']}/control/state'),
        );
        expect(jsonDecode(state.body)['counts']['app_upload_requests'], 0);
        expect(
          (await ProjectManager.readProjectJson(dir))['cloudDocumentRevision'],
          7,
        );
        expect(await Directory('${root.path}/tmp').list().toList(), isEmpty);
      },
      skip: Platform.environment['CLOUD_UPLOAD_DYNAMODB_ENDPOINT'] == null,
      timeout: const Timeout(Duration(seconds: 90)),
    );
  }
}
