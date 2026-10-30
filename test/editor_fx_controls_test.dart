import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/control_finders.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/models/models.dart';
import 'package:mixroom/helpers/project_plugin_recovery.dart';
import 'package:mixroom/widgets/editor_panel_ui.dart';
import 'package:mixroom/widgets/editor_track_detail_ui.dart';
import 'package:mixroom/widgets/editor_help_ui.dart';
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
      home: Scaffold(
        body: Center(child: SizedBox(width: 310, height: 500, child: child)),
      ),
    );

Widget effects({
  required bool master,
  required MeterBus meters,
  required List<String> calls,
  bool copied = true,
  bool parameterOnly = false,
  bool deviceLayout = false,
  Future<List<ProjectEffectSlot>> Function()? projectSlots,
  Future<void> Function(EffectSnapshot)? removeUnavailable,
  Future<void> Function(int, int)? reorderProjectSlots,
  List<Map<String, dynamic>> params = const [],
  List<String>? effectNames,
  List<String>? effectIds,
  Future<List<Map<String, dynamic>>> Function(int)? getParams,
  Future<List<double>> Function(int)? getCompressorMeter,
  void Function(Future<void> Function(int, String))? registerRevealer,
  void Function(VoidCallback)? registerPlaybackRefresh,
  void Function(VoidCallback)? registerChainRefresh,
  Future<bool> Function(int)? openExternal,
}) {
  if (master) {
    return MasterEffectsPanel(
      getProjectEffectSlots: projectSlots,
      removeUnavailableEffect: removeUnavailable,
      reorderProjectEffectSlots: reorderProjectSlots,
      mode: 'producer',
      isProEntitled: true,
      getMasterEffects: () async => effectNames ?? ['Test FX'],
      getMasterEffectIds: () async => effectIds ?? effectNames ?? ['Test FX'],
      getMasterEffectBypassState: (_) async => false,
      bypassMasterEffect: (_, __) async {},
      reorderMasterEffects: (_, __) async {},
      removeMasterEffect: (index, _, __) async { calls.add('remove:$index'); },
      insertMasterEffect: (_) async { calls.add('insert'); },
      getMasterPluginParameters: getParams ?? (_) async => params,
      registerParameterRevealer: registerRevealer,
      registerPlaybackRefresh: registerPlaybackRefresh,
      registerRefresh: registerChainRefresh,
      openMasterPluginEditor: openExternal,
      setMasterEffectParam: (index, name, value) async {
        calls.add('set:$index:$name:$value');
      },
      onMasterPluginParamCommit: (index, name, oldValue, newValue) {
        calls.add('commit:$index:$name:$oldValue:$newValue');
      },
      onCopyMasterEffects: () => calls.add('copy'),
      onPasteMasterEffects: () async {
        calls.add('paste');
      },
      onClearMasterEffects: () async {
        calls.add('clear');
      },
      hasCopiedMasterEffects: copied,
      scanPlugins: () async => [],
      projectBpm: 120,
      meters: meters,
      getMasterCompressorMeter: getCompressorMeter ?? (_) async => [],
      getMasterEqWaveform: (_, __) async => [],
      getMasterStereoScope: (_, __) async => [],
    );
  }
  return SingleChildScrollView(
    child: RowEffectsPanel(
      rowIndex: 0,
      getProjectEffectSlots: projectSlots,
      removeUnavailableEffect: removeUnavailable,
      reorderProjectEffectSlots: reorderProjectSlots,
      mode: 'producer',
      isProEntitled: true,
      parameterOnly: parameterOnly,
      useDeviceChainLayout: deviceLayout,
      selectedEffectIndex: parameterOnly ? 0 : null,
      getEffectsForRow: (_) async => effectNames ?? [parameterOnly ? 'Degrade' : 'Test FX'],
      getEffectIdsForRow: (_) async => effectIds ?? effectNames ?? [parameterOnly ? 'Degrade' : 'Test FX'],
      getBypassStateForRow: (_, __) async => false,
      setBypassForRow: (_, __, ___) async {},
      reorderEffectsForRow: (_, __, ___) async {},
      removeEffectFromRow: (_, index, __, ___) async { calls.add('remove:$index'); },
      insertEffectOnRow: (_, __) async { calls.add('insert'); },
      getTrackPluginParameters: (_, index) => getParams?.call(index) ?? Future.value(params),
      registerParameterRevealer: registerRevealer,
      registerPlaybackRefresh: registerPlaybackRefresh,
      registerRefresh: registerChainRefresh,
      openTrackPluginEditor: openExternal == null ? null : (_, index) => openExternal(index),
      setTrackEffectParam: (row, index, name, value) async {
        calls.add('set:$index:$name:$value');
      },
      onPluginParamCommit: (row, index, name, oldValue, newValue) {
        calls.add('commit:$index:$name:$oldValue:$newValue');
      },
      onPresetCommit: (_, __) {},
      onCopyRowEffects: () => calls.add('copy'),
      onPasteRowEffects: () async {
        calls.add('paste');
      },
      onClearRowEffects: () async {
        calls.add('clear');
      },
      hasCopiedRowEffects: copied,
      scanPlugins: () async => [],
      onHeightChanged: (_) {},
      projectBpm: 120,
      meters: meters,
      getRowCompressorMeter: (_, index) => getCompressorMeter?.call(index) ?? Future.value(<double>[]),
      getRowEqWaveform: (_, __, ___) async => [],
      getRowStereoScope: (_, __, ___) async => [],
    ),
  );
}

