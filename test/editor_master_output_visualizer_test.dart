import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/models/models.dart';
import 'package:mixroom/screens/audio_editor.dart';

void main() {
  const channel = MethodChannel('juce_audio_engine');
  late MeterBus meters;
  var waveformReads = 0;

  setUp(() {
    meters = MeterBus(numRows: 0);
    waveformReads = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'getHostSampleRate') return 48000.0;
          if (call.method == 'getRecentMasterStereoWaveform') {
            waveformReads++;
            return List<double>.filled(128, 0);
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    meters.dispose();
  });

  Widget visualizer({required bool active, bool visible = true}) => MaterialApp(
    home: Scaffold(
      body: TickerMode(
        enabled: visible,
        child: SizedBox(
          width: 200,
          height: 48,
          child: EditorMasterOutputVisualizer(meters: meters, active: active),
        ),
      ),
    ),
  );

  testWidgets('idle stops waveform reads and playback restarts them', (
    tester,
  ) async {
    await tester.pumpWidget(visualizer(active: false));
    await tester.pump(const Duration(seconds: 2));
    expect(waveformReads, 0);
    await tester.pumpWidget(visualizer(active: true));
    await tester.pump(const Duration(milliseconds: 66));
    expect(waveformReads, greaterThan(0));
    await tester.pumpWidget(visualizer(active: false));
    final stoppedReads = waveformReads;
    await tester.pump(const Duration(seconds: 2));
    expect(waveformReads, stoppedReads);
    await tester.pumpWidget(visualizer(active: true));
    await tester.pump(const Duration(milliseconds: 66));
    expect(waveformReads, greaterThan(stoppedReads));
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('hidden and background editor suspend waveform reads', (
    tester,
  ) async {
    await tester.pumpWidget(visualizer(active: true));
    await tester.pump(const Duration(milliseconds: 66));
    await tester.pumpWidget(visualizer(active: true, visible: false));
    final hiddenReads = waveformReads;
    await tester.pump(const Duration(seconds: 2));
    expect(waveformReads, hiddenReads);
    await tester.pumpWidget(visualizer(active: true));
    await tester.pump(const Duration(milliseconds: 66));
    expect(waveformReads, greaterThan(hiddenReads));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    final backgroundReads = waveformReads;
    await tester.pump(const Duration(seconds: 2));
    expect(waveformReads, backgroundReads);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 66));
    expect(waveformReads, greaterThan(backgroundReads));
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('meter mode uses meter notifications without waveform polling', (
    tester,
  ) async {
    await tester.pumpWidget(visualizer(active: true));
    await tester.pump(const Duration(milliseconds: 66));
    final control = find.byType(EditorMasterOutputVisualizer);
    await tester.tap(control); // spectrum -> bars
    await tester.pump();
    await tester.tap(control); // bars -> meter
    await tester.pump();
    final meterReads = waveformReads;
    await tester.pump(const Duration(seconds: 2));
    expect(waveformReads, meterReads);
    meters.setMaster(
      const MeterFrame(peakL: .5, peakR: .5, rmsL: .2, rmsR: .2, clip: false),
    );
    await tester.pump();
    expect(waveformReads, meterReads);
    await tester.tap(control); // meter -> scope
    await tester.pump(const Duration(milliseconds: 66));
    expect(waveformReads, greaterThan(meterReads));
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });
}
