import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:juce_audio_engine/juce_audio_engine.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/screens/audio_editor.dart';

import 'ai_v3_eval_fixture.dart';
import 'test_harness.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  const output = String.fromEnvironment('V4_ACCEPTANCE_OUTPUT');
  if (output.isEmpty) return;
  final cases = (jsonDecode(
    File('$output/cases.json').readAsStringSync(),
  ) as List).cast<Map>();
  for (final trial in cases) {
    testWidgets('V4 acceptance ${trial['id']}', (tester) async {
      final folder = Directory('$output/${trial['id']}')..createSync();
      final marker = File('$output/active-trial');
      marker.writeAsStringSync(trial['id'] as String, flush: true);
      final root = await Directory.systemTemp.createTemp('v4-acceptance-');
      ProjectManager.setRootDirectoryForTesting(root);
      final editor = AudioEditorEvaluationController();
      final fixture = await createDevelopmentEvalFixture(
        trial['fixture'] as String,
        projectName: 'Evaluation ${trial['id']}',
      );
      Map<String, dynamic> snapshot() {
        final state = editor.snapshot();
        return {
          ...state,
          'clips': [
            for (final clip in (state['clips'] as List).cast<Map>())
              Map.of(clip)..remove('file'),
          ],
        };
      }

      Future<void> record(String name, Object data) =>
          File('${folder.path}/$name.json').writeAsString(jsonEncode(data));
      Future<void> render(String name) async {
        final path = '${folder.path}/$name.wav';
        final result = await JuceAudioEngine.exportMix(
          path,
          sampleRate: 48000,
          wavBitDepth: 24,
          wavDithering: false,
          clipSnapshotJson: editor.audioExportClipSnapshot(),
        );
        if (result != path || await File(path).length() < 44) {
          throw StateError('Missing native render');
        }
      }

      try {
        await tester.pumpWidget(
          buildIntegrationTestApp(
            home: AudioEditorScreen(
              mode: 'edit',
              projectDir: fixture.directory,
              isProEntitled: true,
              evaluationController: editor,
            ),
          ),
        );
        final start = Stopwatch()..start();
        while (!editor.isAttached ||
            editor.snapshot()['project_ready'] != true) {
          if (start.elapsed.inSeconds > 90) {
            throw StateError('Editor failed to become ready');
          }
          await tester.pump(const Duration(milliseconds: 80));
        }
        final kind = trial['kind'];
        if (kind == 'drums') {
          await tester.runAsync(() async {
            await editor.midiFixture(
              'import_midi_for_verification',
              path: await writeDenseEvaluationDrums(root),
            );
          });
        }
        if (kind == 'drums' || kind == 'context') {
          await tester.pump();
          final clip = (snapshot()['clips'] as List).cast<Map>().firstWhere(
            (c) => c['kind'] == 'midi',
          );
          await editor.midiFixture(
            'select_clip_for_evaluation',
            path: clip['clip_id'] as String,
          );
          await tester.pump();
          expect(snapshot()['selected_clip_ids'], contains(clip['clip_id']));
        }
        final initial = snapshot();
        await record('before', initial);
        if (kind == 'drums') await tester.runAsync(() => render('before'));
        final prompts = (trial['prompts'] as List).cast<String>();
        for (final (i, prompt) in prompts.indexed) {
          await tester.runAsync(() async {
            var done = false;
            final submitted = editor
                .submit(prompt)
                .whenComplete(() => done = true);
            // The test gateway records each distinct question after delivering it.
            // Drive the editor through its ordinary answer path, once per question.
            final answered = <String>{};
            final clock = Stopwatch()..start();
            while (!done) {
              if (clock.elapsed.inMinutes >= 6) {
                throw TimeoutException('No terminal editor response');
              }
              final question = File('${folder.path}/question.json');
              if (editor.snapshot()['waiting_for_ai_choice'] == true &&
                  question.existsSync()) {
                final q = jsonDecode(question.readAsStringSync()) as Map;
                if (answered.add(q['question_id'] as String)) {
                  final options = ((q['options'] as List?) ?? []).cast<Map>();
                  final expected = kind == 'vlog'
                      ? ['Build it', 'Apply', 'Confirm']
                      : ['Apply', 'Confirm', 'Yes'];
                  final label = options
                      .map((o) => (o['label'] ?? '').toString())
                      .firstWhere(
                        (o) => expected.any(
                          (e) => o.toLowerCase() == e.toLowerCase(),
                        ),
                        orElse: () => '',
                      );
                  final reply = label.isNotEmpty
                      ? label
                      : q['kind'] == 'approval'
                      ? 'Build it'
                      : q['kind'] == 'confirm'
                      ? 'Confirm'
                      : 'Use the details in my request.';
                  await record('answer-${answered.length}-$i', {
                    'question': q,
                    'answer': reply,
                    'state': snapshot(),
                  });
                  await editor.submit(reply);
                }
              }
              await Future<void>.delayed(const Duration(milliseconds: 150));
            }
            await submitted;
          });
          await record('after-$i', snapshot());
        }
        final after = snapshot();
        await record('after', after);
        await tester.runAsync(() async {
          await editor.midiFixture('save');
          final saved = await ProjectManager.readProjectJson(fixture.directory);
          await record('saved', {
            'tracks': saved['tracks'],
            'rows': saved['rows'],
            'chat': (saved['assistantChat'] as Map?)?['messages'] ?? [],
          });
          if ((after['clips'] as List).isNotEmpty &&
              ['piano', 'drums', 'vlog', 'context'].contains(kind)) {
            await render('after');
          }
          if (kind == 'drums' &&
              (after['undo_depth'] as int) > (initial['undo_depth'] as int)) {
            await editor.undo();
            await record('undo', snapshot());
          }
        });
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(editor.waitForEditorShutdown);
        ProjectManager.setRootDirectoryForTesting(null);
        await root.delete(recursive: true);
      }
    }, timeout: const Timeout(Duration(minutes: 9)));
  }
}
