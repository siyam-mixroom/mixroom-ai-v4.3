import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:juce_audio_engine/juce_audio_engine.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/screens/audio_editor.dart';

import 'test_harness.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  const artifacts = String.fromEnvironment('COMPOSER_SONG_ARTIFACTS');
  const captureStems = bool.fromEnvironment('COMPOSER_SONG_STEMS');
  const cancelDuringRender = bool.fromEnvironment('COMPOSER_SONG_ABORT');
  const selectedTake = String.fromEnvironment('COMPOSER_SONG_TAKE');
  testWidgets('renders complete disposable song projects in JUCE', (
    tester,
  ) async {
    final manifest = File('$artifacts/native-render-projects.json');
    final cases = (jsonDecode(await manifest.readAsString()) as List)
        .cast<Map>()
        .where((trial) => selectedTake.isEmpty || trial['id'] == selectedTake)
        .toList();
    expect(cases.length, inInclusiveRange(1, 48));
    for (final trial in cases) {
      final id = trial['id'] as String;
      expect(id, matches(r'^[a-z0-9-]+$'));
      expect(
        await File('$artifacts/$id.wav').exists(),
        isFalse,
        reason: 'Use a fresh artifact directory for native renders.',
      );
      expect(await File('$artifacts/$id.native.json').exists(), isFalse);
    }
    final root = await Directory.systemTemp.createTemp(
      'composer-song-listening-',
    );
    ProjectManager.setRootDirectoryForTesting(root);
    AudioEditorEvaluationController? activeEditor;
    Future<void> closeEditor() async {
      final editor = activeEditor;
      if (editor == null) return;
      if (editor.isAttached) {
        await tester.pumpWidget(const SizedBox.shrink());
      }
      await tester.runAsync(
        () =>
            editor.waitForEditorShutdown().timeout(const Duration(seconds: 30)),
      );
      activeEditor = null;
    }

    try {
      for (final trial in cases) {
        final id = trial['id'] as String;
        final folder = trial['project'] as String;
        expect(folder, matches(r'^[a-z0-9-]+$'));
        final project = Directory('${root.path}/$id');
        await project.create();
        await for (final source in Directory(
          '$artifacts/$folder',
        ).list(recursive: true)) {
          final relative = source.path.substring('$artifacts/$folder/'.length);
          final target = '${project.path}/$relative';
          if (source is Directory) {
            await Directory(target).create(recursive: true);
          } else if (source is File) {
            await File(target).parent.create(recursive: true);
            await source.copy(target);
          }
        }
        final editor = activeEditor = AudioEditorEvaluationController();
        await tester.pumpWidget(
          buildIntegrationTestApp(
            home: AudioEditorScreen(
              key: ValueKey(id),
              mode: 'edit',
              projectDir: project,
              isProEntitled: true,
              evaluationController: editor,
            ),
          ),
        );
        final startup = Stopwatch()..start();
        while (!editor.isAttached ||
            editor.snapshot()['project_ready'] != true) {
          if (startup.elapsed > const Duration(seconds: 30)) {
            fail('Could not open $id.');
          }
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.runAsync(() async {
          final clips = (editor.snapshot()['clips'] as List).cast<Map>();
          expect(clips, hasLength(trial['clips'] as int));
          expect(
            clips.map((clip) => clip['instrument_id']).toSet(),
            (trial['instruments'] as List).toSet(),
            reason: id,
          );
          expect(
            clips.every((clip) => (clip['midi_notes'] as List).isNotEmpty),
            isTrue,
          );
          if (trial['clip_evidence'] case final List expected) {
            for (final source in expected.cast<Map>()) {
              final actual = clips.singleWhere(
                (clip) =>
                    clip['row_id'] == source['row_id'] &&
                    ((clip['start_ms'] as num) - (source['start_ms'] as num))
                            .abs() <
                        2,
              );
              final original = (source['notes'] as List).cast<Map>();
              final notes = (actual['midi_notes'] as List).cast<Map>()
                ..sort(_compareNotes);
              expect(notes, hasLength(original.length), reason: id);
              for (var i = 0; i < notes.length; i++) {
                expect(notes[i]['pitch'], original[i]['pitch'], reason: id);
                for (final field in [
                  'start_beat',
                  'length_beats',
                  'velocity',
                ]) {
                  expect(
                    notes[i][field],
                    closeTo(original[i][field] as num, 0.000001),
                    reason: '$id $field',
                  );
                }
              }
            }
          }
          final end = clips
              .map(
                (clip) =>
                    (clip['start_ms'] as num) + (clip['length_ms'] as num),
              )
              .reduce((a, b) => a > b ? a : b);
          expect(end, closeTo((trial['seconds'] as num) * 1000, 4), reason: id);
          if (captureStems) {
            final output = Directory('$artifacts/$id-evidence');
            final revision = editor.stateDigest;
            await expectLater(
              editor.captureComposerEvidence(output, cancelled: () => true),
              throwsA(
                isA<StateError>().having(
                  (e) => e.message,
                  'code',
                  'composer_render_cancelled',
                ),
              ),
            );
            expect(await output.exists(), isFalse);
            if (cancelDuringRender) {
              // Wait for JUCE to write PCM in its private staging directory.
              // A cancellation before the native renderer starts is covered above.
              var sawPcm = false;
              bool cancelAfterNativeStart() {
                if (sawPcm) return true;
                for (final entity in Directory(artifacts).listSync()) {
                  if (entity is! Directory ||
                      !entity.path
                          .split('/')
                          .last
                          .startsWith('.composer-pending-')) {
                    continue;
                  }
                  final wave = File('${entity.path}/master.wav');
                  if (wave.existsSync() && wave.lengthSync() > 4096) {
                    sawPcm = true;
                    return true;
                  }
                }
                return false;
              }

              await expectLater(
                editor.captureComposerEvidence(
                  output,
                  cancelled: cancelAfterNativeStart,
                ),
                throwsA(
                  isA<StateError>().having(
                    (error) => error.message,
                    'code',
                    'composer_render_cancelled',
                  ),
                ),
              );
              expect(sawPcm, isTrue);
              expect(await output.exists(), isFalse);
              expect(
                Directory(artifacts).listSync().where(
                  (entity) => entity.path
                      .split('/')
                      .last
                      .startsWith('.composer-pending-'),
                ),
                isEmpty,
              );
              expect(editor.stateDigest, revision);
            }
            await editor.captureComposerEvidence(
              output,
              cancelled: () => false,
            );
            expect(editor.stateDigest, revision);
            final report = jsonDecode(
              await File('${output.path}/manifest.json').readAsString(),
            ) as Map;
            expect(report['project_revision'], revision);
            expect(report['timeline_seconds'], closeTo(end / 1000, .004));
            final takes = (report['takes'] as List).cast<Map>();
            expect(
              takes.where((take) => take['kind'] == 'master'),
              hasLength(1),
            );
            expect(
              takes.where((take) => take['kind'] == 'track'),
              hasLength(clips.map((clip) => clip['row_id']).toSet().length),
            );
            expect(
              takes.where((take) => take['kind'] == 'group'),
              hasLength(trial['groups'] as int? ?? 0),
            );
            await expectLater(
              editor.captureComposerEvidence(output, cancelled: () => false),
              throwsA(
                isA<StateError>().having(
                  (e) => e.message,
                  'code',
                  'composer_render_output_already_exists',
                ),
              ),
            );
            debugPrint('Composer native evidence completed for $id');
            return;
          }
          final output = await JuceAudioEngine.exportMix(
            '$artifacts/$id.wav',
            sampleRate: 48000,
            wavBitDepth: 24,
            wavDithering: false,
          );
          expect(output, isNotEmpty);
          expect(await File(output).length(), greaterThan(48));
          await File('$artifacts/$id.native.json').writeAsString(
            jsonEncode({
              'revision': editor.stateDigest,
              'timeline_seconds': end / 1000,
              'clips': clips.length,
              'notes': clips.fold<int>(
                0,
                (count, clip) => count + (clip['midi_notes'] as List).length,
              ),
            }),
          );
        });
        await closeEditor();
      }
    } finally {
      try {
        await closeEditor();
      } finally {
        ProjectManager.setRootDirectoryForTesting(null);
        await root.delete(recursive: true);
      }
    }
  }, skip: artifacts.isEmpty || !Platform.isMacOS);
}

int _compareNotes(Map a, Map b) {
  for (final key in ['start_beat', 'pitch', 'length_beats', 'velocity']) {
    final order = (a[key] as num).compareTo(b[key] as num);
    if (order != 0) return order;
  }
  return 0;
}
