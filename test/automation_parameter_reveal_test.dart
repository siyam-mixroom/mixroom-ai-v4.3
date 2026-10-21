import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/mix_change_highlighter.dart';
import 'package:mixroom/models/models.dart';
import 'package:mixroom/widgets/effects_panel.dart';

void main() {
  for (final master in [false, true]) {
    for (final (effect, name, id) in [
      ('Test Effect', 'Mix', 'mixAmount'),
      ('EQ 3-Band', 'Low Gain', 'low'),
      ('EQ 3-Band', 'Mid Gain', 'mid'),
      ('EQ 3-Band', 'High Gain', 'high'),
      ('EQ Parametric', 'Band 1 Frequency', 'freq1'),
      ('EQ Parametric', 'Band 1 Q', 'q1'),
      ('EQ Parametric', 'Band 1 Gain', 'gain1'),
    ]) {
      testWidgets(
        'automation link highlights the target control in ${master ? 'master' : 'track'} $effect: $name',
        (tester) async {
          final highlighter = MixChangeHighlighter();
          final meters = MeterBus(numRows: 1);
          Future<void> Function(int, String)? reveal;
          final isFrequency = name.contains('Frequency');
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: SizedBox(
                    height: 1000,
                    child: master
                        ? MasterEffectsPanel(
                            mode: 'pro',
                            getMasterEffects: () async => [effect],
                            getMasterEffectIds: () async => [effect],
                            getMasterEffectBypassState: (_) async => false,
                            bypassMasterEffect: (_, __) async {},
                            reorderMasterEffects: (_, __) async {},
                            removeMasterEffect: (_, __, ___) async {},
                            insertMasterEffect: (_) async {},
                            getMasterPluginParameters: (_) async => [
                              {
                                'id': id,
                                'name': name,
                                'type': 'float',
                                'value': isFrequency ? 1000.0 : 0.5,
                                'min': isFrequency ? 20.0 : 0.0,
                                'max': isFrequency ? 20000.0 : 1.0,
                              },
                            ],
                            scanPlugins: () async => [],
                            openMasterPluginEditor: (_) async => false,
                            setMasterEffectParam: (_, __, ___) async {},
                            registerParameterRevealer: (callback) =>
                                reveal = callback,
                            projectBpm: 120,
                            meters: meters,
                            getMasterCompressorMeter: (_) async => [],
                            getMasterEqWaveform: (_, __) async => [],
                            getMasterStereoScope: (_, __) async => [],
                            highlighter: highlighter,
                          )
                        : RowEffectsPanel(
                            rowIndex: 0,
                            mode: 'pro',
                            parameterOnly: true,
                            selectedEffectIndex: 0,
                            getEffectsForRow: (_) async => [effect],
                            getEffectIdsForRow: (_) async => [effect],
                            getBypassStateForRow: (_, __) async => false,
                            setBypassForRow: (_, __, ___) async {},
                            reorderEffectsForRow: (_, __, ___) async {},
                            removeEffectFromRow: (_, __, ___, ____) async {},
                            insertEffectOnRow: (_, __) async {},
                            getTrackPluginParameters: (_, __) async => [
                              {
                                'id': id,
                                'name': name,
                                'type': 'float',
                                'value': isFrequency ? 1000.0 : 0.5,
                                'min': isFrequency ? 20.0 : 0.0,
                                'max': isFrequency ? 20000.0 : 1.0,
                              },
                            ],
                            scanPlugins: () async => [],
                            openTrackPluginEditor: (_, __) async => false,
                            setTrackEffectParam: (_, __, ___, ____) async {},
                            onHeightChanged: (_) {},
                            onPluginParamCommit: (_, __, ___, ____, _____) {},
                            onPresetCommit: (_, __) {},
                            registerParameterRevealer: (callback) =>
                                reveal = callback,
                            projectBpm: 120,
                            meters: meters,
                            getRowCompressorMeter: (_, __) async => [],
                            getRowEqWaveform: (_, __, ___) async => [],
                            getRowStereoScope: (_, __, ___) async => [],
                            tutorialHighlighter: highlighter,
                          ),
                  ),
                ),
              ),
            ),
          );
          // Match the chain action, which reveals a freshly mounted right panel.
          final revealing = reveal!(0, id);
          for (var frame = 0; frame < 30; frame++) {
            await tester.pump(const Duration(milliseconds: 16));
          }
          await revealing;
          final key = HaloKey(
            '${master ? 'master' : 'row:0'}:fx_index:0:param:$name',
          );
          expect(highlighter.active.value, contains(key));
          expect(
            highlighter.targetBounds([key]),
            isNotEmpty,
            reason: 'The highlight must attach to the parameter, not just the plugin page.',
          );
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          highlighter.dispose();
          meters.dispose();
        },
      );
    }
  }
}