void main() {
  for (final master in [false, true]) {
    testWidgets('${master ? 'master' : 'row'} plugin help preserves parameter copy and callbacks', (tester) async {
      final meters = MeterBus(numRows: 1);
      final calls = <String>[];
      await tester.pumpWidget(host(effects(
        master: master, meters: meters, calls: calls,
        params: [{'name': 'Amount', 'value': .5, 'min': 0.0, 'max': 1.0}],
      )));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Test FX'));
      await tester.pumpAndSettle();
      await tester.tap(controlWithLabel('Plugin info'));
      await tester.pumpAndSettle();
      expect(find.byType(EditorHelpDialog), findsOneWidget);
      expect(find.text('Parameters'), findsOneWidget);
      expect(find.textContaining('Amount:'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(EditorHelpDialog), findsNothing);
      expect(find.text('Amount'), findsOneWidget);
      expect(calls, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      meters.dispose();
      expect(tester.takeException(), isNull);
    });

    testWidgets('${master ? 'master' : 'row'} late parameters cannot overwrite a newer effect', (tester) async {
      final meters = MeterBus(numRows: 1);
      final first = Completer<List<Map<String, dynamic>>>();
      final second = Completer<List<Map<String, dynamic>>>();
      late Future<void> Function(int, String) reveal;
      List<Map<String, dynamic>> parameter(String name) => [
        {'name': name, 'value': .5, 'min': 0.0, 'max': 1.0},
      ];
      await tester.pumpWidget(host(effects(
        master: master, meters: meters, calls: [],
        effectNames: ['First FX', 'Second FX'],
        getParams: (index) => index == 0 ? first.future : second.future,
        registerRevealer: (callback) => reveal = callback,
      )));
      await tester.pumpAndSettle();
      final firstLoad = reveal(0, 'Old Amount');
      await tester.pump();
      final secondLoad = reveal(1, 'New Amount');
      await tester.pump();
      second.complete(parameter('New Amount'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      expect(find.text('New Amount'), findsOneWidget);
      first.complete(parameter('Old Amount'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      expect(find.text('New Amount'), findsOneWidget);
      expect(find.text('Old Amount'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 300));
      await Future.wait([firstLoad, secondLoad]);
      meters.dispose();
      expect(tester.takeException(), isNull);
    });

    testWidgets('${master ? 'master' : 'row'} playback refresh cannot replace a newly selected effect', (tester) async {
      final meters = MeterBus(numRows: 1);
      final pending = Completer<List<Map<String, dynamic>>>();
      var firstCalls = 0;
      late Future<void> Function(int, String) reveal;
      late VoidCallback refresh;
      List<Map<String, dynamic>> parameter(String name) => [
        {'name': name, 'value': .5, 'min': 0.0, 'max': 1.0},
      ];
      await tester.pumpWidget(host(effects(
        master: master, meters: meters, calls: [],
        effectNames: ['First FX', 'Second FX'],
        getParams: (index) {
          if (index == 1) return Future.value(parameter('New Amount'));
          firstCalls++;
          return firstCalls == 1 ? Future.value(parameter('First Amount')) : pending.future;
        },
        registerRevealer: (callback) => reveal = callback,
        registerPlaybackRefresh: (callback) => refresh = callback,
      )));
      await tester.pumpAndSettle();
      final firstLoad = reveal(0, 'missing');
      await tester.pump();
      expect(find.text('First Amount'), findsOneWidget);
      refresh();
      await tester.pump();
      expect(firstCalls, 2);
      final secondLoad = reveal(1, 'missing');
      await tester.pump();
      expect(find.text('New Amount'), findsOneWidget);
      pending.complete(parameter('Stale Amount'));
      await tester.pump();
      expect(find.text('New Amount'), findsOneWidget);
      expect(find.text('Stale Amount'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 300));
      await Future.wait([firstLoad, secondLoad]);
      meters.dispose();
      expect(tester.takeException(), isNull);
    });

    testWidgets('${master ? 'master' : 'row'} an old visual response cannot unlock a restarted poller', (tester) async {
      final meters = MeterBus(numRows: 1);
      final first = Completer<List<double>>();
      final second = Completer<List<double>>();
      var meterCalls = 0;
      late Future<void> Function(int, String) reveal;
      await tester.pumpWidget(host(effects(
        master: master, meters: meters, calls: [],
        effectNames: ['Compressor'],
        getParams: (_) async => [
          {'name': 'Threshold', 'value': -12.0, 'min': -60.0, 'max': 0.0},
        ],
        getCompressorMeter: (_) {
          meterCalls++;
          if (meterCalls == 1) return first.future;
          if (meterCalls == 2) return second.future;
          return Future.value(<double>[0, 0, 0, 0, 0]);
        },
        registerRevealer: (callback) => reveal = callback,
      )));
      await tester.pumpAndSettle();
      final firstLoad = reveal(0, 'missing');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(meterCalls, 1);
      final secondLoad = reveal(0, 'missing');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(meterCalls, 2);
      first.complete([1, 1, 12, 1, 1]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(meterCalls, 2);
      second.complete([0, 0, 0, 0, 0]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(meterCalls, 3);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 300));
      await Future.wait([firstLoad, secondLoad]);
      meters.dispose();
      expect(tester.takeException(), isNull);
    });

    testWidgets('${master ? 'master' : 'row'} visual polling stays single-flight and stops for external plugins', (tester) async {
      final meters = MeterBus(numRows: 1);
      final pending = Completer<List<double>>();
      var meterCalls = 0;
      var externalOpens = 0;
      late Future<void> Function(int, String) reveal;
      await tester.pumpWidget(host(effects(
        master: master, meters: meters, calls: [],
        effectNames: ['Compressor', 'External FX'],
        effectIds: ['Compressor', '/test/external.vst3'],
        getParams: (_) async => [
          {'name': 'Threshold', 'value': -12.0, 'min': -60.0, 'max': 0.0},
        ],
        getCompressorMeter: (_) { meterCalls++; return pending.future; },
        registerRevealer: (callback) => reveal = callback,
        openExternal: (_) async { externalOpens++; return true; },
      )));
      await tester.pumpAndSettle();
      final firstLoad = reveal(0, 'missing');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(meterCalls, 1);
      final externalLoad = reveal(1, 'missing');
      await tester.pump();
      expect(externalOpens, 1);
      pending.complete([1, 1, 12, 1, 1]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(meterCalls, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 300));
      await Future.wait([firstLoad, externalLoad]);
      meters.dispose();
      expect(tester.takeException(), isNull);
    });

    testWidgets('${master ? 'master' : 'row'} chooser closes without inserting', (tester) async {
      final meters = MeterBus(numRows: 1);
      final calls = <String>[];
      await tester.pumpWidget(host(effects(master: master, meters: meters, calls: calls)));
      await tester.pumpAndSettle();
      final add = find.text('Add Effect').last;
      await tester.ensureVisible(add);
      await tester.tap(add);
      await tester.pumpAndSettle();
      final close = find.byKey(const ValueKey('effect_picker_close'));
      expect(tester.getSize(close), const Size(36, 36));
      final search = tester.widget<TextField>(find.byType(TextField).first);
      expect((search.decoration!.focusedBorder! as OutlineInputBorder).borderSide.color,
        const Color(0xFF0095FF).withValues(alpha: .72));
      await tester.tap(close);
      await tester.pumpAndSettle();
      expect(close, findsNothing);
      expect(calls, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      meters.dispose();
    });
    testWidgets(
      '${master ? 'master' : 'row'} menu retains sizes and callbacks',
      (tester) async {
        final meters = MeterBus(numRows: 1);
        final calls = <String>[];
        await tester.pumpWidget(
          host(effects(master: master, meters: meters, calls: calls)),
        );
        await tester.pumpAndSettle();
        final prefix = master ? 'master_effects_menu' : 'row_effects_menu';
        final suffix = master ? '' : '_0';
        final trigger = find.byKey(ValueKey('$prefix$suffix'));
        expect(tester.getSize(trigger), const Size(34, 34));
        for (final action in ['copy', 'paste', 'clear']) {
          await tester.tap(trigger);
          await tester.pumpAndSettle();
          expect(tester.widget<EditorEffectControl>(trigger).selected, isTrue);
          final panel = find.byKey(ValueKey('${prefix}_panel$suffix'));
          expect(tester.getSize(panel).width, master ? 223 : 220);
          expect(
            tester.getSize(find.byKey(ValueKey('${prefix}_close$suffix'))),
            const Size(28, 28),
          );
          final actionControl = find.byKey(
            ValueKey('${prefix}_action${suffix}_$action'),
          );
          final fill = find.descendant(
            of: actionControl,
            matching: find.byType(AnimatedContainer),
          );
          expect(
            tester.getSize(fill).width,
            tester.getSize(actionControl).width,
          );
          final label = find.descendant(
            of: actionControl,
            matching: find.byType(Text),
          );
          expect(
            tester.getTopLeft(label).dx - tester.getTopLeft(fill).dx,
            closeTo(13, .01),
          );
          await tester.tap(actionControl);
          await tester.pumpAndSettle();
          expect(tester.widget<EditorEffectControl>(trigger).selected, isFalse);
        }
        expect(calls, ['copy', 'paste', 'clear']);
        await tester.tap(trigger);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('${prefix}_close$suffix')));
        await tester.pumpAndSettle();
        expect(tester.widget<EditorEffectControl>(trigger).selected, isFalse);
        expect(calls, ['copy', 'paste', 'clear']);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        meters.dispose();
      },
    );

    testWidgets(
      '${master ? 'master' : 'row'} paste stays disabled without clipboard',
      (tester) async {
        final meters = MeterBus(numRows: 1);
        final calls = <String>[];
        await tester.pumpWidget(
          host(
            effects(
              master: master,
              meters: meters,
              calls: calls,
              copied: false,
            ),
            reduced: true,
            scale: 2,
          ),
        );
        await tester.pumpAndSettle();
        final prefix = master ? 'master_effects_menu' : 'row_effects_menu';
        final suffix = master ? '' : '_0';
        await tester.tap(find.byKey(ValueKey('$prefix$suffix')));
        await tester.pumpAndSettle();
        final paste = find.byKey(ValueKey('${prefix}_action${suffix}_paste'));
        expect(tester.widget<EditorEffectControl>(paste).onTap, isNull);
        // Disabled library controls intentionally ignore pointer hits.
        await tester.tapAt(tester.getCenter(paste));
        await tester.pumpAndSettle();
        expect(calls, isEmpty);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        meters.dispose();
      },
    );
  }

  testWidgets(
    'mode selection uses white/blue and keeps parameter and undo routing',
    (tester) async {
      final meters = MeterBus(numRows: 1);
      final calls = <String>[];
      await tester.pumpWidget(
        host(
          effects(
            master: false,
            meters: meters,
            calls: calls,
            parameterOnly: true,
            params: [
              {
                'name': 'Mode',
                'type': 'choice',
                'value': 'Digital',
                'choice_0': 'Digital',
                'choice_1': 'Tape',
              },
            ],
          ),
          reduced: true,
        ),
      );
      await tester.pumpAndSettle();
      final tape = find.widgetWithText(EditorEffectControl, 'Tape');
      expect(tape, findsOneWidget);
      final before = tester.getSize(tape);
      await tester.tap(tape);
      await tester.pumpAndSettle();
      expect(calls, ['set:0:Mode:Tape', 'commit:0:Mode:Digital:Tape']);
      expect(tester.getSize(tape), before);
      expect(tester.widget<EditorEffectControl>(tape).selected, isTrue);
      expect(
        tester
            .widget<Text>(
              find.descendant(of: tape, matching: find.text('Tape')),
            )
            .style!
            .color,
        EditorPanelStyle.selectedForeground,
      );
      await tester.tap(tape);
      await tester.pumpAndSettle();
      expect(calls, hasLength(2));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      meters.dispose();
    },
  );

  testWidgets(
    'compact control has library feedback, keyboard support and no extra glass',
    (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        host(
          EditorEffectControl(
            label: 'Mode',
            selected: true,
            width: 34,
            height: 34,
            onTap: () => calls++,
            child: const Center(child: Icon(Icons.more_horiz)),
          ),
          reduced: true,
        ),
      );
      final button = tester.widget<GlassButton>(find.byType(GlassButton));
      expect(button.quality, GlassQuality.standard);
      expect(button.style, GlassButtonStyle.transparent);
      expect(button.stretch, 0);
      expect(button.interactionScale, 1);
      expect(find.byType(GlassContainer), findsNothing);
      expect(
        IconTheme.of(tester.element(find.byIcon(Icons.more_horiz))).color,
        EditorPanelStyle.selectedForeground,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(calls, 1);
    },
  );

  testWidgets(
    'menu reveal does not move or crop rows and respects reduced motion',
    (tester) async {
      for (final reduced in [false, true]) {
        await tester.pumpWidget(
          host(
            EditorEffectMenuReveal(
              visible: true,
              width: 220,
              child: EditorEffectControl(
                label: 'Copy effects',
                onTap: () {},
                padding: const EdgeInsets.all(11),
                child: const Text('Copy effects'),
              ),
            ),
            reduced: reduced,
          ),
        );
        final reveal = tester.widget<GlassMaterialize>(
          find.byType(GlassMaterialize),
        );
        expect(
          reveal.duration,
          reduced ? Duration.zero : const Duration(milliseconds: 160),
        );
        expect(reveal.scaleFrom, 1);
        expect(reveal.contentSigma, 0);
        final before = tester.getRect(find.text('Copy effects'));
        await tester.pump(const Duration(milliseconds: 80));
        expect(tester.getRect(find.text('Copy effects')), before);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    },
  );
}
