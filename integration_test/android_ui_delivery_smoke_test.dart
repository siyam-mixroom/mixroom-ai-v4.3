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
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/models/app_user_models.dart';
import 'package:mixroom/screens/audio_editor.dart';
import 'package:mixroom/screens/auth_gate.dart';
import 'package:mixroom/screens/signed_in_shell.dart';
import 'package:mixroom/widgets/auth_figma_shell.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_harness.dart';

class _OfflineIap extends IapService {
  @override
  Future<void> initialize() async {}
}

class _IncompleteProfile extends IntegrationTestAppUserService {
  @override
  bool get supportsRemoteProfileEdits => true;
  @override
  bool get hasPendingSignupProfileSync => false;
  @override
  bool get isResolvingPostSignIn => false;
  @override
  AppUserSnapshot get current => AppUserSnapshot.fromJson({
    ...super.current!.toJson(),
    'username': 'delivery_tester',
    'onboarding_state': 'profile_required',
    'music_profile': 'producer',
  });
}

// Run only with loopback services and --keep-app-running. All account/project
// mutations are isolated. Restore the normal main.dart app with adb install -r.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  testWidgets('isolated Android UI delivery smoke', (tester) async {
    expect(Platform.isAndroid, true);
    expect(const bool.fromEnvironment('ANDROID_UI_DELIVERY'), true);
    expect(AnalyticsConfig.hasPostHog, false);
    expect(AnalyticsConfig.sentryDsn, isEmpty);
    for (final endpoint in [
      const String.fromEnvironment('APP_API_BASE_URL'),
      const String.fromEnvironment('SUBSCRIPTION_API_BASE_URL'),
      const String.fromEnvironment('LLM_PROXY_API_BASE_URL'),
    ]) {
      expect(endpoint, 'http://127.0.0.1:1');
    }
    final originalPreferences = await SharedPreferences.getInstance();
    SharedPreferences.setMockInitialValues({
      for (final key in originalPreferences.getKeys())
        key: originalPreferences.get(key)!,
      'mixroom.daw_onboarding.seen.v1.integration-user': true,
      'mixroom.app_user.welcome_seen.v1.integration-user': true,
    });
    final root = await Directory.systemTemp.createTemp('mixroom_delivery_');
    final captures = await Directory.systemTemp.createTemp(
      'mixroom_delivery_captures_',
    );
    ProjectManager.setRootDirectoryForTesting(root);
    final iap = _OfflineIap();
    final signupProfile = _IncompleteProfile();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      ProjectManager.setRootDirectoryForTesting(null);
      iap.dispose();
      signupProfile.dispose();
      await root.delete(recursive: true);
    });
    await LiquidGlassWidgets.initialize();
    await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    await binding.convertFlutterSurfaceToImage();
    final report = <String, dynamic>{
      'capture_directory': captures.path,
      'isolated_account_and_projects': true,
      'steps': <String>[],
      'limitations': [
        'No live signup, purchases, cloud, or audio hardware changes.',
      ],
    };
    binding.reportData = report;
    debugPrint('ANDROID_DELIVERY_CAPTURE_DIRECTORY ${captures.path}');

    Future<void> capture(String name) async {
      await tester.pump(const Duration(milliseconds: 800));
      final bytes = await binding.takeScreenshot(name);
      await File('${captures.path}/$name.png').writeAsBytes(bytes);
      report.remove('screenshots');
      (report['steps'] as List).add(name);
      debugPrint('ANDROID_DELIVERY_STEP $name');
      expect(tester.takeException(), isNull, reason: name);
    }

    Future<void> mount(Widget page, {bool incompleteProfile = false}) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpWidget(
        AppGlassQualityScope(
          child: ChangeNotifierProvider<IapService>.value(
            value: iap,
            child: buildIntegrationTestApp(
              home: page,
              appUserServiceOverride: incompleteProfile ? signupProfile : null,
              theme: ThemeData(
                brightness: Brightness.dark,
                fontFamily: 'Pretendard',
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 3));
    }

    Future<void> tap(Finder finder) async {
      finder.reset();
      expect(finder.hitTestable(), findsWidgets);
      await tester.tap(finder.hitTestable().first);
      await tester.pump(const Duration(milliseconds: 800));
    }

    Future<void> waitFor(Finder finder) async {
      for (var n = 0; n < 150 && finder.evaluate().isEmpty; n++) {
        await tester.pump(const Duration(milliseconds: 200));
        finder.reset();
      }
      expect(finder, findsWidgets);
    }

    Finder identifier(String value) => find.byWidgetPredicate(
      (widget) => widget is Semantics && widget.properties.identifier == value,
    );

    await mount(const AuthGate(), incompleteProfile: true);
    expect(find.byKey(const ValueKey('required_profile')), findsOneWidget);
    final generate = find.ancestor(
      of: find.text('Generate username'),
      matching: find.byWidgetPredicate((widget) => widget is TextButton),
    );
    await Scrollable.ensureVisible(tester.element(generate), alignment: .5);
    await capture('signup-generator-before');
    await tap(generate);
    final username = tester.widget<MixroomGlassTextFieldRow>(
      find.byType(MixroomGlassTextFieldRow).first,
    );
    expect(username.controller.text, matches(RegExp(r'^mixroom-user\d{9}$')));
    await capture('signup-generator-after');
    final done = find.byWidgetPredicate(
      (widget) => widget is MixroomGlassPillButton && widget.label == 'Done',
    );
    await Scrollable.ensureVisible(tester.element(done), alignment: .5);
    await tester.pump(const Duration(milliseconds: 800));
    await tap(done);
    expect(
      find.text('Please agree to the Terms of Service and Privacy Policy.'),
      findsOneWidget,
    );
    await capture('signup-consent-validation');

    const projectName = 'Isolated delivery project';
    await ProjectManager.createNewProjectDir(name: projectName);
    await mount(const SignedInShell());
    final project = find.byWidgetPredicate(
      (widget) =>
          widget is Semantics &&
          (widget.properties.label ?? '').startsWith(
            'Open project $projectName,',
          ),
    );
    await waitFor(project);
    await capture('library');
    await tap(project);
    await waitFor(find.byType(AudioEditorScreen));
    await waitFor(identifier('daw.project_settings'));
    await capture('editor');
    await tap(identifier('daw.project_settings'));
    await capture('settings');
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.text('Project Settings'), findsNothing);
    await tap(identifier('daw.tempo_settings'));
    await capture('tempo');
    await tap(identifier('daw.tempo_settings'));
    expect(find.text('Time Signature'), findsNothing);
    await tap(identifier('daw.navigation.back'));
    await waitFor(project);
    expect(find.byType(AudioEditorScreen), findsNothing);
    await capture('library-after-back');
    await tap(find.byType(TextField).hitTestable().first);
    await capture('library-search-keyboard');
    expect(tester.view.viewInsets.bottom, greaterThan(0));
    // handlePopRoute bypasses Android's IME Back handling and would pop the
    // root app route. Test Flutter keyboard dismissal here; exercise native
    // Android Back separately in the restored main.dart app.
    FocusManager.instance.primaryFocus?.unfocus();
    await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    for (var n = 0; n < 30 && tester.view.viewInsets.bottom > 0; n++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(tester.view.viewInsets.bottom, 0);
    await capture('library-search-dismissed');
    report['completed'] = true;
    await File('${captures.path}/report.json')
        .writeAsString(const JsonEncoder.withIndent('  ').convert(report));
  }, timeout: const Timeout(Duration(minutes: 5)));
}
