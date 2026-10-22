// Opt-in production acceptance, restricted to freshly provisioned synthetic QA.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:juce_audio_engine/juce_audio_engine.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/helpers/app_user_service.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_cache.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/entitlement_service.dart';
import 'package:mixroom/helpers/platform_capabilities.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/screens/audio_editor.dart';
import 'package:mixroom/screens/audio_timeline_pro.dart';
import 'package:mixroom/widgets/project_comments_ui.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/support/control_finders.dart';
import 'test_harness.dart';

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

class _Network extends HttpOverrides {
  bool offline = false;
  final paths = <String>[];
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..findProxy = (uri) {
          paths.add(uri.path);
          if (uri.path.endsWith('/llm/v3/responses')) {
            debugPrint('[LiveQA] http=planning offline=$offline');
          }
          if (offline) {
            throw const SocketException('QA offline network boundary');
          }
          return 'DIRECT';
        };
  int get suggestions =>
      paths.where((p) => p.endsWith('/llm/comment-assistance')).length;
  int get planning =>
      paths.where((p) => p.endsWith('/llm/v3/responses')).length;
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Real network/native completion can request frames independently of the
  // test. Respect those frames and avoid waiting on an artificial pump.
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.benchmarkLive;
  const configPath = String.fromEnvironment('PRO11_LIVE_QA_CONFIG');
  testWidgets(
    'live native private AI, translation, offline comments and music',
    (tester) async {
      final private = File(configPath).parent;
      final config = jsonDecode(await File(configPath).readAsString()) as Map;
      final qa = (config['accounts'] as List).cast<Map>().singleWhere(
        (a) => a['label'] == 'b',
      );
      expect(
        qa['email'],
        allOf(startsWith('pro11qa-'), endsWith('@example.invalid')),
      );
      final publication = jsonDecode(
        await File('${private.path}/live-library-state.private.json')
            .readAsString(),
      ) as Map;
      final directory = Directory(publication['directory'] as String);
      expect(
        directory.path.startsWith('${private.path}/live-library/projects/'),
        true,
      );
      final root = Directory('${private.path}/live-native');
      for (final name in ['tmp', 'documents', 'support', 'downloads']) {
        await Directory('${root.path}/$name').create(recursive: true);
      }
      final oldPaths = PathProviderPlatform.instance,
          oldHttp = HttpOverrides.current;
      final network = _Network();
      HttpOverrides.global = network;
      PathProviderPlatform.instance = _Paths(root.path);
      ProjectManager.setRootDirectoryForTesting(
        Directory('${private.path}/live-library/projects'),
      );
      SharedPreferences.setMockInitialValues({
        'mixroom.daw_onboarding.seen.v1.${qa['user_id']}': true,
        'mixroom.cloud_sync.mode.v1': 'manual',
      });
      PlatformCapabilities.debugResetForCurrentPlatform();
      await LiquidGlassWidgets.initialize();
      await binding.setSurfaceSize(const Size(1387, 969));
      final auth = AuthService(restoreSessionOnInit: false);
      final users = AppUserService(), entitlement = EntitlementService();
      final editor = AudioEditorEvaluationController();
      final capture = GlobalKey();
      Future<void> wait(
        bool Function() done,
        String reason, {
        int seconds = 60,
      }) async {
        for (var attempt = 0; attempt < seconds * 10; attempt++) {
          if (done()) return;
          await tester.pump(const Duration(milliseconds: 100));
        }
        debugPrint(
          '[LiveQA] stop=$reason planningRequests=${network.planning} assistanceRequests=${network.suggestions}',
        );
        fail(reason);
      }

      Future<void> tap(Finder f) async {
        await wait(
          () => f.evaluate().isNotEmpty,
          'Control missing: ${f.describeMatch(Plurality.many)}',
        );
        await tester.ensureVisible(f);
        await tester.pump();
        await wait(
          () => f.hitTestable().evaluate().isNotEmpty,
          'Control unavailable: ${f.describeMatch(Plurality.many)}',
        );
        await tester.tap(f);
        await tester.pump();
      }

      Future<void> shot(String name) async {
        const output = String.fromEnvironment('PRO11_VISUAL_EVIDENCE');
        if (output.isEmpty) return;
        await tester.pump(const Duration(milliseconds: 300));
        final boundary =
            capture.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        await Directory(output).create(recursive: true);
        await File('$output/$name.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
      }

      AudioCanvasTimeline timeline() =>
          tester.widget<AudioCanvasTimeline>(find.byType(AudioCanvasTimeline));
      Widget host() => RepaintBoundary(
        key: capture,
        child: buildIntegrationTestApp(
          authServiceOverride: auth,
          appUserServiceOverride: users,
          entitlementServiceOverride: entitlement,
          home: AudioEditorScreen(
            mode: 'Pro',
            projectDir: directory,
            evaluationController: editor,
          ),
        ),
      );
      Future<void> open() async {
        await tester.pumpWidget(host());
        await wait(
          () =>
              find.byType(AudioCanvasTimeline).evaluate().isNotEmpty &&
              timeline().comments?.ready == true &&
              timeline().comments?.isCloud == true,
          'Cloud editor/comments not ready',
        );
        await wait(
          () => find.byType(CircularProgressIndicator).evaluate().isEmpty,
          'Audio restoration not complete',
        );
      }

      Future<void> closeEditor() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await wait(
          () => find.byType(AudioCanvasTimeline).evaluate().isEmpty,
          'Editor did not finish unmounting',
        );
        await tester.pump(const Duration(milliseconds: 500));
      }

      try {
        // Actual configured native password sign-in and real account policy/profile.
        await auth.signInWithEmail(
          email: qa['email'] as String,
          password: qa['password'] as String,
        );
        expect(auth.signedInUser?.userId, qa['user_id']);
        users.bindAuth(auth);
        entitlement.bindAuth(auth);
        await users.refresh(force: true);
        await entitlement.refresh(force: true);
        await users.updateCommentTrainingPreference(true);
        expect(users.current?.userId, qa['user_id']);
        expect(users.lastError, isNull);
        expect(entitlement.lastError, isNull);
        final project = await ProjectManager.readProjectJson(directory);
        final tracks = (project['tracks'] as List).cast<Map>();
        if (!tracks.any((t) => t['clipId'] == 'qa-other-clip')) {
          project['tracks'] = [
            ...tracks,
            {
              ...tracks.first,
              'clipId': 'qa-other-clip',
              'rowIndex': 1,
              'label': 'Other clip',
            },
          ];
          await ProjectManager.writeProjectJson(directory, project);
        }
        await open();
        var comments = timeline().comments!;
        expect(comments.isCloud, true);
        if (!comments.enabled) {
          await tap(controlWithLabel('Project Settings'));
          if (PlatformCapabilities.current.isDesktop) {
            await tap(find.byKey(const ValueKey('project_settings_sharing')));
          }
          await tap(find.byKey(const Key('project_comments_toggle')));
          await tap(controlWithLabel('Project Settings'));
        }
        await tap(controlWithLabel('Timeline tool'));
        await tap(find.byKey(const ValueKey('timeline_tool_menu_comment')));
        const instruction =
            'Set the volume of this clip’s track to -3 dB. Leave clip gain unchanged.';
        if (!comments.threads.any(
          (t) => t.messages.any((m) => m.originalText == instruction),
        )) {
          final clip = timeline().clips.indexWhere(
            (c) => c.clipId == 'live-drums',
          );
          timeline().onCommentPlacement!(
            1500000,
            clip,
            timeline().clips[clip].rowIndex,
          );
          comments.composer.text = instruction;
          expect(await comments.post(), true);
          await wait(
            () => !comments.canRetryCloud,
            'Native source post did not reach cloud',
          );
        }
        final thread = comments.threads.firstWhere(
          (t) => t.messages.any((m) => m.originalText == instruction),
        );
        final message = thread.messages.firstWhere(
          (m) => m.originalText == instruction,
        );
        comments.openThread(thread.id);
        comments.composer.text = 'PRIVATE LIVE MAIN DRAFT';
        comments.replyComposer.text = 'PRIVATE LIVE REPLY DRAFT';
        await comments.flushDrafts();
        editor.selectClipForInspector('qa-other-clip');
        await tester.pump(const Duration(milliseconds: 300));
        await shot('live-thread');
        final translations = comments.translations!;
        Future<void> translationAction(String key) async {
          final row = find.descendant(of: find.byType(ProjectCommentThreadCard),
            matching: find.byKey(ValueKey('comment_translation_text_${message.id}')));
          final actions = find.descendant(
            of: row,
            matching: find.byTooltip('Comment actions'),
          );
          await wait(
            () => actions.evaluate().isNotEmpty,
            'Comment translation actions did not finish rendering',
          );
          await tap(actions.first);
          await tap(find.byKey(ValueKey(key)));
        }

        Future<void> translationOption(String key) async {
          final expectedAutomatic = !translations.automatic;
          await translationAction('comment_translation_options_${message.id}');
          await tap(find.byKey(ValueKey(key)));
          await tester.pump(const Duration(milliseconds: 300));
          if (find.text('Turn on').evaluate().isNotEmpty) {
            await tap(find.text('Turn on'));
          }
          if (key == 'comment_translation_auto') {
            await wait(
              () => translations.automatic == expectedAutomatic,
              'Automatic translation preference did not settle',
            );
          }
        }

        await translationOption('comment_translation_language_ja');
        await wait(
          () => translations.languageOverride == 'ja',
          'Translation settings did not settle',
        );
        await wait(
          () => !translations
              .entry(translations.request(thread.id, message.id, 'en'))
              .busy,
          'Translation cache lookup still running',
        );
        await translationAction('comment_translate_${message.id}');
        await wait(
          () =>
              translations
                  .entry(translations.request(thread.id, message.id, 'en'))
                  .text !=
              null,
          'Real Japanese language override translation did not complete',
        );
        await shot('live-translation');
        await translationOption('comment_translation_auto');
        expect(translations.automatic, true);
        await tester.pump(const Duration(seconds: 1));
        await translationOption('comment_translation_auto');
        expect(translations.automatic, false);
        final beforeAssistance = network.suggestions;
        final before = editor.stateDigest;
        final askAboutSelectedMessage = find.descendant(of: find.byType(ProjectCommentThreadCard),
          matching: find.byKey(ValueKey('comment_ask_ai_${message.id}')));
        await tap(askAboutSelectedMessage);
        await wait(
          () =>
              find.text('Ask again').evaluate().isNotEmpty ||
              find
                  .byKey(const Key('comment_assistance_suggestion'))
                  .evaluate()
                  .isNotEmpty,
          'Saved suggestion lookup did not settle',
        );
        if (find.text('Ask again').evaluate().isNotEmpty) {
          await tap(find.text('Ask again'));
        }
        await wait(
          () => find
              .byKey(const Key('comment_assistance_suggestion'))
              .evaluate()
              .isNotEmpty,
          'Real OpenAI suggestion unavailable',
          seconds: 90,
        );
        expect(network.suggestions, lessThanOrEqualTo(beforeAssistance + 1));
        expect(editor.stateDigest, before);
        expect(find.text('Private chat'), findsOneWidget);
        expect(
          find.byKey(const Key('comment_assistance_context')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('comment_assistance_reply')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('project_comment_count')), findsOneWidget);
        await shot('live-suggestion');
        await tap(find.byTooltip('Back to comments'));
        await closeEditor();
        // Same real account, new editor opening, all sockets blocked at the boundary.
        network.offline = true;
        final calls = network.suggestions;
        await open();
        comments = timeline().comments!;
        expect(comments.isCloud, true);
        comments.openThread(thread.id);
        await tester.pump();
        await translationAction('comment_translate_${message.id}');
        await wait(
          () =>
              comments.translations!
                  .entry(
                    comments.translations!.request(thread.id, message.id, 'en'),
                  )
                  .text !=
              null,
          'Saved translation did not restore offline',
        );
        expect(network.suggestions, calls);
        await tap(askAboutSelectedMessage);
        await wait(
          () => find
              .byKey(const Key('comment_assistance_suggestion'))
              .evaluate()
              .isNotEmpty,
          'Saved answer not restored offline',
        );
        expect(network.suggestions, calls);
        expect(comments.composer.text, 'PRIVATE LIVE MAIN DRAFT');
        expect(comments.replyComposer.text, 'PRIVATE LIVE REPLY DRAFT');
        await shot('live-saved-offline');
        await tap(find.byTooltip('Back to comments'));
        network.offline = false;
        comments.openThread(thread.id);
        editor.selectClipForInspector('qa-other-clip');
        await tester.pump(const Duration(seconds: 5));
        await tap(askAboutSelectedMessage);
        await wait(
          () => find
              .byKey(const Key('comment_assistance_suggestion'))
              .evaluate()
              .isNotEmpty,
          'Saved suggestion missing',
        );
        expect(network.suggestions, calls);
        final musicBefore = editor.snapshot();
        final digestBefore = editor.stateDigest;
        await tap(find.byKey(const Key('comment_suggestion_use')));
        await shot('live-after-use');
        await wait(
          () => find
              .byKey(const Key('comment_suggestion_preview'))
              .evaluate()
              .isNotEmpty,
          'Real V3 did not produce a reviewable preview',
          seconds: 150,
        );
        expect(editor.stateDigest, digestBefore);
        expect(network.planning, 1);
        await shot('live-preview');
        debugPrint('[LiveQA] phase=preview');
        await tap(find.byKey(const Key('comment_suggestion_apply')));
        await shot('live-after-apply');
        await wait(
          () => find
              .byKey(const Key('comment_suggestion_undo'))
              .evaluate()
              .isNotEmpty,
          'Real prepared action did not complete',
          seconds: 90,
        );
        debugPrint('[LiveQA] phase=applied');
        expect(network.planning, 1);
        final applied = editor.snapshot();
        final rowsBefore = musicBefore['rows'] as List,
            rowsAfter = applied['rows'] as List;
        expect(rowsAfter[0]['gain_ui'], isNot(rowsBefore[0]['gain_ui']));
        expect(rowsAfter[1]['gain_ui'], rowsBefore[1]['gain_ui']);
        expect(applied['undo_depth'], (musicBefore['undo_depth'] as int) + 1);
        await shot('live-applied');
        await tap(find.byKey(const Key('comment_suggestion_undo')));
        await wait(
          () =>
              (editor.snapshot()['rows'] as List)[0]['gain_ui'] ==
              rowsBefore[0]['gain_ui'],
          'Undo failed',
        );
        await tap(find.byTooltip('Back to comments'));
        await editor.redo();
        expect(
          (editor.snapshot()['rows'] as List)[0]['gain_ui'],
          rowsAfter[0]['gain_ui'],
        );
        debugPrint('[LiveQA] phase=redo');
        // Verify durable musical edits before playback applies existing volume automation.
        var savedGain = (await ProjectManager.readProjectJson(
          directory,
        ))['rowStates'][0]['gain'];
        for (var i = 0; i < 100 && savedGain != rowsAfter[0]['gain_ui']; i++) {
          await tester.pump(const Duration(milliseconds: 100));
          savedGain = (await ProjectManager.readProjectJson(
            directory,
          ))['rowStates'][0]['gain'];
        }
        expect(savedGain, rowsAfter[0]['gain_ui']);
        await closeEditor();
        await open();
        expect(
          (editor.snapshot()['rows'] as List)[0]['gain_ui'],
          rowsAfter[0]['gain_ui'],
        );
        debugPrint('[LiveQA] phase=durable-reopen');
        await JuceAudioEngine.seekTransport(2.2);
        final diagnostics = await JuceAudioEngine.getEngineDiagnostics();
        expect(await JuceAudioEngine.play(), true);
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        final position = await JuceAudioEngine.getTransportSeconds();
        expect(position, greaterThan(2.4));
        expect(
          (await JuceAudioEngine.getEngineDiagnostics()).realtimeCallbackCount,
          greaterThan(diagnostics.realtimeCallbackCount),
        );
        await JuceAudioEngine.pause();
        // A posted reply is durable offline; explicit retry delivers it once.
        network.offline = true;
        comments = timeline().comments!;
        comments.openThread(thread.id);
        comments.replyComposer.text = 'Native offline reply 한국어 🎵';
        expect(await comments.post(reply: true), true);
        final posted = comments.selectedThread!.messages.last.id;
        expect(comments.canRetryCloud, true);
        await closeEditor();
        await open();
        comments = timeline().comments!;
        expect(
          comments.threads.expand((t) => t.messages).any((m) => m.id == posted),
          true,
        );
        network.offline = false;
        await comments.retryCloudComments();
        await wait(
          () => !comments.canRetryCloud,
          'Explicit live retry did not settle',
        );
        await tester.pump(const Duration(seconds: 3));
        await closeEditor();
        await open();
        expect(
          timeline().comments!.threads
              .expand((t) => t.messages)
              .any((m) => m.id == posted),
          true,
        );
        final result = {
          'native': true,
          'cloud_music_mode': 'manual',
          'password_login': true,
          'real_cloud_comments': true,
          'real_openai': true,
          'manual_translation_and_offline_cache': true,
          'japanese_language_override': true,
          'automatic_translation_toggle': true,
          'assistance_requests_this_run': network.suggestions,
          'saved_offline_zero_requests': true,
          'offline_post_restart_retry': true,
          'real_v3_preview': true,
          'preview_read_only': true,
          'correct_target_with_other_clip_selected': true,
          'apply_once': true,
          'undo_redo_save_reopen': true,
          'advancing_playback': position,
        };
        const output = String.fromEnvironment('PRO11_VISUAL_EVIDENCE');
        if (output.isNotEmpty) {
          await File('$output/result.json').writeAsString(jsonEncode(result));
        }
        expect(tester.takeException(), isNull);
      } finally {
        network.offline = false;
        await JuceAudioEngine.pause();
        await closeEditor();
        users.dispose();
        entitlement.dispose();
        auth.dispose();
        PathProviderPlatform.instance = oldPaths;
        HttpOverrides.global = oldHttp;
        ProjectManager.setRootDirectoryForTesting(null);
        await binding.setSurfaceSize(null);
      }
    },
    skip: configPath.isEmpty,
    timeout: const Timeout(Duration(minutes: 8)),
  );

