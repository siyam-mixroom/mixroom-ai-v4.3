import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:juce_audio_engine/juce_audio_engine.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/cloud_project_cache.dart';
import 'package:mixroom/helpers/owner_cloud_publication.dart';
import 'package:mixroom/helpers/project_comments_publication_handoff.dart';
import 'package:mixroom/helpers/project_comments_cloud_portability.dart';
import 'package:mixroom/helpers/project_version_store.dart';
import 'package:mixroom/helpers/shared_cloud_frozen_creation.dart';
import 'package:mixroom/models/cloud_owner_upload.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/platform_capabilities.dart';
import 'package:mixroom/helpers/project_comments_service.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/helpers/daw_project_copy.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';
import 'package:mixroom/helpers/shared_cloud_cache_store.dart';
import 'package:mixroom/models/auth_user_profile.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:mixroom/screens/audio_editor.dart';
import 'package:mixroom/screens/audio_timeline_pro.dart';
import 'package:mixroom/widgets/audio_startup_recovery_card.dart';
import 'package:mixroom/widgets/editor_popup_ui.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/support/cloud_bundle_fixture.dart';
import '../test/support/cloud_download_fixture.dart'
    show downloadUser, downloadManifest;
import '../test/support/control_finders.dart';
import 'test_harness.dart';

class _ReadAuth extends IntegrationTestAuthService {
  String account = 'recipient';
  @override
  AuthUserProfile? get signedInUser => downloadUser(account);
  @override
  AuthUserProfile? get currentUser => signedInUser;
  @override
  Future<http.Response> authorizedRequest(
    Future<http.Response> Function(String) send, {
    bool expireSessionOnAuthFailure = false,
  }) => send(
    account == 'owner'
        ? 'isolated-comment-create-owner'
        : 'isolated-comment-create',
  );
  @override
  Future<List<String>> getRequestTokenCandidates({
    bool forceRefresh = false,
  }) async => [
    account == 'owner'
        ? 'isolated-comment-create-owner'
        : 'isolated-comment-create',
  ];
  void switchAccount([String next = 'another']) {
    account = next;
    notifyListeners();
  }
}

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getTemporaryPath() async => '$root/tmp';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$root/documents';
  @override
  Future<String?> getApplicationSupportPath() async => '$root/support';
  @override
  Future<String?> getDownloadsPath() async => '$root/downloads';
}

/// Keep production HTTPS/origin checks intact and map only synthetic test hosts
/// to the loopback real-handler fixture. Audio/project bytes traverse real PUT.
class _PublicationTransport extends http.BaseClient {
  _PublicationTransport(this.endpoint);
  final Uri endpoint;
  final _client = http.Client();
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!{
      'publication-api.test',
      'publication-objects.test',
    }.contains(request.url.host)) {
      throw StateError('Unexpected publication test host.');
    }
    final mapped =
        http.AbortableRequest(
            request.method,
            endpoint.replace(path: request.url.path, query: request.url.query),
            abortTrigger: request is http.Abortable
                ? request.abortTrigger
                : null,
          )
          ..followRedirects = false
          ..headers.addAll(request.headers);
    mapped.bodyBytes = await request.finalize().toBytes();
    return _client.send(mapped);
  }

  @override
  void close() => _client.close();
}

class _LocalOnly extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.findProxy = (uri) {
      if (uri.host == '127.0.0.1') return 'DIRECT';
      throw const SocketException('Isolated cloud-comment acceptance');
    };
    return client;
  }
}

