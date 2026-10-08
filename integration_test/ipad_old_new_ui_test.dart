// A common workload for the archived pre-revamp UI and current branch UI.
// No real projects, account writes, purchases or network services are used.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:juce_audio_engine/juce_audio_engine.dart';
import 'package:mixroom/config/analytics_config.dart';
import 'package:mixroom/helpers/iap_service.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/screens/account.dart';
import 'package:mixroom/screens/audio_editor.dart';
import 'package:mixroom/screens/signed_in_shell.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../tool/generate_daw_stress_project.dart' as stress;
import 'test_harness.dart';
import 'ui_comparison_material.dart';

class _OfflineIap extends IapService {
  @override
  Future<void> initialize() async {}
}

Finder _semantic(String id) => find.byWidgetPredicate(
  (widget) => widget is Semantics && widget.properties.identifier == id,
);

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized()
    ..framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  const mobileContentStudy = bool.fromEnvironment('MOBILE_CONTENT_PERFORMANCE');
  if (!(mobileContentStudy || const bool.fromEnvironment('IPAD_OLD_NEW_UI')) ||
      !(Platform.isIOS || mobileContentStudy && Platform.isAndroid) ||
      AnalyticsConfig.hasPostHog ||
      AnalyticsConfig.sentryDsn.isNotEmpty ||
      const String.fromEnvironment('APP_API_BASE_URL') !=
          'http://127.0.0.1:1' ||
      const String.fromEnvironment('SUBSCRIPTION_API_BASE_URL') !=
          'http://127.0.0.1:1' ||
      const String.fromEnvironment('LLM_PROXY_API_BASE_URL') !=
          'http://127.0.0.1:1') {
    throw StateError(
      'Requires opt-in mobile comparison and offline endpoints.',
    );
  }

  testWidgets('matched old/new iPad UI workflows', (tester) async {
    final originalPrefs = await SharedPreferences.getInstance();
    SharedPreferences.setMockInitialValues({
      for (final key in originalPrefs.getKeys()) key: originalPrefs.get(key)!,
      'mixroom.app_user.welcome_seen.v1.integration-user': true,
      'mixroom.daw_onboarding.seen.v1.integration-user': true,
    });
    final root = await Directory.systemTemp.createTemp('mixroom_old_new_ui_');
    ProjectManager.setRootDirectoryForTesting(root);
    final iap = _OfflineIap();
    addTearDown(() async {
      await JuceAudioEngine.pause();
      await tester.pumpWidget(const SizedBox.shrink());
      ProjectManager.setRootDirectoryForTesting(null);
      iap.dispose();
      await root.delete(recursive: true); // Only this fresh synthetic fixture.
    });
    await initializeComparisonMaterial();
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    final report = <String, dynamic>{
      'variant': const String.fromEnvironment('UI_COMPARISON_VARIANT'),
      'source_revision': const String.fromEnvironment('UI_SOURCE_REVISION'),
      'started_utc': DateTime.now().toUtc().toIso8601String(),
      'device': {
        'platform': Platform.operatingSystem,
        'logical_width': size.width,
        'logical_height': size.height,
        'dpr': tester.view.devicePixelRatio,
        'refresh_hz': tester.view.display.refreshRate,
      },
      'workload': {
        'library_projects': 35,
        'editor_rows': 12,
        'editor_clips': 36,
        'editor_seed': 17,
        'mock_services': true,
        'warm_runs_per_workflow': 3,
      },
      'measurements': <String, dynamic>{},
      if (Platform.isAndroid &&
          const bool.fromEnvironment('UI_PERFORMANCE_SCREENSHOTS'))
        'performance_warning':
            'Visual-only Android capture converts the Flutter '
            'surface to an ImageView. These timings are not benchmark results.',
    };
    binding.reportData = report;

    Future<void> mount(Widget page) async {
      await tester.pumpWidget(
        wrapComparisonMaterial(
          ChangeNotifierProvider<IapService>.value(
            value: iap,
            child: buildIntegrationTestApp(
              home: Theme(
                data: ThemeData(
                  brightness: Brightness.dark,
                  fontFamily: 'Pretendard',
                ),
                child: page,
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 4));
    }

    Map<String, num> stats(List<double> values) {
      values.sort();
      return {
        'count': values.length,
        'p50_ms': values.isEmpty
            ? 0
            : values[((values.length - 1) * .5).round()],
        'p95_ms': values.isEmpty
            ? 0
            : values[((values.length - 1) * .95).round()],
        'max_ms': values.isEmpty ? 0 : values.last,
        'over_16_67_ms': values.where((v) => v > 1000 / 60).length,
        'over_33_33_ms': values.where((v) => v > 1000 / 30).length,
        'over_display_budget': values
            .where((v) => v > 1000 / tester.view.display.refreshRate)
            .length,
      };
    }

    Map<String, int> renderInventory() {
      var standard = 0;
      var filters = 0;
      final keys = <BackdropKey>{};
      void visit(RenderObject r) {
        if (r.runtimeType.toString() == '_RenderLightweightGlass') standard++;
        if (r is RenderBackdropFilter && r.enabled) {
          filters++;
          if (r.backdropKey != null) keys.add(r.backdropKey!);
        }
        r.visitChildren(visit);
      }

      visit(binding.rootElement!.findRenderObject()!);
      final submittedFilters = <BackdropFilterLayer>[];
      void visitLayer(Layer layer) {
        if (layer is BackdropFilterLayer) submittedFilters.add(layer);
        if (layer is ContainerLayer) {
          for (
            Layer? child = layer.firstChild;
            child != null;
            child = child.nextSibling
          ) {
            visitLayer(child);
          }
        }
      }

      // Submitted compositor layers, not a claim about actual GPU pass counts.
      // ignore: invalid_use_of_protected_member
      final rootLayer = binding.renderViews.first.layer;
      if (rootLayer != null) visitLayer(rootLayer);
      return {
        'standard_renderers': standard,
        'other_backdrop_filters': filters,
        'distinct_other_backdrop_keys': keys.length,
        'submitted_filter_layers': submittedFilters.length,
        'submitted_capture_keys': submittedFilters
            .map((layer) => layer.backdropKey)
            .whereType<BackdropKey>()
            .toSet()
            .length,
      };
    }

    Future<void> measure(String name, Future<void> Function() action) async {
      await tester.pump(const Duration(seconds: 2));
      final frames = <FrameTiming>[];
      final rssBefore = ProcessInfo.currentRss / 1048576;
      void collect(List<FrameTiming> values) => frames.addAll(values);
      binding.addTimingsCallback(collect);
      await action();
      await tester.pump(const Duration(seconds: 1));
      binding.removeTimingsCallback(collect);
      expect(frames, isNotEmpty, reason: name);
      final result = {
        'build': stats(
          frames.map((f) => f.buildDuration.inMicroseconds / 1000).toList(),
        ),
        'raster': stats(
          frames.map((f) => f.rasterDuration.inMicroseconds / 1000).toList(),
        ),
        'rss_before_mb': rssBefore,
        'rss_after_mb': ProcessInfo.currentRss / 1048576,
        'effective_quality': comparisonEffectiveQuality(
          tester.element(find.byType(Scaffold).first),
        ),
        'render_inventory': renderInventory(),
      };
      (report['measurements'] as Map)[name] = result;
      debugPrint('IPAD_OLD_NEW_UI $name $result');
      expect(tester.takeException(), isNull, reason: name);
    }

    Future<void> scrollGesture(Offset origin, double delta) async {
      for (var n = 0; n < 8; n++) {
        await tester.timedDragFrom(
          origin,
          Offset(0, n < 4 ? -delta : delta),
          const Duration(milliseconds: 600),
        );
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    var androidCaptureConverted = false;
    Future<void> screenshot(String name) async {
      if (const bool.fromEnvironment('UI_PERFORMANCE_SCREENSHOTS')) {
        if (Platform.isAndroid && !androidCaptureConverted) {
          await binding.convertFlutterSurfaceToImage();
          androidCaptureConverted = true;
        }
        await tester.pump(const Duration(seconds: 2));
        await binding.takeScreenshot(name); // Always outside timed intervals.
      }
    }

    for (var n = 0; n < 35; n++) {
      await ProjectManager.createNewProjectDir(name: 'Isolated project $n');
    }
    await mount(const SignedInShell());
    expect(find.byKey(const Key('projects_screen')), findsOneWidget);
    await scrollGesture(Offset(size.width * .5, size.height * .55), 270);
    await screenshot('library');
    for (var round = 1; round <= 3; round++) {
      await measure(
        'library_scroll_$round',
        () => scrollGesture(Offset(size.width * .5, size.height * .55), 270),
      );
      await measure('library_switch_$round', () async {
        for (var n = 0; n < 3; n++) {
          // Phone Projects exposes Cloud here; demos live on its Platform page.
          await tester.tap(
            find.text(Platform.isAndroid ? 'Cloud' : 'Demo Projects').first,
          );
          await tester.pump(const Duration(milliseconds: 700));
          await tester.tap(find.text('On Device').first);
          await tester.pump(const Duration(milliseconds: 700));
        }
      });
    }
    final accountNavigation = find.byWidgetPredicate(
      (w) => w is Semantics && w.properties.label == 'Account',
    );
    // The old rail exposes its label through Tooltip rather than Semantics.
    await tester.tap(
      accountNavigation.evaluate().isNotEmpty
          ? accountNavigation.last
          : find.byTooltip('Account').last,
    );
    await tester.pump(const Duration(seconds: 4));
    expect(find.byType(AccountScreen), findsOneWidget);
    final accountScroll = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(AccountScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await scrollGesture(Offset(size.width * .5, size.height * .6), 250);
    accountScroll.position.jumpTo(0);
    await screenshot('account');
    for (var round = 1; round <= 3; round++) {
      accountScroll.position.jumpTo(0);
      await measure(
        'account_scroll_$round',
        () => scrollGesture(Offset(size.width * .5, size.height * .6), 250),
      );
    }

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
    final fixture = await stress.generateStressProject(
      stress.StressProjectOptions(
        outputDirectory: Directory('${root.path}/editor_fixture'),
        rowCount: 12,
        clipCount: 36,
        seed: 17,
        projectName: 'Isolated old/new UI benchmark',
        minClipDurationSeconds: .5,
        maxClipDurationSeconds: 2,
      ),
    );
    final controller = AudioEditorEvaluationController();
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
    await scrollGesture(Offset(150, size.height * .55), 220);
    await screenshot('editor');
    for (var round = 1; round <= 3; round++) {
      await measure(
        'editor_scroll_$round',
        () => scrollGesture(Offset(150, size.height * .55), 220),
      );
      await measure('editor_popups_$round', () async {
        for (var n = 0; n < 2; n++) {
          await tester.tap(_semantic('daw.project_settings'));
          await tester.pump(const Duration(milliseconds: 700));
          expect(
            find.byKey(const Key('project_settings_close_button')),
            findsOneWidget,
          );
          await tester.ensureVisible(
            find.byKey(const Key('project_settings_close_button')),
          );
          await tester.tap(
            find.byKey(const Key('project_settings_close_button')),
          );
          await tester.pump(const Duration(milliseconds: 700));
          expect(
            find.byKey(const Key('project_settings_close_button')),
            findsNothing,
          );
          await tester.tap(_semantic('daw.tempo_settings'));
          await tester.pump(const Duration(milliseconds: 700));
          expect(find.text('Time Signature').hitTestable(), findsOneWidget);
          await tester.tapAt(const Offset(15, 250));
          await tester.pump(const Duration(milliseconds: 700));
          // Legacy popovers retain their children at zero opacity. Check
          // actual interactive visibility, not whether the text is mounted.
          expect(find.text('Time Signature').hitTestable(), findsNothing);
        }
      });
    }
    await tester.tap(_semantic('daw.transport.play_pause'));
    await tester.pump(const Duration(seconds: 2));
    expect((controller.snapshot()['transport'] as Map)['playing'], true);
    for (var round = 1; round <= 3; round++) {
      await measure(
        'editor_playback_$round',
        () => tester.pump(const Duration(seconds: 6)),
      );
    }
    await tester.tap(_semantic('daw.transport.play_pause'));
    await tester.pump(const Duration(milliseconds: 300));
    expect((controller.snapshot()['transport'] as Map)['playing'], false);
    report['finished_utc'] = DateTime.now().toUtc().toIso8601String();
  }, timeout: const Timeout(Duration(minutes: 8)));
}