  testWidgets(
    'ordinary shared Owner and Viewer show settings and the same discussion',
    (tester) async {
      final private = File(configPath).parent;
      final config = jsonDecode(await File(configPath).readAsString()) as Map;
      final accounts = {
        for (final account in (config['accounts'] as List).cast<Map>())
          account['label'] as String: account,
      };
      final state = jsonDecode(
        await File('${private.path}/live-library-state.private.json')
            .readAsString(),
      ) as Map;
      final publication = state['publication'] as Map;
      final ownerDirectory = Directory(state['directory'] as String);
      expect(
        ownerDirectory.path.startsWith(
          '${private.path}/live-library/projects/',
        ),
        true,
      );
      final root = Directory('${private.path}/viewer-native');
      for (final name in ['tmp', 'documents', 'support', 'downloads']) {
        await Directory('${root.path}/$name').create(recursive: true);
      }
      final previousPaths = PathProviderPlatform.instance,
          previousHttp = HttpOverrides.current;
      PathProviderPlatform.instance = _Paths(root.path);
      final network = _Network();
      HttpOverrides.global = network;
      final library = Directory('${private.path}/live-library/projects');
      ProjectManager.setRootDirectoryForTesting(library);
      SharedPreferences.setMockInitialValues({
        for (final account in accounts.values)
          'mixroom.daw_onboarding.seen.v1.${account['user_id']}': true,
        'mixroom.cloud_sync.mode.v1': 'manual',
      });
      PlatformCapabilities.debugResetForCurrentPlatform();
      await LiquidGlassWidgets.initialize();
      await binding.setSurfaceSize(const Size(1387, 969));
      final auths = <String, AuthService>{};
      final users = <String, AppUserService>{};
      final entitlements = <String, EntitlementService>{};
      final music = CloudProjectService();
      final capture = GlobalKey();
      CloudDownloadOperation? download;
      Future<void> wait(bool Function() done, String reason) async {
        for (var i = 0; i < 600; i++) {
          if (done()) return;
          await tester.pump(const Duration(milliseconds: 100));
        }
        fail(reason);
      }

      Future<void> tap(Finder finder) async {
        await wait(
          () => finder.hitTestable().evaluate().isNotEmpty,
          'Missing control: ${finder.describeMatch(Plurality.many)}',
        );
        await tester.ensureVisible(finder.first);
        await tester.pump(const Duration(milliseconds: 250));
        await tester.tap(finder.first);
        await tester.pump(const Duration(milliseconds: 200));
      }

      void type(Finder finder, String text) {
        final editable = find.descendant(
          of: finder,
          matching: find.byType(EditableText),
        );
        tester
            .state<EditableTextState>(editable.first)
            .updateEditingValue(
              TextEditingValue(
                text: text,
                selection: TextSelection.collapsed(offset: text.length),
              ),
            );
      }

      AudioCanvasTimeline timeline() =>
          tester.widget<AudioCanvasTimeline>(find.byType(AudioCanvasTimeline));
      Future<void> shot(String name) async {
        const output = String.fromEnvironment('PRO11_VISUAL_EVIDENCE');
        if (output.isEmpty) return;
        await tester.pump(const Duration(milliseconds: 200));
        final image =
            await (capture.currentContext!.findRenderObject()
                    as RenderRepaintBoundary)
                .toImage(pixelRatio: 1);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        await Directory(output).create(recursive: true);
        await File('$output/$name.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
      }

      Future<void> close() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 500));
      }

