import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:juce_audio_engine/juce_audio_engine.dart';
import 'package:mixroom/config/llm_config.dart';
import 'package:mixroom/helpers/daw_onboarding_prefs.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/standard_midi_file.dart';
import 'package:mixroom/models/models.dart';
import 'package:mixroom/screens/audio_editor.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'ai_v3_eval_fixture.dart';
import 'test_harness.dart';

Uint8List _withStartingMix(
  Uint8List encoded,
  Map<int, (int channel, int volume, int pan)> mixByTrack,
) {
  final output = BytesBuilder(copy: false)..add(encoded.sublist(0, 14));
  final input = ByteData.sublistView(encoded);
  var offset = 14;
  for (var index = 0; offset < encoded.length; index++) {
    final length = input.getUint32(offset + 4);
    final end = offset + 8 + length;
    final mix = mixByTrack[index];
    if (mix == null) {
      output.add(encoded.sublist(offset, end));
    } else {
      final (channel, volume, pan) = mix;
      final updatedLength = ByteData(4)..setUint32(0, length + 8);
      output
        ..add(encoded.sublist(offset, offset + 4))
        ..add(updatedLength.buffer.asUint8List())
        ..add([
          0,
          0xb0 | (channel - 1),
          7,
          volume,
          0,
          0xb0 | (channel - 1),
          10,
          pan,
        ])
        ..add(encoded.sublist(offset + 8, end));
    }
    offset = end;
  }
  return output.takeBytes();
}

class _MidiTestPicker extends FilePicker {
  String? input;
  String? output;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    expect(allowedExtensions, midiFileExtensions);
    final path = input;
    if (path == null) return null;
    return FilePickerResult([
      PlatformFile(
        name: p.basename(path),
        path: path,
        size: await File(path).length(),
      ),
    ]);
  }

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    expect(allowedExtensions, midiFileExtensions);
    return output;
  }
}

