import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/screens/audio_timeline_pro.dart';
import 'package:mixroom/models/models.dart';
import 'package:mixroom/widgets/editor_panel_ui.dart';
import 'package:mixroom/widgets/editor_track_detail_ui.dart';
import 'package:mixroom/widgets/effects_panel.dart';

Widget host(Widget child, {bool reduced = false, double scale = 1}) =>
    MaterialApp(
      theme: ThemeData(platform: TargetPlatform.macOS),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: reduced,
          highContrast: true,
          textScaler: TextScaler.linear(scale),
        ),
        child: child!,
      ),
      home: Scaffold(body: Center(child: child)),
    );

void main() {
  testWidgets('row FX playback refresh preserves parameter editing', (
    tester,
  ) async {
    final meters = MeterBus(numRows: 1);
    var parameterValue = 50.0;
    late VoidCallback refreshPlayback;
    final sent = <(int, int, String, dynamic)>[];
    final committed = <(int, int, String, dynamic, dynamic)>[];
    await tester.pumpWidget(
      host(
        SizedBox(
          width: 272,
          height: 500,
          child: SingleChildScrollView(
            child: RowEffectsPanel(
              rowIndex: 0,
              mode: 'producer',
              parameterOnly: true,
              selectedEffectIndex: 0,
              getEffectsForRow: (_) async => ['Test FX'],
              getEffectIdsForRow: (_) async => ['Test FX'],
              getBypassStateForRow: (_, __) async => false,
              setBypassForRow: (_, __, ___) async {},
              reorderEffectsForRow: (_, __, ___) async {},
              removeEffectFromRow: (_, __, ___, ____) async {},
              insertEffectOnRow: (_, __) async {},
              getTrackPluginParameters: (_, __) async => [
                {
                  'name': 'Amount',
                  'type': 'float',
                  'value': parameterValue,
                  'min': 0.0,
                  'max': 100.0,
                  'interval': 1.0,
                  'default': 50.0,
                },
              ],
              registerPlaybackRefresh: (refresh) => refreshPlayback = refresh,
              scanPlugins: () async => [],
              setTrackEffectParam: (row, index, name, value) async {
                sent.add((row, index, name, value));
              },
              onHeightChanged: (_) {},
              onPluginParamCommit: (row, index, name, oldValue, newValue) {
                committed.add((row, index, name, oldValue, newValue));
              },
              onPresetCommit: (_, __) {},
              projectBpm: 120,
              meters: meters,
              getRowCompressorMeter: (_, __) async => [],
              getRowEqWaveform: (_, __, ___) async => [],
              getRowStereoScope: (_, __, ___) async => [],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    parameterValue = 75.0;
    refreshPlayback();
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(find.byType(Slider)).value, 0.75);
    expect(sent, isEmpty);
    expect(committed, isEmpty);
    final increase = find.widgetWithIcon(
      EditorParameterAction,
      Icons.add_rounded,
    );
    expect(increase, findsOneWidget);
    final step = tester.widget<EditorParameterAction>(increase);
    expect(step.width, 34);
    expect(step.height, 30);
    await tester.tap(increase);
    await tester.pumpAndSettle();
    expect(sent, [(0, 0, 'Amount', 76.0)]);
    expect(committed, [(0, 0, 'Amount', 75.0, 76.0)]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    meters.dispose();
  });

  testWidgets('parameter actions retain sizes and have no nested glass layer', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final size in [24.0, 28.0, 30.0, 34.0])
              EditorParameterAction(
                key: ValueKey(size),
                label: 'Step $size',
                onTap: () {},
                width: size,
                height: size,
                child: const Icon(Icons.add),
              ),
          ],
        ),
      ),
    );
    for (final size in [24.0, 28.0, 30.0, 34.0]) {
      expect(tester.getSize(find.byKey(ValueKey(size))), Size(size, size));
    }
    for (final button in tester.widgetList<GlassButton>(
      find.byType(GlassButton),
    )) {
      expect(button.quality, GlassQuality.standard);
      expect(button.style, GlassButtonStyle.transparent);
    }
    expect(find.byType(GlassContainer), findsNothing);
    expect(
      IconTheme.of(tester.element(find.byIcon(Icons.add).first)).color,
      EditorPanelStyle.foreground,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('hover, keyboard, disabled and reduced motion retain callbacks', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      host(
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            EditorParameterAction(
              label: 'Increase',
              onTap: () => calls++,
              width: 30,
              height: 30,
              child: const Icon(Icons.add),
            ),
            const EditorParameterAction(
              label: 'Disabled',
              onTap: null,
              width: 30,
              height: 30,
              child: Icon(Icons.remove),
            ),
          ],
        ),
        reduced: true,
      ),
    );
    for (final button in tester.widgetList<GlassButton>(
      find.byType(GlassButton),
    )) {
      expect(button.stretch, 0);
      expect(button.interactionScale, 1);
    }
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.byIcon(Icons.add)));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Increase'), findsOneWidget);
    expect(calls, 0);
    await mouse.removePointer();
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    expect(calls, 1);
    await tester.tap(find.byIcon(Icons.remove));
    expect(calls, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(tester.takeException(), isNull);
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('gain and pan preserve readout geometry at text scale $scale', (
      tester,
    ) async {
      final changes = <double>[];
      final starts = <double>[];
      final ends = <double>[];
      await tester.pumpWidget(
        host(
          SizedBox(
            width: 248,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                PrettyGainSlider(
                  value: 2,
                  stackedLayout: true,
                  onChangeStart: starts.add,
                  onChanged: changes.add,
                  onChangeEnd: ends.add,
                ),
                PrettyStereoSlider(
                  value: .5,
                  stackedLayout: true,
                  onChangeStart: starts.add,
                  onChanged: changes.add,
                  onChangeEnd: ends.add,
                ),
              ],
            ),
          ),
          scale: scale,
        ),
      );
      expect(find.text('0.0 dB'), findsOneWidget);
      expect(find.text('Center'), findsOneWidget);
      final actions = tester
          .widgetList<EditorParameterAction>(find.byType(EditorParameterAction))
          .toList();
      expect(actions.where((w) => w.surfaced).length, 4);
      expect(actions.where((w) => !w.surfaced).length, 2);
      for (final action in actions) {
        expect(action.height, action.surfaced ? 24 : 28);
        expect(action.width, action.surfaced ? 24 : 64);
      }
      await tester.tap(find.byIcon(Icons.add).last);
      await tester.pumpAndSettle();
      expect(starts, [.5]);
      expect(changes.single, closeTo(.505, 1e-9));
      expect(ends, changes);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('gain and pan entry cancel without audio changes', (
    tester,
  ) async {
    var calls = 0;
    for (final gain in [true, false]) {
      await tester.pumpWidget(
        host(
          SizedBox(
            width: 260,
            child: gain
                ? PrettyGainSlider(
                    value: 2,
                    stackedLayout: true,
                    onChangeStart: (_) => calls++,
                    onChanged: (_) => calls++,
                    onChangeEnd: (_) => calls++,
                  )
                : PrettyStereoSlider(
                    value: .5,
                    stackedLayout: true,
                    onChangeStart: (_) => calls++,
                    onChanged: (_) => calls++,
                    onChangeEnd: (_) => calls++,
                  ),
          ),
        ),
      );
      await tester.tap(find.text(gain ? '0.0 dB' : 'Center'));
      await tester.pumpAndSettle();
      expect(find.text(gain ? 'Set gain' : 'Set pan'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(calls, 0);
      expect(tester.takeException(), isNull);
    }
  });
}