      Future<void> open(
        String actor,
        Directory directory, {
        DawProjectAccessContext? access,
      }) async {
        await tester.pumpWidget(
          RepaintBoundary(
            key: capture,
            child: buildIntegrationTestApp(
              authServiceOverride: auths[actor],
              appUserServiceOverride: users[actor],
              entitlementServiceOverride: entitlements[actor],
              home: AudioEditorScreen(
                mode: 'Pro',
                projectDir: directory,
                projectAccess: access,
                requiresSharedAccess: access != null,
              ),
            ),
          ),
        );
        await wait(
          () =>
              find.byType(AudioCanvasTimeline).evaluate().isNotEmpty &&
              timeline().comments?.ready == true &&
              timeline().comments?.isCloud == true &&
              !timeline().comments!.cloudFetching,
          'Ordinary cloud discussion did not open for $actor',
        );
        await wait(
          () => find.byType(CircularProgressIndicator).evaluate().isEmpty,
          'Music did not finish opening',
        );
        debugPrint('[SharedNativeQA] opened=$actor canPost=${timeline().comments!.canPost} threads=${timeline().comments!.threads.length}');
      }

      Future<void> enableComments(String actor) async {
        await tap(controlWithLabel('Project Settings'));
        if (PlatformCapabilities.current.isDesktop) {
          await tap(find.byKey(const ValueKey('project_settings_sharing')));
        }
        expect(
          find.byKey(const Key('project_comments_toggle')),
          findsOneWidget,
          reason: '$actor must have Comments in ordinary project settings',
        );
        await shot('$actor-settings');
        if (!timeline().comments!.enabled) {
          await tap(find.byKey(const Key('project_comments_toggle')));
        }
        await tap(controlWithLabel('Project Settings'));
        await tap(controlWithLabel('Timeline tool'));
        await tap(find.byKey(const ValueKey('timeline_tool_menu_comment')));
      }