Future<void> _waitFor(WidgetTester tester, bool Function() predicate) async {
  final deadline = DateTime.now().add(const Duration(seconds: 40));
  while (!predicate() && DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(predicate(), isTrue);
}

void main() {
  const submitReference = bool.fromEnvironment(
    'AI_AGENT_MIDI_REFERENCE_FULL_STACK',
  );
  const testReference = bool.fromEnvironment('AI_AGENT_MIDI_REFERENCE_QA');
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = testReference
      ? LiveTestWidgetsFlutterBindingFramePolicy.onlyPumps
      : LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  for (final fixtureName in [
    if (!submitReference) 'empty_one_row',
    if (!submitReference) 'mixed_small_selected_row',
    if (testReference) 'reference_import',
  ]) {
    final reference = fixtureName == 'reference_import';
    testWidgets(
      reference
          ? 'import as AI reference stages the selected MIDI and sends nothing'
          : 'local MIDI import, undo, reopen, and export with $fixtureName',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        await DawOnboardingPrefs.markSeen('integration-user');
        await DawOnboardingPrefs.markSeen(null);
        if (reference) {
          tester.view.physicalSize = const Size(1280, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });
        }
        final directory = await Directory.systemTemp.createTemp(
          'mixroom-midi-qa',
        );
        addTearDown(() => directory.delete(recursive: true));
        ProjectManager.setRootDirectoryForTesting(directory);
        addTearDown(() => ProjectManager.setRootDirectoryForTesting(null));
        final fixture = await createDevelopmentEvalFixture(
          reference ? 'empty_one_row' : fixtureName,
        );
        addTearDown(() => fixture.directory.delete(recursive: true));
        final sourceProject = await ProjectManager.readProjectJson(
          fixture.directory,
        );
        // This test drives nested project actions. Keep the independent pet
        // overlay out of the fixture so its anchor layout cannot race them.
        sourceProject['ui'] = {
          ...?sourceProject['ui'] as Map?,
          'aiCompanion': {'enabled': false},
        };
        await ProjectManager.writeProjectJson(fixture.directory, sourceProject);
        final previousPicker = FilePicker.platform;
        final picker = _MidiTestPicker();
        FilePicker.platform = picker;
        addTearDown(() => FilePicker.platform = previousPicker);

        final parts = [
          ('Piano', 1, 0, 60),
          ('Bass', 2, 34, 36),
          ('Drums', 10, 0, 38),
          ('Strings', 3, 48, 69),
          if (!reference) ...[
            ('Bell lead', 4, 9, 76),
            ('Plucked strings', 5, 45, 79),
          ],
        ];
        final input = File(p.join(directory.path, 'quartet.mid'));
        await input.writeAsBytes(
          _withStartingMix(
            await buildStandardMidiFile(
              [
                for (final (name, channel, program, pitch) in parts)
                  MidiExportTrack(
                    name: name,
                    defaultChannel: channel,
                    clips: [
                      MidiExportClip(
                        offsetBeat: 0,
                        trimStartBeat: 0,
                        trimEndBeat: 4,
                        notes: [
                          MidiNote(
                            id: name,
                            pitch: pitch,
                            startBeat: .125,
                            lengthBeats: .75,
                            velocity: 73 / 127,
                            midiChannel: channel,
                            midiProgram: program,
                            midiFilePpq: 480,
                          ),
                        ],
                      ),
                    ],
                  ),
              ],
              bpm: 121,
              numerator: 7,
              denominator: 8,
            ),
            reference ? const {} : const {5: (4, 105, 64), 6: (5, 68, 38)},
          ),
        );

        Future<AudioEditorEvaluationController> openProject() async {
          final controller = AudioEditorEvaluationController();
          await tester.pumpWidget(
            buildIntegrationTestApp(
              home: AudioEditorScreen(
                mode: 'edit',
                projectDir: fixture.directory,
                evaluationController: controller,
                isProEntitled: true,
              ),
            ),
          );
          await _waitFor(
            tester,
            () =>
                controller.isAttached &&
                controller.snapshot()['project_ready'] == true,
          );
          return controller;
        }

        final controller = await openProject();
        final baseline = controller.snapshot();
        final existing = baseline['clips'] as List;
        final add = find.bySemanticsLabel('Add');
        final import = find.byKey(
          const ValueKey<String>('editor_add_action_import_midi'),
        );
        Future<void> chooseImport() async {
          final semantics = tester.ensureSemantics();
          try {
            await _waitFor(
              tester,
              () => add.hitTestable().evaluate().isNotEmpty,
            );
            await tester.tap(add.hitTestable().first);
            await _waitFor(
              tester,
              () => import.hitTestable().evaluate().isNotEmpty,
            );
            await tester.tap(import);
          } finally {
            semantics.dispose();
          }
        }

        await chooseImport();
        await tester.pump(const Duration(milliseconds: 600));
        expect(controller.snapshot()['clips'], existing);
        expect(find.text('quartet.mid'), findsNothing);

        picker.input = input.path;
        await chooseImport();
        await _waitFor(
          tester,
          () => find.text('quartet.mid').evaluate().isNotEmpty,
        );
        if (reference) {
          expect(LlmConfig.aiAgentEnabled, isTrue);
          for (final name in ['Bass', 'Drums', 'Strings']) {
            final option = find.widgetWithText(CheckboxListTile, name);
            await tester.ensureVisible(option);
            await tester.tap(option);
            await tester.pump(const Duration(milliseconds: 200));
          }
          await tester.tap(find.text('Import as AI reference'));
          await _waitFor(
            tester,
            () => tester
                .widgetList<EditableText>(find.byType(EditableText))
                .any(
                  (field) => field.controller.text.startsWith(
                    'Use the attached imported MIDI',
                  ),
                ),
          );
          final selected = controller.snapshot();
          final imported = (selected['clips'] as List).cast<Map>().last;
          expect(selected['clips'], hasLength(existing.length + 1));
          expect(selected['selected_clip_ids'], [imported['clip_id']]);
          expect(imported['label'], 'Piano');
          expect((imported['midi_notes'] as List).single['pitch'], 60);
          expect(selected['undo_depth'], (baseline['undo_depth'] as int) + 1);
          expect(selected['waiting_for_ai_choice'], false);
          if (submitReference) {
            final prompt = tester
                .widgetList<EditableText>(find.byType(EditableText))
                .singleWhere(
                  (field) => field.controller.text.startsWith(
                    'Use the attached imported MIDI',
                  ),
                )
                .controller
                .text;
            await tester.runAsync(
              () => controller
                  .sendChatInput(prompt)
                  .timeout(const Duration(seconds: 75)),
            );
            final completed = controller.snapshot();
            final after = (completed['clips'] as List).cast<Map>();
            expect(
              after
                  .where((clip) => clip['clip_id'] == imported['clip_id'])
                  .single,
              imported,
            );
            final generated = after.singleWhere(
              (clip) => clip['row_id'] != imported['row_id'],
            );
            expect(generated['midi_notes'], isNotEmpty);
            expect(
              completed['undo_depth'],
              (selected['undo_depth'] as int) + 1,
            );
            await controller.undo();
            expect(controller.snapshot()['clips'], selected['clips']);
          }
          await controller.undo();
          expect(controller.snapshot()['clips'], existing);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(
            () => controller.waitForEditorShutdown().timeout(
              const Duration(seconds: 30),
            ),
          );
          return;
        }
        await tester.ensureVisible(find.byType(TextFormField).last);
        await tester.enterText(find.byType(TextFormField).last, '4');
        await tester.tap(find.text('Import').last);
        await _waitFor(
          tester,
          () =>
              (controller.snapshot()['clips'] as List).length ==
                  existing.length + parts.length &&
              controller.snapshot()['undo_depth'] ==
                  (baseline['undo_depth'] as int) + 1,
        );
        final imported = controller.snapshot();
        expect((imported['clips'] as List).take(existing.length), existing);
        final expectedOffset = 4 * 60000 / (baseline['tempo_bpm'] as num);
        final newClips = (imported['clips'] as List)
            .skip(existing.length)
            .cast<Map>()
            .toList();
        expect(
          newClips.map((clip) => clip['label']),
          parts.map((part) => part.$1),
        );
        for (var index = 0; index < newClips.length; index++) {
          final clip = newClips[index];
          expect(clip['start_ms'], closeTo(expectedOffset, 0.001));
          expect(clip['midi_notes'], [
            {
              'pitch': parts[index].$4,
              'start_beat': .125,
              'length_beats': .75,
              'velocity': 73 / 127,
            },
          ]);
        }
        expect(newClips[4]['instrument_id'], 'sfz.vsco.glockenspiel');
        expect(newClips[5]['instrument_id'], 'sfz.vsco.violin_ens_pizz');

        await controller.transportControl('play');
        final start = await JuceAudioEngine.getCurrentPosition(0);
        await tester.pump(const Duration(milliseconds: 350));
        expect(await JuceAudioEngine.getCurrentPosition(0), greaterThan(start));
        await controller.transportControl('pause');
        await controller.undo();
        expect(controller.snapshot()['clips'], existing);
        await controller.redo();
        expect(controller.snapshot()['clips'], imported['clips']);

        await tester.pump(const Duration(seconds: 2));
        final saved = await ProjectManager.readProjectJson(fixture.directory);
        expect(saved.toString(), contains('midiChannel: 10'));
        final rowStates = (saved['rowStates'] as List).cast<Map>();
        final bells = rowStates.singleWhere(
          (row) => row['rowId'] == newClips[4]['row_id'],
        );
        final plucks = rowStates.singleWhere(
          (row) => row['rowId'] == newClips[5]['row_id'],
        );
        expect(bells['gain'], closeTo(1.890, .002));
        expect(bells['pan'], .5);
        expect(plucks['gain'], closeTo(1.638, .002));
        expect(plucks['pan'], .296875);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() => controller.waitForEditorShutdown());
        final reopened = await openProject();
        expect(
          (reopened.snapshot()['clips'] as List).length,
          existing.length + parts.length,
        );

        final settings = find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.identifier == 'daw.project_settings',
        );
        await _waitFor(
          tester,
          () => settings.hitTestable().evaluate().isNotEmpty,
        );
        await tester.tap(settings.hitTestable().first);
        final export = find.byKey(const ValueKey('editor_export_midi'));
        await _waitFor(
          tester,
          () => export.hitTestable().evaluate().isNotEmpty,
        );
        await tester.tap(export);
        final projectScope = find.widgetWithText(TextButton, 'Project');
        await _waitFor(
          tester,
          () => projectScope.hitTestable().evaluate().isNotEmpty,
        );
        final output = File(p.join(directory.path, 'project.mid'));
        picker.output = output.path;
        final beforeExport = reopened.snapshot();
        await tester.tap(projectScope.hitTestable().last);
        await _waitFor(
          tester,
          () => output.existsSync() && output.lengthSync() > 14,
        );
        final exported = await readStandardMidiFile(output.path);
        expect(
          exported.parts.map((part) => part.name),
          containsAll(parts.map((part) => part.$1)),
        );
        for (final (name, channel, program, pitch) in parts) {
          final note = exported.parts
              .singleWhere((part) => part.name == name)
              .notes
              .single;
          expect(note.pitch, pitch);
          expect(note.startBeat, closeTo(4.125, 0.0001));
          expect(note.lengthBeats, closeTo(.75, 0.0001));
          expect(note.velocity, 73 / 127);
          expect(note.midiChannel, channel);
          expect(note.midiProgram, program);
        }
        expect(reopened.snapshot()['clips'], beforeExport['clips']);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() => reopened.waitForEditorShutdown());
      },
      skip: !Platform.isMacOS,
    );
  }
}
