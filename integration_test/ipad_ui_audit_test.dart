import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/config/analytics_config.dart';
import 'package:mixroom/helpers/app_glass_quality.dart';
import 'package:mixroom/helpers/iap_service.dart';
import 'package:mixroom/helpers/app_popup.dart';
import 'package:mixroom/helpers/timeline_grid_policy.dart';
import 'package:mixroom/models/app_user_models.dart';
import 'package:mixroom/models/models.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/screens/account.dart';
import 'package:mixroom/screens/audio_editor.dart';
import 'package:mixroom/screens/login.dart';
import 'package:mixroom/screens/legal_privacy_center.dart';
import 'package:mixroom/screens/projects.dart';
import 'package:mixroom/screens/signed_in_shell.dart';
import 'package:mixroom/widgets/editor_browser_ui.dart';
import 'package:mixroom/widgets/editor_bottom_ui.dart';
import 'package:mixroom/widgets/editor_help_ui.dart';
import 'package:mixroom/widgets/editor_toolbar_ui.dart';
import 'package:mixroom/widgets/editor_timeline_ui.dart';
import 'package:mixroom/widgets/editor_track_detail_ui.dart';
import 'package:mixroom/widgets/account_glass_ui.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';
import 'package:mixroom/widgets/editor_piano_ui.dart';
import 'package:mixroom/widgets/piano_roll_editor.dart';
import 'package:mixroom/widgets/pitch_blob_editor.dart';
import 'package:mixroom/widgets/daw_capture_deck.dart';
import 'package:mixroom/widgets/remote_welcome_onboarding_screen.dart';
import 'package:mixroom/widgets/sample_browser_panel.dart';
import 'package:mixroom/widgets/system_safe_viewport.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../tool/generate_daw_stress_project.dart' as stress;
import 'test_harness.dart';

class _OfflineIap extends IapService {
  @override
  Future<void> initialize() async {}
}

// Enables the existing edit UI without allowing a remote save in this audit.
class _EditableAuditProfile extends IntegrationTestAppUserService {
  @override
  bool get supportsRemoteProfileEdits => true;
  @override
  AppUserSnapshot? get current => AppUserSnapshot.fromJson({
    ...super.current!.toJson(),
    'username': 'integration_tester',
    'bio': 'A multiline profile for the isolated iPad review.\nNo real account data is changed.',
    'birthdate': '1990-01-01',
  });
  @override
  Future<void> updateProfile({
    required String displayName,
    required String username,
    String? birthdate,
    String? musicProfile,
    required String bio,
    String? avatarUrl,
  }) async {
    throw StateError('Profile saving is outside this visual walkthrough');
  }
}

Finder semanticLabel(String label) => find.byWidgetPredicate(
  (w) => w is Semantics && w.properties.label == label,
);
Finder semanticId(String id) => find.byWidgetPredicate(
  (w) => w is Semantics && w.properties.identifier == id,
);

