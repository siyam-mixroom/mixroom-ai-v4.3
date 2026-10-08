// Opt-in, offline, physical Android profiling only. No production overrides.
// flutter drive MUST use --keep-app-running; replace APKs with adb install -r,
// never the driver's default uninstall cleanup on a user's physical device.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/config/analytics_config.dart';
import 'package:mixroom/helpers/iap_service.dart';
import 'package:mixroom/helpers/app_glass_quality.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/screens/audio_editor.dart';
import 'package:mixroom/screens/signed_in_shell.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';
import 'package:mixroom/widgets/editor_popup_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../tool/generate_daw_stress_project.dart' as stress;
import 'test_harness.dart';

class _OfflineIap extends IapService {
  @override
  Future<void> initialize() async {}
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized()
    ..framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  if (!Platform.isAndroid ||
      !const bool.fromEnvironment('ANDROID_GLASS_DIAGNOSIS') ||
      AnalyticsConfig.hasPostHog ||
      AnalyticsConfig.sentryDsn.isNotEmpty ||
      const String.fromEnvironment('APP_API_BASE_URL') !=
          'http://127.0.0.1:1' ||
      const String.fromEnvironment('SUBSCRIPTION_API_BASE_URL') !=
          'http://127.0.0.1:1' ||
      const String.fromEnvironment('LLM_PROXY_API_BASE_URL') !=
          'http://127.0.0.1:1') {
    throw StateError(
      'Requires Android, explicit opt-in, disabled analytics and loopback services.',
    );
  }
  testWidgets('isolated phone rendering diagnosis', (tester) async {
    const filterStudy = bool.fromEnvironment('ANDROID_GLASS_FILTER_STUDY');
    const adaptiveStudy = bool.fromEnvironment('ANDROID_GLASS_ADAPTIVE');
    const popupStudy = bool.fromEnvironment('ANDROID_POPUP_FILTER_STUDY');
    const capture = bool.fromEnvironment('UI_PERFORMANCE_SCREENSHOTS');
    final saved = await SharedPreferences.getInstance();
    SharedPreferences.setMockInitialValues({
      for (final key in saved.getKeys()) key: saved.get(key)!,
      'mixroom.daw_onboarding.seen.v1.integration-user': true,
      'mixroom.app_user.welcome_seen.v1.integration-user': true,
    });
    final root = await Directory.systemTemp.createTemp(
      'mixroom_android_diagnosis_',
    );
    ProjectManager.setRootDirectoryForTesting(root);
    final iap = _OfflineIap();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      ProjectManager.setRootDirectoryForTesting(null);
      iap.dispose();
      await root.delete(
        recursive: true,
      ); // Exact fresh fixture, never user data.
    });
    for (var n = 0; n < 35; n++) {
      await ProjectManager.createNewProjectDir(name: 'Diagnostic project $n');
    }
    final fixture = await stress.generateStressProject(
      stress.StressProjectOptions(
        outputDirectory: Directory('${root.path}/editor_fixture'),
        rowCount: 12,
        clipCount: 36,
        seed: 17,
        projectName: 'Offline rendering diagnosis',
        minClipDurationSeconds: .5,
        maxClipDurationSeconds: 2,
      ),
    );
    await LiquidGlassWidgets.initialize();
    final reports = <String, dynamic>{};
    if (capture) {
      reports['performance_warnings'] = [
        'Visual-only run: Android screenshot capture converts the Flutter '
            'surface to an ImageView. Do not compare these timings with '
            'normal rendering; benchmark with UI_PERFORMANCE_SCREENSHOTS=false.',
      ];
    }
    binding.reportData = reports;
    Finder tab(String name) => find.byWidgetPredicate(
      (w) => w is Semantics && w.properties.label == name,
    );
    final qualityEvents = <String>[];
    Future<void> mount(Widget page, GlassQuality? quality) async {
      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          adaptiveQuality: true,
          adaptiveConfig: GlassAdaptiveScopeConfig(
            minQuality: quality ?? AppGlassQuality.mobileConfig.minQuality,
            maxQuality: quality ?? AppGlassQuality.mobileConfig.maxQuality,
            initialQuality: quality,
            targetFrameMs: AppGlassQuality.mobileConfig.targetFrameMs,
            warmupStandardThresholdMs:
                AppGlassQuality.mobileConfig.warmupStandardThresholdMs,
            warmupPremiumThresholdMs:
                AppGlassQuality.mobileConfig.warmupPremiumThresholdMs,
            degradeThresholdMultiplier:
                AppGlassQuality.mobileConfig.degradeThresholdMultiplier,
            allowStepUp: quality == null,
            onQualityChanged: (from, to) =>
                qualityEvents.add('${from.name}->${to.name}'),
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
    }

    Map<String, dynamic> inventory() {
      final surfaces = <String, int>{};
      var backdrops = 0;
      var lightweight = 0;
      final keys = <BackdropKey>{};
      void visit(Element e) {
        final w = e.widget;
        if (w is AdaptiveGlass) {
          surfaces.update(w.quality.name, (n) => n + 1, ifAbsent: () => 1);
        }
        if (w is BackdropFilter) {
          backdrops++;
          if (w.backdropGroupKey != null) keys.add(w.backdropGroupKey!);
        }
        if (w is LightweightLiquidGlass) lightweight++;
        e.visitChildren(visit);
      }

      visit(WidgetsBinding.instance.rootElement!);
      var enabledFilters = 0;
      var disabledFilters = 0;
      void visitRender(RenderObject r) {
        if (r is RenderBackdropFilter) {
          if (r.enabled) {
            enabledFilters++;
          } else {
            disabledFilters++;
          }
        }
        r.visitChildren(visitRender);
      }

      visitRender(WidgetsBinding.instance.rootElement!.findRenderObject()!);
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

      // Read the composited layer tree in profile mode, not just widgets.
      // ignore: invalid_use_of_protected_member
      final rootLayer = binding.renderViews.first.layer;
      if (rootLayer != null) visitLayer(rootLayer);
      return {
        'surfaces': surfaces,
        'backdrop_widgets': backdrops,
        'shared_keys': keys.length,
        'lightweight_renderers': lightweight,
        'enabled_backdrop_render_objects': enabledFilters,
        'disabled_backdrop_render_objects': disabledFilters,
        'submitted_filter_layers': submittedFilters.length,
        'submitted_capture_keys': submittedFilters
            .map((layer) => layer.backdropKey)
            .whereType<BackdropKey>()
            .toSet()
            .length,
        'independent_filter_layers': submittedFilters
            .where((layer) => layer.backdropKey == null)
            .length,
      };
    }

    Map<String, Object> stats(List<double> values) {
      values.sort();
      return {
        'count': values.length,
        'p50_ms': values.isEmpty
            ? 0
            : values[((values.length - 1) * .5).round()],
        'p95_ms': values.isEmpty
            ? 0
            : values[((values.length - 1) * .95).round()],
        'over_8_33_ms': values.where((v) => v > 1000 / 120).length,
        'over_16_67_ms': values.where((v) => v > 1000 / 60).length,
      };
    }

    Future<void> measure(String name, Future<void> Function() action) async {
      if (filterStudy) {
        // Keep every ablation at the same scroll position and content range.
        for (final e in find.byType(Scrollable).evaluate()) {
          final state = (e as StatefulElement).state as ScrollableState;
          if (state.position.axisDirection == AxisDirection.down) {
            state.position.jumpTo(0);
          }
        }
      }
      await tester.pump(const Duration(seconds: 2));
      final frames = <FrameTiming>[];
      void collect(List<FrameTiming> values) => frames.addAll(values);
      SchedulerBinding.instance.addTimingsCallback(collect);
      await action();
      await tester.pump(const Duration(seconds: 1));
      SchedulerBinding.instance.removeTimingsCallback(collect);
      reports[name] = {
        'build': stats(
          frames.map((f) => f.buildDuration.inMicroseconds / 1000).toList(),
        ),
        'raster': stats(
          frames.map((f) => f.rasterDuration.inMicroseconds / 1000).toList(),
        ),
        'inventory': inventory(),
        'rss_mb': ProcessInfo.currentRss / 1048576,
        'quality_events': List<String>.of(qualityEvents),
        'effective_quality': GlassAdaptiveScopeData.maybeOf(
          tester.element(find.byType(Scaffold).first),
        )?.effectiveQuality.name,
      };
      debugPrint('ANDROID_GLASS_RESULT $name ${reports[name]}');
      expect(tester.takeException(), isNull);
    }

    Future<void> scroll() async {
      final size = tester.view.physicalSize / tester.view.devicePixelRatio;
      for (var n = 0; n < 8; n++) {
        await tester.timedDragFrom(
          Offset(size.width * .5, size.height * .6),
          Offset(0, n < 4 ? -250 : 250),
          const Duration(milliseconds: 600),
        );
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    Future<void> navigate(String name) async {
      await tester.tap(tab(name).last);
      await tester.pump(const Duration(seconds: 2));
    }

    if (popupStudy) {
      // Causal, render-tree-only controls. These settings never enter the
      // production app, and the no-filter condition is not a visual candidate.
      final controller = AudioEditorEvaluationController();
      await mount(
        AudioEditorScreen(
          mode: 'edit',
          projectDir: fixture.projectDirectory,
          isProEntitled: true,
          evaluationController: controller,
        ),
        GlassQuality.minimal,
      );
      for (
        var n = 0;
        n < 600 && controller.snapshot()['project_ready'] != true;
        n++
      ) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(controller.snapshot()['project_ready'], true);
      reports['device'] = {
        'refresh_hz': tester.view.display.refreshRate,
        'dpr': tester.view.devicePixelRatio,
        'logical_size':
            (tester.view.physicalSize / tester.view.devicePixelRatio)
                .toString(),
      };
      Finder control(String id) => find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.identifier == id,
      );
      // Settings scrolling does not rebuild the outer material. Tempo edits
      // do, so render-tree ablations there would be reset and misleading.
      for (final panel in ['settings']) {
        await tester.tap(
          control(
            panel == 'settings' ? 'daw.project_settings' : 'daw.tempo_settings',
          ),
        );
        await tester.pump(const Duration(seconds: 3));
        final surface = find.byType(EditorPopupSurface).hitTestable();
        expect(surface, findsOneWidget);
        final filters = <RenderBackdropFilter>[];
        void visit(RenderObject object) {
          if (object is RenderBackdropFilter && object.enabled) {
            filters.add(object);
          }
          object.visitChildren(visit);
        }

        visit(tester.element(surface).findRenderObject()!);
        expect(filters, isNotEmpty);
        // On Android, the outer Minimal panel combines blur, tint and
        // saturation in its first filter. Save its exact original instance.
        final outer = filters.first;
        // Causal diagnostic of the existing single-filter rendering path.
        // ignore: deprecated_member_use
        final original = outer.filter;
        final settings = tester
            .widget<GlassContainer>(
              find
                  .descendant(
                    of: surface,
                    matching: find.byType(GlassContainer),
                  )
                  .first,
            )
            .settings!;
        expect(settings.whitenStrength, 0);
        reports['${panel}_filter_count'] = filters.length;
        final withoutSaturation = ui.ImageFilter.compose(
          outer: ui.ColorFilter.mode(settings.glassColor, BlendMode.srcOver),
          inner: ui.ImageFilter.blur(
            sigmaX: settings.blur,
            sigmaY: settings.blur,
          ),
        );
        Future<void> interact() async {
          final scroll = tester.state<ScrollableState>(
            find
                .descendant(of: surface, matching: find.byType(Scrollable))
                .first,
          );
          expect(scroll.position.maxScrollExtent, greaterThan(0));
          for (var n = 0; n < 6; n++) {
            await scroll.position.animateTo(
              n.isEven ? scroll.position.maxScrollExtent : 0,
              duration: const Duration(milliseconds: 600),
              curve: Curves.linear,
            );
          }
        }

        for (var round = 1; round <= 3; round++) {
          for (final condition in [
            'baseline',
            'no_saturation',
            'no_filter',
            'restored',
          ]) {
            outer.enabled = condition != 'no_filter';
            outer.filter = condition == 'no_saturation'
                ? withoutSaturation
                : original;
            await measure('popup_${panel}_${round}_$condition', interact);
            expect(outer.attached, true);
            expect(outer.enabled, condition != 'no_filter');
            expect(
              // ignore: deprecated_member_use
              outer.filter,
              same(condition == 'no_saturation' ? withoutSaturation : original),
            );
          }
        }
        outer.filter = original;
        outer.enabled = true;
        if (panel == 'settings') {
          final close = find.byKey(const Key('project_settings_close_button'));
          await tester.ensureVisible(close);
          await tester.tap(close);
        } else {
          await tester.tapAt(const Offset(15, 250));
        }
        await tester.pump(const Duration(milliseconds: 700));
        expect(find.byType(EditorPopupSurface).hitTestable(), findsNothing);
      }
      return;
    }

    for (final run in <(String, GlassQuality?)>[
      if (adaptiveStudy)
        ('adaptive_1', null)
      else ...[
        if (!filterStudy) ('standard_1', GlassQuality.standard),
        ('minimal', GlassQuality.minimal),
        if (!filterStudy) ('standard_2', GlassQuality.standard),
      ],
    ]) {
      qualityEvents.clear();
      await mount(const SignedInShell(), run.$2);
      if (capture) {
        await binding.convertFlutterSurfaceToImage();
        await tester.pump();
      }
      final size = tester.view.physicalSize / tester.view.devicePixelRatio;
      reports['device'] = {
        'logical_width': size.width,
        'logical_height': size.height,
        'dpr': tester.view.devicePixelRatio,
        'refresh_hz': tester.view.display.refreshRate,
      };
      await navigate('Account');
      expect(find.byKey(const ValueKey('account-page-scroll')), findsOneWidget);
      await measure('${run.$1}_account', scroll);
      if (capture) {
        for (final state in tester.stateList<ScrollableState>(
          find.byType(Scrollable),
        )) {
          if (state.position.axis == Axis.vertical) state.position.jumpTo(0);
        }
        await tester.pump(const Duration(seconds: 1));
        await binding.takeScreenshot(
          '${run.$1 == 'minimal' ? 'minimal_1' : run.$1}-account',
        );
      }
      Future<void> filterControls(String page) async {
        final filters = <RenderBackdropFilter>[];
        final dockFilters = <RenderBackdropFilter>{};
        void visit(RenderObject r, Set<RenderBackdropFilter>? dock) {
          if (r is RenderBackdropFilter && r.enabled) {
            if (dock != null) {
              dock.add(r);
            } else {
              filters.add(r);
            }
          }
          r.visitChildren((child) => visit(child, dock));
        }

        visit(WidgetsBinding.instance.rootElement!.findRenderObject()!, null);
        visit(
          tester
              .element(find.byType(MixroomMainBottomDock))
              .findRenderObject()!,
          dockFilters,
        );
        reports['${page}_filter_types'] = {
          'dock': dockFilters.length,
          'all': filters.length,
        };
        expect(dockFilters.length, 5);
        expect(filters.length, greaterThan(dockFilters.length));
        // Engine filter descriptions are not stable in profile builds. Use
        // structural ablations and validate actual disabled render counts.
        for (final condition in ['dock_only', 'all']) {
          for (final f in filters) {
            f.enabled =
                !(condition == 'all' ||
                    condition == 'dock_only' && dockFilters.contains(f));
          }
          await measure('minimal_${page}_${condition}_disabled', scroll);
          expect(
            (reports['minimal_${page}_${condition}_disabled']['inventory']
                as Map)['disabled_backdrop_render_objects'],
            condition == 'all' ? filters.length : dockFilters.length,
          );
          for (final f in filters) {
            if (f.attached) f.enabled = true;
          }
        }
        await measure('minimal_${page}_filters_restored', scroll);
      }

      if (filterStudy) {
        await filterControls('account');
        await navigate('Projects');
        await measure('minimal_library', scroll);
        await filterControls('library');
        continue;
      }
      if (run.$2 == GlassQuality.minimal) {
        // Causal control: same layout/content/tint, only backdrop work disabled.
        // This render-tree experiment exists ONLY in this disposable test app.
        final filters = <RenderBackdropFilter>[];
        void visit(RenderObject object) {
          if (object is RenderBackdropFilter && object.enabled) {
            filters.add(object);
          }
          object.visitChildren(visit);
        }

        visit(WidgetsBinding.instance.rootElement!.findRenderObject()!);
        reports['minimal_account_filter_control_count'] = filters.length;
        for (final filter in filters) {
          filter.enabled = false;
        }
        await measure('minimal_account_backdrops_disabled', scroll);
        for (final filter in filters) {
          if (filter.attached) filter.enabled = true;
        }
        await measure('minimal_account_backdrops_restored', scroll);
      }
      await navigate('Projects');
      await measure('${run.$1}_library', scroll);
      if (capture) {
        await binding.takeScreenshot(
          '${run.$1 == 'minimal' ? 'minimal_1' : run.$1}-library',
        );
      }
      await navigate('Home');
      await measure('${run.$1}_home', scroll);
      await navigate('Platform');
      // Phone shell's Platform/About page, not Library's Demo Projects tab.
      await measure('${run.$1}_platform_interaction', scroll);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
      final controller = AudioEditorEvaluationController();
      await mount(
        AudioEditorScreen(
          mode: 'edit',
          projectDir: fixture.projectDirectory,
          isProEntitled: true,
          evaluationController: controller,
        ),
        run.$2,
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
      await measure('${run.$1}_editor_scroll', scroll);
      if (capture) {
        await binding.takeScreenshot(
          '${run.$1 == 'minimal' ? 'minimal_1' : run.$1}-editor',
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
    }
  }, timeout: const Timeout(Duration(minutes: 12)));
}