      try {
        for (final actor in ['b', 'a']) {
          final account = accounts[actor]!;
          expect(
            account['email'],
            allOf(startsWith('pro11qa-'), endsWith('@example.invalid')),
          );
          final auth = auths[actor] = AuthService(restoreSessionOnInit: false);
          await auth.signInWithEmail(
            email: account['email'] as String,
            password: account['password'] as String,
          );
          expect(auth.signedInUser?.userId, account['user_id']);
          users[actor] = AppUserService()..bindAuth(auth);
          entitlements[actor] = EntitlementService()..bindAuth(auth);
          await users[actor]!.refresh(force: true);
          await entitlements[actor]!.refresh(force: true);
        }
        await open('b', ownerDirectory);
        await enableComments('b');
        final owner = timeline().comments!;
        expect(owner.canPost, true);
        expect(
          owner.threads,
          isNotEmpty,
          reason: 'Historical shared discussion must survive activation',
        );
        final rootText =
            'Ordinary-build Owner comment ${DateTime.now().toUtc().toIso8601String()} 한국어';
        timeline().onCommentPlacement!(
          1500000,
          0,
          timeline().clips.first.rowIndex,
        );
        type(find.byKey(const Key('project_comment_input')), rootText);
        await tester.pump(const Duration(milliseconds: 250));
        expect(owner.pendingAnchor, isNotNull);
        await shot('owner-before-post');
        await tap(find.byTooltip('Post comment'));
        debugPrint('[SharedNativeQA] owner_post pressed posting=${owner.posting} queued=${owner.canRetryCloud} draftLength=${owner.composer.text.length}');
        await wait(
          () =>
              owner.threads.any(
                (t) => t.messages.any((m) => m.originalText == rootText),
              ) &&
              !owner.canRetryCloud &&
              !owner.posting,
          'Owner comment did not reach the real backend',
        );
        final thread = owner.threads.singleWhere(
          (t) => t.messages.first.originalText == rootText,
        );
        await tester.scrollUntilVisible(
          find.byKey(ValueKey('comment_list_thread_${thread.id}')), 240,
          scrollable: find.descendant(of: find.byType(ProjectCommentsList),
            matching: find.byType(Scrollable)).first, maxScrolls: 100);
        expect(
          find.byKey(ValueKey('comment_list_thread_${thread.id}')),
          findsOneWidget,
        );
        await shot('owner-posted-sidebar');
        await owner.flushDrafts();
        await close();

        final viewerAuth = auths['a']!;
        download = CloudDownloadOperation(viewerAuth);
        final shared = await music.resolveInvitation(
          operation: download,
          groupId: publication['group_id'] as String,
          projectId: publication['project_id'] as String,
        );
        expect(shared.discoveryRole, 'viewer');
        final viewerDirectory = await VerifiedCloudProjectCache(music)
            .downloadAndCommit(
              auth: viewerAuth,
              cloud: shared,
              operation: download,
              audioStrategy: ImportAudioStrategy.keepAsBundled,
            );
        final verified = await music.authorizeDownload(
          project: shared,
          operation: download,
        );
        expect(verified.isViewer, true);
        final project = await ProjectManager.readProjectJson(viewerDirectory);
        final musicBefore = await File('${viewerDirectory.path}/project.json')
            .readAsBytes();
        final access = DawProjectAccessContext.fromAuthorization(
          auth: viewerAuth,
          ownerDisplayName: 'PRO-11 QA B',
          cacheDirectory: viewerDirectory,
          localProjectId: project['projectId'] as String,
          authorization: {
            'owner_user_id': verified.effectiveOwnerId,
            'group_id': verified.groupId,
            'project_id': verified.projectId,
            'revision': verified.revision,
            'role': verified.role,
            'member_kind': verified.memberKind,
          },
        );
        await open('a', viewerDirectory, access: access);
        await enableComments('a');
        var viewer = timeline().comments!;
        expect(timeline().controller!.topControlsState.toolLabel, 'Comment');
        expect(viewer.canPost, true);
        expect(viewer.cloudReader!.canImport, false);
        expect(viewer.cloudReader!.canModerate, false);
        expect(
          viewer.canEditMessage(
            viewer.threads.singleWhere((t) => t.id == thread.id),
            thread.messages.first,
            delete: true,
          ),
          false,
        );
        await tap(find.byTooltip('All Comments'));
        final row = find.byKey(ValueKey('comment_list_thread_${thread.id}'));
        await tester.scrollUntilVisible(row, 240,
          scrollable: find.descendant(of: find.byType(ProjectCommentsList),
            matching: find.byType(Scrollable)).first, maxScrolls: 100);
        await tap(find.descendant(of: row, matching: find.text(rootText)));
        type(
          find.byKey(const Key('project_comment_reply')),
          'Real Viewer reply 한국어',
        );
        await tap(find.byTooltip('Post reply'));
        await wait(
          () =>
              !viewer.posting &&
              !viewer.canRetryCloud &&
              viewer.selectedThread!.messages.length == 2,
          'Viewer reply did not reach the real backend',
        );
        final replyId = viewer.selectedThread!.messages.last.id;
        await shot('viewer-discussion-and-reply');
        network.offline = true;
        timeline().onCommentPlacement!(3000000, null, null);
        type(
          find.byKey(const Key('project_comment_input')),
          'Real Viewer offline comment',
        );
        await tap(find.byTooltip('Post comment'));
        await wait(
          () =>
              !viewer.posting &&
              viewer.selectedThread?.messages.first.originalText ==
                  'Real Viewer offline comment',
          'Viewer comment was not saved offline',
        );
        final offlineId = viewer.selectedThread!.messages.first.id;
        await viewer.flushDrafts();
        await close();
        await open('a', viewerDirectory, access: access);
        viewer = timeline().comments!;
        expect(
          viewer.threads
              .expand((t) => t.messages)
              .where((m) => m.id == offlineId),
          hasLength(1),
        );
        expect(viewer.canRetryCloud, true);
        await shot('viewer-offline-reopen');
        network.offline = false;
        await viewer.retryCloudComments();
        await wait(() => !viewer.canRetryCloud, 'Viewer retry did not settle');
        await viewer.flushDrafts();
        await close();
        expect(
          await File('${viewerDirectory.path}/project.json').readAsBytes(),
          musicBefore,
        );
        await open('b', ownerDirectory);
        final incoming = timeline().comments!;
        for (final id in [replyId, offlineId]) {
          expect(
            incoming.threads.expand((t) => t.messages).where((m) => m.id == id),
            hasLength(1),
          );
        }
        final diagnostics = await JuceAudioEngine.getEngineDiagnostics();
        await JuceAudioEngine.seekTransport(2);
        expect(await JuceAudioEngine.play(), true);
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        final position = await JuceAudioEngine.getTransportSeconds();
        expect(position, greaterThan(2.2));
        expect(
          (await JuceAudioEngine.getEngineDiagnostics()).realtimeCallbackCount,
          greaterThan(diagnostics.realtimeCallbackCount),
        );
        await JuceAudioEngine.pause();
        const output = String.fromEnvironment('PRO11_VISUAL_EVIDENCE');
        if (output.isNotEmpty) {
          await File('$output/ordinary-owner-viewer-result.json').writeAsString(
            jsonEncode({
              'ordinary_configuration_without_comments_override': true,
              'real_sign_in_and_shared_gateway_download': true,
              'owner_and_viewer_settings_toggle': true,
              'historical_discussion_retained': true,
              'immediate_owner_sidebar': true,
              'viewer_reads_owner_and_posts_reply': true,
              'viewer_foreign_delete_and_import_denied': true,
              'viewer_offline_post_reopen_retry_exactly_once': true,
              'owner_reopen_receives_viewer_work': true,
              'viewer_music_bytes_unchanged': true,
              'advancing_playback': position,
            }),
          );
        }
        expect(tester.takeException(), isNull);
      } finally {
        network.offline = false;
        await close();
        download?.dispose();
        music.close();
        for (final service in users.values) {
          service.dispose();
        }
        for (final service in entitlements.values) {
          service.dispose();
        }
        for (final auth in auths.values) {
          auth.dispose();
        }
        PathProviderPlatform.instance = previousPaths;
        HttpOverrides.global = previousHttp;
        ProjectManager.setRootDirectoryForTesting(null);
        await binding.setSurfaceSize(null);
      }
    },
    skip: configPath.isEmpty,
    timeout: const Timeout(Duration(minutes: 6)),
  );
}
