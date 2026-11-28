import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mixroom/config/llm_config.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/screens/audio_editor.dart';

import 'ai_v3_eval_fixture.dart';
import 'test_harness.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  final endpoint = Uri.tryParse(LlmConfig.aiAgentBaseUrl);
  final enabled =
      const bool.fromEnvironment('AI_AGENT_NATIVE_E2E') &&
      endpoint?.scheme == 'ws' &&
      endpoint?.host == '127.0.0.1';

  testWidgets('native editor uses the real assistant gateway and worker', (
    tester,
  ) async {
    final root = await Directory.systemTemp.createTemp('mixroom-full-stack-');
    ProjectManager.setRootDirectoryForTesting(root);
    final fixture = await createDevelopmentEvalFixture('empty_one_row');
    final editor = AudioEditorEvaluationController();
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
      await tester.runAsync(() async {
        final deadline = DateTime.now().add(const Duration(minutes: 2));
        while (!editor.isAttached ||
            editor.snapshot()['project_ready'] != true) {
          if (DateTime.now().isAfter(deadline))
            fail('The editor did not start.');
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      });
      final start = editor.snapshot();
      final undoDepth = start['undo_depth'] as int;
      await tester.runAsync(
        () => editor
            .submit('What does tempo mean?')
            .timeout(const Duration(seconds: 30)),
      );
      expect(editor.snapshot()['tempo_bpm'], start['tempo_bpm']);
      expect(editor.snapshot()['undo_depth'], undoDepth);

      await tester.runAsync(() async {
        final action = editor.submit(
          'Set the tempo to 115 BPM and create a four-beat MIDI clip.',
        );
        if (Platform.isIOS || Platform.isAndroid) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
          binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
          binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
          await Future<void>.delayed(const Duration(milliseconds: 300));
          binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
          binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        }
        await action.timeout(const Duration(seconds: 45));
      });
      expect(editor.snapshot()['tempo_bpm'], 115.0);
      expect(editor.snapshot()['undo_depth'], undoDepth + 2);
      final midi = (editor.snapshot()['clips'] as List).cast<Map>().single;
      expect(midi['kind'], 'midi');
      final notes = (midi['midi_notes'] as List).cast<Map>();
      expect(notes.map((note) => note['pitch']), [60, 64]);
      expect(notes.map((note) => note['velocity']), [0.75, 0.7]);
      final projectFile = File('${fixture.directory.path}/project.json');
      await tester.runAsync(() async {
        final saveDeadline = DateTime.now().add(const Duration(seconds: 10));
        while (DateTime.now().isBefore(saveDeadline)) {
          final project = jsonDecode(await projectFile.readAsString()) as Map;
          final chat = project['assistantChat'] as Map?;
          final messages = (chat?['messages'] as List?)?.whereType<Map>() ?? [];
          if (messages
                      .where(
                        (message) =>
                            message['text'] == 'Verified tempo and MIDI.',
                      )
                      .length ==
                  1 &&
              messages.any(
                (message) =>
                    message['text'] == 'Tempo is the speed of the beat.',
              ))
            return;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        fail('The completed assistant replies did not reach the project file.');
      });
      await editor.undo();
      expect(editor.snapshot()['clips'], isEmpty);
      expect(editor.snapshot()['tempo_bpm'], 115.0);
      await editor.undo();
      expect(editor.snapshot()['tempo_bpm'], start['tempo_bpm']);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      ProjectManager.setRootDirectoryForTesting(null);
      await root.delete(recursive: true);
    }
  }, skip: !enabled);
}