void main() {
  const publicationOnly = bool.fromEnvironment('PRO11_PUBLICATION_ONLY');
  const frozenOnly = bool.fromEnvironment('PRO11_FROZEN_ONLY');
  const moderationOnly = bool.fromEnvironment('PRO11_MODERATION_ONLY');
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.onlyPumps;
  testWidgets(
    moderationOnly
        ? 'owner moderation preserves attribution, retries and private drafts'
        : frozenOnly
        ? 'same-family Frozen comments preserve canonical history and offline work'
        : publicationOnly
        ? 'first publication hands off comments and recovers offline bootstrap'
        : 'shared Viewer posts through real handlers, recovers lost receipts and offline reopening',
    (tester) async {
      final root = await Directory.systemTemp.createTemp(
        'pro11_cloud_post_native_',
      );
      final oldPaths = PathProviderPlatform.instance,
          oldHttp = HttpOverrides.current;
      PathProviderPlatform.instance = _Paths(root.path);
      HttpOverrides.global = _LocalOnly();
      SharedPreferences.setMockInitialValues({
        'mixroom.daw_onboarding.seen.v1.recipient': true,
        'mixroom.daw_onboarding.seen.v1.owner': true,
      });
      for (final name in [
        'tmp',
        'documents',
        'support',
        'downloads',
        'projects',
      ]) {
        await Directory('${root.path}/$name').create(recursive: true);
      }
      final library = Directory('${root.path}/projects');
      ProjectManager.setRootDirectoryForTesting(library);
      PlatformCapabilities.debugResetForCurrentPlatform();
      await LiquidGlassWidgets.initialize();
      final source = await ProjectManager.createNewProjectDir(
        name: 'Cloud comment posting',
      );
      await File('${source.path}/audio/drums.wav').writeAsBytes(
        cloudToneWav(duration: const Duration(seconds: 8), amplitude: .01),
      );
      final json = await ProjectManager.readProjectJson(source);
      json.addAll({
        'cloudAccountId': 'recipient',
        'cloudGroupId': 'cp-1',
        'cloudProjectId': 'cp-1',
        'cloudMemberKind': 'original',
        'cloudDocumentRevision': 5,
      });
      json['tracks'] = [
        {
          'clipId': 'drums-1',
          'fileName': 'drums.wav',
          'clipType': 'audio',
          'rowIndex': 0,
          'label': 'Drums',
          'offset': 0.0,
          'trimStartMs': 0,
          'trimEndMs': 8000,
        },
      ];
      await ProjectManager.writeProjectJson(source, json);
      final parent = SharedCloudCachePaths.accountRoot(library, 'recipient');
      await parent.create(recursive: true);
      final directory = await source.rename('${parent.path}/shared-review');
      final cacheStore = SharedCloudCacheStore(library);
      final record = SharedCloudCacheRecord.incoming(
        VerifiedCloudDownload(
          accountId: 'recipient',
          groupId: 'cp-1',
          projectId: 'cp-1',
          ownerId: 'owner',
          role: 'viewer',
          revision: 5,
          sizeBytes: 1,
          contentMd5: base64Encode(List<int>.filled(16, 0)),
          etag: 'isolated-test',
        ),
        directory,
        json,
        'Owner',
      );
      await cacheStore.prepare(record);
      await cacheStore.complete(record);
      final musicBefore = await File('${directory.path}/project.json')
          .readAsBytes();
      await File('${directory.path}/comments.json')
          .writeAsString('untrusted downloaded sidecar');
      final auth = _ReadAuth();
      final access = DawProjectAccessContext.fromAuthorization(
        auth: auth,
        ownerDisplayName: 'Owner',
        cacheDirectory: directory,
        localProjectId: json['projectId'] as String,
        authorization: {
          'owner_user_id': 'owner',
          'project_id': 'cp-1',
          'group_id': 'cp-1',
          'member_kind': 'original',
          'role': 'viewer',
          'revision': 5,
        },
      );

      const endpoint = String.fromEnvironment('PRO11_CLOUD_POST_URL');
      expect(endpoint, startsWith('http://127.0.0.1:'));
      final controlClient = http.Client();
      Future<Map<String, dynamic>> control([String? mode]) async {
        final uri = Uri.parse('$endpoint/control');
        final response = mode == null
            ? await controlClient.get(uri).timeout(const Duration(seconds: 20))
            : await controlClient
                  .post(uri, body: jsonEncode({'mode': mode}))
                  .timeout(const Duration(seconds: 20));
        expect(response.statusCode, 200);
        return jsonDecode(response.body) as Map<String, dynamic>;
      }

      final commentsService = ProjectCommentsService(
        baseUrl: endpoint,
        allowLoopbackForTesting: true,
      );
      final musicService = CloudProjectService(
        httpClient: _PublicationTransport(Uri.parse(endpoint)),
        sharingApiBaseUrl: 'https://publication-api.test',
        uploadStorageOrigins: 'https://publication-objects.test',
        ownerUploadsEnabled: true,
        accessRefreshEnabled: false,
        sharingEnabled: false,
      );
      final captureKey = GlobalKey();
      AudioCanvasTimeline timeline() =>
          tester.widget<AudioCanvasTimeline>(find.byType(AudioCanvasTimeline));
      Future<void> waitFor(bool Function() ready, String reason) async {
        for (var i = 0; i < 300; i++) {
          if (ready()) return;
          await tester.pump(const Duration(milliseconds: 50));
        }
        fail(reason);
      }

      Future<void> tap(Finder finder) async {
        await waitFor(
          () => finder.hitTestable().evaluate().isNotEmpty,
          'Control unavailable: $finder',
        );
        await tester.tap(finder);
        await tester.pump(const Duration(milliseconds: 100));
      }

      Future<void> open({bool recovering = false, Directory? detached}) async {
        // ignore: avoid_print
        print(
          '[CommentsNativeOpen] begin detached=${detached != null} recovering=$recovering',
        );
        await tester.pumpWidget(
          RepaintBoundary(
            key: captureKey,
            child: buildIntegrationTestApp(
              authServiceOverride: auth,
              home: AudioEditorScreen(
                mode: 'Pro',
                projectDir: detached ?? directory,
                projectAccess: detached == null ? access : null,
                requiresSharedAccess: detached == null,
                cloudProjectService: musicService,
                projectCommentsService: commentsService,
              ),
            ),
          ),
        );
        await waitFor(
          () =>
              find.byType(AudioCanvasTimeline).evaluate().isNotEmpty &&
              timeline().comments?.ready == true &&
              !timeline().comments!.cloudFetching,
          'Comments did not finish opening',
        );
        await waitFor(
          () => find.byType(CircularProgressIndicator).evaluate().isEmpty,
          'Editor audio startup did not finish',
        );
        // ignore: avoid_print
        print('[CommentsNativeOpen] commentsReady=true startupReady=true');
        expect(find.byType(AudioStartupRecoveryCard), findsNothing);
        if (!recovering) {
          await waitFor(
            () => timeline().comments!.canPost,
            'Comments did not become writable after opening/handoff',
          );
        }
        expect(timeline().comments!.canPost, !recovering);
        expect(timeline().comments!.canReply, !recovering);
        expect(
          (await JuceAudioEngine.getEngineDiagnostics()).clipCount,
          greaterThan(0),
        );
        // ignore: avoid_print
        print('[CommentsNativeOpen] nativeClipsLoaded=true');
        if (!timeline().comments!.enabled) {
          await tap(controlWithLabel('Project Settings'));
          if (PlatformCapabilities.current.isDesktop) {
            await tap(find.byKey(const ValueKey('project_settings_sharing')));
          }
          await tap(find.byKey(const Key('project_comments_toggle')));
          await tap(controlWithLabel('Project Settings'));
        }
        await tap(controlWithLabel('Timeline tool'));
        await tap(find.byKey(const ValueKey('timeline_tool_menu_comment')));
        if (detached == null) {
          expect(timeline().controller!.topControlsState.toolLabel, 'Comment');
        }
        // ignore: avoid_print
        print('[CommentsNativeOpen] complete');
      }

      Future<void> close() async {
        // ignore: avoid_print
        print('[CommentsNativeClose] begin');
        if (find.byType(AudioCanvasTimeline).evaluate().isNotEmpty) {
          await timeline().comments?.flushDrafts();
        }
        // ignore: avoid_print
        print('[CommentsNativeClose] draftsFlushed');
        await tester.pumpWidget(const SizedBox.shrink());
        // ignore: avoid_print
        print('[CommentsNativeClose] widgetDisposed');
        await tester.pump(const Duration(milliseconds: 300));
        // ignore: avoid_print
        print('[CommentsNativeClose] complete');
      }

      Future<void> post(String text, {bool clip = true}) async {
        timeline().onCommentPlacement!(
          clip ? 1500000 : 4000000,
          clip ? 0 : null,
          0,
        );
        await tester.pump();
        final editable = find.descendant(
          of: find.byKey(const Key('project_comment_input')),
          matching: find.byType(EditableText),
        );
        tester
            .state<EditableTextState>(editable)
            .userUpdateTextEditingValue(
              TextEditingValue(
                text: text,
                selection: TextSelection.collapsed(offset: text.length),
              ),
              SelectionChangedCause.keyboard,
            );
        await tester.pump();
        await tap(find.byTooltip('Post comment'));
        await waitFor(
          () => !timeline().comments!.posting,
          'Local operation did not commit',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
      }

      Future<void> enterReply(String id, String text) async {
        timeline().comments!.openThread(id);
        await tester.pump(const Duration(milliseconds: 100));
        final editable = find.descendant(
          of: find.byKey(const Key('project_comment_reply')),
          matching: find.byType(EditableText),
        );
        tester
            .state<EditableTextState>(editable)
            .userUpdateTextEditingValue(
              TextEditingValue(
                text: text,
                selection: TextSelection.collapsed(offset: text.length),
              ),
              SelectionChangedCause.keyboard,
            );
        await tester.pump();
      }

      Future<void> replyTo(String id, String text) async {
        await enterReply(id, text);
        await tap(find.byTooltip('Post reply'));
        await waitFor(
          () => !timeline().comments!.posting,
          'Reply did not commit locally',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
      }

      Future<void> capture(String name) async {
        const output = String.fromEnvironment('PRO11_VISUAL_EVIDENCE');
        if (output.isEmpty) return;
        await tester.pump();
        final boundary =
            captureKey.currentContext!.findRenderObject()
                as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        await Directory(output).create(recursive: true);
        await File('$output/$name.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
      }

      Future<void> frozenJourney({
        required Directory sourceDirectory,
        required CloudProjectAccessItem sourceCloud,
        required String originalThread,
        required String mainDraft,
        required String replyDraft,
      }) async {
        final canonical = timeline().comments!.cloudReader!
            .canonicalDirectoryFor(timeline().comments!.cloudReader!.binding!);
        final familyDiscussion = timeline().comments!.document;
        final familyJournalBefore = await File(
          '${canonical.path}/comments.json',
        ).readAsBytes();
        final familyStats = await control();
        final familyService = CloudProjectService(
          httpClient: _PublicationTransport(Uri.parse(endpoint)),
          sharingApiBaseUrl: 'https://publication-api.test',
          uploadStorageOrigins: 'https://publication-objects.test',
          downloadGatewayUrl: 'https://publication-api.test',
          ownerUploadsEnabled: true,
          authenticatedDownloadsEnabled: true,
          sharingEnabled: true,
          invitationLinksEnabled: true,
        );
        final familyOperation = CloudDownloadOperation(auth);
        final familyPolicy = DawProjectAccessPolicy.local();
        late Directory frozen;
        try {
          // Activate this personal project's group through the real invitation
          // endpoint before using the shared-member creation entrypoint.
          await familyService.inviteProjectUser(
            operation: familyOperation,
            project: sourceCloud,
            operationId: 'native-frozen-invite',
            recipient: 'recipient',
            role: 'viewer',
          );
          frozen = await createSharedFrozenMix(
            auth: auth,
            service: familyService,
            sourceProject: sourceCloud,
            sourceDirectory: sourceDirectory,
            access: familyPolicy,
            maxProjects: 30,
            operation: familyOperation,
          );
        } finally {
          familyPolicy.dispose();
          familyOperation.dispose();
          familyService.close();
        }
        final frozenJson = await ProjectManager.readProjectJson(frozen);
        final frozenMember = frozenJson['cloudProjectId'];
        final afterFrozen = await control();
        expect(afterFrozen['gets'], familyStats['gets']);
        expect(afterFrozen['posts'], familyStats['posts']);
        expect(afterFrozen['receipts'], familyStats['receipts']);
        expect(
          afterFrozen['publications'],
          (familyStats['publications'] as int) + 1,
        );
        expect(
          await File('${canonical.path}/comments.json').readAsBytes(),
          familyJournalBefore,
        );
        final frozenBundle =
            (afterFrozen['publication_bundles'] as List).last as Map;
        expect(
          (frozenBundle['project_comments'] as Map)['documentId'],
          familyDiscussion.documentId,
        );
        expect(
          (frozenBundle['project_comments']['threads'] as List)
              .map((t) => t['id'])
              .toSet(),
          familyDiscussion.threads.map((t) => t.id).toSet(),
        );
        await close();
        await open(detached: frozen);
        expect(
          timeline().comments!.cloudReader!.binding!.canonicalProjectId,
          sourceCloud.projectId,
        );
        expect(
          timeline().comments!.cloudReader!.target.projectId,
          frozenMember,
        );
        expect(
          timeline().comments!.document.documentId,
          familyDiscussion.documentId,
        );
        expect(
          timeline().comments!.threads.map((t) => t.id).toSet(),
          familyDiscussion.threads.map((t) => t.id).toSet(),
        );
        expect(
          timeline().comments!.threads.every(
            (t) => !timeline().comments!.canLocateThread(t),
          ),
          true,
        );
        expect(timeline().comments!.composer.text, isEmpty);
        expect(timeline().comments!.replyComposer.text, isEmpty);
        await JuceAudioEngine.setTransportSeconds(0);
        expect(await JuceAudioEngine.play(), true);
        await tester.pump(const Duration(milliseconds: 500));
        expect(await JuceAudioEngine.getTransportSeconds(), greaterThan(.05));
        await JuceAudioEngine.pause();
        await capture('native-frozen-family-discussion');
        await control('offline');
        await post('Frozen 멤버에만 고정되는 의견', clip: false);
        final frozenThread = timeline().comments!.selectedThreadId!;
        await waitFor(
          () => timeline().comments!.syncStatusFor(frozenThread) == 'Pending',
          'Frozen work was not retained',
        );
        expect(timeline().comments!.selectedThread!.memberRef, frozenMember);
        await close();
        await open(detached: sourceDirectory);
        timeline().comments!.openThread(originalThread);
        expect(
          timeline().comments!.threads.any((t) => t.id == frozenThread),
          false,
        );
        expect(timeline().comments!.composer.text, mainDraft);
        expect(timeline().comments!.replyComposer.text, replyDraft);
        expect((await control())['receipts'], familyStats['receipts']);
        await close();
        await open(detached: frozen);
        timeline().comments!.openThread(frozenThread);
        expect(timeline().comments!.selectedThread!.memberRef, frozenMember);
        expect(
          timeline().comments!.canLocateThread(
            timeline().comments!.selectedThread!,
          ),
          true,
        );
        await control('normal');
        await timeline().comments!.retryCloudComments();
        await waitFor(
          () => timeline().comments!.syncStatusFor(frozenThread) == 'Synced',
          'Frozen retry failed',
        );
        expect(
          (await control())['receipts'],
          (familyStats['receipts'] as int) + 1,
        );
        await timeline().comments!.retryCloudComments();
        expect(
          (await control())['receipts'],
          (familyStats['receipts'] as int) + 1,
        );
        await capture('native-frozen-offline-retry');
        await close();
        await open(detached: sourceDirectory);
        expect(
          timeline().comments!.threads,
          hasLength(familyDiscussion.threads.length + 1),
        );
        final fromFrozen = timeline().comments!.threads.singleWhere(
          (t) => t.id == frozenThread,
        );
        expect(timeline().comments!.canLocateThread(fromFrozen), false);
        // ignore: avoid_print
        print(
          '[ProjectCommentsFrozenAcceptance] productionCreation=true realPublication=true '
          'verifiedDownload=true canonicalDiscussionReused=true noReseeding=true sourceContextPreserved=true '
          'memberPinsIsolated=true privateDraftsIsolated=true offlineMemberSwitch=true retryExactlyOnce=true playback=true',
        );
      }

      Future<void> existingJourneys() async {
        await open();
        await control('lost_ack');
        await post('드럼을 더 강하게 해 주세요 🎵');
        await waitFor(
          () => timeline().comments!.threads.length == 1,
          'Pending root is missing',
        );
        expect(timeline().comments!.canRetryCloud, true);
        await capture('native-pending');
        await close();
        await open();
        await waitFor(
          () => !timeline().comments!.canRetryCloud,
          'Receipt was not recovered',
        );
        var stats = await control();
        expect(stats['threads'], 1);
        expect(stats['receipts'], 1);
        expect((stats['operation_ids'] as List).toSet(), hasLength(1));
        expect(
          (stats['operation_ids'] as List).length,
          greaterThanOrEqualTo(2),
        );
        final firstId = timeline().comments!.threads.single.id;
        await control('lost_ack');
        await replyTo(firstId, '온라인 답글 with a lost receipt');
        expect(timeline().comments!.threads.single.messages, hasLength(2));
        await capture('native-reply-pending');
        await close();
        await open();
        await waitFor(
          () => !timeline().comments!.canRetryCloud,
          'Reply receipt was not recovered',
        );
        expect(timeline().comments!.threads.single.messages, hasLength(2));
        timeline().comments!.openThread(firstId);
        await tester.pump();
        await capture('native-reply-synced');
        stats = await control();
        expect(stats['threads'], 1);
        expect(stats['receipts'], 2);
        expect(stats['messages'], 2);
        await tap(find.byTooltip('All Comments'));
        await tester.pump(const Duration(milliseconds: 200));
        await capture('native-synced');
        timeline().comments!.closeSurface();
        await tester.pump();
        await control('offline');
        await post('Offline timeline note', clip: false);
        expect(timeline().comments!.threads, hasLength(2));
        final secondId = timeline().comments!.selectedThreadId!;
        await replyTo(secondId, 'Reply queued behind the offline root');
        expect(timeline().comments!.selectedThread!.messages, hasLength(2));
        await enterReply(
          firstId,
          'Unsent reply draft survives offline reopening',
        );
        await close();
        await open();
        timeline().comments!.openThread(firstId);
        expect(
          timeline().comments!.replyComposer.text,
          'Unsent reply draft survives offline reopening',
        );
        timeline().comments!.replyComposer.clear();

        expect(timeline().comments!.threads, hasLength(2));
        expect(timeline().comments!.canRetryCloud, true);
        await tap(find.byTooltip('All Comments'));
        await tester.pump();
        await capture('native-offline');
        await control('normal');
        // Existing app-resume boundary retries outgoing work without a GET.
        stats = await control();
        final gets = stats['gets'];
        timeline().comments!.resumeCloudComments();
        await waitFor(
          () => !timeline().comments!.canRetryCloud,
          'Offline operation did not sync',
        );
        stats = await control();
        expect(stats['gets'], gets);
        expect(stats['threads'], 2);
        expect(stats['receipts'], 4);
        expect(stats['messages'], 4);
        expect(
          timeline().comments!.threads
              .firstWhere((t) => t.id == secondId)
              .messages,
          hasLength(2),
        );
        expect(stats['sources_unchanged'], true);
        expect(timeline().comments!.cloudReader!.canResolve, true);
        expect(find.byTooltip('Comment actions'), findsWidgets);
        expect(
          await File('${directory.path}/project.json').readAsBytes(),
          musicBefore,
        );
        expect(
          await File('${directory.path}/comments.json').readAsString(),
          'untrusted downloaded sidecar',
        );

        // Exercise both recovery fixes through the actual native help dialog.
        // The derived read snapshot is older than this device's timeline post.
        final current = timeline().comments!;
        final ownId = current.threads.last.id;
        final reader = current.cloudReader!;
        final readFile = File(
          '${reader.directoryFor(reader.binding!).path}/comments.json',
        );
        final journalFile = File(
          '${reader.canonicalDirectoryFor(reader.binding!).path}/comments.json',
        );
        await close();
        await readFile.writeAsString('{damaged');
        await open(recovering: true);
        expect(timeline().comments!.threads.any((t) => t.id == ownId), true);
        await tap(find.byTooltip('Comments need attention'));
        await tap(find.text('Restore comments'));
        await waitFor(
          () => !timeline().comments!.needsRecovery,
          'Read-cache recovery did not finish',
        );
        expect(timeline().comments!.threads.any((t) => t.id == ownId), true);
        await tap(find.byTooltip('All Comments'));
        await capture('native-recovered-read');
        timeline().comments!.closeSurface();
        await tester.pump();

        await control('offline');
        await post(
          'Resume this saved post after journal recovery',
          clip: false,
        );
        var failureSaved = false;
        for (var i = 0; i < 300; i++) {
          final saved = jsonDecode(await journalFile.readAsString()) as Map;
          final pending = saved['_device']['pendingOperations'] as List;
          if (pending.isNotEmpty && pending.single['nextAttemptAt'] != null) {
            failureSaved = true;
            break;
          }
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(
          failureSaved,
          true,
          reason: 'Offline retry was not durably saved',
        );
        await close();
        await File('${journalFile.path}.recovery')
            .writeAsString(await journalFile.readAsString());
        await journalFile.writeAsString('{damaged');
        await control('normal');
        await open(recovering: true);
        final getsBeforeRecovery = (await control())['gets'];
        await tap(find.byTooltip('Comments need attention'));
        await tap(find.text('Restore comments'));
        await waitFor(
          () =>
              !timeline().comments!.needsRecovery &&
              !timeline().comments!.canRetryCloud,
          'Recovered journal did not resume delivery',
        );
        stats = await control();
        expect(stats['gets'], getsBeforeRecovery);
        expect(stats['threads'], 3);
        expect(stats['receipts'], 5);
        expect(stats['messages'], 5);
        expect((stats['operation_ids'] as List).toSet(), hasLength(5));
        await tap(find.byTooltip('All Comments'));
        await capture('native-recovered-journal');
        await close();
        await open();
        expect(timeline().comments!.threads, hasLength(3));
        expect(
          timeline().comments!.threads
              .firstWhere((t) => t.id == firstId)
              .messages,
          hasLength(2),
        );
        expect(
          timeline().comments!.threads
              .firstWhere((t) => t.id == secondId)
              .messages,
          hasLength(2),
        );
        expect(timeline().comments!.canRetryCloud, false);
        expect((await control())['sources_unchanged'], true);
        expect(
          await File('${directory.path}/project.json').readAsBytes(),
          musicBefore,
        );
        expect(
          await File('${directory.path}/comments.json').readAsString(),
          'untrusted downloaded sidecar',
        );
        // Shared Viewers can resolve/reopen without a music save or source write.
        // A lost receipt and an offline reopen exercise the same durable queue.
        timeline().comments!.openThread(firstId);
        await tester.pump();
        await control('lost_ack');
        await tap(find.byTooltip('Resolve comment'));
        await waitFor(
          () => !timeline().comments!.posting,
          'Resolve did not save locally',
        );
        expect(
          timeline().comments!.selectedThread!.status,
          ProjectCommentStatus.resolved,
        );
        await capture('native-resolve-pending');
        await close();
        await open();
        await waitFor(
          () => !timeline().comments!.canRetryCloud,
          'Resolve receipt was not recovered',
        );
        timeline().comments!.openThread(firstId);
        await tester.pump();
        expect(timeline().comments!.selectedThread!.version, 2);
        expect(timeline().comments!.selectedThread!.messages, hasLength(2));
        await capture('native-resolved');
        await control('offline');
        await tap(find.byTooltip('Reopen comment'));
        await waitFor(
          () => !timeline().comments!.posting,
          'Reopen did not save locally',
        );
        expect(
          timeline().comments!.selectedThread!.status,
          ProjectCommentStatus.open,
        );
        expect(
          timeline().comments!.canResolveThread(
            timeline().comments!.selectedThread!,
          ),
          false,
        );
        await close();
        await open();
        timeline().comments!.openThread(firstId);
        expect(
          timeline().comments!.selectedThread!.status,
          ProjectCommentStatus.open,
        );
        expect(timeline().comments!.canRetryCloud, true);
        await capture('native-reopen-offline');
        await control('normal');
        final getsBeforeStatusRetry = (await control())['gets'];
        timeline().comments!.resumeCloudComments();
        await waitFor(
          () => !timeline().comments!.canRetryCloud,
          'Offline reopen did not sync',
        );
        expect(timeline().comments!.selectedThread!.version, 3);
        stats = await control();
        expect(stats['gets'], getsBeforeStatusRetry);
        expect(stats['receipts'], 7);
        expect((stats['operation_ids'] as List).toSet(), hasLength(7));
        expect(stats['sources_unchanged'], true);
        expect(
          await File('${directory.path}/project.json').readAsBytes(),
          musicBefore,
        );
        await capture('native-reopened');
        // ignore: avoid_print
        print(
          '[ProjectCommentsResolutionAcceptance] sharedViewer=true version=3 receipts=7 incomingReadsDuringRetry=0 musicUnchanged=true',
        );
        // Freeze the readable discussion without a network request, export it,
        // and make an independent copy through the existing shared-Viewer path.
        final discussion = timeline().comments!;
        final snapshot = await discussion.portableSnapshot();
        final portableGets = (await control())['gets'],
            portablePosts = (await control())['posts'];
        final journal = File(
          '${discussion.cloudReader!.canonicalDirectoryFor(discussion.cloudReader!.binding!).path}/comments.json',
        );
        final journalBefore = await journal.readAsBytes();
        final bundle = await ProjectBundle.exportMixroomBundle(
          projectDir: directory,
          audioMode: BundleAudioMode.preserveAsIs,
          independent: true,
          commentsSnapshot: snapshot,
          outputDirectory: Directory('${root.path}/tmp'),
        );
        final imported = await ProjectBundleImport.importMixroomBundle(
          bundleFile: File(bundle),
          audioStrategy: ImportAudioStrategy.keepAsBundled,
        );
        final copyPolicy = DawProjectAccessPolicy.shared(access, auth);
        await copyPolicy.validateProject(directory);
        late Directory independentCopy;
        try {
          independentCopy = await saveIndependentDawProjectCopy(
            source: directory,
            access: copyPolicy,
            maxProjects: 100,
            useCompatibleAudio: false,
            commentsSnapshot: snapshot,
          );
        } finally {
          copyPolicy.dispose();
        }
        for (final copy in [imported, independentCopy]) {
          final portable = (await const ProjectCommentsStore().load(copy))
              .state!;
          expect(
            portable.document.documentId,
            isNot(discussion.document.documentId),
          );
          expect(portable.document.threads, hasLength(3));
          expect(
            portable.document.threads.expand((t) => t.messages),
            hasLength(5),
          );
          expect(
            portable.document.threads
                .expand((t) => t.messages)
                .every(
                  (m) => m.provenance == ProjectCommentProvenance.imported,
                ),
            true,
          );
          expect(portable.device, {'localHistorySource': true});
          final json = await ProjectManager.readProjectJson(copy);
          expect(json.keys.any((key) => key.startsWith('cloud')), false);
          expect(
            await File('${copy.path}/audio/drums.wav').readAsBytes(),
            await File('${directory.path}/audio/drums.wav').readAsBytes(),
          );
        }
        expect(await journal.readAsBytes(), journalBefore);
        expect((await control())['gets'], portableGets);
        expect((await control())['posts'], portablePosts);
        expect(
          await File('${directory.path}/project.json').readAsBytes(),
          musicBefore,
        );
        expect(
          await File('${directory.path}/comments.json').readAsString(),
          'untrusted downloaded sidecar',
        );
        await close();
        await open(detached: imported);
        expect(timeline().comments!.isCloud, false);
        final importedThread = timeline().comments!.threads.first;
        timeline().comments!.openThread(importedThread.id);
        await tester.pump();
        await capture('native-cloud-bundle-imported');
        expect(
          (await JuceAudioEngine.getEngineDiagnostics()).clipCount,
          greaterThan(0),
        );
        await close();
        await open(detached: independentCopy);
        expect(timeline().comments!.isCloud, false);
        timeline().comments!.openThread(timeline().comments!.threads.first.id);
        await tester.pump();
        await capture('native-cloud-independent-copy');
        expect((await control())['gets'], portableGets);
        expect((await control())['posts'], portablePosts);
        await close();
        await open();
        timeline().comments!.openThread(firstId);
        await tester.pump();
        // ignore: avoid_print
        print(
          '[ProjectCommentsPortableAcceptance] sharedViewer=true exportImport=true independentCopy=true threads=3 messages=5 noPrivateState=true noNetworkDuringMaterialization=true sourceUnchanged=true audioLoaded=true',
        );
        // Own-message mutations go through actual dialogs and the same durable queue.
        final rootMessageId =
            timeline().comments!.selectedThread!.messages.first.id;
        Future<void> editSelected(
          String text, {
          bool delete = false,
          int index = 0,
        }) async {
          await tap(find.byTooltip('Comment actions').at(index));
          await tap(find.text(delete ? 'Delete' : 'Edit').last);
          if (!delete) {
            final field = find.descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(EditableText),
            );
            // EditorGlassAlertDialog uses a custom surface rather than AlertDialog.
            final editable = field.evaluate().isNotEmpty
                ? field
                : find.byType(EditableText).last;
            tester
                .state<EditableTextState>(editable)
                .userUpdateTextEditingValue(
                  TextEditingValue(
                    text: text,
                    selection: TextSelection.collapsed(offset: text.length),
                  ),
                  SelectionChangedCause.keyboard,
                );
            await tester.pump();
          }
          await tap(find.text(delete ? 'Delete' : 'Save').last);
          await waitFor(
            () => !timeline().comments!.posting,
            'Message change did not persist',
          );
        }

        await control('lost_ack');
        await editSelected('수정된 드럼 comment 🎵');
        await capture('native-edit-pending');
        await close();
        await open();
        await waitFor(
          () => !timeline().comments!.canRetryCloud,
          'Edit receipt was not recovered',
        );
        timeline().comments!.openThread(firstId);
        await tester.pump();
        expect(timeline().comments!.selectedThread!.messages.first.version, 2);
        expect(
          timeline().comments!.selectedThread!.messages.first.originalText,
          '수정된 드럼 comment 🎵',
        );
        await capture('native-edited');
        await control('offline');
        await editSelected('Offline reply replacement', index: 1);
        await close();
        await open();
        timeline().comments!.openThread(firstId);
        await tester.pump();
        expect(
          timeline().comments!.selectedThread!.messages.last.originalText,
          'Offline reply replacement',
        );
        await capture('native-reply-edit-offline');
        await control('normal');
        final editGets = (await control())['gets'];
        timeline().comments!.resumeCloudComments();
        await waitFor(
          () => !timeline().comments!.canRetryCloud,
          'Offline reply edit did not sync',
        );
        expect((await control())['gets'], editGets);
        await editSelected('', delete: true);
        await waitFor(
          () => !timeline().comments!.canRetryCloud,
          'Root delete did not sync',
        );
        final remaining = timeline().comments!.selectedThread!;
        expect(remaining.messages.first.id, rootMessageId);
        expect(remaining.messages.first.isDeleted, true);
        expect(
          remaining.messages.last.originalText,
          'Offline reply replacement',
        );
        await capture('native-deleted-root-with-reply');
        // The desktop header exposes the same existing report flow in its menu.
        // The phone glyph and geometry are exercised by widget captures.
        await tap(find.byTooltip('Filter comments'));
        await tap(find.text('Report issue'));
        await tester.pump(const Duration(milliseconds: 500));
        await capture('native-comment-report');
        expect(find.text('Send Feedback'), findsOneWidget);
        await tester.ensureVisible(find.text('Cancel').last);
        await tester.pump(const Duration(milliseconds: 300));
        await tap(find.text('Cancel').last);
        timeline().comments!.openThread(firstId);
        await tester.pump();
        await control('lost_ack');
        await editSelected(
          '',
          delete: true,
        ); // only the surviving own reply has actions
        await close();
        await open();
        await waitFor(
          () => !timeline().comments!.canRetryCloud,
          'Final delete receipt was not recovered',
        );
        expect(timeline().comments!.threads.any((t) => t.id == firstId), false);
        stats = await control();
        expect(stats['receipts'], 11);
        expect(stats['sources_unchanged'], true);
        expect(
          await File('${directory.path}/project.json').readAsBytes(),
          musicBefore,
        );
        expect(
          await File('${directory.path}/comments.json').readAsString(),
          'untrusted downloaded sidecar',
        );
        await capture('native-deleted-thread-reopened');
        // ignore: avoid_print
        print(
          '[ProjectCommentsMessageChangeAcceptance] sharedViewer=true editRoot=true editReplyOffline=true deleteRootKeepsReply=true finalDelete=true receipts=11 reportOpened=true musicUnchanged=true',
        );
        await close();
        auth.switchAccount('owner');
        // Author local history in the actual editor, then bind the same working
        // project to its verified cloud member. No music publication is needed
        // to test comment ownership or the separate historical import contract.
        final ownerLocal = await ProjectManager.createNewProjectDir(
          name: 'Owner local history',
        );
        final localMusic = await ProjectManager.readProjectJson(ownerLocal);
        localMusic['tracks'] = json['tracks'];
        await ProjectManager.writeProjectJson(ownerLocal, localMusic);
        await File('${directory.path}/audio/drums.wav')
            .copy('${ownerLocal.path}/audio/drums.wav');
        await open(detached: ownerLocal);
        await post('로컬 프로젝트의 기존 의견 🎵');
        final historicalId = timeline().comments!.threads.single.id;
        await replyTo(historicalId, 'Historical reply before cloud binding');
        await close();
        final localHistoryBefore = await File(
          '${ownerLocal.path}/comments.json',
        ).readAsBytes();
        // The editor can migrate and autosave the legacy music schema. Bind
        // its current saved state instead of restoring the pre-open snapshot.
        final savedLocalMusic = await ProjectManager.readProjectJson(
          ownerLocal,
        );
        savedLocalMusic.addAll({
          'cloudAccountId': 'owner',
          'cloudProjectId': 'cp-1',
          'cloudGroupId': 'cp-1',
          'cloudMemberKind': 'original',
          'cloudDocumentRevision': 5,
        });
        await ProjectManager.writeProjectJson(ownerLocal, savedLocalMusic);
        final boundMusic = await File('${ownerLocal.path}/project.json')
            .readAsBytes();
        await control('lost_ack');
        await open(detached: ownerLocal);
        await waitFor(
          () => timeline().comments!.canRetryCloud,
          'Historical root was not queued',
        );
        for (var i = 0; i < 60 && (await control())['receipts'] != 12; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect((await control())['receipts'], 12);
        await capture('native-owner-history-pending');
        await close();
        await control('offline');
        await open(detached: ownerLocal);
        expect(
          timeline().comments!.threads.any((t) => t.id == historicalId),
          true,
        );
        await capture('native-owner-history-offline');
        await control('normal');
        final historyGets = (await control())['gets'];
        timeline().comments!.resumeCloudComments();
        await waitFor(
          () => !timeline().comments!.canRetryCloud,
          'Historical import did not resume',
        );
        final importedHistory = timeline().comments!.threads.firstWhere(
          (t) => t.id == historicalId,
        );
        expect(importedHistory.messages, hasLength(2));
        expect(
          importedHistory.messages.every(
            (m) => m.provenance == ProjectCommentProvenance.imported,
          ),
          true,
        );
        expect(importedHistory.messages.first.authorRef, 'account:owner');
        expect(
          importedHistory.messages.first.originalText,
          '로컬 프로젝트의 기존 의견 🎵',
        );
        expect(
          timeline().comments!.canEditMessage(
            importedHistory,
            importedHistory.messages.first,
          ),
          false,
        );
        expect(timeline().comments!.canLocateThread(importedHistory), true);
        stats = await control();
        expect(stats['receipts'], 13);
        expect(stats['gets'], historyGets);
        expect(stats['sources_unchanged'], true);
        expect(
          await File('${ownerLocal.path}/comments.json').readAsBytes(),
          localHistoryBefore,
        );
        expect(
          await File('${ownerLocal.path}/project.json').readAsBytes(),
          boundMusic,
        );
        await close();
        await open(detached: ownerLocal);
        timeline().comments!.openThread(historicalId);
        await tester.pump();
        expect(timeline().comments!.selectedThread!.messages, hasLength(2));
        expect((await control())['receipts'], 13);
        await capture('native-owner-history-reopened');
        // ignore: avoid_print
        print(
          '[ProjectCommentsHistoryAcceptance] ownerLocalToCloud=true offlineRestart=true lostReceipt=true rootsReplies=true historicalAttribution=true sourceUnchanged=true receipts=13',
        );
      }

      try {
        await binding.setSurfaceSize(const Size(1387, 969));
        await control('normal');
        if (publicationOnly || frozenOnly || moderationOnly) {
          auth.switchAccount('owner');
        } else {
          await existingJourneys();
        }
        var stats = await control();
        final receiptBase = publicationOnly || frozenOnly || moderationOnly
            ? 0
            : 13;
        await close();
        final published = await ProjectManager.createNewProjectDir(
          name: 'First publication handoff',
        );
        final unpublishedMusic = await ProjectManager.readProjectJson(
          published,
        );
        unpublishedMusic['tracks'] = json['tracks'];
        await ProjectManager.writeProjectJson(published, unpublishedMusic);
        await File('${directory.path}/audio/drums.wav')
            .copy('${published.path}/audio/drums.wav');
        await open(detached: published);
        await post('처음 업로드해도 의견을 유지해 주세요 🎵');
        final activeComments = timeline().comments!;
        final publicationThreadId = activeComments.threads.single.id;
        await replyTo(
          publicationThreadId,
          'Reply before the actual cloud publication',
        );
        activeComments.composer.text = 'Private main draft across publication';
        activeComments.replyComposer.text =
            'Private reply draft across publication';
        await activeComments.flushDrafts();
        final originalComments = await File('${published.path}/comments.json')
            .readAsBytes();
        final expectedBundleDiscussion = activeComments.document.toJson();
        final originalTool = timeline().controller!.topControlsState.toolLabel;
        await control('lost_publication_ack');
        final result = await OwnerCloudPublication(musicService).publish(
          auth: auth,
          directory: published,
          cloudProjectId: personalCloudProjectId(
            'owner',
            unpublishedMusic['projectId'] as String,
          ),
          createOriginal: true,
        );
        expect(result?.metadataRecovered, true);
        await ProjectCommentsPublicationHandoff.afterPublication(
          auth: auth,
          sessionGeneration: auth.sessionGeneration,
          directory: published,
          localProjectId: unpublishedMusic['projectId'] as String,
          publication: result!.receipt.project!,
        );
        await waitFor(
          () => activeComments.isCloud && !activeComments.canRetryCloud,
          'Actual publication did not hand off the open comment controller',
        );
        expect(identical(timeline().comments, activeComments), true);
        expect(activeComments.selectedThreadId, publicationThreadId);
        expect(activeComments.selectedThread!.messages, hasLength(2));
        expect(
          activeComments.composer.text,
          'Private main draft across publication',
        );
        expect(
          activeComments.replyComposer.text,
          'Private reply draft across publication',
        );
        expect(timeline().controller!.topControlsState.toolLabel, originalTool);
        expect(activeComments.enabled, true);
        expect(
          await File('${published.path}/comments.json').readAsBytes(),
          originalComments,
        );
        stats = await control();
        expect(stats['publications'], 1);
        expect(stats['uploads'], 1);
        expect(stats['receipts'], receiptBase + 2);
        expect(stats['sources_unchanged'], true);
        final firstBundle =
            (stats['publication_bundles'] as List).single as Map;
        expect(firstBundle['bundle_version'], 2);
        expect(firstBundle['has_root_sidecar'], false);
        expect(firstBundle['project_comments'], expectedBundleDiscussion);
        expect(
          (firstBundle['project_comments'] as Map).containsKey('_device'),
          false,
        );
        await capture('native-first-publication-handoff');

        if (moderationOnly) {
          final comments = timeline().comments!;
          comments.openThread(publicationThreadId);
          await tester.pump();
          final historicalRoot = comments.selectedThread!.messages.first;
          final historicalReply = comments.selectedThread!.messages.last;
          expect(historicalRoot.provenance, ProjectCommentProvenance.imported);
          expect(
            comments.canEditMessage(comments.selectedThread!, historicalRoot),
            false,
          );
          expect(
            comments.canEditMessage(
              comments.selectedThread!,
              historicalRoot,
              delete: true,
            ),
            true,
          );
          expect(comments.canDeleteThread(comments.selectedThread!), true);
          await tap(find.byTooltip('Comment actions').first);
          expect(find.text('Edit'), findsNothing);
          expect(find.text('Delete thread'), findsOneWidget);
          await tester.pump(const Duration(milliseconds: 350));
          await capture('native-moderation-menu');
          await tap(find.text('Delete'));
          expect(find.text('Delete comment?'), findsOneWidget);
          expect(
            find.text('Replies will remain in the discussion.'),
            findsOneWidget,
          );
          await tester.pump(const Duration(milliseconds: 350));
          await capture('native-delete-single-comment');
          await control('lost_ack');
          await tap(
            find.descendant(
              of: find.byType(EditorGlassAlertDialog),
              matching: find.text('Delete'),
            ),
          );
          await waitFor(
            () =>
                !comments.posting &&
                comments.syncStatusFor(publicationThreadId) == 'Pending',
            'Moderated deletion was not retained',
          );
          await close();
          await open(detached: published);
          await waitFor(
            () => !timeline().comments!.canRetryCloud,
            'Moderated root receipt was not recovered',
          );
          timeline().comments!.openThread(publicationThreadId);
          await tester.pump();
          final surviving = timeline().comments!.selectedThread!;
          expect(surviving.messages.first.isDeleted, true);
          expect(surviving.messages.first.authorRef, historicalRoot.authorRef);
          expect(
            surviving.messages.first.provenance,
            ProjectCommentProvenance.imported,
          );
          expect(
            surviving.messages.last.originalText,
            historicalReply.originalText,
          );
          expect(find.text('Comment deleted'), findsWidgets);
          await tap(find.byTooltip('Comment actions').first);
          await tap(find.text('Delete thread'));
          expect(find.text('Delete thread?'), findsOneWidget);
          expect(
            find.text('This will delete the comment and all replies.'),
            findsOneWidget,
          );
          await tester.pump(const Duration(milliseconds: 350));
          await capture('native-delete-whole-thread');
          await control('offline');
          await tap(
            find.descendant(
              of: find.byType(EditorGlassAlertDialog),
              matching: find.text('Delete'),
            ),
          );
          await waitFor(
            () =>
                !timeline().comments!.posting &&
                timeline().comments!.threads.isEmpty,
            'Whole thread did not stage durably',
          );
          await close();
          await open(detached: published);
          expect(timeline().comments!.threads, isEmpty);
          expect(timeline().comments!.canRetryCloud, true);
          timeline().comments!.openThread(publicationThreadId);
          expect(
            timeline().comments!.composer.text,
            'Private main draft across publication',
          );
          expect(
            timeline().comments!.replyComposer.text,
            'Private reply draft across publication',
          );
          await control('normal');
          await timeline().comments!.retryCloudComments();
          await waitFor(
            () => !timeline().comments!.canRetryCloud,
            'Whole thread deletion did not recover',
          );
          stats = await control();
          expect(stats['receipts'], 4);
          expect(
            (stats['operation_types'] as List).where(
              (t) => t == 'delete_thread',
            ),
            isNotEmpty,
          );
          expect(timeline().comments!.document.threads.single.isDeleted, true);
          expect(
            timeline().comments!.document.threads.single.messages.every(
              (m) => m.isDeleted && m.originalText.isEmpty,
            ),
            true,
          );
          await close();
          await open(detached: published);
          expect(timeline().comments!.threads, isEmpty);
          expect((await control())['receipts'], 4);
          await JuceAudioEngine.setTransportSeconds(0);
          expect(await JuceAudioEngine.play(), true);
          await tester.pump(const Duration(milliseconds: 500));
          expect(await JuceAudioEngine.getTransportSeconds(), greaterThan(.05));
          await JuceAudioEngine.pause();
          expect(tester.takeException(), isNull);
          // ignore: avoid_print
          print(
            '[ProjectCommentsModerationAcceptance] realPublication=true historicalAttribution=true rootPlaceholder=true repliesPreserved=true explicitConfirmation=true lostReceipt=true offlineRestart=true privateDraftsRetained=true exactReceipts=4 reopen=true playback=true',
          );
          return;
        }
        if (frozenOnly) {
          await frozenJourney(
            sourceDirectory: published,
            sourceCloud: result.receipt.project!,
            originalThread: publicationThreadId,
            mainDraft: 'Private main draft across publication',
            replyDraft: 'Private reply draft across publication',
          );
          auth.switchAccount();
          await tester.pump();
          expect(timeline().comments!.threads, isEmpty);
          expect(tester.takeException(), isNull);
          return;
        }
        await close();
        await open(detached: published);
        timeline().comments!.openThread(publicationThreadId);
        await tester.pump();
        expect(timeline().comments!.selectedThread!.messages, hasLength(2));
        expect(
          timeline().comments!.composer.text,
          'Private main draft across publication',
        );
        expect(
          timeline().comments!.replyComposer.text,
          'Private reply draft across publication',
        );
        expect((await control())['receipts'], receiptBase + 2);
        expect(
          (await JuceAudioEngine.getEngineDiagnostics()).clipCount,
          greaterThan(0),
        );
        await capture('native-first-publication-reopened');
        // A subsequent music save uses the canonical view, not the untouched
        // historical comments.json in the working project.
        final canonicalDiscussion = timeline().comments!.document.toJson();
        final readsBeforePublication = (await control())['gets'];
        final republished = await OwnerCloudPublication(musicService).publish(
          auth: auth,
          directory: published,
          cloudProjectId: result.receipt.project!.projectId,
        );
        expect(republished!.metadataRecovered, true);
        stats = await control();
        expect(stats['gets'], readsBeforePublication);
        expect(stats['publications'], 2);
        expect(stats['uploads'], 2);
        expect(
          ((stats['publication_bundles'] as List).last
              as Map)['project_comments'],
          canonicalDiscussion,
        );
        expect(
          await File('${published.path}/comments.json').readAsBytes(),
          originalComments,
        );
        await JuceAudioEngine.setTransportSeconds(0);
        expect(await JuceAudioEngine.play(), true);
        await tester.pump(const Duration(milliseconds: 500));
        expect(await JuceAudioEngine.getTransportSeconds(), greaterThan(.05));
        await JuceAudioEngine.pause();
        // ignore: avoid_print
        print(
          '[ProjectCommentsPublicationAcceptance] realPublication=true lostCompletionReceipt=true '
          'sameOpenController=true draftsRetained=true reopen=true musicLoaded=true playback=true receipts=${receiptBase + 2}',
        );
        await close();
        final offlineSource = await ProjectManager.createNewProjectDir(
          name: 'Offline first bootstrap',
        );
        final offlineMusic = await ProjectManager.readProjectJson(
          offlineSource,
        );
        offlineMusic['tracks'] = json['tracks'];
        await ProjectManager.writeProjectJson(offlineSource, offlineMusic);
        await File('${directory.path}/audio/drums.wav')
            .copy('${offlineSource.path}/audio/drums.wav');
        await open(detached: offlineSource);
        await post('Before the initial comment bootstrap goes offline');
        timeline().comments!.composer.text =
            'Draft retained through initial offline restart';
        await timeline().comments!.flushDrafts();
        final offlineBundleDiscussion = timeline().comments!.document.toJson();
        await control('offline');
        final offlineResult = await OwnerCloudPublication(musicService).publish(
          auth: auth,
          directory: offlineSource,
          cloudProjectId: personalCloudProjectId(
            'owner',
            offlineMusic['projectId'] as String,
          ),
          createOriginal: true,
        );
        expect(offlineResult?.metadataRecovered, true);
        await ProjectCommentsPublicationHandoff.afterPublication(
          auth: auth,
          sessionGeneration: auth.sessionGeneration,
          directory: offlineSource,
          localProjectId: offlineMusic['projectId'] as String,
          publication: offlineResult!.receipt.project!,
        );
        expect(timeline().comments!.isCloud, false);
        expect(timeline().comments!.canPost, true);
        await close();
        await open(detached: offlineSource);
        expect(timeline().comments!.isCloud, false);
        expect(timeline().comments!.threads, hasLength(1));
        expect(
          timeline().comments!.composer.text,
          'Draft retained through initial offline restart',
        );
        await post('오프라인 상태에서 추가한 의견', clip: false);
        expect(timeline().comments!.threads, hasLength(2));
        await control('normal');
        await timeline().comments!.retryCloudComments();
        await waitFor(
          () =>
              timeline().comments!.isCloud &&
              !timeline().comments!.canRetryCloud,
          'Initial offline bootstrap did not recover both local comments',
        );
        expect(timeline().comments!.threads, hasLength(2));
        stats = await control();
        expect(stats['publications'], 3);
        expect(stats['uploads'], 3);
        expect(stats['receipts'], receiptBase + 4);
        expect(
          ((stats['publication_bundles'] as List).last
              as Map)['project_comments'],
          offlineBundleDiscussion,
        );
        expect(stats['sources_unchanged'], true);
        await capture('native-first-bootstrap-offline-recovered');
        await close();
        await open(detached: offlineSource);
        expect(timeline().comments!.threads, hasLength(2));
        expect((await control())['receipts'], receiptBase + 4);
        // ignore: avoid_print
        print(
          '[ProjectCommentsOfflineBootstrapAcceptance] musicPublicationSucceeded=true '
          'offlineRestart=true localAuthoring=true explicitRetry=true reopen=true receipts=${receiptBase + 4}',
        );
        // Replace an actually published project through the production verified
        // downloader/cache path. Music manifests/content use a checksum-valid
        // loopback gateway fixture; comment delivery still uses real handlers.
        await control('offline');
        await post('음악 교체 중에도 보존되는 의견', clip: false);
        final pendingThread = timeline().comments!.selectedThreadId!;
        timeline().comments!.composer.text =
            'Private draft across music replacement';
        timeline().comments!.replyComposer.text =
            'Private reply across music replacement';
        await timeline().comments!.flushDrafts();
        await waitFor(
          () => timeline().comments!.syncStatusFor(pendingThread) == 'Pending',
          'Offline comment did not become durably pending',
        );
        final contextBefore = timeline()
            .comments!
            .selectedThread!
            .creationContext
            .toJson();
        final discussionBefore = timeline().comments!.document.toJson();
        final canonical = timeline().comments!.cloudReader!
            .canonicalDirectoryFor(timeline().comments!.cloudReader!.binding!);
        await close();
        final journalBefore = await File('${canonical.path}/comments.json')
            .readAsBytes();
        final callsBefore = await control();
        final replacementBundle = await createCloudBundle(
          root,
          label: 'Replacement through downloader',
          duration: const Duration(seconds: 8),
          frequencyHz: 330,
          amplitude: .01,
          projectTemplate: await ProjectManager.readProjectJson(offlineSource),
        );
        final replacementBytes = await replacementBundle.readAsBytes();
        final cloud = offlineResult.receipt.project!;
        final replacementRevision = cloud.documentRevision + 1;
        final manifest = downloadManifest(replacementBytes, {
          'project_id': cloud.projectId,
          'group_id': cloud.groupId,
          'revision': replacementRevision,
        });
        final gateway = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        var manifests = 0, downloads = 0;
        gateway.listen((request) async {
          expect(
            request.headers.value('authorization'),
            'Bearer isolated-comment-create-owner',
          );
          if (request.method == 'POST') {
            manifests++;
            request.response.headers.contentType = ContentType.json;
            request.response.write(jsonEncode(manifest));
          } else {
            downloads++;
            expect(
              request.headers.value('x-mixroom-download-token'),
              'transfer-secret',
            );
            request.response.headers.set(
              'content-length',
              replacementBytes.length,
            );
            request.response.headers.set('etag', manifest['etag']!);
            request.response.headers.set(
              'x-mixroom-content-md5',
              manifest['content_md5']!,
            );
            request.response.headers.set(
              'x-mixroom-revision',
              replacementRevision,
            );
            request.response.add(replacementBytes);
          }
          await request.response.close();
        });
        final replacementService = CloudProjectService(
          httpClient: _PublicationTransport(
            Uri.parse('http://127.0.0.1:${gateway.port}'),
          ),
          authenticatedDownloadsEnabled: true,
          downloadGatewayUrl: 'https://publication-api.test',
        );
        final replacementOperation = CloudDownloadOperation(auth);
        try {
          final local = (await ProjectManager.listProjects()).singleWhere(
            (p) => p.dir.path == offlineSource.path,
          );
          final updated = await VerifiedCloudProjectCache(replacementService)
              .downloadAndCommit(
                auth: auth,
                cloud: cloud.withPublication(
                  replacementRevision,
                  replacementBytes.length,
                ),
                operation: replacementOperation,
                local: local,
                audioStrategy: ImportAudioStrategy.keepAsBundled,
              );
          expect(updated.path, offlineSource.path);
          expect(
            (await ProjectManager.readProjectJson(
              updated,
            ))['cloudDocumentRevision'],
            replacementRevision,
          );
          expect(
            await File('${updated.path}/audio/tone.wav').readAsBytes(),
            cloudToneWav(
              duration: const Duration(seconds: 8),
              frequencyHz: 330,
              amplitude: .01,
            ),
          );
          expect(
            await File('${canonical.path}/comments.json').readAsBytes(),
            journalBefore,
          );
          expect(manifests, 1);
          expect(downloads, 1);
          final after = await control();
          expect(after['gets'], callsBefore['gets']);
          expect(after['posts'], callsBefore['posts']);
        } finally {
          replacementOperation.dispose();
          replacementService.close();
          await gateway.close(force: true);
        }
        await open(detached: offlineSource);
        expect(timeline().comments!.document.toJson(), discussionBefore);
        expect(
          timeline().comments!.composer.text,
          'Private draft across music replacement',
        );
        timeline().comments!.openThread(pendingThread);
        await tester.pump();
        expect(
          timeline().comments!.replyComposer.text,
          'Private reply across music replacement',
        );
        expect(
          timeline().comments!.selectedThread!.creationContext.toJson(),
          contextBefore,
        );
        expect(timeline().comments!.canPost, true);
        await capture('native-cloud-replacement-offline');
        await control('normal');
        await timeline().comments!.retryCloudComments();
        await waitFor(
          () => timeline().comments!.syncStatusFor(pendingThread) == 'Synced',
          'Preserved comment did not deliver after explicit retry',
        );
        expect((await control())['receipts'], receiptBase + 5);
        await timeline().comments!.retryCloudComments();
        expect((await control())['receipts'], receiptBase + 5);
        await JuceAudioEngine.setTransportSeconds(0);
        expect(await JuceAudioEngine.play(), true);
        await tester.pump(const Duration(milliseconds: 500));
        expect(await JuceAudioEngine.getTransportSeconds(), greaterThan(.05));
        await JuceAudioEngine.pause();
        await close();
        await open(detached: offlineSource);
        expect(timeline().comments!.threads, hasLength(3));
        expect((await control())['receipts'], receiptBase + 5);
        await capture('native-cloud-replacement-reopened');
        // ignore: avoid_print
        print(
          '[ProjectCommentsReplacementAcceptance] productionDownloader=true checksumValidated=true '
          'musicRevisionAdvanced=true pendingRetained=true offlineReopen=true draftsRetained=true '
          'explicitRetryExactlyOnce=true playback=true',
        );
        // Restore a historical music version as an independent local project.
        // The current cloud discussion includes work posted after that version.
        await close();
        const versionStore = ProjectVersionStore();
        final savedVersion = await versionStore.maybeCreateSnapshot(
          projectDir: offlineSource,
          reason: ProjectVersionReason.manualSave,
          minInterval: Duration.zero,
        );
        final restoreVersion =
            savedVersion ??
            (await versionStore.listVersions(offlineSource)).first;
        await open(detached: offlineSource);
        await control('offline');
        await post('버전 복원 후에도 원본에 남아야 하는 의견', clip: false);
        final restorePendingId = timeline().comments!.selectedThreadId!;
        timeline().comments!.composer.text =
            'Private source draft across restore';
        timeline().comments!.replyComposer.text =
            'Private source reply across restore';
        await timeline().comments!.flushDrafts();
        await waitFor(
          () =>
              timeline().comments!.syncStatusFor(restorePendingId) == 'Pending',
          'Source comment did not become durably pending before version restoration',
        );
        await close();
        final sourceJournal = await File('${canonical.path}/comments.json')
            .readAsBytes();
        final restoreCalls = await control();
        final restoreOperation = CloudDownloadOperation(auth);
        late Directory restoredCopy;
        late Map<String, Object?> originalDiscussion;
        try {
          final snapshot = await cachedCloudCommentsPortableSnapshot(
            source: offlineSource,
            library: library,
            project: await ProjectManager.readProjectJson(offlineSource),
            operation: restoreOperation,
          );
          originalDiscussion = snapshot.document!.toJson();
          restoredCopy = await versionStore.restoreVersionAsCopy(
            projectDir: offlineSource,
            versionId: restoreVersion.id,
            commentsSnapshot: snapshot,
          );
          expect(
            await File('${canonical.path}/comments.json').readAsBytes(),
            sourceJournal,
          );
          final after = await control();
          expect(after['gets'], restoreCalls['gets']);
          expect(after['posts'], restoreCalls['posts']);
          final copiedMusic = await ProjectManager.readProjectJson(
            restoredCopy,
          );
          expect(copiedMusic.containsKey('cloudProjectId'), false);
          expect(copiedMusic.containsKey('cloudGroupId'), false);
          expect(
            copiedMusic['projectId'],
            isNot(
              (await ProjectManager.readProjectJson(
                offlineSource,
              ))['projectId'],
            ),
          );
        } finally {
          restoreOperation.dispose();
        }
        await open(detached: restoredCopy);
        final copiedDiscussion = timeline().comments!.document;
        expect(
          copiedDiscussion.documentId,
          isNot(originalDiscussion['documentId']),
        );
        expect(
          copiedDiscussion.toJson()['originDocumentId'],
          originalDiscussion['documentId'],
        );
        expect(copiedDiscussion.threads, hasLength(4));
        expect(
          copiedDiscussion.threads.every(
            (t) => t.messages.every(
              (m) => m.provenance == ProjectCommentProvenance.imported,
            ),
          ),
          true,
        );
        expect(timeline().comments!.composer.text, isEmpty);
        expect(timeline().comments!.replyComposer.text, isEmpty);
        expect(timeline().comments!.isCloud, false);
        await JuceAudioEngine.setTransportSeconds(0);
        expect(await JuceAudioEngine.play(), true);
        await tester.pump(const Duration(milliseconds: 500));
        expect(await JuceAudioEngine.getTransportSeconds(), greaterThan(.05));
        await JuceAudioEngine.pause();
        await capture('native-version-restored-independent-copy');
        await close();
        await open(detached: offlineSource);
        timeline().comments!.openThread(restorePendingId);
        await tester.pump();
        expect(timeline().comments!.syncStatusFor(restorePendingId), 'Pending');
        expect(
          timeline().comments!.composer.text,
          'Private source draft across restore',
        );
        expect(
          timeline().comments!.replyComposer.text,
          'Private source reply across restore',
        );
        await control('normal');
        await timeline().comments!.retryCloudComments();
        await waitFor(
          () =>
              timeline().comments!.syncStatusFor(restorePendingId) == 'Synced',
          'Original pending comment did not deliver after independent restoration',
        );
        expect((await control())['receipts'], receiptBase + 6);
        await timeline().comments!.retryCloudComments();
        expect((await control())['receipts'], receiptBase + 6);
        await capture('native-version-source-preserved');
        // ignore: avoid_print
        print(
          '[ProjectCommentsVersionRestoreAcceptance] independentCopy=true currentDiscussion=true '
          'sourceJournalUnchanged=true privateDraftsExcluded=true sourceDraftsRetained=true '
          'offlineReopen=true noCommentNetworkDuringRestore=true explicitRetryExactlyOnce=true playback=true',
        );
        await frozenJourney(
          sourceDirectory: offlineSource,
          sourceCloud: offlineResult.receipt.project!,
          originalThread: restorePendingId,
          mainDraft: 'Private source draft across restore',
          replyDraft: 'Private source reply across restore',
        );
        auth.switchAccount();
        await tester.pump();
        expect(timeline().comments!.threads, isEmpty);
        expect(tester.takeException(), isNull);
      } finally {
        await close();
        commentsService.close();
        musicService.close();
        controlClient.close();
        auth.dispose();
        ProjectManager.setRootDirectoryForTesting(null);
        PathProviderPlatform.instance = oldPaths;
        HttpOverrides.global = oldHttp;
        await binding.setSurfaceSize(null);
        await root.delete(recursive: true);
      }
    },
  );
}
