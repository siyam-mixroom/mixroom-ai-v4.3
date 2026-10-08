// Offline, temporary-fixture profile benchmark. Always --keep-app-running.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/helpers/timeline_grid_policy.dart';
import 'package:mixroom/models/models.dart';
import 'package:mixroom/widgets/piano_roll_editor.dart';
import 'package:mixroom/widgets/pitch_blob_editor.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized()
    ..framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  if (!kProfileMode || !const bool.fromEnvironment('UI_SCALING_PROFILE')) {
    throw StateError('Explicit offline profile benchmark only.');
  }
  testWidgets('large-note content scaling', (tester) async {
    await LiquidGlassWidgets.initialize();
    final directory = await Directory.systemTemp.createTemp('mixroom_scaling_');
    final version = ValueNotifier(0);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      version.dispose();
      await directory.delete(recursive: true);
    });
    final report = <String, dynamic>{};
    binding.reportData = report;
    final screen = tester.view;
    report['device'] = {
      'refresh_hz': screen.display.refreshRate,
      'width': screen.physicalSize.width / screen.devicePixelRatio,
      'height': screen.physicalSize.height / screen.devicePixelRatio,
    };
    Future<void> commit({
      required List<MidiNote> notes,
      required Map<String, double> instrumentParams,
      required String instrumentId,
      required String instrumentName,
    }) async {}
    for (final kind in ['piano', 'pitch']) {
      for (final count in [50, 4000]) {
        final notes = List.generate(
          count,
          (i) => MidiNote(
            id: 'note_$i',
            pitch: 48 + i % 24,
            startBeat: i / 2,
            lengthBeats: .25,
            velocity: .8,
          ),
        );
        final file = File('${directory.path}/fixture.mid');
        final clip = await AudioTrack.create(
          file: file,
          originalFile: file,
          audioDuration: Duration(seconds: count),
          trimEnd: Duration(seconds: count),
          label: 'Offline scaling',
          clipKind: ClipKind.midi,
          instrumentId: 'mixroom.basic_synth',
          instrumentName: 'Basic Synth',
          midiNotes: notes,
        );
        await tester.pumpWidget(
          LiquidGlassWidgets.wrap(
            adaptiveQuality: true,
            adaptiveConfig: const GlassAdaptiveScopeConfig(
              minQuality: GlassQuality.minimal,
              maxQuality: GlassQuality.minimal,
              initialQuality: GlassQuality.minimal,
              allowStepUp: false,
            ),
            child: MaterialApp(
              home: Scaffold(
                body: Center(
                  child: FittedBox(
                    child: SizedBox(
                      width: 1024,
                      height: 768,
                      child: ValueListenableBuilder<int>(
                        valueListenable: version,
                        builder: (context, value, _) => kind == 'piano'
                            ? PianoRollEditor(
                                clip: clip,
                                availableInstruments: const [],
                                bpm: value.isEven ? 120 : 121,
                                beatsPerBar: 4,
                                projectPlayheadListenable:
                                    const AlwaysStoppedAnimation(Duration.zero),
                                isPlaying: false,
                                magnetEnabled: true,
                                gridMode: TimelineGridMode.adaptive,
                                fixedQuantizeDivisionsPerBar: 4,
                                fullscreen: false,
                                isRecording: false,
                                onFullscreenChanged: (_) {},
                                onClose: () {},
                                onCommit: commit,
                                onScrubRequested: (_) {},
                              )
                            : PitchBlobEditor(
                                clip: clip,
                                bpm: value.isEven ? 120 : 121,
                                projectPlayheadMs: 0,
                                isPlaying: false,
                                fullscreen: false,
                                onFullscreenChanged: (_) {},
                                onClose: () {},
                                onCommit: commit,
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(seconds: 2));
        final runs = <Map<String, dynamic>>[];
        for (var run = 0; run < 3; run++) {
          final frames = <FrameTiming>[];
          void collect(List<FrameTiming> values) => frames.addAll(values);
          SchedulerBinding.instance.addTimingsCallback(collect);
          for (var iteration = 0; iteration < 12; iteration++) {
            version.value++;
            await tester.pump(const Duration(milliseconds: 160));
          }
          await tester.pump(const Duration(milliseconds: 300));
          SchedulerBinding.instance.removeTimingsCallback(collect);
          Map<String, dynamic> stats(List<double> values) {
            values.sort();
            return {
              'count': values.length,
              'p50_ms': values.isEmpty
                  ? 0
                  : values[((values.length - 1) * .5).round()],
              'p95_ms': values.isEmpty
                  ? 0
                  : values[((values.length - 1) * .95).round()],
              'missed_60hz': values.where((v) => v > 1000 / 60).length,
              'missed_120hz': values.where((v) => v > 1000 / 120).length,
            };
          }

          runs.add({
            'build': stats(
              frames.map((f) => f.buildDuration.inMicroseconds / 1000).toList(),
            ),
            'raster': stats(
              frames
                  .map((f) => f.rasterDuration.inMicroseconds / 1000)
                  .toList(),
            ),
            'rss_mb': ProcessInfo.currentRss / 1048576,
          });
        }
        report['${kind}_$count'] = runs;
        debugPrint('UI_SCALING_RESULT ${kind}_$count $runs');
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    }
  });
}
