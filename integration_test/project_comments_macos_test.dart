import 'dart:io';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:juce_audio_engine/juce_audio_engine.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/helpers/platform_capabilities.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/project_comment_anchor_resolver.dart';
import 'package:mixroom/helpers/project_comments_controller.dart';
import 'package:mixroom/models/auth_user_profile.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:mixroom/screens/audio_editor.dart';
import 'package:mixroom/screens/audio_timeline_pro.dart';
import 'package:mixroom/widgets/audio_startup_recovery_card.dart';
import 'package:mixroom/widgets/editor_chat_ui.dart';
import 'package:mixroom/widgets/project_comments_ui.dart';
// Use the existing platform seam to isolate all test files from the real library.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/support/cloud_bundle_fixture.dart';
import 'test_harness.dart';

class _SignedOut extends IntegrationTestAuthService {
  @override
  bool get isSignedIn => false;
  @override
  AuthUserProfile? get currentUser => null;
  @override
  AuthUserProfile? get signedInUser => null;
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

class _Offline extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.findProxy = (_) =>
        throw const SocketException('Offline acceptance test');
    return client;
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Native windows schedule their own frames. Do not wait for an artificial
  // pumped frame while AppKit is processing resize/focus changes.
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.benchmarkLive;

  testWidgets('signed-out native editor comments survive close and reopen', (
    tester,
  ) async {
    const mobileVisuals = bool.fromEnvironment(
      'PRO11_FINAL_ACCEPTANCE_VISUALS',
    );
    final previousPlatform = debugDefaultTargetPlatformOverride;
    if (mobileVisuals) {
      addTearDown(() {
        debugDefaultTargetPlatformOverride = previousPlatform;
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.display.resetSize();
        tester.view.display.resetDevicePixelRatio();
        PlatformCapabilities.debugResetForCurrentPlatform();
      });
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(402, 874);
      tester.view.display.devicePixelRatio = 1;
      tester.view.display.size = const Size(402, 874);
      await binding.setSurfaceSize(const Size(402, 874));
    }
    final root = await Directory.systemTemp.createTemp('pro11_native_');
    final paths = PathProviderPlatform.instance;
    final http = HttpOverrides.current;
    PathProviderPlatform.instance = _Paths(root.path);
    HttpOverrides.global = _Offline();
    for (final name in [
      'tmp',
      'documents',
      'support',
      'downloads',
      'projects',
    ]) {
      await Directory('${root.path}/$name').create(recursive: true);
    }
    ProjectManager.setRootDirectoryForTesting(
      Directory('${root.path}/projects'),
    );
    SharedPreferences.setMockInitialValues({
      'mixroom.daw_onboarding.seen.v1.guest': true,
    });
    PlatformCapabilities.debugResetForCurrentPlatform();
    await LiquidGlassWidgets.initialize();
    final directory = await ProjectManager.createNewProjectDir(
      name: 'Comment study',
    );
    await File('${directory.path}/audio/drums.wav').writeAsBytes(
      cloudToneWav(duration: const Duration(seconds: 8), amplitude: .01),
    );
    final project = await ProjectManager.readProjectJson(directory);
    project['tracks'] = [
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
      if (const bool.fromEnvironment('PRO11_SPLIT_ANCHORS_ONLY') ||
          const bool.fromEnvironment('PRO11_DRAFT_PLACEMENT_ONLY'))
        {
          'clipId': 'midi-1',
          'fileName': 'drums.wav',
          'clipType': 'midi',
          'rowIndex': 1,
          'label': 'Synth',
          'offset': 0.0,
          'trimStartMs': 0,
          'trimEndMs': 8000,
          'sourceTempoBpm': 120.0,
          'instrumentId': 'mixroom.basic_synth',
          'instrumentName': 'Basic Synth',
          'midiNotes': [
            {
              'id': 'note',
              'pitch': 60,
              'startBeat': 0.0,
              'lengthBeats': 16.0,
              'velocity': .5,
            },
          ],
        },
    ];
    project['master']['gain'] = 0.0;
    await ProjectManager.writeProjectJson(directory, project);
    final auth = _SignedOut();
    final captureKey = GlobalKey();
    final editor = AudioEditorEvaluationController();

    Future<void> waitFor(bool Function() ready, String reason) async {
      for (var i = 0; i < 250; i++) {
        if (ready()) return;
        await tester.pump(const Duration(milliseconds: 100));
      }
      fail(reason);
    }

    Future<void> tap(Finder finder) async {
      await waitFor(
        () => finder.hitTestable().evaluate().isNotEmpty,
        'Control did not become hit-testable: $finder',
      );
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.tap(finder);
      await tester.pump(const Duration(milliseconds: 50));
    }

    Future<void> auditStep(String label, Future<void> Function() action) async {
      debugPrint('[CommentsNativeAudit] begin=$label');
      await action().timeout(const Duration(seconds: 20));
      debugPrint('[CommentsNativeAudit] complete=$label');
    }

    AudioCanvasTimeline timeline() =>
        tester.widget<AudioCanvasTimeline>(find.byType(AudioCanvasTimeline));
    Finder projectSettingsControl() => find.byWidgetPredicate(
      (widget) =>
          widget is Semantics &&
          widget.properties.identifier == 'daw.project_settings',
    );
    Finder timelineToolControl() => find.byWidgetPredicate(
      (widget) =>
          widget is Semantics && widget.properties.label == 'Timeline tool',
    );
    Future<void> open({Directory? from}) async {
      await tester.pumpWidget(
        RepaintBoundary(
          key: captureKey,
          child: buildIntegrationTestApp(
            authServiceOverride: auth,
            theme: mobileVisuals
                ? ThemeData(platform: TargetPlatform.iOS)
                : null,
            home: AudioEditorScreen(
              mode: 'edit',
              projectDir: from ?? directory,
              evaluationController: editor,
            ),
          ),
        ),
      );
      await waitFor(
        () =>
            find.byType(AudioCanvasTimeline).evaluate().isNotEmpty &&
            timeline().comments?.ready == true,
        'Editor comments did not become ready',
      );
      expect(find.byType(AudioStartupRecoveryCard), findsNothing);
      await waitFor(
        () => find.byType(CircularProgressIndicator).evaluate().isEmpty,
        'Music restoration did not finish',
      );
      final diagnostics = await JuceAudioEngine.getEngineDiagnostics();
      expect(diagnostics.clipCount, greaterThan(0));
    }

    Future<void> capture(String name) async {
      const output = String.fromEnvironment('PRO11_VISUAL_EVIDENCE');
      if (output.isEmpty) return;
      await tester.pump(const Duration(milliseconds: 50));
      final boundary =
          captureKey.currentContext!.findRenderObject()
              as RenderRepaintBoundary;
      final picture = await boundary.toImage(pixelRatio: 1);
      final bytes = await picture.toByteData(format: ui.ImageByteFormat.png);
      picture.dispose();
      await Directory(output).create(recursive: true);
      await File('$output/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    }

    void type(Finder field, String text) {
      final editable = find.descendant(
        of: field,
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
    }

    try {
      await open();
      if (const bool.fromEnvironment('PRO186_TOOL_MODE_ACCEPTANCE')) {
        final comments = timeline().comments!;
        final input = find.byKey(const Key('project_comment_input'));
        Finder aiBar() => find.byWidgetPredicate((w) => w.runtimeType.toString() == '_ChatBar');
        Future<void> choose(String tool) async {
          await tap(timelineToolControl());
          await tap(find.byKey(ValueKey('timeline_tool_menu_$tool')));
          await tester.pump(const Duration(milliseconds: 300));
        }
        Future<void> openSettings() async {
          await tap(projectSettingsControl());
          if (PlatformCapabilities.current.isDesktop) {
            await tap(find.byKey(const ValueKey('project_settings_sharing')));
          }
        }
        expect(comments.enabled, isFalse);
        await choose('comment');
        expect(comments.enabled, isTrue);
        expect(input, findsOneWidget);
        expect(aiBar(), findsNothing);
        await openSettings();
        final dynamic toggle = tester.widget(find.byKey(const Key('project_comments_toggle')));
        expect(toggle.value, isTrue);
        await tap(projectSettingsControl());
        timeline().onCommentPlacement!(1500000, 0, 0);
        type(input, 'Visible while I use AI chat');
        expect(await comments.post(), isTrue);
        final pin = find.byKey(ValueKey('comment_pin_${comments.threads.single.id}'));
        comments.closeSurface();
        timeline().onCommentPlacement!(2500000, 0, 0);
        type(input, 'Keep this comment draft');
        final anchor = comments.pendingAnchor;
        await choose('pencil');
        expect(comments.enabled, isTrue);
        expect(input, findsNothing);
        expect(aiBar(), findsOneWidget);
        expect(pin, findsOneWidget);
        expect(comments.composer.text, 'Keep this comment draft');
        expect(comments.pendingAnchor, anchor);
        await tap(projectSettingsControl());
        if (PlatformCapabilities.current.isDesktop) {
          await tap(find.byKey(const ValueKey('project_settings_sharing')));
        }
        await tap(find.byKey(const Key('project_comments_toggle')));
        expect(comments.enabled, isFalse);
        await tap(find.byKey(const Key('project_comments_toggle')));
        expect(comments.enabled, isTrue);
        await tap(projectSettingsControl());
        expect(timeline().controller!.topControlsState.toolLabel, 'Select');
        expect(aiBar(), findsOneWidget);
        await tap(find.text('Type...').first);
        await waitFor(() => find.byType(TextField).evaluate().isNotEmpty,
          'AI chat did not open with comments visible');
        type(find.byType(TextField).first, 'Keep this AI draft');
        await choose('comment');
        expect(input, findsOneWidget);
        expect(comments.composer.text, 'Keep this comment draft');
        await choose('pencil');
        final dynamic bar = tester.widget(aiBar());
        expect((bar.controller as TextEditingController).text, 'Keep this AI draft');
        final focus = tester.widget<Focus>(find.byWidgetPredicate((w) =>
          w is Focus && w.focusNode?.debugLabel == 'Audio timeline')).focusNode!;
        focus.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
        await tester.pump(const Duration(milliseconds: 300));
        expect((bar.focusNode as FocusNode).hasFocus, isTrue);
        expect(comments.enabled, isTrue);
        await capture('comments-visible-ai-chat');
        expect(tester.takeException(), isNull);
        debugPrint('[PRO186ToolModeAcceptance] permanentTool=true autoEnable=true '
          'toggleIndependent=true aiChatWithComments=true draftsPreserved=true chatShortcut=true');
        return;
      }
      if (const bool.fromEnvironment('PRO11_DRAFT_PLACEMENT_ONLY')) {
        await tap(timelineToolControl());
        await tap(find.byKey(const ValueKey('timeline_tool_menu_comment')));
        final comments = timeline().comments!;
        final input = find.byKey(const Key('project_comment_input'));
        final secondLane = timeline().rows[1].rowId.toString();
        final firstLane = timeline().rows[0].rowId.toString();
        await tap(find.text(timeline().rows[1].name).first);
        await tap(input);
        expect((comments.pendingAnchor as TimelineCommentAnchor).laneRef, secondLane);
        expect(comments.pendingContext!.laneRef, secondLane);
        await capture('native-draft-second-row');

        // Row selection can change while a software keyboard retains focus.
        // Exercise the production callback without relying on focus loss.
        timeline().onSelectRow(0);
        await tester.pump();
        expect(comments.pendingAnchor, isNull);
        expect(comments.draftPinVisible, false);
        type(input, 'Keep this row');
        await tester.pump();
        expect((comments.pendingAnchor as TimelineCommentAnchor).laneRef, firstLane);
        final writtenAnchor = comments.pendingAnchor;
        timeline().onSelectRow(1);
        await tester.pump();
        expect(comments.pendingAnchor, writtenAnchor);
        expect(comments.composer.text, 'Keep this row');
        expect(comments.draftPinVisible, false);
        type(input, '');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        expect(comments.pendingAnchor, isNull);

        await tap(find.text(timeline().rows[1].name).first);
        await tap(timelineToolControl());
        await tap(find.byKey(const ValueKey('timeline_tool_menu_comment')));
        tester.widget<Focus>(find.byWidgetPredicate((widget) => widget is Focus &&
          widget.focusNode?.debugLabel == 'Audio timeline')).focusNode!.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect((comments.pendingAnchor as TimelineCommentAnchor).laneRef, secondLane);
        expect(comments.pendingContext!.laneRef, secondLane);
        await capture('native-keyboard-draft-second-row');
        FocusManager.instance.primaryFocus?.unfocus();
        comments.dismissDraft();
        await tester.pump();
        expect(comments.pendingAnchor, isNull);
        tester.widget<Focus>(find.byWidgetPredicate((widget) => widget is Focus &&
          widget.focusNode?.debugLabel == 'Audio timeline')).focusNode!.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
        await tester.pump();
        expect((comments.pendingAnchor as TimelineCommentAnchor).laneRef, secondLane);
        FocusManager.instance.primaryFocus?.unfocus();
        comments.dismissDraft();
        await tester.pump();
        expect(comments.threads, isEmpty);
        expect(tester.takeException(), isNull);
        debugPrint('[CommentsDraftPlacement] composer, Enter and C use selected row; '
          'empty placement clears, authored draft retains target; no comments posted');
        return;
      }
      if (const bool.fromEnvironment('PRO11_SPLIT_ANCHORS_ONLY')) {
        await tap(projectSettingsControl());
        if (PlatformCapabilities.current.isDesktop) {
          await tap(find.byKey(const ValueKey('project_settings_sharing')));
        }
        await tap(find.byKey(const Key('project_comments_toggle')));
        await waitFor(
          () => timeline().comments!.enabled,
          'Comments not enabled',
        );
        await tap(projectSettingsControl());
        ({int index, int timeUs})? locate(ProjectCommentThread thread) =>
            resolveCommentClipAnchor(
              thread.anchor as ClipCommentAnchor,
              timeline().clips.map(timeline().commentGeometry!),
            );
        for (final id in ['drums-1', 'midi-1']) {
          var view = timeline();
          var index = view.clips.indexWhere((clip) => clip.clipId == id);
          expect(index, greaterThanOrEqualTo(0));
          final comments = view.comments!;
          view.onCommentPlacement!(6000000, index, view.clips[index].rowIndex);
          comments.composer.text = 'Follow $id / 한국어';
          expect(await comments.post(), true);
          final root = comments.threads.last;
          final originalContext = root.creationContext.toJson();
          final beforeCount = view.clips.length;
          await view.onCutClipAt!(index, 4000);
          await tester.pump(const Duration(milliseconds: 200));
          expect(timeline().clips.length, beforeCount + 1);
          final left = timeline().clips.firstWhere((clip) => clip.clipId == id);
          expect(left.commentSource, isNotNull);
          expect(locate(root)!.timeUs, 6000000);
          final rightId = timeline().clips[locate(root)!.index].clipId;
          final firstSource = left.commentSource!.toJson();
          await editor.undo();
          await tester.pump();
          expect(timeline().clips.length, beforeCount);
          expect(
            timeline().clips
                .firstWhere((clip) => clip.clipId == id)
                .commentSource,
            isNull,
          );
          expect(locate(root)!.timeUs, 6000000);
          await editor.redo();
          await tester.pump();
          expect(
            timeline().clips
                .firstWhere((clip) => clip.clipId == id)
                .commentSource!
                .toJson(),
            firstSource,
          );
          index = timeline().clips.indexWhere((clip) => clip.clipId == rightId);
          await timeline().onMoveClipCommit(
            index,
            12000,
            timeline().clips[index].rowIndex,
          );
          await tester.pump();
          expect(locate(root)!.timeUs, 14000000);
          expect(timeline().commentLocation!(root), contains('0:14.000'));
          view = timeline();
          view.onCommentPlacement!(13000000, index, view.clips[index].rowIndex);
          comments.composer.text = 'New child $id';
          expect(await comments.post(), true);
          final childThread = comments.threads.last;
          expect(
            (childThread.anchor as ClipCommentAnchor).clipRef,
            isNot(view.clips[index].clipId),
          );
          expect(locate(childThread)!.timeUs, 13000000);
          // The old source point is exactly the second split boundary.
          await timeline().onCutClipAt!(index, 14000);
          await tester.pump();
          expect(locate(root)!.timeUs, 14000000);
          final finalId = timeline().clips[locate(root)!.index].clipId;
          expect(finalId, isNot(rightId));
          expect(timeline().clips[locate(childThread)!.index].clipId, rightId);
          final sourceAfter = timeline()
              .clips[locate(root)!.index]
              .commentSource!
              .toJson();
          final finalIndex = locate(root)!.index;
          expect(
            await timeline().onStepDuplicateClips!([finalIndex], 18000),
            true,
          );
          await tester.pump();
          expect(timeline().clips.last.commentSource, isNull);
          expect(timeline().clips[locate(root)!.index].clipId, finalId);
          await editor.undo();
          await tester.pump();
          await editor.deleteClip(finalId);
          await tester.pump();
          expect(locate(root), isNull);
          await editor.undo();
          await tester.pump();
          expect(
            timeline().clips[locate(root)!.index].commentSource!.toJson(),
            sourceAfter,
          );
          expect(root.creationContext.toJson(), originalContext);
          await comments.flushDrafts();
          // Widget disposal is not the editor's Save/Back action. Let the normal
          // debounced music autosave commit before simulating an app restart.
          await waitFor(() {
            try {
              final saved = jsonDecode(
                File('${directory.path}/project.json').readAsStringSync(),
              ) as Map;
              return (saved['tracks'] as List).any(
                (track) =>
                    track['clipId'] == finalId &&
                    track['commentSource']?['anchorId'] ==
                        sourceAfter['anchorId'],
              );
            } catch (_) {
              return false;
            }
          }, 'Split music and annotation identities did not autosave');
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 500));
          await JuceAudioEngine.shutdown();
          await open();
          final restored = timeline().comments!.threads.firstWhere(
            (thread) => thread.id == root.id,
          );
          expect(locate(restored)!.timeUs, 14000000);
          expect(restored.creationContext.toJson(), originalContext);
          expect(
            timeline().clips[locate(restored)!.index].commentSource!.toJson(),
            sourceAfter,
          );
          // Persisted command replay must retain both source-span generations.
          await editor.undo();
          await tester.pump();
          expect(timeline().clips[locate(restored)!.index].clipId, rightId);
          await editor.redo();
          await tester.pump();
          expect(timeline().clips[locate(restored)!.index].clipId, finalId);
          expect(
            timeline().clips[locate(restored)!.index].commentSource!.toJson(),
            sourceAfter,
          );
          timeline().controller!.revealComment(
            14000,
            timeline().clips[locate(restored)!.index].rowIndex,
          );
          await tester.pump(const Duration(milliseconds: 250));
          expect(
            find.byKey(ValueKey('comment_pin_${root.id}')),
            findsOneWidget,
          );
        }
        expect(timeline().comments!.threads.length, 4);
        await JuceAudioEngine.seekTransport(2.2);
        final before = await JuceAudioEngine.getEngineDiagnostics();
        expect(await JuceAudioEngine.play(), true);
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        final after = await JuceAudioEngine.getEngineDiagnostics();
        final position = await JuceAudioEngine.getTransportSeconds();
        expect(position, greaterThan(2.4));
        expect(
          after.realtimeCallbackCount,
          greaterThan(before.realtimeCallbackCount),
        );
        await JuceAudioEngine.pause();
        debugPrint(
          '[ProjectCommentsSplitAcceptance] audio+midi split/move/repeat/duplicate/delete '
          'save/reopen/persisted-undo-redo passed; threads=4 clips=${after.clipCount} '
          'position=$position callbacks=${after.realtimeCallbackCount - before.realtimeCallbackCount}',
        );
        expect(tester.takeException(), isNull);
        return;
      }
      await tap(find.text('Type...').first);
      await waitFor(() => find.byType(TextField).evaluate().isNotEmpty,
        'AI composer did not open before entering its preserved draft');
      final ai = find.byType(TextField).first;
      // Keep the existing AI draft intact across enabling and disabling Comments.
      type(ai, 'Keep this AI draft');
      if (mobileVisuals) {
        await tap(
          find.byWidgetPredicate(
            (widget) =>
                widget is EditorChatHeaderAction && widget.label == 'Close',
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
      }
      await tap(projectSettingsControl());
      if (PlatformCapabilities.current.isDesktop) {
        await tap(find.byKey(const ValueKey('project_settings_sharing')));
      }
      if (mobileVisuals) await capture('diagnostic-settings-tap');
      await waitFor(
        () => find
            .byKey(const Key('project_comments_toggle'))
            .evaluate()
            .isNotEmpty,
        'Comments must be available in local project settings',
      );
      await tester.pump(const Duration(milliseconds: 350));
      await capture('native-settings');
      await tap(find.byKey(const Key('project_comments_toggle')));
      await tester.pump(const Duration(milliseconds: 300));
      await waitFor(
        () => timeline().comments!.enabled,
        'Switch did not enable Comments',
      );
      await capture('native-enabled');
      await tap(projectSettingsControl());
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const Key('project_comment_input')), findsNothing);
      final comments = timeline().comments!;
      await tap(timelineToolControl());
      await tester.pump(const Duration(milliseconds: 250));
      await tap(find.byKey(const ValueKey('timeline_tool_menu_comment')));
      await waitFor(
        () => timeline().controller!.topControlsState.toolLabel == 'Comment',
        'Comment tool did not become active',
      );
      expect(find.byKey(const Key('project_comment_input')), findsOneWidget);
      if (!mobileVisuals) {
        final musicBefore = jsonEncode(editor.snapshot());
        timeline().onCopyClips!([0]);
        tester.widget<Focus>(find.byWidgetPredicate((w) =>
          w is Focus && w.focusNode?.debugLabel == 'Audio timeline')).focusNode!.requestFocus();
        await tester.pump();
        for (final key in [LogicalKeyboardKey.keyV, LogicalKeyboardKey.keyB,
          LogicalKeyboardKey.keyZ]) {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
          await tester.sendKeyEvent(key);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        }
        for (final key in [LogicalKeyboardKey.keyR, LogicalKeyboardKey.keyM,
          LogicalKeyboardKey.keyS, LogicalKeyboardKey.keyD]) {
          await tester.sendKeyEvent(key);
        }
        await tester.pump(const Duration(milliseconds: 300));
        expect(jsonEncode(editor.snapshot()), musicBefore,
          reason: 'Comment keyboard interactions must not mutate music');
        expect(timeline().isRecording, false);
        await capture('native-comment-shortcuts');
      }
      // Use the production semantic placement boundary; tap behavior is covered
      // separately by the timeline gesture regression test.
      timeline().onCommentPlacement!(1500000, 0, 0);
      await tester.pump();
      type(
        find.byKey(const Key('project_comment_input')),
        'How about we make the drums hit harder?',
      );
      await tester.pump();
      await tap(find.byTooltip('Post comment'));
      await waitFor(
        () => comments.threads.length == 1 && !comments.posting,
        'The local comment was not committed',
      );
      FocusManager.instance.primaryFocus?.unfocus();
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await capture('native-thread');
      if (!mobileVisuals) {
        final postedRow = find.byKey(
          ValueKey('comment_list_thread_${comments.threads.first.id}'),
        );
        expect(find.byType(ProjectCommentsList), findsOneWidget);
        expect(postedRow, findsOneWidget,
          reason: 'Posting opens the sidebar, so its comment must be visible immediately.');
        await tap(find.byTooltip('Filter comments'));
        await tester.pump(const Duration(milliseconds: 250));
        await tap(find.widgetWithText(CheckedPopupMenuItem<String>, 'All'));
        await tester.pump(const Duration(milliseconds: 250));
        expect(postedRow, findsOneWidget,
          reason: 'All must show posted comments while their thread card is open.');
        expect(find.byType(ProjectCommentThreadCard), findsOneWidget);
        await capture('native-posted-sidebar-all');
      }
      type(find.byKey(const Key('project_comment_reply')), '좋아요, 여기서 바꿔 봅시다.');
      await tester.pump();
      await waitFor(() => find.byKey(const Key('project_comment_reply_send')).evaluate().isNotEmpty,
        'Reply text did not reveal its send action');
      expect(tester.widget<IconButton>(find.byKey(
        const Key('project_comment_reply_send'))).color, ProjectCommentStyle.blue);
      await capture('native-reply-ready');
      await tap(find.byTooltip('Post reply'));
      await waitFor(
        () => comments.threads.first.messages.length == 2 && !comments.posting,
        'The local reply was not committed',
      );
      await capture('native-replied-thread');
      await tap(find.descendant(of: find.byType(ProjectCommentThreadCard),
        matching: find.byTooltip('Resolve comment')));
      await waitFor(() => comments.threads.first.status == ProjectCommentStatus.resolved && !comments.posting,
        'The native thread did not resolve');
      await capture('native-resolved-thread');
      await tap(find.descendant(of: find.byType(ProjectCommentThreadCard),
        matching: find.byTooltip('Reopen comment')));
      await waitFor(() => comments.threads.first.status == ProjectCommentStatus.open && !comments.posting,
        'The native thread did not reopen');
      await tap(find.byTooltip('All Comments'));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await capture('native-all-comments');
      if (const bool.fromEnvironment('PRO11_VISUAL_AUDIT')) {
        final existingPin = find.byKey(ValueKey('comment_pin_${comments.threads.first.id}'));
        final avatar = find.descendant(of: existingPin,
          matching: find.byType(ProjectCommentAvatar));
        final restingFace = tester.getSize(avatar);
        expect(tester.widget<ProjectCommentPin>(existingPin).selected, isFalse);
        final pinBounds = tester.getRect(existingPin);
        // Real gestures through the production canvas, including the blank
        // area below all lanes which previously flattened the short marker.
        await tester.tapAt(Offset(pinBounds.center.dx + 80, pinBounds.top + 30));
        await tester.pump(const Duration(milliseconds: 200));
        expect(comments.pendingAnchor, isA<ClipCommentAnchor>());
        await capture('native-row-draft');
        comments.closeSurface();
        await comments.flushDrafts();
        await tester.pump(const Duration(milliseconds: 200));
        final canvas = tester.getRect(find.byType(AudioCanvasTimeline));
        await tester.tapAt(Offset(pinBounds.center.dx + 140,
          (pinBounds.bottom + 100).clamp(canvas.top + 40, canvas.bottom - 80)));
        await tester.pump(const Duration(milliseconds: 200));
        expect(comments.pendingAnchor, isA<TimelineCommentAnchor>());
        expect((comments.pendingAnchor as TimelineCommentAnchor).laneRef, isNull);
        expect(tester.getSize(avatar), restingFace);
        expect(tester.widget<ProjectCommentPin>(existingPin).selected, isFalse);
        await capture('native-below-rows-draft');
        comments.closeSurface();
        await comments.flushDrafts();
        await tester.pump(const Duration(milliseconds: 200));
      }
      if (const bool.fromEnvironment('PRO11_VISUAL_AUDIT')) {
        if (mobileVisuals) {
          tester.view.physicalSize = const Size(1387, 969);
          tester.view.display.size = const Size(1387, 969);
        }
        await binding.setSurfaceSize(const Size(1387, 969));
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        final texts = [
          'I want the guitar track to loop from here.',
          'Let’s have some reverbs at the end.',
          'Yes I also agree with Samuel.',
          'I think we could sample this part from here',
          'to here.',
        ];
        for (var i = 0; i < texts.length; i++) {
          timeline().onCommentPlacement!((2500 + i * 1000) * 1000, 0, 0);
          comments.composer.text = texts[i];
          expect(await comments.post(), true);
        }
        FocusManager.instance.primaryFocus?.unfocus();
        comments.closeSurface();
        comments.selectedThreadId = null;
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        await capture('audit-native-pins');
        comments.selectedThreadId = comments.threads.first.id;
        comments.showList();
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        await capture('audit-native-all-comments');
        timeline().onCommentPlacement!(7000000, null, null);
        type(find.byKey(const Key('project_comment_input')), 'Private new comment');
        await tap(find.byTooltip('All Comments'));
        final firstId = comments.threads.first.id;
        final secondId = comments.threads[1].id;
        final thirdId = comments.threads[2].id;
        Finder row(String id) => find.byKey(ValueKey('comment_list_thread_$id'));
        Finder rowText(String id) => find.descendant(of: row(id),
          matching: find.text(comments.threads.firstWhere((t) => t.id == id).messages.first.originalText));
        final documentBeforeUi = jsonEncode(comments.document.toJson());
        await tap(rowText(firstId));
        expect(comments.surface, CommentSurface.listAndThread);
        expect(row(secondId), findsOneWidget);
        expect(find.byType(ProjectCommentThreadCard), findsOneWidget);
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        await capture('audit-native-replies');
        await binding.setSurfaceSize(const Size(1728, 1117));
        if (mobileVisuals) {
          tester.view.physicalSize = const Size(1728, 1117);
          tester.view.display.size = const Size(1728, 1117);
        }
        await tester.pump(const Duration(milliseconds: 350));
        await tap(find.byKey(const Key('project_comment_reply')));
        type(find.byKey(const Key('project_comment_reply')), 'First private reply');
        await tap(rowText(secondId));
        expect(comments.replyComposer.text, isEmpty);
        await tap(find.byKey(const Key('project_comment_reply')));
        type(find.byKey(const Key('project_comment_reply')), '두 번째 비공개 답장');
        await comments.flushDrafts();
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.getRect(find.byType(ProjectCommentThreadCard)).right,
          lessThanOrEqualTo(tester.getRect(find.byType(ProjectCommentsList)).left));
        await capture('native-wide-list-and-thread');
        // Locate changes the selected reply composer without losing its draft.
        await tap(find.descendant(of: row(thirdId), matching: find.byTooltip('Locate comment')));
        expect(comments.selectedThreadId, thirdId);
        expect(comments.surface, CommentSurface.listAndThread);
        await tap(find.descendant(of: find.byType(ProjectCommentThreadCard), matching: find.byTooltip('Close')));
        expect(comments.surface, CommentSurface.list);
        expect(find.byType(ProjectCommentThreadCard), findsNothing);
        expect(row(secondId), findsOneWidget);
        await capture('native-wide-list-after-close');
        await auditStep('reopen_second_draft', () => tap(rowText(secondId)));
        expect(comments.replyComposer.text, '두 번째 비공개 답장');
        await auditStep(
          'focus_reply',
          () => tap(find.byKey(const Key('project_comment_reply'))),
        );
        await auditStep('reply_escape', () async {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        });
        await tester.pump(const Duration(milliseconds: 250));
        expect(comments.surface, CommentSurface.list);
        expect(find.byType(ProjectCommentThreadCard), findsNothing);
        // The count control closes both surfaces, then restores the list on tap.
        await auditStep('return_first_draft', () => tap(rowText(firstId)));
        expect(comments.replyComposer.text, 'First private reply');
        await tap(find.byTooltip('All Comments'));
        expect(comments.surface, CommentSurface.none);
        await tap(find.byTooltip('All Comments'));
        await tap(rowText(firstId));
        expect(comments.replyComposer.text, 'First private reply');
        expect(comments.composer.text, 'Private new comment');
        expect(jsonEncode(comments.document.toJson()), documentBeforeUi);
        await auditStep('flush_drafts', comments.flushDrafts);
        await auditStep(
          'resize_back',
          () => binding.setSurfaceSize(const Size(1387, 969)),
        );
        if (mobileVisuals) {
          tester.view.physicalSize = const Size(1387, 969);
          tester.view.display.size = const Size(1387, 969);
        }
        await tester.pump(const Duration(milliseconds: 350));
        expect(tester.getRect(find.byType(ProjectCommentThreadCard)).right,
          lessThanOrEqualTo(tester.getRect(find.byType(ProjectCommentsList)).left - 32));
        await auditStep('open_tools', () => tap(timelineToolControl()));
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        await capture('audit-native-tool-menu');
        await auditStep('tool_escape', () async {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        });
        await tester.pump(const Duration(milliseconds: 250));
        await tap(
          find
              .descendant(
                of: find.byType(ProjectCommentThreadCard),
                matching: find.byType(ProjectCommentAvatar),
              )
              .first,
        );
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        await capture('audit-native-profile');
        await tap(find.text('Close'));
        await tester.pump(const Duration(milliseconds: 250));
        await tap(find.byTooltip('Comment actions').first);
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        await capture('audit-native-actions');
        await tap(find.text('Edit'));
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        await capture('audit-native-edit');
        await tap(find.text('Cancel'));
        await tester.pump(const Duration(milliseconds: 250));
        comments.showList();
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.byType(ProjectCommentsList), findsOneWidget);
      }
      if (mobileVisuals) {
        comments.showList();
        await tester.pump(const Duration(milliseconds: 300));
        final list = tester.getRect(find.byType(ProjectCommentsList));
        final anchorBefore = comments.pendingAnchor?.toJson();
        final draftBefore = comments.composer.text;
        await tester.tapAt(Offset(list.center.dx, list.top - 10));
        await tester.pump(const Duration(milliseconds: 200));
        expect(comments.surface, CommentSurface.none);
        expect(comments.pendingAnchor?.toJson(), anchorBefore);
        expect(comments.composer.text, draftBefore);
        await capture('native-phone-list-dismissed');
      }
      // Turning Comments off restores the existing AI text, without submitting it.
      await tap(projectSettingsControl());
      if (PlatformCapabilities.current.isDesktop) {
        await tap(find.byKey(const ValueKey('project_settings_sharing')));
      }
      await tap(find.byKey(const Key('project_comments_toggle')));
      await waitFor(() => !comments.enabled, 'Comments did not turn off');
      await tap(projectSettingsControl());
      await tap(find.text('Type...').first);
      await waitFor(
        () => find.byType(TextField).evaluate().isNotEmpty,
        'AI composer did not reopen',
      );
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller!.text,
        'Keep this AI draft',
      );
      if (mobileVisuals) {
        await tap(find.byWidgetPredicate((widget) =>
          widget is EditorChatHeaderAction && widget.label == 'Close'));
        await tester.pump(const Duration(milliseconds: 250));
      }
      await tap(projectSettingsControl());
      if (PlatformCapabilities.current.isDesktop) {
        await tap(find.byKey(const ValueKey('project_settings_sharing')));
      }
      await tap(find.byKey(const Key('project_comments_toggle')));
      await waitFor(() => comments.enabled, 'Comments did not turn back on');
      await tap(projectSettingsControl());
      final original = comments.threads.first.creationContext.toJson();
      await timeline().onMoveClipCommit(0, 2000, 0);
      await tester.pump(const Duration(milliseconds: 300));
      final thread = comments.threads.first;
      expect(
        timeline().commentGeometry!(timeline().clips.first).resolve(
          thread.anchor as ClipCommentAnchor,
        ),
        3500000,
      );
      expect(thread.creationContext.toJson(), original);
      await comments.setResolved(thread.id, true);
      await comments.setResolved(thread.id, false);
      await comments.flushDrafts();
      expect(comments.authorRef.startsWith('local:'), true);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 500));
      await JuceAudioEngine.shutdown();
      await open();
      debugPrint('[CommentsNative] working_editor_reopened');
      expect(timeline().comments!.enabled, true);
      expect(timeline().comments!.threads.first.messages.length, 2);
      expect(
        timeline().comments!.threads.first.status,
        ProjectCommentStatus.open,
      );
      await tap(projectSettingsControl());
      if (PlatformCapabilities.current.isDesktop) {
        await tap(find.byKey(const ValueKey('project_settings_sharing')));
      }
      await tester.pump(const Duration(milliseconds: 250));
      await tap(find.byKey(const Key('project_comments_toggle')));
      await tester.pump();
      await tap(projectSettingsControl());
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const Key('project_comment_input')), findsNothing);
      expect(
        timeline().controller!.topControlsState.toolLabel,
        isNot('Comment'),
      );
      expect(tester.takeException(), isNull);

      debugPrint('[CommentsNative] bundle_roundtrip_begin');
      // Package after ordinary save/disposal. Reopen the exported file through
      // the real importer and editor to verify restored comments and playback.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 500));
      await JuceAudioEngine.shutdown();
      debugPrint('[CommentsNative] engine_shutdown_complete');
      final musicBefore = await File('${directory.path}/project.json')
          .readAsBytes();
      final commentsBefore = await File('${directory.path}/comments.json')
          .readAsBytes();
      final bundle = File(
        await ProjectBundle.exportMixroomBundle(
          projectDir: directory,
          audioMode: BundleAudioMode.preserveAsIs,
        ),
      );
      debugPrint('[CommentsNative] bundle_export_complete');
      final imported = await ProjectBundleImport.importMixroomBundle(
        bundleFile: bundle,
        audioStrategy: ImportAudioStrategy.keepAsBundled,
      );
      expect(
        await File('${directory.path}/project.json').readAsBytes(),
        musicBefore,
      );
      expect(
        await File('${directory.path}/comments.json').readAsBytes(),
        commentsBefore,
      );
      expect(
        await File('${imported.path}/audio/drums.wav').readAsBytes(),
        await File('${directory.path}/audio/drums.wav').readAsBytes(),
      );
      debugPrint('[CommentsNative] bundle_import_complete');
      await open(from: imported);
      final restored = timeline().comments!;
      expect(restored.threads.first.messages.length, 2);
      expect(restored.threads.first.creationContext.toJson(), original);
      expect(restored.threads.first.id, isNot(thread.id));
      restored.setEnabled(true);
      restored.openThread(restored.threads.first.id);
      await tester.pump(const Duration(milliseconds: 300));
      debugPrint('[CommentsNative] imported_editor_ready');
      await capture('native-bundle-roundtrip');
      await JuceAudioEngine.seekTransport(2.2);
      final playbackBefore = await JuceAudioEngine.getEngineDiagnostics();
      expect(await JuceAudioEngine.play(), true);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final position = await JuceAudioEngine.getTransportSeconds();
      final playbackAfter = await JuceAudioEngine.getEngineDiagnostics();
      expect(position, greaterThan(2.4));
      expect(playbackAfter.clipCount, greaterThan(0));
      expect(
        playbackAfter.realtimeCallbackCount,
        greaterThan(playbackBefore.realtimeCallbackCount),
      );
      debugPrint(
        '[ProjectCommentsBundleAcceptance] '
        'clips=${playbackAfter.clipCount} position=$position '
        'callbacks=${playbackAfter.realtimeCallbackCount - playbackBefore.realtimeCallbackCount}',
      );
      await JuceAudioEngine.pause();
      expect(tester.takeException(), isNull);
    } catch (error, stack) {
      debugPrint('[CommentsNativeAudit] failure=$error\n$stack');
      rethrow;
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 500));
      await JuceAudioEngine.shutdown();
      await binding.setSurfaceSize(null);
      if (mobileVisuals) {
        debugDefaultTargetPlatformOverride = previousPlatform;
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.display.resetSize();
        tester.view.display.resetDevicePixelRatio();
        PlatformCapabilities.debugResetForCurrentPlatform();
      }
      ProjectManager.setRootDirectoryForTesting(null);
      PathProviderPlatform.instance = paths;
      HttpOverrides.global = http;
      auth.dispose();
    }
  });
}
