import 'package:crypto/crypto.dart';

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
import 'package:mixroom/helpers/midi_performance_import.dart';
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

Uint8List _withTimedSetup(Uint8List source) {
  final length = ByteData.sublistView(source).getUint32(18);
  final endOfConductor = 22 + length;
  expect(source.sublist(endOfConductor - 4, endOfConductor), [
    0,
    0xff,
    0x2f,
    0,
  ]);
  const setup = [
    0, 0xb3, 64, 127, // Sustain on channel 4, in a different source track.
    0x92, 0x60, 0xff, 0x51, 3, 0x0f, 0x42, 0x40, // Tempo changes at tick 2400.
    0, 0xe3, 0, 80, // Bend at the same tick.
    0x8c, 0x40, 0xb3, 64, 0, // Sustain released at tick 4000.
  ];
  final newLength = ByteData(4)..setUint32(0, length + setup.length);
  return (BytesBuilder(copy: false)
        ..add(source.sublist(0, 18))
        ..add(newLength.buffer.asUint8List())
        ..add(source.sublist(22, endOfConductor - 4))
        ..add(setup)
        ..add(source.sublist(endOfConductor - 4)))
      .takeBytes();
}

bool _wavHasSignal(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  var offset = 12;
  while (offset + 8 <= bytes.length) {
    final size = data.getUint32(offset + 4, Endian.little);
    final start = offset + 8;
    final end = start + size;
    if (end > bytes.length) return false;
    if (data.getUint32(offset) == 0x64617461) {
      // data
      return bytes.getRange(start, end).any((sample) => sample != 0);
    }
    offset = end + (size.isOdd ? 1 : 0);
  }
  return false;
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
    if (!listEquals(allowedExtensions, midiFileExtensions)) {
      throw StateError('The import picker must use the MIDI extensions.');
    }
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
    if (!listEquals(allowedExtensions, midiFileExtensions)) {
      throw StateError('The export picker must use the MIDI extensions.');
    }
    return output;
  }
}

