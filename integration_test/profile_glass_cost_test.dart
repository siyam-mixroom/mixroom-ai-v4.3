// Offline physical-device diagnosis. Never uninstall or clear app data.
// Run in profile mode with flutter drive --keep-app-running --no-dds.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/config/analytics_config.dart';
import 'package:mixroom/helpers/app_glass_quality.dart';
import 'package:mixroom/helpers/iap_service.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/screens/signed_in_shell.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_harness.dart';

class _OfflineIap extends IapService {
  @override
  Future<void> initialize() async {}
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized()
    ..framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  if (!const bool.fromEnvironment('GLASS_RENDER_DIAGNOSIS') ||
      !(Platform.isAndroid || Platform.isIOS) ||
      AnalyticsConfig.hasPostHog ||
      AnalyticsConfig.sentryDsn.isNotEmpty ||
      const String.fromEnvironment('APP_API_BASE_URL') !=
          'http://127.0.0.1:1' ||
      const String.fromEnvironment('SUBSCRIPTION_API_BASE_URL') !=
          'http://127.0.0.1:1' ||
      const String.fromEnvironment('LLM_PROXY_API_BASE_URL') !=
          'http://127.0.0.1:1') {
    throw StateError(
      'Requires mobile, opt-in diagnosis and offline endpoints.',
    );
  }
  testWidgets('Profile renderer cost attribution', (tester) async {
    const adaptiveStudy = bool.fromEnvironment('PROFILE_GLASS_ADAPTIVE');
    final prefs = await SharedPreferences.getInstance();
    SharedPreferences.setMockInitialValues({
      for (final key in prefs.getKeys()) key: prefs.get(key)!,
      'mixroom.app_user.welcome_seen.v1.integration-user': true,
    });
    final root = await Directory.systemTemp.createTemp('mixroom_profile_cost_');
    ProjectManager.setRootDirectoryForTesting(root);
    final iap = _OfflineIap();
    addTearDown(() async {
      LightweightLiquidGlass.diagnosticShaderPaintingDisabled = false;
      await tester.pumpWidget(const SizedBox.shrink());
      ProjectManager.setRootDirectoryForTesting(null);
      iap.dispose();
      await root.delete(recursive: true); // Only this fresh fixture.
    });
    await LiquidGlassWidgets.initialize();
    await tester.pumpWidget(
      LiquidGlassWidgets.wrap(
        adaptiveQuality: true,
        adaptiveConfig: adaptiveStudy
            ? AppGlassQuality.mobileConfig
            : const GlassAdaptiveScopeConfig(
                initialQuality: GlassQuality.standard,
                minQuality: GlassQuality.standard,
                maxQuality: GlassQuality.standard,
                allowStepUp: false,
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
              child: const SignedInShell(),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.tap(
      find
          .byWidgetPredicate(
            (w) => w is Semantics && w.properties.label == 'Account',
          )
          .last,
    );
    await tester.pump(const Duration(seconds: 4));
    expect(find.byKey(const ValueKey('account-page-scroll')), findsOneWidget);
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    final report = <String, dynamic>{
      'device': {
        'platform': Platform.operatingSystem,
        'width': size.width,
        'height': size.height,
        'dpr': tester.view.devicePixelRatio,
        'refresh_hz': tester.view.display.refreshRate,
      },
      'quality': adaptiveStudy ? 'production_adaptive' : 'fixed_standard',
      'started_utc': DateTime.now().toUtc().toIso8601String(),
      'measurements': <String, dynamic>{},
    };
    binding.reportData = report;
    final lightweight = <RenderObject>[];
    final filters = <RenderBackdropFilter>[];
    void visit(RenderObject r) {
      if (r.runtimeType.toString() == '_RenderLightweightGlass') {
        lightweight.add(r);
      }
      if (r is RenderBackdropFilter && r.enabled) filters.add(r);
      r.visitChildren(visit);
    }

    visit(binding.rootElement!.findRenderObject()!);
    if (!adaptiveStudy) {
      expect(lightweight, isNotEmpty);
    }
    final originalBlur = <RenderObject, bool>{
      for (final r in lightweight) r: (r as dynamic).skipBlur as bool,
    };
    report['render_inventory'] = {
      'standard_renderers': lightweight.length,
      'standard_backdrop_hosts': originalBlur.values.where((v) => !v).length,
      'other_backdrop_filters': filters.length,
    };
    final scroll = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byKey(const ValueKey('account-page-scroll')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    Future<void> gesture() async {
      for (var n = 0; n < 8; n++) {
        await tester.timedDragFrom(
          Offset(size.width * .5, size.height * .6),
          Offset(0, n < 4 ? -250 : 250),
          const Duration(milliseconds: 600),
        );
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    Map<String, num> stats(List<double> samples) {
      samples.sort();
      return {
        'count': samples.length,
        'p50_ms': samples.isEmpty
            ? 0
            : samples[((samples.length - 1) * .5).round()],
        'p95_ms': samples.isEmpty
            ? 0
            : samples[((samples.length - 1) * .95).round()],
        'over_16_67_ms': samples.where((v) => v > 1000 / 60).length,
        'over_8_33_ms': samples.where((v) => v > 1000 / 120).length,
      };
    }

    await gesture(); // Shader/scroll warm-up, outside timed intervals.
    final conditions = adaptiveStudy
        ? ['baseline', 'restored']
        : [
            'baseline',
            'no_standard_blur',
            'no_standard_shader',
            'no_standard_both',
            'no_all_blur',
            'no_all_blur_shader',
            'restored',
          ];
    for (var round = 0; round < 3; round++) {
      // Reverse interior conditions on alternate rounds to reduce ordering bias.
      final order = round.isOdd && !adaptiveStudy
          ? ['baseline', ...conditions.sublist(1, 6).reversed, 'restored']
          : conditions;
      for (final condition in order) {
        final noBlur =
            condition == 'no_standard_blur' ||
            condition == 'no_standard_both' ||
            condition.startsWith('no_all_blur');
        final noShader =
            condition == 'no_standard_shader' ||
            condition == 'no_standard_both' ||
            condition == 'no_all_blur_shader';
        LightweightLiquidGlass.diagnosticShaderPaintingDisabled = noShader;
        scroll.position.jumpTo(0);
        await tester.pump();
        for (final r in lightweight) {
          (r as dynamic).skipBlur = noBlur || originalBlur[r]!;
          r.markNeedsPaint();
        }
        for (final f in filters) {
          f.enabled = !condition.startsWith('no_all_blur');
        }
        await tester.pump(const Duration(seconds: 2));
        final frames = <FrameTiming>[];
        void collect(List<FrameTiming> values) => frames.addAll(values);
        binding.addTimingsCallback(collect);
        await gesture();
        await tester.pump(const Duration(seconds: 1));
        binding.removeTimingsCallback(collect);
        final result = {
          'build': stats(
            frames.map((f) => f.buildDuration.inMicroseconds / 1000).toList(),
          ),
          'raster': stats(
            frames.map((f) => f.rasterDuration.inMicroseconds / 1000).toList(),
          ),
          'rss_mb': ProcessInfo.currentRss / 1048576,
          'standard_blur_disabled': noBlur,
          'standard_shader_disabled': noShader,
          'effective_quality': GlassAdaptiveScopeData.maybeOf(
            tester.element(find.byKey(const ValueKey('account-page-scroll'))),
          )?.effectiveQuality.name,
        };
        (report['measurements'] as Map)['${round + 1}_$condition'] = result;
        debugPrint('PROFILE_GLASS_COST ${round + 1}_$condition $result');
        expect(tester.takeException(), isNull);
      }
    }
    if (const bool.fromEnvironment('UI_PERFORMANCE_SCREENSHOTS') &&
        Platform.isIOS) {
      scroll.position.jumpTo(0);
      await tester.pump(const Duration(seconds: 2));
      await binding.takeScreenshot('account');
    }
  }, timeout: const Timeout(Duration(minutes: 8)));
}
