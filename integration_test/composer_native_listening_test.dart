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
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.onlyPumps;
  const artifactDirectory = String.fromEnvironment('COMPOSER_LISTENING_DIR');
  const keepProjects = bool.fromEnvironment('COMPOSER_LISTENING_KEEP_PROJECTS');
  testWidgets('renders blinded Composer pairs in disposable native projects', (
    tester,
  ) async {
    final artifacts = Directory(artifactDirectory);
    final renders = (jsonDecode(
      await File('${artifacts.path}/native-render-input.json').readAsString(),
    ) as List).cast<Map>();
    expect(renders.length, inInclusiveRange(2, 20));
    final Directory root;
    if (keepProjects) {
      root = Directory('${artifacts.path}/projects');
      expect(await root.exists(), isFalse);
      await root.create();
    } else {
      root = await Directory.systemTemp.createTemp('composer-listening-');
    }
    ProjectManager.setRootDirectoryForTesting(root);
    try {
      for (final trial in renders) {
        final id = trial['id'] as String;
        expect(id, matches(r'^native-\d{2}-[AB]$'));
        final beats = (trial['beats'] as num).toDouble();
        final parts = (trial['parts'] as List).cast<Map>();
        expect(parts.length, inInclusiveRange(1, 4));
        const rowGainDb = -9.0;
        debugPrint('Rendering Composer take $id.');
        final fixture = (await tester.runAsync(() async {
          final fixture = await createDevelopmentEvalFixture(
            'empty_one_row',
            projectName: keepProjects ? id : null,
          );
          final project = await ProjectManager.readProjectJson(
            fixture.directory,
          );
          if (trial['tempo_bpm'] case final num tempo) {
            project['tempoBpm'] = tempo.toDouble();
          }
          if (trial['project_key'] case final String key) {
            project['projectKey'] = key;
          }
          final example = Map<String, dynamic>.from(
            (project['rows'] as List).single as Map,
          );
          project['rows'] = [
            for (final (index, part) in parts.indexed)
              {
                ...example,
                'rowId': index + 1,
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
          project['rowStates'] = [
            for (var index = 0; index < parts.length; index++)
              {
                ...mixer,
                'row': index,
                'rowId': index + 1,
                'gain': rowGainDbToUi(rowGainDb),
              },
          ];
          final tempo = (project['tempoBpm'] as num).toDouble();
          project['tracks'] = [
            for (final (index, part) in parts.indexed)
              developmentEvalTrack(
                clipId: '$id-$index',
                label: 'Track ${index + 1}',
                row: index,
                fileName: '$id-$index.midiclip',
                clipType: 'midi',
                sourceTempoBpm: tempo,
                durationMs: (beats * 60000 / tempo).round(),
                instrumentId: part['preset'] as String,
                instrumentName: part['preset'] as String,
                notes: [
                  for (final (position, note)
                      in (part['notes'] as List).cast<Map>().indexed)
                    {
                      'id': '$id-$index-$position',
                      'pitch': note['pitch'],
                      'startBeat': note['start_beat'],
                      'lengthBeats': note['length_beats'],
                      'velocity': note['velocity'],
                    },
                ],
              )..['rowId'] = index + 1,
          ];
          await ProjectManager.writeProjectJson(fixture.directory, project);
          return fixture;
        }))!;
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
        final startupWatch = Stopwatch()..start();
        while (!editor.isAttached ||
            editor.snapshot()['project_ready'] != true) {
          if (startupWatch.elapsed > const Duration(seconds: 30)) {
            fail('Fixture startup timed out for $id.');
          }
          await tester.pump(const Duration(milliseconds: 100));
        }
        final startup = editor.snapshot();
        final rows = (startup['rows'] as List).cast<Map>();
        final tempo = startup['tempo_bpm'] as num;
        if (trial['tempo_bpm'] case final num expected) {
          expect(tempo, closeTo(expected, .001));
        }
        final seconds = beats * 60.0 / tempo;
        final clips = (startup['clips'] as List).cast<Map>();
        expect(clips, hasLength(parts.length), reason: id);
        for (final (index, part) in parts.indexed) {
          final clip = clips.singleWhere(
            (clip) => clip['row_id'] == rows[index]['row_id'],
          );
          expect(clip['instrument_id'], part['preset'], reason: id);
          expect(clip['length_ms'], closeTo(seconds * 1000, 1), reason: id);
          expect(clip['midi_notes'], part['notes'], reason: id);
        }
        await tester.runAsync(() async {
          final output = await JuceAudioEngine.exportMix(
            '${fixture.directory.path}/$id.wav',
            sampleRate: 48000,
            wavDithering: false,
            bypassMasterProcessing: true,
            bypassGroupProcessing: true,
            clipSnapshotJson: editor.audioExportClipSnapshot(),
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
        await tester.runAsync(
          () => editor.waitForEditorShutdown().timeout(
            const Duration(seconds: 30),
          ),
        );
      }
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      ProjectManager.setRootDirectoryForTesting(null);
      if (!keepProjects) await root.delete(recursive: true);
    }
  }, skip: artifactDirectory.isEmpty || !Platform.isMacOS);
}
