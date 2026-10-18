// Opt-in live acceptance: two freshly provisioned QA accounts and isolated files.
// Run only with PRO11_LIVE_QA_CONFIG pointing at the private QA manifest.
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_family_preparation.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/cognito_auth_client.dart';
import 'package:mixroom/helpers/project_comments_controller.dart';
import 'package:mixroom/helpers/project_comments_publication_handoff.dart';
import 'package:mixroom/helpers/project_comments_service.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/models/auth_user_profile.dart';
import 'package:mixroom/models/cloud_owner_upload.dart';
import 'package:mixroom/models/cloud_project_comments.dart';
import 'package:mixroom/models/entitlement_models.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const configPath = String.fromEnvironment('PRO11_LIVE_QA_CONFIG');
  const stage = String.fromEnvironment(
    'PRO11_LIVE_STAGE',
    defaultValue: 'publish',
  );
  test(
    'live library publication preserves and hands off local discussion',
    () async {
      final configFile = File(configPath);
      final privateRoot = configFile.parent;
      final config =
          jsonDecode(await configFile.readAsString()) as Map<String, dynamic>;
      final account = (config['accounts'] as List)
          .cast<Map<String, dynamic>>()
          .singleWhere((a) => a['label'] == 'b');
      expect(
        account['email'],
        allOf(startsWith('pro11qa-'), endsWith('@example.invalid')),
      );
      expect((account['auth_user'] as Map)['userId'], account['user_id']);
      final previousPaths = PathProviderPlatform.instance;
      final previousHttp = HttpOverrides.current;
      final previousPlatform = debugDefaultTargetPlatformOverride;
      // Flutter's unit-test transport override would replace real HTTP with 400s.
      // No request or authorization validation is replaced in the app services.
      HttpOverrides.global = null;
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      final root = Directory('${privateRoot.path}/live-library');
      for (final name in ['tmp', 'documents', 'support', 'projects']) {
        await Directory('${root.path}/$name').create(recursive: true);
      }
      PathProviderPlatform.instance = _Paths(root.path);
      SharedPreferences.setMockInitialValues({});
      ProjectManager.setRootDirectoryForTesting(
        Directory('${root.path}/projects'),
      );
      final auth = AuthService(restoreSessionOnInit: false)
        ..debugPrimeSession(
          user: AuthUserProfile.fromJson(
            Map<String, dynamic>.from(account['auth_user'] as Map),
          ),
          tokens: CognitoTokens.fromJson(
            Map<String, dynamic>.from(account['tokens'] as Map),
          ),
        );
      final client = http.Client();
      final musicService = CloudProjectService(httpClient: client);
      final commentsService = ProjectCommentsService(httpClient: client);
      final stateFile = File(
        '${privateRoot.path}/live-library-state.private.json',
      );
      ProjectCommentsController? local;
      final operation = CloudDownloadOperation(auth);
      try {
        if (stage == 'publish') {
          expect(
            await stateFile.exists(),
            false,
            reason: 'Never publish another QA project on an accidental retry.',
          );
          final directory = await ProjectManager.createNewProjectDir(
            name: 'PRO-11 QA Live New',
          );
          final archive = ZipDecoder().decodeBytes(
            await File('${privateRoot.path}/qa-music.mixroom').readAsBytes(),
          );
          final tone = archive.findFile('audio/drums.wav')!;
          await File('${directory.path}/audio/drums.wav')
              .writeAsBytes(tone.content);
          final project = await ProjectManager.readProjectJson(directory);
          project['tracks'] = [
            {
              'clipId': 'live-drums',
              'fileName': 'drums.wav',
              'clipType': 'audio',
              'rowIndex': 0,
              'label': 'Drums',
              'offset': 0.0,
              'trimStartMs': 0,
              'trimEndMs': 8000,
            },
          ];
          await ProjectManager.writeProjectJson(directory, project);
          final musicDigest = sha256
              .convert(utf8.encode(jsonEncode(project)))
              .toString();
          local = ProjectCommentsController(
            directory: directory,
            authorRef: account['user_id'] as String,
            authorDisplaySnapshot: const {'displayName': 'PRO-11 QA B'},
            originalLanguage: 'ko',
            enabled: true,
          );
          await local.load();
          local.beginDraft(
            ClipCommentAnchor.audio(
              clipRef: 'live-drums',
              sourceTimeUs: 1500000,
            ),
            ProjectCommentCreationContext(
              timeUs: 1500000,
              tempo: 120,
              meterNumerator: 4,
              meterDenominator: 4,
              clipRef: 'live-drums',
              laneRef: '0',
              laneLabel: 'Drums',
              musicDigest: musicDigest,
            ),
          );
          local.composer.text = '드럼의 볼륨을 -3 dB로 맞춰 주세요. 🎵';
          expect(await local.post(), true);
          final first = local.threads.single;
          local.openThread(first.id);
          local.replyComposer.text = 'いいですね。 Keep the original context.';
          expect(await local.post(reply: true), true);
          local.beginDraft(
            TimelineCommentAnchor(timeUs: 6000000),
            ProjectCommentCreationContext(
              timeUs: 6000000,
              tempo: 120,
              meterNumerator: 4,
              meterDenominator: 4,
              musicDigest: musicDigest,
            ),
          );
          local.composer.text = 'Timeline note without a lane';
          expect(await local.post(), true);
          final point = local.threads.last;
          expect(await local.setResolved(point.id, true), true);
          local.composer.text = 'PRIVATE MAIN QA DRAFT';
          local.replyComposer.text = 'PRIVATE REPLY QA DRAFT';
          await local.flushDrafts();
          final source = await File('${directory.path}/comments.json')
              .readAsBytes();
          final cloudId = personalCloudProjectId(
            account['user_id'] as String,
            project['projectId'] as String,
          );
          // Save the fresh destination before sending any upload, for cleanup even
          // if the app loses its final response.
          final state = <String, dynamic>{
            'directory': directory.path,
            'project_id': cloudId,
            'local_project_id': project['projectId'],
            'thread_count': local.threads.length,
          };
          await stateFile.writeAsString(jsonEncode(state));
          final result = await CloudProjectFamilyPreparation(musicService)
              .prepare(
                auth: auth,
                original: directory,
                cloudProjectId: cloudId,
                operation: operation,
                createOriginal: true,
              );
          expect(result.metadataRecovered, true);
          state['publication'] = result.receipt.json['cloud_project'];
          state['receipt'] = result.receipt.json;
          await stateFile.writeAsString(jsonEncode(state));
          await ProjectCommentsPublicationHandoff.afterPublication(
            auth: auth,
            sessionGeneration: auth.sessionGeneration,
            directory: directory,
            localProjectId: project['projectId'] as String,
            publication: result.receipt.project!,
            service: commentsService,
          );
          expect(
            await File('${directory.path}/comments.json').readAsBytes(),
            source,
          );
          expect(local.composer.text, 'PRIVATE MAIN QA DRAFT');
          expect(local.replyComposer.text, 'PRIVATE REPLY QA DRAFT');
          expect(
            await ProjectCommentsPublicationHandoff.hasUnstagedLocalSource(
              auth: auth,
              directory: directory,
              project: await ProjectManager.readProjectJson(directory),
              service: commentsService,
            ),
            true,
          );
        } else {
          expect(stage, 'import');
          final state = jsonDecode(
            await stateFile.readAsString(),
          ) as Map<String, dynamic>;
          final directory = Directory(state['directory'] as String);
          final source = await File('${directory.path}/comments.json')
              .readAsBytes();
          final publication = CloudProjectAccessItem.fromJson(
            Map<String, dynamic>.from(state['publication'] as Map),
          );
          await ProjectCommentsPublicationHandoff.afterPublication(
            auth: auth,
            sessionGeneration: auth.sessionGeneration,
            directory: directory,
            localProjectId: state['local_project_id'] as String,
            publication: publication,
            service: commentsService,
          );
          final target = CloudProjectCommentsTarget.fromProject(
            await ProjectManager.readProjectJson(directory),
            accountId: account['user_id'] as String,
          );
          final snapshot = await commentsService.read(operation, target);
          expect(snapshot.document.threads.length, state['thread_count']);
          expect(snapshot.document.threads.expand((t) => t.messages).length, 3);
          expect(
            snapshot.document.threads.any(
              (t) => t.status == ProjectCommentStatus.resolved,
            ),
            true,
          );
          expect(
            await File('${directory.path}/comments.json').readAsBytes(),
            source,
          );
          final revision = snapshot.revision;
          await ProjectCommentsPublicationHandoff.afterPublication(
            auth: auth,
            sessionGeneration: auth.sessionGeneration,
            directory: directory,
            localProjectId: state['local_project_id'] as String,
            publication: publication,
            service: commentsService,
          );
          final repeated = await commentsService.read(operation, target);
          expect(repeated.revision, revision);
          expect(repeated.document.toJson(), snapshot.document.toJson());
        }
      } finally {
        await local?.flushDrafts();
        local?.dispose();
        operation.dispose();
        auth.dispose();
        client.close();
        ProjectManager.setRootDirectoryForTesting(null);
        PathProviderPlatform.instance = previousPaths;
        HttpOverrides.global = previousHttp;
        debugDefaultTargetPlatformOverride = previousPlatform;
      }
    },
    skip: configPath.isEmpty,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
