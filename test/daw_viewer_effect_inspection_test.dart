import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/models/models.dart';
import 'package:mixroom/widgets/effects_panel.dart';

void main() {
  final output = Platform.environment['CLOUD_UI_REVIEW_ARTIFACTS'];
  final capture = GlobalKey();
  Future<void> screenshot(WidgetTester tester, String name) async {
    if (output == null) return;
    await tester.runAsync(() async {
      final image =
          await (capture.currentContext!.findRenderObject()
                  as RenderRepaintBoundary)
              .toImage(pixelRatio: 1);
      try {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await Directory(output).create(recursive: true);
        await File('$output/$name.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
      } finally {
        image.dispose();
      }
    });
  }

  setUpAll(() async {
    if (output == null) return;
    await (FontLoader(
      'Pretendard',
    )..addFont(rootBundle.load('assets/fonts/Pretendard-Regular.otf'))).load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  for (final width in [240.0, 320.0, 520.0]) {
    for (final inline in [true, false]) {
    testWidgets(
      'Viewer ${inline ? 'inline' : 'desktop'} FX inspection preserves layout and denies mutation at width $width',
      (tester) async {
        final meters = MeterBus(numRows: 1);
        var nativeWindows = 0;
        var mutations = 0;
        final reportedHeights = <double>[];
        int? selected;
        await tester.pumpWidget(
          RepaintBoundary(
            key: capture,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: ThemeData(
                brightness: Brightness.dark,
                fontFamily: 'Pretendard',
              ),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(1.6)),
                child: child!,
              ),
              home: Scaffold(
                body: SizedBox(
                  width: width,
                  height: 400,
                  child: RowEffectsPanel(
                    rowIndex: 0,
                    mode: 'pro',
                    canEdit: () => false,
                    openSelectedEffectInline: inline,
                    onEffectSelected: (index) => selected = index,
                    getEffectsForRow: (_) async => ['Acme Track EQ'],
                    getEffectIdsForRow: (_) async => [
                      'AudioUnit:Effects:com.acme.eq',
                    ],
                    getBypassStateForRow: (_, __) async => false,
                    setBypassForRow: (_, __, ___) async {
                      mutations++;
                    },
                    reorderEffectsForRow: (_, __, ___) async {
                      mutations++;
                    },
                    removeEffectFromRow: (_, __, ___, ____) async {
                      mutations++;
                    },
                    insertEffectOnRow: (_, __) async {
                      mutations++;
                    },
                    getTrackPluginParameters: (_, __) async => [
                      {'id': 'gain', 'name': 'Gain', 'value': 0.0},
                      {
                        'id': 'long',
                        'name': 'A long plugin parameter name that must remain readable',
                        'value': 'A long saved parameter value that must wrap without overlapping its name',
                      },
                    ],
                    scanPlugins: () async => [],
                    openTrackPluginEditor: (_, __) async {
                      nativeWindows++;
                      return true;
                    },
                    setTrackEffectParam: (_, __, ___, ____) async {
                      mutations++;
                    },
                    onHeightChanged: reportedHeights.add,
                    onPluginParamCommit: (_, __, ___, ____, _____) {
                      mutations++;
                    },
                    onPresetCommit: (_, __) {
                      mutations++;
                    },
                    projectBpm: 120,
                    meters: meters,
                    getRowCompressorMeter: (_, __) async => [],
                    getRowEqWaveform: (_, __, ___) async => [],
                    getRowStereoScope: (_, __, ___) async => [],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await screenshot(tester, 'effects-${inline ? 'inline' : 'desktop'}-chain-${width.toInt()}');
        await tester.tap(find.text('Acme Track EQ'));
        await tester.pumpAndSettle();
        expect(selected, 0);
        expect(find.text('Gain'), inline ? findsOneWidget : findsNothing);
        expect(reportedHeights, isNotEmpty);
        await screenshot(tester, 'effects-${inline ? 'inline' : 'desktop'}-selected-${width.toInt()}');
        expect(find.byType(Slider), findsNothing);
        expect(nativeWindows, 0);
        expect(mutations, 0);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        meters.dispose();
      },
    );
    }
    testWidgets(
      'Viewer inspects external Master parameters without opening its native editor or changing them at width $width',
      (tester) async {
        final meters = MeterBus(numRows: 1);
        var nativeWindows = 0;
        var mutations = 0;
        var reads = 0;
        await tester.pumpWidget(
          RepaintBoundary(
            key: capture,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: ThemeData(
                brightness: Brightness.dark,
                fontFamily: 'Pretendard',
              ),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(1.6)),
                child: child!,
              ),
              home: Scaffold(
                body: SizedBox(
                  width: width,
                  height: 400,
                  child: MasterEffectsPanel(
                    mode: 'pro',
                    canEdit: () => false,
                    getMasterEffects: () async => ['Acme Limiter'],
                    getMasterEffectIds: () async => [
                      'AudioUnit:Effects:com.acme.limiter',
                    ],
                    getMasterEffectBypassState: (_) async => false,
                    bypassMasterEffect: (_, __) async {
                      mutations++;
                    },
                    reorderMasterEffects: (_, __) async {
                      mutations++;
                    },
                    removeMasterEffect: (_, __, ___) async {
                      mutations++;
                    },
                    insertMasterEffect: (_) async {
                      mutations++;
                    },
                    getMasterPluginParameters: (_) async {
                      reads++;
                      return [
                        {'id': 'threshold', 'name': 'Threshold', 'value': -6.0},
                        for (var index = 0; index < 32; index++)
                          {
                            'id': 'parameter-$index',
                            'name': 'Parameter $index',
                            'value': index.toDouble(),
                          },
                      ];
                    },
                    setMasterEffectParam: (_, __, ___) async {
                      mutations++;
                    },
                    scanPlugins: () async => [],
                    openMasterPluginEditor: (_) async {
                      nativeWindows++;
                      return true;
                    },
                    projectBpm: 120,
                    meters: meters,
                    getMasterCompressorMeter: (_) async => [],
                    getMasterEqWaveform: (_, __) async => [],
                    getMasterStereoScope: (_, __) async => [],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await screenshot(tester, 'effects-master-chain-${width.toInt()}');
        await tester.tap(find.text('Acme Limiter'));
        await tester.pumpAndSettle();
        expect(find.text('Threshold'), findsOneWidget);
        expect(find.text('-6.0'), findsOneWidget);
        await screenshot(tester, 'effects-master-parameters-${width.toInt()}');
        expect(find.byType(Slider), findsNothing);
        expect(nativeWindows, 0);
        expect(mutations, 0);
        expect(reads, greaterThan(0));
        expect(tester.takeException(), isNull);
        await tester.drag(
          find.byType(SingleChildScrollView).last,
          const Offset(0, -200),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        meters.dispose();
      },
    );
  }
}
