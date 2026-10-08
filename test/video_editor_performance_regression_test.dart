import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/video_project_manager.dart';
import 'package:mixroom/helpers/video_sequencer_engine.dart';
import 'package:mixroom/screens/video_editor_sequencer.dart';

import '../integration_test/test_harness.dart';

Future<Map<String, dynamic>?> waitForSavedClock(
  WidgetTester tester,
  Directory directory,
) => tester.runAsync(() async {
  for (var i = 0; i < 200; i++) {
    final state = await VideoProjectManager.readState(directory);
    final sequencer = state['sequencer'];
    if (sequencer is Map && (sequencer['playheadMs'] as num? ?? 0) > 0) {
      return state;
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  return <String, dynamic>{};
});

void main() {
  testWidgets(
    'closing during video project loading never overwrites saved content',
    (tester) async {
      final directory = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('video_loading_regression_'),
      ))!;
      await tester.runAsync(
        () => VideoProjectManager.writeState(directory, {
          'chatDraft': 'Existing unsent draft',
          'sequencer': {'playheadMs': 1234, 'tracks': []},
        }),
      );
      final original = await tester.runAsync(
        () => VideoProjectManager.readState(directory),
      );
      await tester.pumpWidget(
        buildIntegrationTestApp(
          home: VideoSequencerEditorScreen(projectDir: directory),
        ),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      final after = await tester.runAsync(
        () => VideoProjectManager.readState(directory),
      );
      expect(after, original);
      expect(tester.takeException(), isNull);
      await tester.runAsync(() => directory.delete(recursive: true));
    },
  );

  testWidgets(
    'video playback retains static controls and persists final clock and draft',
    (tester) async {
      final directory = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('video_ui_regression_'),
      ))!;
      tester.view.physicalSize = const Size(1360, 788);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final engine = VideoSequencerEngine();
      engine.addClip(
        type: SequencerTrackType.video,
        sourcePath: '${directory.path}/unopened.mp4',
        label: 'Later clip',
        sourceDuration: const Duration(seconds: 10),
        timelineStart: const Duration(seconds: 20),
        thumbnailPath: '${directory.path}/thumbnail.png',
      );
      engine.setSelectedClip(null);
      await tester.runAsync(() async {
        await File('${directory.path}/thumbnail.png').writeAsBytes(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=',
          ),
        );
        await VideoProjectManager.writeState(directory, {
          'sequencer': engine.toSnapshot().toJson(),
          'chatDraft': 'Retained draft',
        });
      });
      engine.dispose();
      await tester.pumpWidget(
        buildIntegrationTestApp(
          home: VideoSequencerEditorScreen(projectDir: directory),
        ),
      );
      for (
        var i = 0;
        i < 20 && find.byIcon(Icons.play_arrow_rounded).evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
      await tester.tap(find.byIcon(Icons.play_arrow_rounded));
      await tester.pump();
      final pauseBefore = tester.widget(find.byIcon(Icons.pause_rounded));
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(
        identical(pauseBefore, tester.widget(find.byIcon(Icons.pause_rounded))),
        isTrue,
      );
      await tester.tap(find.byIcon(Icons.pause_rounded));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      final paused = await waitForSavedClock(tester, directory);
      expect((paused!['sequencer'] as Map)['playheadMs'], greaterThan(0));
      expect(paused['chatDraft'], 'Retained draft');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      final exited = await waitForSavedClock(tester, directory);
      expect(
        (exited!['sequencer'] as Map)['playheadMs'],
        (paused['sequencer'] as Map)['playheadMs'],
      );
      expect(exited['chatDraft'], 'Retained draft');
      expect(tester.takeException(), isNull);
      await tester.runAsync(() => directory.delete(recursive: true));
    },
  );
}
