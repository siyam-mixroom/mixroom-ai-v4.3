// Opt-in live gateway, private cache and durable Viewer outbox acceptance.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_cache.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/cognito_auth_client.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/project_comments_cloud_store.dart';
import 'package:mixroom/helpers/project_comments_controller.dart';
import 'package:mixroom/helpers/project_comments_service.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/models/auth_user_profile.dart';
import 'package:mixroom/models/cloud_project_comments.dart';
import 'package:mixroom/models/project_comments.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getTemporaryPath() async => '$root/tmp';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$root/documents';
  @override
  Future<String?> getApplicationSupportPath() async => '$root/support';
}

class _Client extends http.BaseClient {
  final inner = http.Client();
  bool offline = false, dropAck = false;
  int dropped = 0;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (offline) throw const SocketException('QA offline transport');
    final response = await inner.send(request);
    if (dropAck &&
        request.method == 'POST' &&
        request.url.path.endsWith('/comments/operations') &&
        response.statusCode == 200) {
      dropAck = false;
      await response.stream.drain<void>();
      dropped++;
      throw const SocketException('QA acknowledgement lost after real commit');
    }
    return response;
  }

  @override
  void close() => inner.close();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const configPath = String.fromEnvironment('PRO11_LIVE_QA_CONFIG');
  test(
    'live Viewer download, offline restart and lost acknowledgement retain one comment',
    () async {
      final private = File(configPath).parent;
      final config = jsonDecode(await File(configPath).readAsString()) as Map;
      final qa = (config['accounts'] as List).cast<Map>().singleWhere(
        (a) => a['label'] == 'a',
      );
      expect(
        qa['email'],
        allOf(startsWith('pro11qa-'), endsWith('@example.invalid')),
      );
      final publication =
          (jsonDecode(
                await File('${private.path}/live-library-state.private.json')
                    .readAsString(),
              ) as Map)['publication']
              as Map;
      final root = Directory('${private.path}/live-viewer');
      for (final name in ['tmp', 'documents', 'support', 'projects']) {
        await Directory('${root.path}/$name').create(recursive: true);
      }
      final oldPaths = PathProviderPlatform.instance,
          oldHttp = HttpOverrides.current;
      HttpOverrides.global = null;
      PathProviderPlatform.instance = _Paths(root.path);
      SharedPreferences.setMockInitialValues({});
      ProjectManager.setRootDirectoryForTesting(
        Directory('${root.path}/projects'),
      );
      final auth = AuthService(restoreSessionOnInit: false)
        ..debugPrimeSession(
          user: AuthUserProfile.fromJson(
            Map<String, dynamic>.from(qa['auth_user']),
          ),
          tokens: CognitoTokens.fromJson(
            Map<String, dynamic>.from(qa['tokens']),
          ),
        );
      final client = _Client();
      final music = CloudProjectService(httpClient: client);
      final comments = ProjectCommentsService(httpClient: client);
      final operation = CloudDownloadOperation(auth);
      ProjectCommentsController? controller;
      Future<void> settle(bool Function() done) async {
        for (var i = 0; i < 1200; i++) {
          if (done()) return;
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        fail('Live outbox delivery did not settle');
      }

      try {
        final cloud = await music.resolveInvitation(
          operation: operation,
          groupId: publication['group_id'],
          projectId: publication['project_id'],
        );
        expect(cloud.discoveryRole, 'viewer');
        final directory = await VerifiedCloudProjectCache(music)
            .downloadAndCommit(
              auth: auth,
              cloud: cloud,
              operation: operation,
              audioStrategy: ImportAudioStrategy.keepAsBundled,
            );
        final verified = await music.authorizeDownload(
          project: cloud,
          operation: operation,
        );
        expect(verified.isViewer, true);
        final project = await ProjectManager.readProjectJson(directory);
        final bytes = await File('${directory.path}/project.json')
            .readAsBytes();
        final access = DawProjectAccessContext.fromAuthorization(
          auth: auth,
          ownerDisplayName: 'PRO-11 QA B',
          cacheDirectory: directory,
          localProjectId: project['projectId'],
          authorization: {
            'owner_user_id': verified.effectiveOwnerId,
            'group_id': verified.groupId,
            'project_id': verified.projectId,
            'revision': verified.revision,
            'role': verified.role,
            'member_kind': verified.memberKind,
          },
        );
        final target = CloudProjectCommentsTarget.fromProject(
          project,
          accountId: qa['user_id'],
          access: access,
        );
        ProjectCommentsController create() => ProjectCommentsController(
          directory: directory,
          authorRef: qa['user_id'],
          authorDisplaySnapshot: const {'displayName': 'PRO-11 QA A'},
          originalLanguage: 'en',
          enabled: true,
          cloudReader: ProjectCommentsCloudReader(
            library: Directory('${root.path}/projects'),
            operation: CloudDownloadOperation(auth),
            target: target,
            service: comments,
          ),
        );
        controller = create();
        await controller.load();
        expect(controller.isCloud, true);
        expect(controller.canPost, true);
        expect(controller.cloudReader!.canModerate, false);
        expect(controller.cloudReader!.canImport, false);
        expect(controller.threads, isNotEmpty);
        await settle(() => !controller!.canRetryCloud);
        client.offline = true;
        controller.beginDraft(
          TimelineCommentAnchor(timeUs: 3000000),
          ProjectCommentCreationContext(
            timeUs: 3000000,
            tempo: 120,
            meterNumerator: 4,
            meterDenominator: 4,
            musicDigest: sha256.convert(bytes).toString(),
          ),
        );
        controller.composer.text = 'Live Viewer offline comment 한국어 🎵';
        expect(await controller.post(), true);
        final thread = controller.threads.last;
        final message = thread.messages.first;
        await controller.flushDrafts();
        controller.dispose();
        controller = create();
        await controller.load();
        expect(
          controller.threads
              .expand((t) => t.messages)
              .any((m) => m.id == message.id),
          true,
        );
        expect(controller.canRetryCloud, true);
        client.offline = false;
        client.dropAck = true;
        await controller.retryCloudComments();
        await settle(() => client.dropped == 1);
        expect(client.dropped, 1);
        expect(controller.canRetryCloud, true);
        await controller.retryCloudComments();
        await settle(() => !controller!.canRetryCloud);
        expect(controller.canRetryCloud, false);
        final fetched = await comments.read(operation, target);
        expect(
          fetched.document.threads
              .expand((t) => t.messages)
              .where((m) => m.id == message.id),
          hasLength(1),
        );
        expect(
          fetched.document.threads
              .expand((t) => t.messages)
              .singleWhere((m) => m.id == message.id)
              .authorRef,
          qa['user_id'],
        );
        expect(
          await File('${directory.path}/project.json').readAsBytes(),
          bytes,
        );
        await File('${private.path}/live-viewer-state.private.json')
            .writeAsString(
              jsonEncode({
                'directory': directory.path,
                'thread_id': thread.id,
                'message_id': message.id,
              }),
            );
        const evidence = String.fromEnvironment('PRO11_VISUAL_EVIDENCE');
        if (evidence.isNotEmpty) {
          await Directory(evidence).create(recursive: true);
          await File('$evidence/viewer-result.json').writeAsString(
            jsonEncode({
              'actual_authenticated_gateway_download': true,
              'verified_viewer_cache': true,
              'canonical_cloud_discussion': true,
              'offline_post_restart': true,
              'lost_ack_after_real_commit': true,
              'explicit_retry_exactly_once': true,
              'viewer_music_bytes_unchanged': true,
            }),
          );
        }
      } finally {
        controller?.dispose();
        operation.dispose();
        auth.dispose();
        client.close();
        PathProviderPlatform.instance = oldPaths;
        HttpOverrides.global = oldHttp;
        ProjectManager.setRootDirectoryForTesting(null);
      }
    },
    skip: configPath.isEmpty,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