Future<void> _waitFor(
  WidgetTester tester,
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 40),
}) async {
  final deadline = DateTime.now().add(timeout);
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
  const testTimeline = bool.fromEnvironment('MIXROOM_TEST_GM_TIMELINE');
  const testRealtime = bool.fromEnvironment('MIXROOM_TEST_GM_REALTIME');
  const directEditor = bool.fromEnvironment('MIXROOM_TEST_GM_DIRECT_EDITOR');
  const bankSwitchDirectory = String.fromEnvironment(
    'MIXROOM_TEST_GM_BANK_SWITCH',
  );
  const expectFallback = bool.fromEnvironment(
    'MIXROOM_TEST_GM_EXPECT_FALLBACK',
  );
  const privateMidi = String.fromEnvironment('MIXROOM_TEST_GM_PRIVATE_MIDI');
  const privateWav = String.fromEnvironment('MIXROOM_TEST_GM_PRIVATE_WAV');
  const testPerformance = bool.fromEnvironment(
    'MIXROOM_TEST_MIDI_PERFORMANCE_SAVE',
  );
  const preparationTimeout = Duration(minutes: 3);
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = testReference || testRealtime
      ? LiveTestWidgetsFlutterBindingFramePolicy.onlyPumps
      : LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  for (final fixtureName in [
    if (!submitReference) 'empty_one_row',
    if (!submitReference) 'mixed_small_selected_row',
    if (testReference) 'reference_import',
    if (testPerformance) 'performance_source_clock',
    if (testTimeline && testPerformance && privateMidi.isNotEmpty)
      'private_general_midi',
  ]) {
    final reference = fixtureName == 'reference_import';
    final sourceClock = fixtureName == 'performance_source_clock';
    final privateSource = fixtureName == 'private_general_midi';
    Future<void> keepPrivateWav(File wav) async {
      if (privateSource && privateWav.isNotEmpty) {
        expect(await File(privateWav).exists(), isFalse);
        await wav.copy(privateWav);
      }
    }

    final selectGeneralMidi =
        testPerformance &&
        (sourceClock ||
            privateSource ||
            fixtureName == 'mixed_small_selected_row');
    testWidgets(
      reference
          ? 'import as AI reference stages the selected MIDI and sends nothing'
          : 'local MIDI import, undo, reopen, and export with $fixtureName',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        await DawOnboardingPrefs.markSeen('integration-user');
        await DawOnboardingPrefs.markSeen(null);
        if (reference || testRealtime) {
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
          reference || sourceClock || privateSource
              ? 'empty_one_row'
              : fixtureName,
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
        final fixtureMidi = _withStartingMix(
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
        );
        if (privateSource) {
          await File(privateMidi).copy(input.path);
        } else {
          await input.writeAsBytes(
            sourceClock ? _withTimedSetup(fixtureMidi) : fixtureMidi,
          );
        }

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
          bool ready() =>
              controller.isAttached &&
              controller.snapshot()['project_ready'] == true;
          if (directEditor) {
            await tester.runAsync(() async {
              final deadline = DateTime.now().add(preparationTimeout);
              while (!ready() && DateTime.now().isBefore(deadline)) {
                await Future<void>.delayed(const Duration(milliseconds: 80));
              }
              expect(ready(), isTrue);
            });
          } else {
            await _waitFor(
              tester,
              () =>
                  controller.isAttached &&
                  controller.snapshot()['project_ready'] == true,
              timeout: testTimeline
                  ? preparationTimeout
                  : const Duration(seconds: 40),
            );
          }
          return controller;
        }

        final controller = await openProject();
        if (directEditor) {
          final evidence = await tester.runAsync(() async {
            final parsed = await readStandardMidiFile(input.path);
            expect(controller.snapshot()['clips'], isEmpty);
            final importing = Stopwatch()..start();
            await controller
                .midiFixture('import_midi_for_verification', path: input.path)
                .timeout(preparationTimeout);
            final imported = controller.snapshot();
            final prepared = (imported['realtime_midi_clips'] as Map)
                .cast<String, int>();
            expect(
              prepared,
              hasLength(expectFallback ? 0 : parsed.parts.length),
            );
            final clips = (imported['clips'] as List).cast<Map>();
            expect(clips, hasLength(parsed.parts.length));
            final notes = clips
                .expand((clip) => clip['midi_notes'] as List)
                .length;
            expect(notes, parsed.parts.expand((part) => part.notes).length);
            if (privateSource) {
              expect(clips, hasLength(7));
              expect(notes, 2407);
            }
            debugPrint(
              'General MIDI editor imported ${clips.length} clips and $notes notes in ${importing.elapsedMilliseconds} ms.',
            );

            final clipId = clips.first['clip_id'] as String;
            final sourcePitch =
                (clips.first['midi_notes'] as List).first['pitch'] as int;
            final editedPitch = sourcePitch == 127 ? 126 : sourcePitch + 1;
            if (!privateSource) {
              await controller.midiFixture('change_midi_fixture_tempo');
              expect(controller.snapshot()['tempo_bpm'], 90);
              await controller.undo();
              expect(controller.snapshot()['tempo_bpm'], imported['tempo_bpm']);

              await controller.repitchMidiNote(clipId, editedPitch);
              if (!expectFallback) {
                expect(
                  (await controller.midiFixture(
                    'audition_general_midi',
                  ))?['played'],
                  isTrue,
                );
              }
              final output = File(
                p.join(fixture.directory.path, 'editor-edited.mid'),
              );
              await controller.midiFixture(
                'write_midi_for_verification',
                path: output.path,
              );
              final exported = await readStandardMidiFile(
                output.path,
                includePerformance: true,
              );
              expect(exported.parts, hasLength(parsed.parts.length));
              expect(exported.parts.first.notes.first.pitch, editedPitch);
              await controller.undo();
              expect(
                (controller.snapshot()['clips'] as List)
                    .first['midi_notes']
                    .first['pitch'],
                sourcePitch,
              );
              await controller.redo();
              if (!expectFallback) {
                Future<Digest> mixerRender(String name) async {
                  final output = File(
                    p.join(directory.path, 'editor-mixer-$name.wav'),
                  );
                  expect(
                    await JuceAudioEngine.exportMix(
                      output.path,
                      sampleRate: 48000,
                      wavBitDepth: 24,
                      wavDithering: false,
                      clipSnapshotJson: controller.audioExportClipSnapshot(),
                    ),
                    output.path,
                  );
                  final bytes = await output.readAsBytes();
                  expect(_wavHasSignal(bytes), isTrue);
                  return sha256.convert(bytes);
                }

                final neutral = await mixerRender('neutral');
                final mixed = await controller.midiFixture(
                  'verify_midi_row_gain_and_pan',
                );
                expect(mixed?['gain'], 1.25);
                expect(mixed?['pan'], .2);
                expect(await mixerRender('gain-pan'), isNot(neutral));
                await controller.undo();
                await controller.undo();
                final muted = await controller.midiFixture(
                  'verify_midi_row_mute',
                );
                expect(muted?['muted'], isTrue);
                final withoutRow = await mixerRender('muted');
                expect(withoutRow, isNot(neutral));
                await controller.undo();
                final soloed = await controller.midiFixture(
                  'verify_midi_row_solo',
                );
                expect(soloed?['soloed'], isTrue);
                expect(await mixerRender('solo'), isNot(withoutRow));
                await controller.undo();
                expect(await mixerRender('restored'), neutral);

                final edit = await controller.midiFixture(
                  'edit_midi_arrangement_for_verification',
                );
                expect(edit?['startMs'], 200);
                expect(edit?['trimStartUs'], 25125);
                expect(edit?['duplicated'], isTrue);
                final transformed = controller.snapshot();
                expect(
                  transformed['realtime_midi_clips'],
                  hasLength(clips.length + 2),
                );
                await controller.midiFixture('save');
                final edited = await ProjectManager.readProjectJson(
                  fixture.directory,
                );
                final aliases = (edited['tracks'] as List).cast<Map>().where(
                  (clip) => clip['midiPerformanceSourceClipId'] == clipId,
                );
                expect(aliases, hasLength(2));
                for (var i = 0; i < 4; i++) {
                  await controller.undo();
                }
                expect(controller.snapshot()['clips'], hasLength(clips.length));
                debugPrint(
                  'General MIDI editor verified tempo, move, fractional trim, split, duplicate and undo.',
                );

                final stems = <Digest>{};
                final stemLengths = <int>{};
                final stemDirectory = await directory.createTemp(
                  'editor-stems-',
                );
                try {
                  final rendered = await controller.midiFixture(
                    'write_mac_wav_stems_for_verification',
                    path: stemDirectory.path,
                  );
                  final paths = (rendered?['files'] as List).cast<String>();
                  expect(paths, hasLength(prepared.length));
                  for (final stemPath in paths) {
                    final samples = await File(stemPath).readAsBytes();
                    expect(_wavHasSignal(samples), isTrue);
                    stems.add(sha256.convert(samples));
                    stemLengths.add(samples.length);
                  }
                } finally {
                  await stemDirectory.delete(recursive: true);
                }
                expect(stems, hasLength(prepared.length));
                expect(stemLengths, hasLength(1));

                await JuceAudioEngine.setMasterMeterEnabled(true);
                try {
                  await controller.transportControl('play');
                  await JuceAudioEngine.setLoopRegion(
                    enabled: true,
                    startSeconds: .1,
                    endSeconds: .35,
                  );
                  await JuceAudioEngine.seekTransport(.15);
                  var heardSignal = false;
                  for (var i = 0; i < 20; i++) {
                    await Future<void>.delayed(
                      const Duration(milliseconds: 25),
                    );
                    final meter = await JuceAudioEngine.getMasterMeterValues();
                    heardSignal =
                        heardSignal || meter.take(2).any((peak) => peak > .001);
                  }
                  expect(heardSignal, isTrue);
                  expect(
                    await JuceAudioEngine.getCurrentPosition(0),
                    inInclusiveRange(.07, .38),
                  );
                } finally {
                  await controller.transportControl('pause');
                  await JuceAudioEngine.setLoopRegion(
                    enabled: false,
                    startSeconds: 0,
                    endSeconds: 0,
                  );
                  await JuceAudioEngine.setMasterMeterEnabled(false);
                }
              }
            }
            await controller.midiFixture('save');
            final saved = await ProjectManager.readProjectJson(
              fixture.directory,
            );
            expect(saved[MidiPerformanceImport.projectKey], hasLength(1));

            final wav = File(p.join(directory.path, 'editor-performance.wav'));
            expect(
              await JuceAudioEngine.exportMix(
                wav.path,
                sampleRate: 48000,
                wavBitDepth: 24,
                wavDithering: false,
                clipSnapshotJson: controller.audioExportClipSnapshot(),
              ).timeout(const Duration(seconds: 90)),
              wav.path,
            );
            final output = await wav.readAsBytes();
            expect(_wavHasSignal(output), isTrue);
            await keepPrivateWav(wav);
            debugPrint(
              'General MIDI editor exported its mix and saved the archive.',
            );
            return sha256.convert(output);
          });
          expect(evidence, isNotNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(
            () => controller.waitForEditorShutdown().timeout(
              const Duration(seconds: 25),
            ),
          );
          final reopening = Stopwatch()..start();
          final reopened = await openProject();
          await tester.runAsync(() async {
            final after = reopened.snapshot();
            expect(after['clips'], isNotEmpty);
            expect(
              after['realtime_midi_clips'],
              hasLength(expectFallback ? 0 : (after['clips'] as List).length),
            );
            final output = File(p.join(directory.path, 'editor-reopened.wav'));
            expect(
              await JuceAudioEngine.exportMix(
                output.path,
                sampleRate: 48000,
                wavBitDepth: 24,
                wavDithering: false,
                clipSnapshotJson: reopened.audioExportClipSnapshot(),
              ).timeout(const Duration(seconds: 90)),
              output.path,
            );
            expect(sha256.convert(await output.readAsBytes()), evidence);
            debugPrint(
              'General MIDI editor reopened and reproduced its saved mix after ${reopening.elapsedMilliseconds} ms.',
            );
          });
          final reopenedSnapshot = reopened.snapshot();
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(
            () => reopened.waitForEditorShutdown().timeout(
              const Duration(seconds: 25),
            ),
          );
          if (bankSwitchDirectory.isNotEmpty) {
            expect(expectFallback, isFalse);
            final bank = Link(p.join(bankSwitchDirectory, 'reference.sf3'));
            expect(
              const String.fromEnvironment('MIXROOM_DEV_GM_BANK'),
              bank.path,
            );
            expect(
              await File(p.join(bankSwitchDirectory, '.mixroom-midi-test'))
                  .exists(),
              isTrue,
            );
            expect(await bank.exists(), isTrue);
            final savedBefore = await ProjectManager.readProjectJson(
              fixture.directory,
            );
            final offline = await bank.rename('${bank.path}.offline');
            try {
              final fallback = await openProject();
              expect(fallback.snapshot()['realtime_midi_clips'], isEmpty);
              expect(fallback.snapshot()['clips'], reopenedSnapshot['clips']);
              await tester.runAsync(() async {
                final wav = File(
                  p.join(directory.path, 'editor-missing-bank.wav'),
                );
                expect(
                  await JuceAudioEngine.exportMix(
                    wav.path,
                    sampleRate: 48000,
                    wavBitDepth: 24,
                    wavDithering: false,
                    clipSnapshotJson: fallback.audioExportClipSnapshot(),
                  ),
                  wav.path,
                );
                final bytes = await wav.readAsBytes();
                expect(_wavHasSignal(bytes), isTrue);
                expect(sha256.convert(bytes), isNot(evidence));
                await fallback.midiFixture('save');
                final preserved = await ProjectManager.readProjectJson(
                  fixture.directory,
                );
                expect(
                  preserved[MidiPerformanceImport.projectKey],
                  savedBefore[MidiPerformanceImport.projectKey],
                );
              });
              await tester.pumpWidget(const SizedBox.shrink());
              await tester.runAsync(
                () => fallback.waitForEditorShutdown().timeout(
                  const Duration(seconds: 25),
                ),
              );
            } finally {
              await offline.rename(bank.path);
            }
            final restored = await openProject();
            expect(
              restored.snapshot()['realtime_midi_clips'],
              hasLength((restored.snapshot()['clips'] as List).length),
            );
            await tester.runAsync(() async {
              final wav = File(
                p.join(directory.path, 'editor-restored-bank.wav'),
              );
              expect(
                await JuceAudioEngine.exportMix(
                  wav.path,
                  sampleRate: 48000,
                  wavBitDepth: 24,
                  wavDithering: false,
                  clipSnapshotJson: restored.audioExportClipSnapshot(),
                ),
                wav.path,
              );
              expect(sha256.convert(await wav.readAsBytes()), evidence);
            });
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.runAsync(
              () => restored.waitForEditorShutdown().timeout(
                const Duration(seconds: 25),
              ),
            );
            debugPrint(
              'General MIDI editor preserved the archive during fallback and restored the same mix.',
            );
          }
          return;
        }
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
        if (sourceClock || privateSource) {
          final timing = find.text('Keep file note timing');
          await tester.ensureVisible(timing);
          await tester.tap(timing);
          await tester.pump();
        }
        if (testPerformance) {
          final generalMidi = find.widgetWithText(
            CheckboxListTile,
            'Use General MIDI instruments',
          );
          await tester.ensureVisible(generalMidi);
          expect(tester.widget<CheckboxListTile>(generalMidi).value, isFalse);
          if (selectGeneralMidi) {
            await tester.tap(generalMidi);
            await tester.pump();
            expect(tester.widget<CheckboxListTile>(generalMidi).value, isTrue);
          }
        }
        if (privateSource) {
          final source = await readStandardMidiFile(input.path);
          expect(source.parts, hasLength(7));
          final sourceNoteCount = source.parts.fold(
            0,
            (count, part) => count + part.notes.length,
          );
          expect(sourceNoteCount, 2407);
          await tester.tap(find.text('Import').last);
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(preparationTimeout);
            while (DateTime.now().isBefore(deadline)) {
              final state = controller.snapshot();
              if (state['midi_file_import_running'] == false &&
                  (state['clips'] as List).length == 7) {
                return;
              }
              await Future<void>.delayed(const Duration(milliseconds: 150));
            }
            fail('The private file import did not finish.');
          });
          final ready = controller.snapshot();
          expect(ready['undo_depth'], (baseline['undo_depth'] as int) + 1);
          final prepared = ready['prepared_midi_clips'] as Map;
          expect(prepared, hasLength(7));
          if (testRealtime) expect(ready['realtime_midi_clips'], prepared);
          final clips = (controller.snapshot()['clips'] as List).cast<Map>();
          expect(
            clips.fold<int>(
              0,
              (count, clip) => count + (clip['midi_notes'] as List).length,
            ),
            sourceNoteCount,
          );
          final wav = File(p.join(directory.path, 'private-timeline.wav'));
          debugPrint('The private file has seven prepared MIDI clips.');
          final rendered = await tester.runAsync(
            () => JuceAudioEngine.exportMix(
              wav.path,
              sampleRate: 48000,
              wavBitDepth: 24,
              wavDithering: false,
              clipSnapshotJson: controller.audioExportClipSnapshot(),
              audibleClipIds: prepared.values.cast<int>().toList(),
            ).timeout(const Duration(seconds: 90)),
          );
          expect(rendered, wav.path);
          expect(await wav.length(), greaterThan(24 * 1024 * 1024));
          await keepPrivateWav(wav);
          debugPrint('Exported the full private timeline to a WAV.');
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(() => controller.waitForEditorShutdown());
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
          timeout: testTimeline
              ? preparationTimeout
              : const Duration(seconds: 40),
        );
        final imported = controller.snapshot();
        expect((imported['clips'] as List).take(existing.length), existing);
        final bpm = baseline['tempo_bpm'] as num;
        final expectedOffset = 4 * 60000 / bpm;
        final source = selectGeneralMidi
            ? await readStandardMidiFile(input.path, includePerformance: true)
            : null;
        final performance = source?.performance;
        if (sourceClock) {
          expect(performance!.ppq, 9600);
          expect(performance.tempos.last, (
            tick: 2400,
            microsecondsPerQuarter: 1000000,
          ));
          expect(
            performance.events
                .where((event) => event.status == 0xe3)
                .map(
                  (event) =>
                      (event.tick, event.track, event.data1, event.data2),
                ),
            [(2400, 0, 0, 80)],
          );
        }
        final expectedStartBeat = sourceClock
            ? performance!.secondsAtTick(1200) * bpm / 60
            : .125;
        final expectedLengthBeats = sourceClock
            ? performance!.secondsAtTick(8400) * bpm / 60 - expectedStartBeat
            : .75;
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
              'start_beat': sourceClock
                  ? closeTo(expectedStartBeat, 1e-8)
                  : .125,
              'length_beats': sourceClock
                  ? closeTo(expectedLengthBeats, 1e-8)
                  : .75,
              'velocity': 73 / 127,
            },
          ]);
        }
        expect(newClips[4]['instrument_id'], 'sfz.vsco.glockenspiel');
        expect(newClips[5]['instrument_id'], 'sfz.vsco.violin_ens_pizz');

        if (!testTimeline || !sourceClock || expectFallback) {
          await controller.transportControl('play');
          final start = await JuceAudioEngine.getCurrentPosition(0);
          await tester.pump(const Duration(milliseconds: 350));
          expect(
            await JuceAudioEngine.getCurrentPosition(0),
            greaterThan(start),
          );
          await controller.transportControl('pause');
        }
        Future<Map<String, dynamic>> waitForSave(
          bool Function(Map<String, dynamic>) matches,
        ) async {
          final deadline = DateTime.now().add(const Duration(seconds: 30));
          while (true) {
            await tester.pump(const Duration(milliseconds: 100));
            final saved = await ProjectManager.readProjectJson(
              fixture.directory,
            );
            if (matches(saved)) return saved;
            if (DateTime.now().isAfter(deadline)) {
              fail('The expected editor snapshot was not saved.');
            }
          }
        }

        if (testTimeline && expectFallback && selectGeneralMidi) {
          expect(imported['prepared_midi_clips'], isEmpty);
          await waitForSave(
            (state) => state[MidiPerformanceImport.projectKey] is List,
          );
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(
            () => controller.waitForEditorShutdown().timeout(
              const Duration(seconds: 20),
            ),
          );
          final restored = await openProject();
          expect(restored.snapshot()['prepared_midi_clips'], isEmpty);
          expect(restored.snapshot()['clips'], imported['clips']);
          final wav = File(p.join(directory.path, 'fallback.wav'));
          final result = await tester.runAsync(
            () => JuceAudioEngine.exportMix(
              wav.path,
              sampleRate: 48000,
              wavDithering: false,
              clipSnapshotJson: restored.audioExportClipSnapshot(),
            ).timeout(const Duration(seconds: 30)),
          );
          expect(result, wav.path);
          expect(_wavHasSignal(await wav.readAsBytes()), isTrue);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(
            () => restored.waitForEditorShutdown().timeout(
              const Duration(seconds: 20),
            ),
          );
          return;
        }
        if (testTimeline && sourceClock) {
          final clipId = newClips[4]['clip_id'] as String;
          final prepared = controller.snapshot()['prepared_midi_clips'] as Map;
          expect(prepared, hasLength(parts.length));
          if (testRealtime) {
            expect(controller.snapshot()['realtime_midi_clips'], prepared);
          }
          Future<Digest> exportAudio(
            AudioEditorEvaluationController editor,
            String name,
          ) async {
            final clipIds = editor.snapshot()['prepared_midi_clips'] as Map;
            final engineId = clipIds[clipId] as int;
            final wav = File(p.join(directory.path, '$name.wav'));
            final rendered = await JuceAudioEngine.exportMix(
              wav.path,
              sampleRate: 48000,
              wavBitDepth: 24,
              wavDithering: false,
              clipSnapshotJson: editor.audioExportClipSnapshot(),
              audibleClipIds: [engineId],
            );
            expect(rendered, wav.path);
            final bytes = await wav.readAsBytes();
            expect(bytes.length, greaterThan(48000));
            expect(_wavHasSignal(bytes), isTrue);
            return sha256.convert(bytes);
          }

          debugPrint('General MIDI test entered playback and export.');
          final loopStart = expectedOffset / 1000 + .18;
          final loopEnd = loopStart + .22;
          await JuceAudioEngine.setMasterMeterEnabled(true);
          try {
            await controller.transportControl('play');
            await JuceAudioEngine.setLoopRegion(
              enabled: true,
              startSeconds: loopStart,
              endSeconds: loopEnd,
            );
            await JuceAudioEngine.seekTransport(loopStart + .01);
            var heardSignal = false;
            for (var observation = 0; observation < 20; observation++) {
              await tester.pump(const Duration(milliseconds: 50));
              final meter = await JuceAudioEngine.getMasterMeterValues();
              heardSignal =
                  meter.take(2).any((peak) => peak > .001) || heardSignal;
            }
            expect(
              await JuceAudioEngine.getCurrentPosition(0),
              inInclusiveRange(loopStart - .03, loopEnd + .03),
            );
            expect(
              heardSignal,
              isTrue,
              reason: 'The loop must reach the master meter',
            );
          } finally {
            await controller.transportControl('pause');
            await JuceAudioEngine.setLoopRegion(
              enabled: false,
              startSeconds: 0,
              endSeconds: 0,
            );
            await JuceAudioEngine.setMasterMeterEnabled(false);
          }

          final originalAudio = await exportAudio(
            controller,
            'reference-audio',
          );

          final engineId = prepared[clipId] as int;
          final durationBefore = await JuceAudioEngine.getTrackDuration(
            engineId,
          );
          await controller.midiFixture('change_midi_fixture_tempo');
          final afterTempo = controller.snapshot();
          expect(afterTempo['tempo_bpm'], 90);
          final afterClip = (afterTempo['clips'] as List)
              .cast<Map>()
              .singleWhere((clip) => clip['clip_id'] == clipId);
          expect(afterClip['length_ms'], newClips[4]['length_ms']);
          expect(afterClip['start_ms'], closeTo(4 * 60000 / 90, .001));
          expect(
            await JuceAudioEngine.getTrackDuration(engineId),
            closeTo(durationBefore, .001),
          );
          await controller.undo();
          expect(controller.snapshot()['tempo_bpm'], bpm);
          expect(controller.snapshot()['clips'], imported['clips']);

          await controller.repitchMidiNote(clipId, 88);
          expect(controller.snapshot()['prepared_midi_clips'], prepared);
          if (testRealtime) {
            expect(controller.snapshot()['realtime_midi_clips'], prepared);
            final audition = await controller.midiFixture(
              'audition_general_midi',
            );
            expect(audition?['played'], isTrue);
          }
          final modifiedAudio = await exportAudio(
            controller,
            'repitched-audio',
          );
          expect(modifiedAudio, isNot(originalAudio));

          if (testRealtime) {
            expect(
              controller.snapshot()['selected_clip_ids'],
              contains(clipId),
            );
            await controller.midiFixture('export_general_midi');
          } else {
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
            await tester.tap(export.hitTestable().first);
          }
          final sourceControls = find.widgetWithText(
            TextButton,
            'Source controls',
          );
          await _waitFor(tester, () => sourceControls.evaluate().isNotEmpty);
          await tester.ensureVisible(sourceControls);
          final midi = File(p.join(directory.path, 'edited-performance.mid'));
          picker.output = midi.path;
          await tester.tap(sourceControls.hitTestable().last);
          final exportErrors = find.textContaining(
            RegExp(
              'Could not save the MIDI file|cannot be reproduced|'
              'unsupported for edited performance|overlap|selection exceeds|'
              'MIDI export has too many|MIDI performance is unavailable',
            ),
          );
          await _waitFor(tester, () {
            for (final message in tester.widgetList<Text>(exportErrors)) {
              fail('The clip export reported: ${message.data}');
            }
            return midi.existsSync() && midi.lengthSync() > 14;
          });
          final exported = await readStandardMidiFile(
            midi.path,
            includePerformance: true,
          );
          expect(exported.parts.single.notes.single.pitch, 88);
          final events = exported.performance!.events;
          expect(
            events.map((event) => (event.status, event.data1, event.data2)),
            containsAllInOrder([
              (0xb3, 64, 127),
              (0xb3, 7, 105),
              (0xe3, 0, 80),
              (0xb3, 64, 0),
            ]),
          );
          final bend = events.singleWhere((event) => event.status == 0xe3);
          expect(
            exported.performance!.secondsAtTick(bend.tick),
            closeTo(performance!.secondsAtTick(2400), 1 / 48000),
          );

          if (testRealtime) {
            final allParts = File(
              p.join(directory.path, 'all-performance.mid'),
            );
            picker.output = allParts.path;
            await controller.midiFixture('export_general_midi');
            final all = find.widgetWithText(
              TextButton,
              'Project with source controls',
            );
            await _waitFor(tester, () => all.evaluate().isNotEmpty);
            await tester.ensureVisible(all);
            await tester.tap(all);
            await _waitFor(
              tester,
              () => allParts.existsSync() && allParts.lengthSync() > 14,
            );
            final arrangement = await readStandardMidiFile(
              allParts.path,
              includePerformance: true,
            );
            expect(arrangement.parts, hasLength(parts.length));
            expect(
              arrangement.parts
                  .expand((part) => part.notes)
                  .map((note) => note.pitch),
              unorderedEquals([60, 36, 38, 69, 88, 79]),
            );

            final stems = <Digest>{};
            for (final id in prepared.values.cast<int>()) {
              final output = File(p.join(directory.path, 'stem-$id.wav'));
              final path = await JuceAudioEngine.exportMix(
                output.path,
                sampleRate: 48000,
                wavBitDepth: 24,
                wavDithering: false,
                clipSnapshotJson: controller.audioExportClipSnapshot(),
                audibleClipIds: [id],
              );
              expect(path, output.path);
              final bytes = await output.readAsBytes();
              expect(_wavHasSignal(bytes), isTrue);
              stems.add(sha256.convert(bytes));
            }
            expect(stems, hasLength(parts.length));
          }

          await controller.undo();
          expect(await exportAudio(controller, 'undo-audio'), originalAudio);
          await controller.redo();
          expect(await exportAudio(controller, 'redo-audio'), modifiedAudio);
          await waitForSave(
            (state) => (state['tracks'] as List).cast<Map>().any(
              (track) =>
                  track['clipId'] == clipId &&
                  (track['midiNotes'] as List).cast<Map>().single['pitch'] ==
                      88,
            ),
          );
          debugPrint('General MIDI test saved its edited project. Reopening.');
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(
            () => controller.waitForEditorShutdown().timeout(
              const Duration(seconds: 20),
            ),
          );
          final restored = await openProject();
          expect(await exportAudio(restored, 'reopened-audio'), modifiedAudio);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(
            () => restored.waitForEditorShutdown().timeout(
              const Duration(seconds: 20),
            ),
          );
          return;
        }

        final initialSave = selectGeneralMidi
            ? await waitForSave(
                (state) => state[MidiPerformanceImport.projectKey] is List,
              )
            : null;
        await controller.undo();
        expect(controller.snapshot()['clips'], existing);
        if (selectGeneralMidi) {
          await waitForSave(
            (state) => !state.containsKey(MidiPerformanceImport.projectKey),
          );
        }
        await controller.redo();
        expect(controller.snapshot()['clips'], imported['clips']);

        final saved = await waitForSave(
          (state) =>
              (state['tracks'] as List).length ==
              existing.length + parts.length,
        );
        final archived = saved[MidiPerformanceImport.projectKey];
        if (selectGeneralMidi) {
          expect(archived, initialSave![MidiPerformanceImport.projectKey]);
          final stored = MidiPerformanceImport.tryRead(
            (archived as List).single,
          )!;
          expect(stored.performance.toJson(), source!.performance!.toJson());
          expect(
            stored.bankSha256,
            '5b85b6c2c61d10b2b91cddd41efcce7b25cd31c8271d511c73afafbef20b6fa3',
          );
          expect(stored.keepFileTiming, sourceClock);
          expect(stored.projectionBpm, bpm);
          expect(
            stored.clips.map((binding) => binding.channel),
            parts.map((part) => part.$2),
          );
          final tracks = (saved['tracks'] as List).cast<Map>();
          for (final binding in stored.clips) {
            final track = tracks.singleWhere(
              (track) => track['clipId'] == binding.clipId,
            );
            expect(
              binding.originalNoteIds,
              (track['midiNotes'] as List).cast<Map>().map(
                (note) => note['id'],
              ),
            );
          }
        } else {
          expect(archived, isNull);
        }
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

        if (selectGeneralMidi) {
          await reopened.undo();
          expect(reopened.snapshot()['clips'], existing);
          await waitForSave(
            (state) => !state.containsKey(MidiPerformanceImport.projectKey),
          );
          await reopened.redo();
          expect(reopened.snapshot()['clips'], imported['clips']);
          final savedAgain = await waitForSave(
            (state) => state[MidiPerformanceImport.projectKey] is List,
          );
          expect(savedAgain[MidiPerformanceImport.projectKey], archived);
        }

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
          expect(note.startBeat, closeTo(4 + expectedStartBeat, 0.0001));
          expect(note.lengthBeats, closeTo(expectedLengthBeats, 0.0001));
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
