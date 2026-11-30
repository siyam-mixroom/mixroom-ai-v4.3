import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:juce_audio_engine/juce_audio_engine.dart';
import 'package:mixroom/ai/ai_gain_units.dart';
import 'package:mixroom/ai_agent/ai_agent_render_metrics.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/screens/audio_editor.dart';

import 'ai_v3_eval_fixture.dart';
import 'test_harness.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  const artifactDirectory = String.fromEnvironment('COMPOSER_LISTENING_DIR');
  testWidgets('renders blinded Composer pairs in disposable native projects', (
    tester,
  ) async {
    final artifacts = Directory(artifactDirectory);
    final renders = (jsonDecode(
      await File('${artifacts.path}/native-render-input.json').readAsString(),
    ) as List).cast<Map>();
    expect(renders.length, inInclusiveRange(2, 20));
    final root = await Directory.systemTemp.createTemp('composer-listening-');
    ProjectManager.setRootDirectoryForTesting(root);
    try {
      for (final trial in renders) {
        final id = trial['id'] as String;
        expect(id, matches(r'^native-\d{2}-[AB]$'));
        final beats = (trial['beats'] as num).toDouble();
        final parts = (trial['parts'] as List).cast<Map>();
        expect(parts.length, inInclusiveRange(1, 4));
        final fixture = await createDevelopmentEvalFixture('empty_one_row');
        final project = await ProjectManager.readProjectJson(fixture.directory);
        final example = Map<String, dynamic>.from(
          (project['rows'] as List).single as Map,
        );
        project['rows'] = [
          for (final (index, part) in parts.indexed)
            {
              ...example,
              'name': 'Track ${index + 1}',
              'kind': 'instrument',
              'instrumentId': part['preset'],
              'instrumentName': part['preset'],
              'instrumentParams': <String, double>{},
            },
        ];
        final mixer = Map<String, dynamic>.from(
          (project['rowStates'] as List).single as Map,
        );
        const rowGainDb = -9.0;
        project['rowStates'] = [
          for (var index = 0; index < parts.length; index++)
            {...mixer, 'row': index, 'gain': rowGainDbToUi(rowGainDb)},
        ];
        await ProjectManager.writeProjectJson(fixture.directory, project);
        final editor = AudioEditorEvaluationController();
        await tester.pumpWidget(
          buildIntegrationTestApp(
            home: AudioEditorScreen(
              key: ValueKey(id),
              mode: 'edit',
              projectDir: fixture.directory,
              isProEntitled: true,
              evaluationController: editor,
            ),
          ),
        );
        await tester.runAsync(() async {
          final timeout = DateTime.now().add(const Duration(seconds: 15));
          while (!editor.isAttached ||
              editor.snapshot()['project_ready'] != true) {
            if (DateTime.now().isAfter(timeout)) {
              fail('Fixture startup timed out.');
            }
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
        });
        final startup = editor.snapshot();
        final rows = (startup['rows'] as List).cast<Map>();
        final tempo = startup['tempo_bpm'] as num;
        final seconds = beats * 60.0 / tempo;
        final actions = <Map<String, dynamic>>[
          for (final (index, part) in parts.indexed)
            {
              'type': 'midi_compose',
              'data': {
                'operation': 'create_clip',
                'start_ms': 0.0,
                'length_beats': beats,
                'exact_notes': true,
                'create_new_clip': true,
                'instrument_id': part['preset'],
                'target': {
                  'scope': 'row',
                  'row_index': index,
                  'row_id': rows[index]['row_id'],
                  'instrument_id': part['preset'],
                },
                'notes': part['notes'],
              },
            },
        ];
        await tester.runAsync(() async {
          await editor.executeV3Handoff({
            'schema_version': 'ai_v3_handoff_prototype_1',
            'decision': 'execute_now',
            'plan_id': id,
            'execution_policy': 'auto_apply',
            'prepared_bundle': {
              'state_digest': editor.stateDigest,
              'execution_policy': 'auto_apply',
              'plan': {'user_message': 'Listening fixture'},
              'actions': actions,
              'receipts': [
                for (var index = 0; index < actions.length; index++)
                  {
                    'command_id': '$id-$index',
                    'type': 'midi.create_clip',
                    'status': 'prepared',
                    'preview_label': 'Create clip',
                  },
              ],
            },
          });
          expect(editor.snapshot()['clips'], hasLength(parts.length));
          final output = await JuceAudioEngine.exportMix(
            '${fixture.directory.path}/$id.wav',
            sampleRate: 48000,
            wavDithering: false,
            bypassMasterProcessing: true,
            bypassGroupProcessing: true,
          );
          expect(output, isNotEmpty);
          final measured = await aiAgentMeasurePcmWave(
            File(output),
            durationSeconds: seconds,
          );
          expect(measured['sample_peak_dbfs'], greaterThan(-70));
          expect(measured['sample_peak_dbfs'], lessThan(-1));
          await File(output).copy('${artifacts.path}/$id.wav');
          await File('${artifacts.path}/$id.json').writeAsString(
            jsonEncode({
              'project_revision': editor.stateDigest,
              'range_beats': [0, beats],
              'seconds': seconds,
              'fixture_row_gain_db': rowGainDb,
              ...measured,
            }),
          );
        });
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 300));
      }
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      ProjectManager.setRootDirectoryForTesting(null);
      await root.delete(recursive: true);
    }
  }, skip: artifactDirectory.isEmpty || !Platform.isMacOS);
}
