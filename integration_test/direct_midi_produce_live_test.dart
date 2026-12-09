import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:juce_audio_engine/juce_audio_engine.dart';
import 'package:mixroom/ai_agent/ai_agent_render_metrics.dart';
import 'package:mixroom/config/llm_config.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/screens/audio_editor.dart';

import 'ai_v3_eval_fixture.dart';
import 'test_harness.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  const capture = String.fromEnvironment('AI_AGENT_PRODUCE_LIVE_CAPTURE');
  final endpoint = Uri.tryParse(LlmConfig.aiAgentBaseUrl);
  testWidgets(
    'approves, renders and reopens a live Direct MIDI vlog',
    (tester) async {
      final root = await Directory.systemTemp.createTemp(
        'mixroom-produce-live-',
      );
      ProjectManager.setRootDirectoryForTesting(root);
      final fixture = await createDevelopmentEvalFixture('empty_one_row');
      final output = Directory(capture);
      final editor = AudioEditorEvaluationController();
      final reopened = AudioEditorEvaluationController();

      Future<void> load(AudioEditorEvaluationController instance) async {
        await tester.pumpWidget(
          buildIntegrationTestApp(
            home: AudioEditorScreen(
              key: ObjectKey(instance),
              mode: 'edit',
              projectDir: fixture.directory,
              isProEntitled: true,
              evaluationController: instance,
            ),
          ),
        );
        final clock = Stopwatch()..start();
        while (!instance.isAttached ||
            instance.snapshot()['project_ready'] != true) {
          if (clock.elapsed > const Duration(seconds: 30)) {
            fail('The native Produce editor failed to start.');
          }
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      Future<void> unload(AudioEditorEvaluationController instance) async {
        if (!instance.isAttached) return;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(
          () => instance.waitForEditorShutdown().timeout(
            const Duration(seconds: 30),
          ),
        );
      }

      try {
        await load(editor);
        expect(editor.snapshot()['clips'], isEmpty);
        final before = editor.stateDigest;
        await tester.runAsync(() async {
          final submission = editor.submit(
            'Use Produce to make 120 seconds of relaxed lo-fi background music '
            'for my spoken YouTube vlog, in C major and 4/4 at 96 BPM. '
            'Use warm piano chords, a quiet pocket drum kit, and a soft bass. '
            'Give it a short intro, a returning groove and a soft ending. '
            'Show the actual production plan for approval.',
          );
          final cutoff = DateTime.now().add(const Duration(seconds: 105));
          while (editor.snapshot()['waiting_for_ai_choice'] != true) {
            if (DateTime.now().isAfter(cutoff)) fail('No approval arrived.');
            await Future<void>.delayed(const Duration(milliseconds: 80));
          }
          expect(editor.snapshot()['clips'], isEmpty);
          expect(editor.stateDigest, before);
          await editor.submit('Build it');
          await submission.timeout(const Duration(minutes: 7));
        });
        final arranged = editor.snapshot();
        final clips = (arranged['clips'] as List).cast<Map>();
        expect(clips.length, greaterThanOrEqualTo(4));
        expect(
          clips.map((clip) => clip['instrument_id']).toSet().length,
          greaterThanOrEqualTo(2),
        );
        expect(
          clips.every((clip) => (clip['midi_notes'] as List).isNotEmpty),
          isTrue,
        );
        final end = clips
            .map(
              (clip) => (clip['start_ms'] as num) + (clip['length_ms'] as num),
            )
            .reduce((a, b) => a > b ? a : b);
        expect(end, closeTo(120000, 2500));
        final audible = await tester.runAsync(() async {
          await editor.midiFixture('save');
          final wave = File('${output.path}/vlog.wav');
          expect(await wave.exists(), isFalse);
          expect(
            await JuceAudioEngine.exportMix(
              wave.path,
              sampleRate: 48000,
              wavDithering: false,
              clipSnapshotJson: editor.audioExportClipSnapshot(),
            ),
            wave.path,
          );
          final measured = await aiAgentMeasurePcmWave(
            wave,
            durationSeconds: end / 1000,
          );
          expect(measured['sample_peak_dbfs'], greaterThan(-70));
          return measured;
        });
        await unload(editor);
        await load(reopened);
        final saved = (reopened.snapshot()['clips'] as List).cast<Map>();
        expect(
          saved
              .map(
                (clip) => [
                  clip['instrument_id'],
                  clip['start_ms'],
                  clip['midi_notes'],
                ],
              )
              .toList(),
          clips
              .map(
                (clip) => [
                  clip['instrument_id'],
                  clip['start_ms'],
                  clip['midi_notes'],
                ],
              )
              .toList(),
        );
        await File('${output.path}/native-vlog.json').writeAsString(
          jsonEncode({
            'duration_seconds': end / 1000,
            'revision': reopened.stateDigest,
            'clips': saved.length,
            'presets': saved
                .map((clip) => clip['instrument_id'])
                .toSet()
                .toList(),
            'measurements': audible,
          }),
        );
      } finally {
        editor.stopChat();
        await unload(editor);
        await unload(reopened);
        ProjectManager.setRootDirectoryForTesting(null);
        await root.delete(recursive: true);
      }
    },
    skip:
        capture.isEmpty ||
        !Platform.isMacOS ||
        endpoint?.scheme != 'ws' ||
        endpoint?.host != '127.0.0.1',
  );
}