/// Opt-in physical mobile walkthrough. All project and preference mutations are
/// isolated; no purchase, remote submission, logout, or hardware change occurs.
/// Native screenshots are written to a fresh temporary device folder and pulled
/// by devicectl after the test. Discarding their report bytes avoids retaining
/// dozens of full-size screenshots in the app's memory during the walkthrough.
void main() {
  const androidAudit = bool.fromEnvironment('ANDROID_UI_AUDIT');
  const extendedAudit = bool.fromEnvironment('ANDROID_UI_EXTENDED');
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  final auditConfigurationValid =
      (androidAudit
          ? Platform.isAndroid
          : const bool.fromEnvironment('IPAD_UI_AUDIT') && Platform.isIOS) &&
      !AnalyticsConfig.hasPostHog &&
      AnalyticsConfig.sentryDsn.isEmpty &&
      const String.fromEnvironment('APP_API_BASE_URL') ==
          'http://127.0.0.1:1' &&
      const String.fromEnvironment('SUBSCRIPTION_API_BASE_URL') ==
          'http://127.0.0.1:1' &&
      const String.fromEnvironment('LLM_PROXY_API_BASE_URL') ==
          'http://127.0.0.1:1';
  testWidgets('isolated physical mobile UI walkthrough', (tester) async {
    // A pre-registration main() exception can look like a successful empty
    // integration run. Fail inside the registered test before any app work.
    if (!auditConfigurationValid) {
      throw StateError(
        'Requires opt-in physical mobile audit, disabled analytics, loopback services.',
      );
    }
    final original = await SharedPreferences.getInstance();
    SharedPreferences.setMockInitialValues({
      for (final key in original.getKeys()) key: original.get(key)!,
      'mixroom.daw_onboarding.seen.v1.integration-user': true,
      'mixroom.app_user.welcome_seen.v1.integration-user': true,
    });
    final root = await Directory.systemTemp.createTemp(
      'mixroom_ipad_ui_audit_projects_',
    );
    final captures = await Directory.systemTemp.createTemp(
      'mixroom_ipad_ui_audit_captures_',
    );
    // Available before completion, including when a later step fails.
    debugPrint('IPAD_UI_AUDIT_DIRECTORY ${captures.path}');
    ProjectManager.setRootDirectoryForTesting(root);
    final iap = _OfflineIap();
    addTearDown(() async {
      ProjectManager.setRootDirectoryForTesting(null);
      iap.dispose();
      await root.delete(recursive: true);
      await SystemChrome.setPreferredOrientations([
        if (androidAudit) DeviceOrientation.portraitUp,
        if (androidAudit) DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    });
    final report = <String, dynamic>{
      'platform': androidAudit ? 'android' : 'ios',
      'capture_directory': captures.path,
      'mock_services': true,
      'steps': <Map<String, dynamic>>[],
      'limitations': [
        'Synthetic account, projects and entitlement state; no real cloud or purchases.',
        'Physical device captures and Flutter pointer events, not manual VoiceOver.',
        'Rare hardware/provider/organization states covered separately by widget tests, not claimed visually reviewed.',
      ],
    };
    binding.reportData = report;
    final previousErrorHandler = FlutterError.onError;
    void recordFrameworkError(FlutterErrorDetails details) {
      (report.putIfAbsent('framework_errors', () => <Map<String, String>>[])
              as List)
          .add({'error': '${details.exception}', 'stack': '${details.stack}'});
      debugPrint(
        'IPAD_UI_AUDIT_FRAMEWORK_ERROR ${details.exception}\n${details.stack}',
      );
      previousErrorHandler?.call(details);
    }

    FlutterError.onError = recordFrameworkError;
    addTearDown(() {
      if (FlutterError.onError == recordFrameworkError) {
        FlutterError.onError = previousErrorHandler;
      }
    });
    final failures = <String>[];
    await LiquidGlassWidgets.initialize();
    if (androidAudit) {
      await binding.convertFlutterSurfaceToImage();
    }
    // Existing tablet gestures stay unchanged on iPad; on Android apply them
    // proportionally to the actual landscape/portrait viewport.
    Offset point(double x, double y) {
      if (!androidAudit) return Offset(x, y);
      final size = tester.view.physicalSize / tester.view.devicePixelRatio;
      return Offset(size.width * x / 1024, size.height * y / 768);
    }

    Future<void> settle() => tester.pump(const Duration(milliseconds: 850));
    Future<void> mount(Widget page, {bool editableProfile = false}) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpWidget(
        AppGlassQualityScope(
          child: ChangeNotifierProvider<IapService>.value(
            value: iap,
            child: buildIntegrationTestApp(
              theme: ThemeData(
                brightness: Brightness.dark,
                fontFamily: 'Pretendard',
                primaryColor: const Color(0xFF0C1A32),
                scaffoldBackgroundColor: const Color(0xFF0C1A32),
                colorScheme: ColorScheme.fromSeed(
                  seedColor: const Color(0xFF6B6B6B),
                  brightness: Brightness.dark,
                ),
              ),
              appUserServiceOverride: editableProfile
                  ? _EditableAuditProfile()
                  : null,
              home: page,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 3));
    }

    Future<void> capture(String name) async {
      await settle();
      final bytes = await binding.takeScreenshot(name);
      await File('${captures.path}/$name.png').writeAsBytes(bytes);
      report.remove('screenshots');
      final size = tester.view.physicalSize / tester.view.devicePixelRatio;
      (report['steps'] as List).add({
        'capture': name,
        'size': [size.width, size.height],
      });
      await File('${captures.path}/audit.json')
          .writeAsString(const JsonEncoder.withIndent('  ').convert(report));
      debugPrint('IPAD_UI_AUDIT_CAPTURE $name');
      expect(tester.takeException(), isNull, reason: name);
    }

    Future<void> tap(Finder finder) async {
      finder.reset();
      final target = finder.hitTestable();
      expect(
        target,
        findsWidgets,
        reason: 'Action must be reachable on screen',
      );
      await tester.tap(target.first);
      await settle();
    }

    Future<void> tapScrolled(Finder finder) async {
      // ListView children are lazy: build an offscreen action before trying to
      // resolve its render object. This does not change the production layout.
      finder.reset();
      if (finder.hitTestable().evaluate().isNotEmpty) {
        await tap(finder);
        return;
      }
      for (var n = 0; n < 20 && finder.evaluate().isEmpty; n++) {
        final scrollable = find
            .byWidgetPredicate(
              (w) =>
                  w is Scrollable &&
                  (w.axisDirection == AxisDirection.down ||
                      w.axisDirection == AxisDirection.up),
            )
            .hitTestable()
            .last;
        // A fixed 300px drag can skip an entire lazy viewport on a landscape
        // phone. Advance by half its height so every row can be discovered.
        final distance = (tester.getSize(scrollable).height / 2).clamp(
          24.0,
          120.0,
        );
        await tester.drag(scrollable, Offset(0, -distance));
        await settle();
        finder.reset();
      }
      expect(
        finder,
        findsWidgets,
        reason: 'Action must be discoverable by scrolling',
      );
      // Center the label rather than putting it flush against a rounded
      // viewport edge, where only part of its actionable row may be visible.
      await Scrollable.ensureVisible(
        tester.element(finder.first),
        alignment: .5,
      );
      await settle();
      finder.reset();
      await tap(finder);
    }

    Future<void> dismiss() async {
      // This is a touch-device walkthrough. WidgetTester.sendKeyEvent relies
      // on a test text-input registration that the live integration binding
      // deliberately does not provide. Exercise the real outside-tap path.
      final topInset = tester.view.padding.top / tester.view.devicePixelRatio;
      final width =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;
      await tester.tapAt(Offset(width - 8, topInset + 20));
      await settle();
    }

    Future<void> step(String name, Future<void> Function() action) async {
      debugPrint('IPAD_UI_AUDIT_STEP $name');
      try {
        await action();
        expect(tester.takeException(), isNull, reason: name);
      } catch (error, stack) {
        failures.add('$name: $error');
        (report['steps'] as List).add({
          'failed_step': name,
          'error': '$error',
          'stack': '$stack',
        });
        debugPrint('IPAD_UI_AUDIT_FAILURE $name: $error');
      }
    }

    await SystemChrome.setPreferredOrientations([
      if (androidAudit && const bool.fromEnvironment('ANDROID_UI_PORTRAIT'))
        DeviceOrientation.portraitUp
      else
        DeviceOrientation.landscapeLeft,
    ]);
    await tester.pump(const Duration(seconds: 2));
    final fixture = await stress.generateStressProject(
      stress.StressProjectOptions(
        outputDirectory: Directory('${root.path}/editor_fixture'),
        rowCount: 12,
        clipCount: 36,
        seed: 17,
        projectName: 'Isolated iPad UI benchmark',
        minClipDurationSeconds: .5,
        maxClipDurationSeconds: 2,
      ),
    );
    final controller = AudioEditorEvaluationController();
    Future<void> editor() async {
      await mount(
        AudioEditorScreen(
          mode: 'edit',
          projectDir: fixture.projectDirectory,
          isProEntitled: true,
          evaluationController: controller,
        ),
      );
      for (
        var n = 0;
        n < 600 &&
            (!controller.isAttached ||
                controller.snapshot()['project_ready'] != true);
        n++
      ) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(controller.snapshot()['project_ready'], true);
    }

    if (androidAudit &&
        const bool.fromEnvironment('ANDROID_UI_AUXILIARY_ONLY')) {
      await mount(const AccountScreen(showTopBar: false));
      await step('password change visibility and keyboard', () async {
        await tapScrolled(find.text('Change'));
        await capture('password-change');
        await tap(find.byType(TextField).hitTestable().first);
        await capture('password-change-keyboard');
        expect(tester.view.viewInsets.bottom, greaterThan(0));
        await tester.ensureVisible(find.text('Update Password'));
        await capture('password-change-keyboard-action');
        expect(find.text('Update Password').hitTestable(), findsOneWidget);
        if (const bool.fromEnvironment('ANDROID_UI_NATIVE_KEYBOARD_CAPTURE')) {
          debugPrint('ANDROID_UI_NATIVE_KEYBOARD_READY');
          // Flutter surface capture omits the native IME. Leave this state
          // briefly visible for an ADB screenshot, outside performance runs.
          await Future<void>.delayed(const Duration(seconds: 12));
        }
        FocusManager.instance.primaryFocus?.unfocus();
        await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
        await settle();
        await tap(find.byIcon(Icons.visibility_off_rounded).first);
        await capture('password-change-visible');
        await tester.binding.handlePopRoute();
        await settle();
      });
      await mount(const LegalPrivacyCenterScreen());
      await step('legal deletion safeguard', () async {
        await tapScrolled(find.text('Delete account permanently'));
        await capture('account-delete-safeguards');
        await tester.binding.handlePopRoute();
        await settle();
      });
      await mount(
        const AccountScreen(showTopBar: false),
        editableProfile: true,
      );
      await step('profile editing retains focus and draft', () async {
        await tap(
          find.byWidgetPredicate(
            (w) =>
                w is MixroomShellRoundButton &&
                w.assetPath == kMixroomShellAccountEditPencilAsset,
          ),
        );
        final fields = find.byType(TextField);
        await tapScrolled(fields.first);
        final field = tester.widget<TextField>(fields.first);
        final previous = field.controller!.text;
        field.controller!.text = '$previous preview';
        await capture('account-edit-keyboard');
        expect(tester.view.viewInsets.bottom, greaterThan(0));
        expect(field.controller!.text, '$previous preview');
        FocusManager.instance.primaryFocus?.unfocus();
        await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
        await capture('account-edit-retained-draft');
        expect(field.controller!.text, '$previous preview');
      });
      await mount(const AccountScreen(showTopBar: false));
      await step('feedback bug report and keyboard', () async {
        await tester.ensureVisible(find.text('Feedback / bug report'));
        final card = find
            .ancestor(
              of: find.text('Feedback / bug report'),
              matching: find.byType(AccountGlassSurface),
            )
            .first;
        await tap(find.descendant(of: card, matching: find.text('Open')));
        await tap(find.text('Bug Report'));
        await capture('account-bug-report');
        await tap(find.byType(TextField).hitTestable().first);
        await capture('account-feedback-keyboard');
        FocusManager.instance.primaryFocus?.unfocus();
        await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
        await settle();
        await tap(find.byIcon(Icons.close_rounded).hitTestable());
      });
      await mount(const LoginScreen());
      await step('password reset corrected secondary action', () async {
        await tap(find.text('Forgot password?'));
        await capture('password-reset-corrected');
        await tap(find.text('Cancel'));
        expect(find.text('Reset your password'), findsNothing);
      });
      await mount(const SignedInShell());
      await tap(semanticLabel('Home'));
      await step('home complete scrolling', () async {
        for (var n = 0; n < 10; n++) {
          await tester.dragFrom(point(600, 540), point(0, -400));
          await capture('home-lower-$n');
        }
      });
      await step('shared feedback tones and progress', () async {
        final context = tester.element(find.byType(Scaffold).first);
        for (final tone in AppPopupTone.values) {
          showAppSnackBar(
            context,
            'Isolated preview: a longer message wraps without covering the navigation controls.',
            tone: tone,
            duration: const Duration(seconds: 20),
          );
          await capture('toast-${tone.name}');
          ScaffoldMessenger.of(context).removeCurrentSnackBar();
          await settle();
        }
        unawaited(
          showLoadingDialog(
            context,
            message: 'Syncing to cloud… This isolated preview does not perform an operation.',
          ),
        );
        await capture('blocking-progress');
        Navigator.of(context, rootNavigator: true).pop();
        await settle();
      });
      final notes = [
        for (var n = 0; n < 12; n++)
          MidiNote(
            id: 'audit-note-$n',
            pitch: 60 + n % 5,
            startBeat: n * .5,
            lengthBeats: .4,
            velocity: .8,
          ),
      ];
      final clip = await AudioTrack.create(
        file: File('${root.path}/aux-midi.mid'),
        originalFile: File('${root.path}/aux-midi.mid'),
        audioDuration: const Duration(seconds: 8),
        trimEnd: const Duration(seconds: 8),
        engineClipId: 102,
        label: 'Isolated MIDI',
        clipKind: ClipKind.midi,
        instrumentId: 'mixroom.basic_synth',
        instrumentName: 'Basic Synth',
        midiNotes: notes,
      );
      final clock = ValueNotifier(Duration.zero);
      addTearDown(clock.dispose);
      for (var tab = 0; tab < 3; tab++) {
        await mount(
          Scaffold(
            body: SafeArea(
              child: PianoRollEditor(
                clip: clip,
                availableInstruments: const [
                  {
                    'id': 'mixroom.basic_synth',
                    'name': 'Basic Synth',
                    'category': 'synth',
                  },
                  {
                    'id': 'sfz.piano',
                    'name': 'Upright Piano',
                    'category': 'keys',
                    'isSampled': true,
                  },
                ],
                bpm: 120,
                beatsPerBar: 4,
                projectPlayheadListenable: clock,
                isPlaying: false,
                magnetEnabled: true,
                gridMode: TimelineGridMode.adaptive,
                fixedQuantizeDivisionsPerBar: 4,
                fullscreen: true,
                isRecording: false,
                initialTab: tab,
                onFullscreenChanged: (_) {},
                onClose: () {},
                onCommit: ({
                  required notes,
                  required instrumentParams,
                  required instrumentId,
                  required instrumentName,
                }) async {},
                onScrubRequested: (_) {},
              ),
            ),
          ),
        );
        await step('populated piano tab $tab', () async {
          await capture('piano-populated-$tab');
          if (tab == 0) {
            await tap(
              find.byWidgetPredicate(
                (w) => w is PianoRollControl && w.label == 'Piano roll tools',
              ),
            );
            await capture('piano-advanced-tools');
            await tester.binding.handlePopRoute();
            await settle();
          }
        });
      }
      await mount(
        Scaffold(
          body: SafeArea(
            child: PitchBlobEditor(
              clip: clip,
              bpm: 120,
              projectPlayheadMs: 0,
              isPlaying: false,
              fullscreen: true,
              onFullscreenChanged: (_) {},
              onClose: () {},
              onCommit: ({
                required notes,
                required instrumentParams,
                required instrumentId,
                required instrumentName,
              }) async {},
            ),
          ),
        ),
      );
      await step('pitch lab and help', () async {
        await capture('pitch-lab');
        await tap(find.byTooltip('Pitch Lab help'));
        await capture('pitch-lab-help');
        await tap(find.byTooltip('Pitch Lab help'));
      });
      for (final recording in [false, true]) {
        await mount(
          Scaffold(
            body: SafeArea(
              child: DawCaptureDeck(
                desktop: false,
                fullscreen: true,
                busy: false,
                recording: recording,
                playing: false,
                recordingPeaks: const [.1, .6, .4, .9, .3],
                selectedRowName: 'Vocals',
                selectedClipLabel: 'Isolated take',
                selectedClipCount: 1,
                canBounceSelection: true,
                canFreezeRow: true,
                canCleanUpRecording: true,
                onFullscreenChanged: (_) {},
                onClose: () {},
                onStartRecording: () async {},
                onStopRecording: () async {},
                onCaptureMix: () async {},
                onOpenExport: () async {},
                onBounceSelection: () async {},
                onFreezeRow: () async {},
                onCleanUpRecording: () async {},
              ),
            ),
          ),
        );
        await step('capture deck recording $recording', () async {
          await capture('capture-deck-$recording');
        });
      }
      await tester.pumpWidget(const SizedBox.shrink());
      report['failures'] = failures;
      await File('${captures.path}/audit.json')
          .writeAsString(const JsonEncoder.withIndent('  ').convert(report));
      expect(
        failures,
        isEmpty,
        reason: 'Auxiliary walkthrough failures must be investigated.',
      );
      return;
    }
    await editor();
    if (const bool.fromEnvironment('IPAD_UI_CHROME_ONLY')) {
      final topInset = tester.view.padding.top / tester.view.devicePixelRatio;
      expect(topInset, greaterThan(0), reason: 'Real visible iOS status area');
      report['system_top_inset'] = topInset;
      void checkSafeViewport() {
        final scope = find.byType(MixroomSystemSafeViewport);
        final clip = find
            .descendant(of: scope, matching: find.byType(ClipRect))
            .first;
        expect(tester.getRect(clip).top, closeTo(topInset, .01));
        expect(tester.takeException(), isNull);
      }

      checkSafeViewport();
      final header = tester.widget<EditorProjectHeader>(
        find.byType(EditorProjectHeader),
      );
      expect(header.separateBack, true);
      final back = tester.getRect(semanticId('daw.navigation.back'));
      expect(back.width, closeTo(back.height, .01));
      expect(back.top, greaterThanOrEqualTo(topInset));
      await capture('chrome-editor');
      await tap(semanticId('daw.project_settings'));
      await capture('chrome-settings');
      await tester.ensureVisible(
        find.byKey(const Key('project_settings_close_button')),
      );
      await tap(find.byKey(const Key('project_settings_close_button')));
      expect(
        find.byKey(const Key('project_settings_close_button')),
        findsNothing,
      );
      await tap(semanticId('daw.tempo_settings'));
      await capture('chrome-tempo');
      await tap(semanticId('daw.tempo_settings'));
      expect(find.text('Time Signature'), findsNothing);
      await tap(semanticLabel('Timeline tool'));
      await capture('chrome-tool-menu');
      await dismiss();
      await tap(semanticLabel('Quantize'));
      await capture('chrome-grid-menu');
      await dismiss();
      await mount(const SignedInShell());
      checkSafeViewport();
      final sort = find.byKey(const ValueKey('project-tools-button'));
      expect(tester.getRect(sort).top, greaterThanOrEqualTo(topInset));
      expect(
        tester.getRect(semanticLabel('About Mixroom')).top,
        greaterThanOrEqualTo(topInset),
      );
      await capture('chrome-library');
      await tap(sort);
      await capture('chrome-sort');
      await dismiss();
      expect(find.text('Sort alphabetically'), findsNothing);
      await tap(semanticLabel('Home'));
      checkSafeViewport();
      await capture('chrome-home');
      await tap(semanticLabel('Account'));
      checkSafeViewport();
      await capture('chrome-account');
      await mount(const LoginScreen());
      checkSafeViewport();
      await capture('chrome-login');
      report['finished_utc'] = DateTime.now().toUtc().toIso8601String();
      await File('${captures.path}/audit.json')
          .writeAsString(const JsonEncoder.withIndent('  ').convert(report));
      debugPrint('IPAD_UI_CHROME_COMPLETE ${captures.path}');
      return;
    }
    if (!const bool.fromEnvironment('ANDROID_UI_CHAT_ONLY')) {
      await step('editor geometry', () async {
        await capture('editor');
        if (androidAudit) {
          expect(semanticLabel('Snap to grid').hitTestable(), findsOneWidget);
          expect(semanticLabel('Timeline tool').hitTestable(), findsOneWidget);
          expect(
            semanticId('daw.navigation.back').hitTestable(),
            findsOneWidget,
          );
          final size = tester.view.physicalSize / tester.view.devicePixelRatio;
          report['editor_size'] = [size.width, size.height];
          final ruler = tester.getRect(
            find.byKey(const ValueKey('timeline_ruler')),
          );
          final head = tester.getRect(find.byType(EditorTimelinePlayheadHead));
          expect(head.center.dx, closeTo(ruler.center.dx, .1));
          return; // Tablet-only rail measurements are verified on iPad, not phone.
        }
        expect(find.byType(EditorEditingToolsDivider), findsNWidgets(2));
        final header = tester.getRect(
          find.byKey(const ValueKey('timeline_tablet_row_header_0')),
        );
        final card = tester.getRect(
          find.byKey(const ValueKey('timeline_tablet_row_surface_0')),
        );
        final bar = tester.getRect(
          find.byKey(const ValueKey('editor_left_scrollbar_track')),
        );
        expect(card.left - header.left, 32);
        expect(bar.width, 16);
        expect(card.left - bar.right, 8);
      });
      await step('settings scrolling and dismissal', () async {
        await tap(semanticId('daw.project_settings'));
        await capture('settings-top');
        if (androidAudit) {
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.text('Project Settings'), findsNothing);
          expect(semanticId('daw.project_settings'), findsOneWidget);
          await tap(semanticId('daw.project_settings'));
        }
        final settingsScroll = find
            .ancestor(
              of: find.byKey(const Key('project_settings_close_button')),
              matching: find.byType(SingleChildScrollView),
            )
            .first;
        await tester.drag(settingsScroll, const Offset(0, -250));
        await capture('settings-middle');
        await tester.ensureVisible(
          find.byKey(const Key('project_settings_close_button')),
        );
        await capture('settings-bottom');
        await tap(find.byKey(const Key('project_settings_close_button')));
        expect(
          find.byKey(const Key('project_settings_close_button')),
          findsNothing,
        );
      });
      await step('tempo key and meter', () async {
        await tap(semanticId('daw.tempo_settings'));
        await capture('tempo');
        await tap(find.text('Project Key'));
        try {
          await capture('key-picker');
        } finally {
          await tap(find.text('Cancel'));
        }
        await tap(semanticId('daw.tempo_settings'));
        expect(find.text('Time Signature'), findsNothing);
      });
      if (androidAudit && extendedAudit) {
        await step('tempo numeric entry and help', () async {
          await tap(semanticId('daw.tempo_settings'));
          await tap(find.byIcon(Icons.dialpad_rounded));
          await capture('tempo-numeric-keyboard');
          await tap(find.text('Cancel').hitTestable());
          for (var n = 0; n < 30 && tester.view.viewInsets.bottom > 0; n++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(tester.view.viewInsets.bottom, 0);
          await tapScrolled(find.byIcon(Icons.info_outline_rounded));
          await capture('tempo-mode-help');
          await tester.binding.handlePopRoute();
          await settle();
          await tap(semanticId('daw.tempo_settings'));
        });
        await step('phone master bus and effects', () async {
          await tap(semanticId('daw.master_settings'));
          await capture('master-volume');
          final rack = tester.getRect(find.byType(DynamicRackContent));
          final viewportHeight =
              tester.view.physicalSize.height / tester.view.devicePixelRatio;
          expect(
            rack.bottom,
            lessThanOrEqualTo(viewportHeight),
            reason: 'Master controls must stay inside the visible viewport',
          );
          await tap(find.byKey(const ValueKey('master_tab_effects')));
          await capture('master-effects');
          await tap(find.byKey(const ValueKey('add_effect')).hitTestable());
          await capture('master-effect-picker');
          await tapScrolled(find.text('EQ 3-Band').hitTestable());
          await tester.pump(const Duration(seconds: 2));
          await capture('master-effect-added');
          await tap(find.text('EQ 3-Band').hitTestable());
          await capture('master-effect-parameters');
          await tester.ensureVisible(find.text('High').last);
          await capture('master-effect-parameters-scrolled');
          expect(find.text('High').hitTestable(), findsWidgets);
          await tester.binding.handlePopRoute();
          await settle();
          expect(find.text('Master Bus'), findsNothing);
        });
      }
      await step('tool and grid menus', () async {
        await tap(semanticLabel('Timeline tool'));
        await capture('tool-menu');
        await dismiss();
        if (androidAudit) {
          // Phone's original grid menu is a hold on Magnet, not a third tile.
          final gesture = await tester.startGesture(
            tester.getCenter(semanticLabel('Snap to grid')),
          );
          await tester.pump(const Duration(milliseconds: 800));
          await gesture.up();
          await settle();
        } else {
          await tap(semanticLabel('Quantize'));
        }
        await capture('grid-menu');
        expect(find.text('Auto'), findsWidgets);
        await dismiss();
        await tap(semanticLabel('Snap to grid'));
        await capture('magnet-off');
        await tap(semanticLabel('Snap to grid'));
      });
      if (androidAudit) {
        await step('phone inline track controls', () async {
          final header = find.byKey(const ValueKey('timeline_row_header_0'));
          final bounds = tester.getRect(header);
          // Header center can be its M/S control; use the existing icon strip.
          await tester.tapAt(Offset(bounds.left + 16, bounds.center.dy));
          await settle();
          for (final text in ['Volume', 'Effects', 'Automation']) {
            final tab = find.byWidgetPredicate(
              (w) => w is EditorTrackDetailTab && w.label == text,
            );
            // The phone's existing floating dock covers part of a tall expanded
            // row. Scroll the timeline as a user would, not through the dock.
            for (
              var attempt = 0;
              attempt < 5 && tab.hitTestable().evaluate().isEmpty;
              attempt++
            ) {
              final ruler = tester.getRect(
                find.byKey(const ValueKey('timeline_ruler')),
              );
              await tester.dragFrom(
                Offset(bounds.left + 16, ruler.bottom + 20),
                const Offset(0, -40),
              );
              await settle();
            }
            await tester.ensureVisible(tab.first);
            await settle();
            await tap(tab);
            await capture('phone-track-${text.toLowerCase()}');
          }
          // Start subsequent actions with the normal closed row geometry.
          await editor();
        });
      }
      // Phone has inline row controls, not tablet's three right-panel tabs.
      for (final name in androidAudit ? <String>[] : ['Track', 'FX', 'Mix']) {
        await step('$name panel', () async {
          await tap(semanticLabel('Show $name panel'));
          await capture('panel-${name.toLowerCase()}');
          final scrolls = find.byType(Scrollable).hitTestable();
          if (name == 'Track') {
            for (final text in ['Effects', 'Automation', 'Volume']) {
              final action = find
                  .byWidgetPredicate(
                    (w) => w is EditorTrackDetailTab && w.label == text,
                  )
                  .hitTestable();
              if (action.evaluate().isNotEmpty) {
                await tap(action);
                await capture('track-${text.toLowerCase()}');
              }
            }
          }
          if (scrolls.evaluate().isNotEmpty && name == 'FX') {
            await tester.dragFrom(point(930, 500), point(0, -240));
            await capture('panel-fx-scrolled');
          }
          await tap(semanticLabel('Hide $name panel'));
        });
      }
      await step('export panel and close', () async {
        await tap(semanticId('daw.export'));
        await capture('export');
        if (androidAudit) {
          await tap(find.text('Cancel'));
          expect(find.text('Cancel').hitTestable(), findsNothing);
        } else {
          await tap(semanticId('daw.export'));
        }
      });
      await step('instrument chooser', () async {
        await tap(semanticLabel('Add'));
        await capture('add-menu');
        await tap(find.text('Add Instrument Lane'));
        await capture('instrument-picker');
        await tap(find.widgetWithText(EditorBrowserChoice, 'Keys'));
        await capture('instrument-keys');
        await tap(find.text('Cancel'));
        expect(find.text('Choose Instrument'), findsNothing);
      });
      if (androidAudit && extendedAudit) {
        await step(
          'instrument selection and insertion in temporary project',
          () async {
            await tap(semanticLabel('Add'));
            await tap(find.text('Add Instrument Lane'));
            await tapScrolled(find.text('Basic Synth'));
            await tester.pump(const Duration(seconds: 3));
            await capture('instrument-inserted-temporary');
            expect(find.text('Choose Instrument'), findsNothing);
            await editor();
          },
        );
      }
      await step('file browser and help', () async {
        await tap(semanticLabel('Add'));
        await tapScrolled(find.text('File Browser'));
        await capture('file-browser');
        final browser = find.byType(SampleBrowserPanel);
        if (androidAudit) {
          expect(tester.getSize(browser).height, greaterThan(240));
          final fileLists = find.descendant(
            of: browser,
            matching: find.byType(ListView),
          );
          expect(fileLists, findsWidgets);
          expect(tester.getSize(fileLists.last).height, greaterThan(44));
        }
        await tap(
          find.descendant(
            of: browser,
            matching: find.byWidgetPredicate(
              (w) => w is EditorBrowserIconButton && w.label == 'How to use',
            ),
          ),
        );
        await capture('file-browser-help');
        await tap(find.text('Got it'));
        await tap(
          find.descendant(
            of: browser,
            matching: find.byWidgetPredicate(
              (w) => w is EditorBrowserIconButton && w.label == 'Close',
            ),
          ),
        );
      });
      await step('track scrolling and grouping', () async {
        final trackHeader = androidAudit
            ? tester.getRect(
                find.byKey(const ValueKey('timeline_row_header_0')),
              )
            : Rect.zero;
        final ruler = tester.getRect(
          find.byKey(const ValueKey('timeline_ruler')),
        );
        await tester.dragFrom(
          androidAudit
              ? Offset(trackHeader.left + 16, ruler.bottom + 24)
              : point(150, 550),
          androidAudit ? const Offset(0, -400) : point(0, -1500),
        );
        await capture('editor-scrolled');
        if (androidAudit) {
          await tap(semanticLabel('Add'));
          await tapScrolled(find.text('Select & Group Rows'));
        } else {
          await tester.ensureVisible(semanticLabel('Group Rows'));
          await tap(semanticLabel('Group Rows'));
        }
        await capture('grouping-selection');
        if (androidAudit && extendedAudit) {
          Finder visibleChecks() => find
              .byWidgetPredicate(
                (w) =>
                    w.key is ValueKey<String> &&
                    (w.key! as ValueKey<String>).value.startsWith(
                      'timeline_row_grouping_check_',
                    ),
              )
              .hitTestable();
          expect(visibleChecks(), findsWidgets);
          final firstCheckKey = tester.widget(visibleChecks().first).key!;
          await tap(find.byKey(firstCheckKey));
          // Short landscape viewports can expose only one actionable row at a
          // time. Select another after scrolling, preserving the first choice.
          Finder anotherCheck() => find
              .byWidgetPredicate(
                (w) =>
                    w.key is ValueKey<String> &&
                    w.key != firstCheckKey &&
                    (w.key! as ValueKey<String>).value.startsWith(
                      'timeline_row_grouping_check_',
                    ),
              )
              .hitTestable();
          for (
            var attempt = 0;
            attempt < 10 && anotherCheck().evaluate().isEmpty;
            attempt++
          ) {
            await tester.dragFrom(
              Offset(trackHeader.left + 16, ruler.bottom + 24),
              const Offset(0, -80),
            );
            await settle();
          }
          expect(anotherCheck(), findsWidgets);
          await tap(anotherCheck().first);
          await capture('grouping-two-selected');
          await tap(find.byKey(const ValueKey('mobile_group_rows_button')));
          await capture('grouping-created');
          expect(
            find.byKey(const ValueKey('mobile_cancel_group_rows_button')),
            findsNothing,
          );
        }
        final cancel = find.text('Cancel').hitTestable();
        if (cancel.evaluate().isNotEmpty) await tap(cancel);
      });
      await editor();
    }
    await step('chat keyboard', () async {
      await tap(find.text('Type...'));
      await capture('chat');
      // On iPad the first tap expands chat; the second activates its input.
      await tap(find.text('Type...'));
      // Activating the collapsed prompt already requests native input focus.
      // Wait for real IME metrics before tapping its moving replacement field;
      // a redundant tap during keyboard relayout can hit the old coordinates.
      for (var n = 0; n < 30 && tester.view.viewInsets.bottom == 0; n++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      debugPrint(
        'IPAD_UI_CHAT_FOCUS ${FocusManager.instance.primaryFocus} '
        'inset=${tester.view.viewInsets.bottom}',
      );
      expect(tester.view.viewInsets.bottom, greaterThan(0));
      expect(
        tester
            .widget<TextField>(find.byType(TextField).hitTestable().first)
            .focusNode
            ?.hasFocus,
        true,
      );
      await capture('chat-keyboard');
      if (androidAudit) {
        expect(find.text('Project Chat').hitTestable(), findsOneWidget);
        expect(
          tester.getRect(find.text('Project Chat')).top,
          greaterThanOrEqualTo(0),
        );
      }
      FocusManager.instance.primaryFocus?.unfocus();
      await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
      await capture('chat-dismissed-keyboard');
    });
    if (androidAudit && extendedAudit) {
      await step('chat help and usage', () async {
        await editor();
        await tap(
          find.byWidgetPredicate(
            (w) => w is EditorBottomGlassControl && w.label == 'AI help',
          ),
        );
        expect(find.byType(EditorHelpDialog), findsOneWidget);
        await capture('chat-capabilities-help');
        await tapScrolled(
          find.descendant(
            of: find.byType(EditorHelpDialog),
            matching: find.text('Close'),
          ),
        );
        await tap(find.byKey(const ValueKey('chat-usage')).hitTestable());
        await capture('chat-usage');
        await tester.binding.handlePopRoute();
        await settle();
      });
    }
    if (androidAudit &&
        (const bool.fromEnvironment('ANDROID_UI_EDITOR_ONLY') ||
            const bool.fromEnvironment('ANDROID_UI_CHAT_ONLY'))) {
      report['limitations'] = [
        ...report['limitations'] as List,
        'Editor-only follow-up; shell/authentication/account/piano captures are in the complete walkthrough report.',
      ];
      await tester.pumpWidget(const SizedBox.shrink());
      report['failures'] = failures;
      await File('${captures.path}/audit.json')
          .writeAsString(const JsonEncoder.withIndent('  ').convert(report));
      expect(
        failures,
        isEmpty,
        reason: 'Editor failures must be investigated, not hidden.',
      );
      return;
    }
    await tester.pumpWidget(const SizedBox.shrink());
    if (androidAudit) {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
      await tester.pump(const Duration(seconds: 2));
    }
    for (var n = 0; n < 12; n++) {
      await ProjectManager.createNewProjectDir(name: 'Isolated project $n');
    }
    await mount(const ProjectsScreen());
    await step('library sort and selection', () async {
      await capture('library');
      await tap(find.byKey(const ValueKey('project-tools-button')));
      await capture('library-sort');
      await dismiss();
      final select = find.byKey(const ValueKey('projects_selection_toggle'));
      await tap(select);
      await capture('library-selection');
      await tap(find.byKey(const ValueKey('projects_selection_cancel')));
    });
    await step('project options and rename', () async {
      final menu = find.byWidgetPredicate(
        (w) =>
            w.key is GlobalObjectKey &&
            '${(w.key as GlobalObjectKey).value}'.startsWith(
              'project_actions_',
            ),
      );
      await tap(menu);
      await capture('project-options');
      await tap(find.text('Rename'));
      await capture('project-rename');
      await tap(find.byKey(const ValueKey('projects_rename_cancel')));
      await tap(menu);
      await tap(find.text('Delete').hitTestable());
      await capture('project-delete-confirmation');
      await tap(find.byKey(const ValueKey('projects_delete_cancel')));
      await tap(menu);
      await tap(find.text('Version History').hitTestable());
      await capture('project-history-empty');
      expect(find.text('No versions yet.'), findsOneWidget);
      await tap(find.byIcon(Icons.close_rounded).hitTestable());
    });
    await step('cloud and demo pages', () async {
      await tap(find.text('Cloud').first);
      await capture('library-cloud-offline');
      await tap(find.text('Demo Projects').first);
      await capture('library-demos');
    });
    await mount(const SignedInShell());
    await step('signed-in shell and home', () async {
      await capture('shell-library');
      await tap(semanticLabel('Home'));
      await capture('home');
      await tester.dragFrom(point(550, 550), point(0, -500));
      await capture('home-scrolled');
    });
    await mount(const AccountScreen(showTopBar: false));
    await step('account language and settings', () async {
      await tap(semanticLabel('Language'));
      await capture('account-language');
      await dismiss();
      await tap(find.byIcon(Icons.settings_rounded));
      await capture('account-settings');
      expect(find.text('Local app preferences'), findsOneWidget);
      await tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
    });
    await step('account full scroll', () async {
      await capture('account-top');
      for (var n = 0; n < 5; n++) {
        await tester.dragFrom(point(620, 560), point(0, -450));
        await capture('account-scroll-$n');
      }
      await tester.ensureVisible(find.text('Legal & Privacy').first);
      final legalCard = find
          .ancestor(
            of: find.text('Legal & Privacy').first,
            matching: find.byType(AccountGlassSurface),
          )
          .first;
      await tap(find.descendant(of: legalCard, matching: find.text('Open')));
      expect(find.byType(LegalPrivacyCenterScreen), findsOneWidget);
      await capture('legal-privacy');
      await tester.dragFrom(point(600, 550), point(0, -700));
      await capture('legal-privacy-bottom');
    });
    if (androidAudit && extendedAudit) {
      await step('legal subpanels and deletion safeguards', () async {
        await tapScrolled(find.text('Subprocessors'));
        await capture('legal-subprocessors');
        await tester.binding.handlePopRoute();
        await settle();
        await tapScrolled(find.text('Open-source licenses'));
        await capture('legal-licenses');
        await tester.binding.handlePopRoute();
        await settle();
        await tapScrolled(find.text('Delete account permanently'));
        await capture('account-delete-safeguards');
        await tester.binding.handlePopRoute();
        await settle();
      });
      await mount(const AccountScreen(showTopBar: false));
      await step('password sheet keyboard and visibility', () async {
        await tapScrolled(find.text('Change'));
        await capture('password-change');
        final fields = find.byType(TextField).hitTestable();
        await tap(fields.first);
        await capture('password-change-keyboard');
        FocusManager.instance.primaryFocus?.unfocus();
        await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
        await settle();
        await tester.binding.handlePopRoute();
        await settle();
      });
    }
    await mount(const AccountScreen(showTopBar: false), editableProfile: true);
    await step('account editing calendar and music menu', () async {
      await tap(
        find.byWidgetPredicate(
          (w) =>
              w is MixroomShellRoundButton &&
              w.assetPath == kMixroomShellAccountEditPencilAsset,
        ),
      );
      await capture('account-edit');
      final birthday = find.widgetWithText(AccountProfileField, 'Birthday');
      await tester.ensureVisible(birthday);
      await tap(birthday);
      await capture('account-calendar');
      await tap(find.text('Cancel').hitTestable());
      final music = find.widgetWithText(
        AccountProfileField,
        'Using Mixroom for',
      );
      await tester.ensureVisible(music);
      await tap(music);
      await capture('account-music-menu');
      await dismiss();
    });
    // Leaving this isolated edit state discards the draft, never saves it.
    await mount(const AccountScreen(showTopBar: false));
    await step('account feedback composer', () async {
      await tester.ensureVisible(find.text('Feedback / bug report'));
      final card = find
          .ancestor(
            of: find.text('Feedback / bug report'),
            matching: find.byType(AccountGlassSurface),
          )
          .first;
      await tap(find.descendant(of: card, matching: find.text('Open')));
      await capture('account-feedback');
      await tap(find.byIcon(Icons.close_rounded).hitTestable());
    });
    await mount(const LoginScreen());
    await step('login and password reset', () async {
      await capture('login');
      await tap(find.text('Forgot password?'));
      await capture('password-reset');
      await dismiss();
    });
    await mount(const LoginScreen(initialMode: LoginEntryMode.createAccount));
    await step('signup', () async {
      await capture('signup');
      await tester.dragFrom(point(650, 550), point(0, -350));
      await capture('signup-bottom');
    });
    var onboardingCompleted = 0;
    await mount(
      RemoteWelcomeOnboardingScreen(onCompleted: () => onboardingCompleted++),
    );
    await step('onboarding four steps', () async {
      for (var n = 0; n < 4; n++) {
        await capture('onboarding-$n');
        final next = find.text(n == 3 ? 'Get Started!' : 'Next').hitTestable();
        await tap(next);
      }
      expect(onboardingCompleted, 1);
    });
    final pianoClip = await AudioTrack.create(
      file: File('${root.path}/visual-midi.mid'),
      originalFile: File('${root.path}/visual-midi.mid'),
      audioDuration: const Duration(seconds: 8),
      trimEnd: const Duration(seconds: 8),
      engineClipId: 101,
      label: 'Isolated MIDI',
      clipKind: ClipKind.midi,
      instrumentId: 'synth.basic',
      instrumentName: 'Basic Synth',
      midiNotes: const [],
    );
    final pianoClock = ValueNotifier(Duration.zero);
    addTearDown(pianoClock.dispose);
    for (var tab = 0; tab < 3; tab++) {
      await mount(
        Scaffold(
          body: SafeArea(
            child: PianoRollEditor(
              clip: pianoClip,
              availableInstruments: const [],
              bpm: 120,
              beatsPerBar: 4,
              projectPlayheadListenable: pianoClock,
              isPlaying: false,
              magnetEnabled: true,
              gridMode: TimelineGridMode.adaptive,
              fixedQuantizeDivisionsPerBar: 4,
              fullscreen: true,
              isRecording: false,
              initialTab: tab,
              onFullscreenChanged: (_) {},
              onClose: () {},
              onCommit: ({
                required notes,
                required instrumentParams,
                required instrumentId,
                required instrumentName,
              }) async {},
              onScrubRequested: (_) {},
            ),
          ),
        ),
      );
      await step('piano editor tab $tab', () async {
        await capture('piano-tab-$tab');
        if (tab == 0) {
          await tap(
            find.byWidgetPredicate(
              (w) => w is PianoRollControl && w.label == 'Piano roll help',
            ),
          );
          await capture('piano-help');
          await tap(find.text('Got it'));
          if (androidAudit && extendedAudit) {
            await tap(
              find.byWidgetPredicate(
                (w) => w is PianoRollControl && w.label == 'Piano roll tools',
              ),
            );
            await capture('piano-advanced-tools');
            await tester.binding.handlePopRoute();
            await settle();
          }
        }
      });
    }
    (report['limitations'] as List).add(
      androidAudit
          ? 'Android portrait shell and ${const bool.fromEnvironment('ANDROID_UI_PORTRAIT') ? 'portrait' : 'landscape'} editor checked on S23 Ultra; other physical Android devices not verified.'
          : 'iPad production configuration supports landscape only; portrait was not verified.',
    );
    await tester.pumpWidget(const SizedBox.shrink());
    report['failures'] = failures;
    await File('${captures.path}/audit.json')
        .writeAsString(const JsonEncoder.withIndent('  ').convert(report));
    debugPrint('IPAD_UI_AUDIT_DIRECTORY ${captures.path}');
    expect(
      failures,
      isEmpty,
      reason: 'Walkthrough failures must be investigated, not hidden.',
    );
  }, timeout: const Timeout(Duration(minutes: 20)));
}
