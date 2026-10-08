import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/models/models.dart';
import 'package:mixroom/widgets/effects_panel.dart';

import 'editor_fx_controls_test.dart' as fixtures;

void main() {
  for (final master in [false, true]) {
    testWidgets('${master ? 'master' : 'row'} suspends hidden visual polling', (
      tester,
    ) async {
      final meters = MeterBus(numRows: 1);
      final visible = ValueNotifier(true);
      var calls = 0;
      late Future<void> Function(int, String) reveal;
      final panel = fixtures.effects(
        master: master,
        meters: meters,
        calls: [],
        effectNames: ['Compressor'],
        getParams: (_) async => [
          {'name': 'Threshold', 'value': -12.0, 'min': -60.0, 'max': 0.0},
        ],
        getCompressorMeter: (_) async {
          calls++;
          return [0, 0, 0, 0, 0];
        },
        registerRevealer: (callback) => reveal = callback,
      );
      await tester.pumpWidget(
        fixtures.host(
          ValueListenableBuilder<bool>(
            valueListenable: visible,
            child: panel,
            builder: (_, active, child) => TickerMode(
              enabled: active,
              child: Offstage(offstage: !active, child: child),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      unawaited(reveal(0, 'missing'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      expect(calls, greaterThan(0));
      final beforeIdle = tester.widget<GainReductionSliderMeterHorizontal>(
        find.byType(GainReductionSliderMeterHorizontal).first);
      final beforeIdleCalls = calls;
      await tester.pump(const Duration(milliseconds: 200));
      expect(calls, greaterThan(beforeIdleCalls),
        reason: 'Visible meters must still poll for auditioning or input audio.');
      expect(identical(beforeIdle, tester.widget<GainReductionSliderMeterHorizontal>(
        find.byType(GainReductionSliderMeterHorizontal).first)), isTrue,
        reason: 'Unchanged silent input must not rebuild the panel.');
      visible.value = false;
      await tester.pump();
      final before = calls;
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        calls,
        before,
        reason:
            'A retained hidden panel must not poll native visualization data.',
      );
      visible.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(calls, greaterThan(before));
      await tester.pumpWidget(const SizedBox.shrink());
      meters.dispose();
      visible.dispose();
    });

    testWidgets(
      '${master ? 'master' : 'row'} suspends background visual polling',
      (tester) async {
        final meters = MeterBus(numRows: 1);
        var calls = 0;
        late Future<void> Function(int, String) reveal;
        await tester.pumpWidget(
          fixtures.host(
            fixtures.effects(
              master: master,
              meters: meters,
              calls: [],
              effectNames: ['Compressor'],
              getParams: (_) async => [
                {'name': 'Threshold', 'value': -12.0, 'min': -60.0, 'max': 0.0},
              ],
              getCompressorMeter: (_) async {
                calls++;
                return [0, 0, 0, 0, 0];
              },
              registerRevealer: (callback) => reveal = callback,
            ),
          ),
        );
        await tester.pumpAndSettle();
        unawaited(reveal(0, 'missing'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 160));
        expect(calls, greaterThan(0));
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        final before = calls;
        await tester.pump(const Duration(milliseconds: 400));
        expect(calls, before);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        expect(calls, greaterThan(before));
        await tester.pumpWidget(const SizedBox.shrink());
        meters.dispose();
      },
    );
  }
}
