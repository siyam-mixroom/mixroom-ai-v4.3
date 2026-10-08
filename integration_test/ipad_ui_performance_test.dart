import 'dart:io';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/config/analytics_config.dart';
import 'package:mixroom/helpers/iap_service.dart';
import 'package:mixroom/helpers/app_glass_quality.dart';
import 'package:juce_audio_engine/juce_audio_engine.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/screens/account.dart';
import 'package:mixroom/screens/audio_editor.dart';
import 'package:mixroom/screens/projects.dart';
import 'package:mixroom/screens/signed_in_shell.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../tool/generate_daw_stress_project.dart' as stress;
import 'test_harness.dart';

// Opt-in physical-device baseline. Never uses the user's project root, account,
// purchases, or remote services. Run with flutter drive --profile --no-dds.
class _OfflineIap extends IapService {
  @override
  Future<void> initialize() async {}
}

Finder _semantic(String id) => find.byWidgetPredicate(
  (widget) => widget is Semantics && widget.properties.identifier == id,
);

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  if (!const bool.fromEnvironment('IPAD_UI_PROFILE')) {
    throw StateError(
      'This device-only benchmark requires IPAD_UI_PROFILE=true',
    );
  }
  if (!Platform.isIOS ||
      AnalyticsConfig.hasPostHog ||
      AnalyticsConfig.sentryDsn.isNotEmpty ||
      const String.fromEnvironment('APP_API_BASE_URL') !=
          'http://127.0.0.1:1' ||
      const String.fromEnvironment('SUBSCRIPTION_API_BASE_URL') !=
          'http://127.0.0.1:1' ||
      const String.fromEnvironment('LLM_PROXY_API_BASE_URL') !=
          'http://127.0.0.1:1') {
    throw StateError(
      'Use an iOS device, disabled analytics, and loopback-only service endpoints.',
    );
  }

  // Diagnostic only: fixed-tier A/B requires every layer to respect the scope
  // ceiling. glassInventory intentionally fails if the library bypasses it.
  // Uses the production resolver and mobile policy, with no temporary overrides.
  const ab = bool.fromEnvironment('IPAD_GLASS_AB');
  const confirmation = bool.fromEnvironment('IPAD_GLASS_AB_CONFIRM');
  const minimalOnly = bool.fromEnvironment('IPAD_GLASS_MINIMAL_ONLY');
  const shellProfile = bool.fromEnvironment('IPAD_UI_SHELL_PROFILE');
  final fixedQuality = ab || minimalOnly;
  final runs = minimalOnly
      ? <(String, GlassQuality?)>[('minimal', GlassQuality.minimal)]
      : ab
      ? <(String, GlassQuality?)>[
          ('standard_1', GlassQuality.standard),
          ('minimal_1', GlassQuality.minimal),
          if (!confirmation) ('minimal_2', GlassQuality.minimal),
          if (!confirmation) ('standard_2', GlassQuality.standard),
        ]
      : <(String, GlassQuality?)>[('adaptive_baseline', null)];
  final allReports = <String, dynamic>{
    'comparison': minimalOnly
        ? 'fixed-quality Minimal rendering optimization measurement'
        : confirmation
        ? 'fixed-quality Standard / Minimal, frame-only S-M confirmation'
        : 'fixed-quality Standard / Minimal, S-M-M-S order',
    'production_library_changed': true,
    'benchmark_layer_cap_override': false,
    'runs': <String, dynamic>{},
  };
  for (final run in runs) {
    testWidgets('isolated older-iPad UI and playback ${run.$1}', (
      tester,
    ) async {
      final captureRoot = await Directory.systemTemp.createTemp(
        'mixroom_ipad_render_profile_',
      );
      // Preserve the device's preferences for a representative baseline, but
      // route every Dart preference write to memory for this test process.
      final originalPreferences = await SharedPreferences.getInstance();
      SharedPreferences.setMockInitialValues({
        for (final key in originalPreferences.getKeys())
          key: originalPreferences.get(key)!,
        'mixroom.daw_onboarding.seen.v1.integration-user': true,
        'mixroom.app_user.welcome_seen.v1.integration-user': true,
      });
      final root = await Directory.systemTemp.createTemp(
        'mixroom_ipad_ui_profile_',
      );
      ProjectManager.setRootDirectoryForTesting(root);
      final iap = _OfflineIap();
      addTearDown(() async {
        await JuceAudioEngine.pause();
        ProjectManager.setRootDirectoryForTesting(null);
        iap.dispose();
        // Exact, freshly generated test directory only; no real project data.
        await root.delete(recursive: true);
      });
      final reports = <String, dynamic>{};
      if (fixedQuality) {
        (allReports['runs'] as Map<String, dynamic>)[run.$1] = reports;
        binding.reportData = allReports;
      } else {
        binding.reportData = reports;
      }
      reports['requested_quality'] = run.$2?.name ?? 'adaptive';
      reports['device'] = {
        'refresh_hz': tester.view.display.refreshRate,
        'logical_width': tester.view.physicalSize.width / tester.view.devicePixelRatio,
        'logical_height': tester.view.physicalSize.height / tester.view.devicePixelRatio,
        'dpr': tester.view.devicePixelRatio,
      };
      reports['signed_in_shell'] = shellProfile;
      reports['started_utc'] = DateTime.now().toUtc().toIso8601String();
      final performanceWarnings = <String>[];
      reports['performance_warnings'] = performanceWarnings;
      final originalErrorHandler = FlutterError.onError;
      FlutterError.onError = (details) {
        // The library emits a diagnostic FlutterError for a missed performance
        // budget. Record it as a failed performance check, but continue gathering
        // other scenarios. All real framework/application errors remain fatal.
        if (details.exceptionAsString() ==
            'Exception: GlassQuality.premium performance budget exceeded') {
          performanceWarnings.add(details.exceptionAsString());
          debugPrint(
            'IPAD_UI_PERFORMANCE_WARNING ${details.exceptionAsString()}',
          );
          return;
        }
        originalErrorHandler?.call(details);
      };
      addTearDown(() => FlutterError.onError = originalErrorHandler);
      final qualityEvents = <String>[];
      final qualityDiagnostics = <Map<String, dynamic>>[];
      reports['adaptive_diagnostics'] = qualityDiagnostics;
      await LiquidGlassWidgets.initialize();

      Future<void> mount(Widget page) async {
        await tester.pumpWidget(
          LiquidGlassWidgets.wrap(
            adaptiveQuality: true,
            adaptiveConfig: GlassAdaptiveScopeConfig(
              initialQuality: run.$2,
              minQuality: run.$2 ?? AppGlassQuality.mobileConfig.minQuality,
              maxQuality: run.$2 ?? AppGlassQuality.mobileConfig.maxQuality,
              targetFrameMs: AppGlassQuality.mobileConfig.targetFrameMs,
              warmupPremiumThresholdMs:
                  AppGlassQuality.mobileConfig.warmupPremiumThresholdMs,
              warmupStandardThresholdMs:
                  AppGlassQuality.mobileConfig.warmupStandardThresholdMs,
              degradeThresholdMultiplier:
                  AppGlassQuality.mobileConfig.degradeThresholdMultiplier,
              allowStepUp: !ab,
              onQualityChanged: (previous, quality) =>
                  qualityEvents.add('${previous.name}->${quality.name}'),
              onDiagnostic: (diagnostic) => qualityDiagnostics.add({
                'utc': DateTime.now().toUtc().toIso8601String(),
                'from': diagnostic.from.name,
                'to': diagnostic.to.name,
                'reason': diagnostic.reason.name,
                'p75_ms': diagnostic.p75Ms,
                'p95_ms': diagnostic.p95Ms,
                'frames': diagnostic.framesMeasured,
              }),
            ),
            brightnessResolver: Theme.maybeBrightnessOf,
            child: ChangeNotifierProvider<IapService>.value(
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
        await tester.pump(const Duration(seconds: 3));
        final logical = tester.view.physicalSize / tester.view.devicePixelRatio;
        reports['logical_size'] = {
          'width': logical.width,
          'height': logical.height,
        };
        reports['device_pixel_ratio'] = tester.view.devicePixelRatio;
      }

      Map<String, dynamic> glassInventory() {
        final surfaces = <String, int>{};
        final layers = <String, int>{};
        var rendererLayers = 0;
        var backdropFilters = 0;
        var sharedBlurFilters = 0;
        final backdropKeys = <BackdropKey>{};
        void visit(Element element) {
          final widget = element.widget;
          if (widget is AdaptiveGlass) {
            surfaces.update(
              widget.quality.name,
              (n) => n + 1,
              ifAbsent: () => 1,
            );
          }
          if (widget is InheritedLiquidGlass) {
            layers.update(widget.quality.name, (n) => n + 1, ifAbsent: () => 1);
          }
          if (widget is LiquidGlassLayer) rendererLayers++;
          if (widget is BackdropFilter) {
            backdropFilters++;
            final key = widget.backdropGroupKey;
            if (key != null) {
              sharedBlurFilters++;
              backdropKeys.add(key);
            }
          }
          element.visitChildren(visit);
        }

        visit(WidgetsBinding.instance.rootElement!);
        if (fixedQuality) {
          expect(surfaces.keys.every((q) => q == run.$2!.name), true);
          expect(layers.keys.every((q) => q == run.$2!.name), true);
        } else {
          expect(surfaces.keys, isNot(contains('premium')));
          expect(layers.keys, isNot(contains('premium')));
          final ceiling = GlassAdaptiveScopeData.maybeOf(
            tester.element(find.byType(Scaffold).first),
          )?.effectiveQuality;
          if (ceiling == GlassQuality.minimal) {
            expect(surfaces.keys.every((q) => q == 'minimal'), true);
            expect(layers.keys.every((q) => q == 'minimal'), true);
          }
        }
        expect(rendererLayers, 0);
        return {
          'surfaces': surfaces,
          'inherited_layers': layers,
          'full_renderer_layer_count': rendererLayers,
          'backdrop_filter_count': backdropFilters,
          'shared_blur_filter_count': sharedBlurFilters,
          'shared_backdrop_key_count': backdropKeys.length,
        };
      }

      Future<void> screenshot(String name) async {
        reports['${name}_glass_inventory'] = glassInventory();
        if (confirmation) return;
        final bytes = await binding.takeScreenshot(
          fixedQuality ? '${run.$1}-$name' : name,
        );
        await File('${captureRoot.path}/${run.$1}-$name.png')
            .writeAsBytes(bytes);
      }

      Future<void> measure(String name, Future<void> Function() action) async {
        // Flush previously batched engine timings before collecting this phase.
        await tester.pump(const Duration(seconds: 2));
        final frames = <FrameTiming>[];
        final qualityAtStart = GlassAdaptiveScopeData.maybeOf(
          tester.element(find.byType(Scaffold).first),
        )?.effectiveQuality;
        final rssBefore = ProcessInfo.currentRss;
        final trace = developer.TimelineTask()
          ..start('IPAD_AB_${run.$1}_$name');
        void collect(List<FrameTiming> values) => frames.addAll(values);
        SchedulerBinding.instance.addTimingsCallback(collect);
        final clock = Stopwatch()..start();
        await action();
        clock.stop();
        trace.finish();
        await tester.pump(const Duration(seconds: 1));
        SchedulerBinding.instance.removeTimingsCallback(collect);
        final build =
            frames.map((f) => f.buildDuration.inMicroseconds / 1000).toList()
              ..sort();
        final raster =
            frames.map((f) => f.rasterDuration.inMicroseconds / 1000).toList()
              ..sort();
        final total =
            frames.map((f) => f.totalSpan.inMicroseconds / 1000).toList()
              ..sort();
        Map<String, dynamic> stats(List<double> values) => {
          'count': values.length,
          'mean_ms': values.isEmpty
              ? 0
              : values.reduce((a, b) => a + b) / values.length,
          'p50_ms': values.isEmpty
              ? 0
              : values[((values.length - 1) * .50).round()],
          'p95_ms': values.isEmpty
              ? 0
              : values[((values.length - 1) * .95).round()],
          'max_ms': values.isEmpty ? 0 : values.last,
          'over_16_67_ms': values.where((v) => v > 16.667).length,
          'over_8_33_ms': values.where((v) => v > 1000 / 120).length,
          'over_33_33_ms': values.where((v) => v > 33.333).length,
        };
        reports[name] = {
          'action_wall_ms': clock.elapsedMilliseconds,
          'rss_before_mb': rssBefore / (1024 * 1024),
          'rss_after_mb': ProcessInfo.currentRss / (1024 * 1024),
          'rss_max_mb': ProcessInfo.maxRss / (1024 * 1024),
          'glass_inventory': glassInventory(),
          'build': stats(build),
          'raster': stats(raster),
          'total_span': stats(total),
          'quality_events': List<String>.of(qualityEvents),
          'adaptive_ceiling': GlassAdaptiveScopeData.maybeOf(
            tester.element(find.byType(Scaffold).first),
          )?.effectiveQuality.name,
        };
        if (fixedQuality) {
          expect(qualityAtStart, run.$2);
          expect(reports[name]['adaptive_ceiling'], run.$2!.name);
          expect(qualityEvents, isEmpty);
        }
        // Aggregate synthetic measurements only, no user content.
        debugPrint('IPAD_UI_RESULT ${run.$1} $name ${reports[name]}');
        expect(tester.takeException(), isNull, reason: name);
      }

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
      await screenshot('editor');
      // Capture outside timing windows: native screenshot readback is not normal
      // application work and must not contaminate interaction measurements.
      await tester.tap(_semantic('daw.project_settings'));
      await tester.pump(const Duration(milliseconds: 700));
      await screenshot('settings');
      await tester.ensureVisible(
        find.byKey(const Key('project_settings_close_button')),
      );
      await tester.tap(find.byKey(const Key('project_settings_close_button')));
      await tester.pump(const Duration(milliseconds: 700));
      await tester.tap(_semantic('daw.tempo_settings'));
      await tester.pump(const Duration(milliseconds: 700));
      await screenshot('tempo');
      await tester.tapAt(const Offset(15, 250));
      await tester.pump(const Duration(milliseconds: 700));
      reports['workload'] = {
        'rows': 12,
        'clips': 36,
        'seed': 17,
        'mock_services': true,
      };
      await measure(
        'editor_idle',
        () => tester.pump(const Duration(seconds: 8)),
      );
      for (var repeat = 0; repeat < 2; repeat++) {
        await measure('editor_popups_$repeat', () async {
          for (var n = 0; n < 3; n++) {
            await tester.tap(_semantic('daw.project_settings'));
            await tester.pump(const Duration(milliseconds: 600));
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
            await tester.pump(const Duration(milliseconds: 600));
            expect(
              find.byKey(const Key('project_settings_close_button')),
              findsNothing,
            );
            await tester.tap(_semantic('daw.tempo_settings'));
            await tester.pump(const Duration(milliseconds: 600));
            expect(find.text('Time Signature'), findsOneWidget);
            await tester.tapAt(const Offset(15, 250));
            await tester.pump(const Duration(milliseconds: 600));
            expect(find.text('Time Signature'), findsNothing);
          }
        });
        await measure('editor_scroll_$repeat', () async {
          final size = tester.view.physicalSize / tester.view.devicePixelRatio;
          for (var n = 0; n < 8; n++) {
            await tester.timedDragFrom(
              Offset(150, size.height * .55),
              Offset(0, n.isEven ? -220 : 220),
              const Duration(milliseconds: 550),
            );
            await tester.pump(const Duration(milliseconds: 250));
          }
        });
      }
      await tester.tap(_semantic('daw.transport.play_pause'));
      await tester.pump(const Duration(seconds: 1));
      expect((controller.snapshot()['transport'] as Map)['playing'], true);
      await JuceAudioEngine.resetRealtimePerformanceStats();
      final transportBefore = await JuceAudioEngine.getTransportSeconds();
      await measure(
        'editor_playback',
        () => tester.pump(const Duration(seconds: 10)),
      );
      final diagnostics = await JuceAudioEngine.getEngineDiagnostics();
      reports['audio'] = {
        'callbacks': diagnostics.realtimeCallbackCount,
        'over_budget_callbacks': diagnostics.realtimeCallbackOverBudgetCount,
        'average_ms': diagnostics.realtimeCallbackAvgMs,
        'max_ms': diagnostics.realtimeCallbackMaxMs,
        'budget_ms': diagnostics.realtimeCallbackBudgetMs,
        'sample_rate': diagnostics.sampleRate,
        'transport_advanced_seconds':
            await JuceAudioEngine.getTransportSeconds() - transportBefore,
      };
      expect(diagnostics.realtimeCallbackCount, greaterThan(0));
      expect(reports['audio']['transport_advanced_seconds'], greaterThan(8));
      expect(reports['editor_playback']['raster']['count'], greaterThan(20));
      await tester.tap(_semantic('daw.transport.play_pause'));
      await tester.pump(const Duration(milliseconds: 300));
      expect((controller.snapshot()['transport'] as Map)['playing'], false);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));

      for (var n = 0; n < 35; n++) {
        await ProjectManager.createNewProjectDir(name: 'Isolated project $n');
      }
      await mount(
        shellProfile ? const SignedInShell() : const ProjectsScreen(),
      );
      await screenshot('library');
      expect(find.byKey(const Key('projects_screen')), findsOneWidget);
      for (var repeat = 0; repeat < 2; repeat++) {
        await measure('library_switch_$repeat', () async {
          for (var n = 0; n < 4; n++) {
            await tester.tap(find.text('Demo Projects').first);
            await tester.pump(const Duration(milliseconds: 700));
            await tester.tap(find.text('On Device').first);
            await tester.pump(const Duration(milliseconds: 700));
          }
        });
        await measure('library_scroll_$repeat', () async {
          final size = tester.view.physicalSize / tester.view.devicePixelRatio;
          for (var n = 0; n < 8; n++) {
            await tester.timedDragFrom(
              Offset(size.width * .5, size.height * .55),
              Offset(0, n.isEven ? -270 : 270),
              const Duration(milliseconds: 550),
            );
            await tester.pump(const Duration(milliseconds: 250));
          }
        });
      }
      if (shellProfile) {
        await tester.tap(
          find.byWidgetPredicate(
            (widget) =>
                widget is Semantics && widget.properties.label == 'Account',
          ),
        );
        await tester.pump(const Duration(seconds: 3));
      } else {
        await mount(const AccountScreen(showTopBar: false));
      }
      await screenshot('account');
      expect(find.byKey(const ValueKey('account-page-scroll')), findsOneWidget);
      for (var repeat = 0; repeat < 2; repeat++) {
        await measure('account_scroll_$repeat', () async {
          final size = tester.view.physicalSize / tester.view.devicePixelRatio;
          for (var n = 0; n < 10; n++) {
            await tester.timedDragFrom(
              Offset(size.width * .55, size.height * .6),
              Offset(0, n < 5 ? -250 : 250),
              const Duration(milliseconds: 550),
            );
            await tester.pump(const Duration(milliseconds: 250));
          }
        });
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
      reports['finished_utc'] = DateTime.now().toUtc().toIso8601String();
      // Native launch also works when USB VM-service discovery is unavailable.
      // Keep readback artifacts outside the disposable project fixture root.
      final data = Map<String, dynamic>.of(binding.reportData!)
        ..remove('screenshots');
      await File('${captureRoot.path}/report.json')
          .writeAsString(jsonEncode(data));
      debugPrint('IPAD_UI_REPORT_DIRECTORY ${captureRoot.path}');
    }, timeout: const Timeout(Duration(minutes: 12)));
  }
}
