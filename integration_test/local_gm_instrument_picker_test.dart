import 'dart:io';

import 'package:flutter/material.dart';
import 'package:mixroom/helpers/desktop_file_ingress_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:juce_audio_engine/juce_audio_engine.dart';
import 'package:mixroom/helpers/daw_onboarding_prefs.dart';
import 'package:file_picker/file_picker.dart';
import 'package:mixroom/helpers/general_midi_bank.dart';
import 'package:mixroom/helpers/midi_performance_timeline.dart';
import 'package:mixroom/models/models.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/screens/audio_editor.dart';
import 'package:mixroom/widgets/editor_browser_ui.dart';
import 'package:mixroom/widgets/editor_bottom_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ai_v3_eval_fixture.dart';
import 'support/midi_test_picker.dart';
import 'test_harness.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.onlyPumps;
  testWidgets(
    'regular local project can add a GM instrument before starting chat',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final scratch = await Directory.systemTemp.createTemp('local-gm-picker-');
      final library = await Directory('${scratch.path}/library').create();
      ProjectManager.setRootDirectoryForTesting(library);
      addTearDown(() async {
        ProjectManager.setRootDirectoryForTesting(null);
        await scratch.delete(recursive: true);
      });
      SharedPreferences.setMockInitialValues({});
      await DawOnboardingPrefs.markSeen('integration-user');
      await DawOnboardingPrefs.markSeen(null);
      final fixture = await createDevelopmentEvalFixture('empty_one_row');
      final project = await fixture.directory.rename('${scratch.path}/song');
      expect(ProjectManager.isInTestLibrary(project), isFalse);
      final editor = AudioEditorEvaluationController();
      Future<void> waitFor(bool Function() condition, String reason) async {
        final watch = Stopwatch()..start();
        while (!condition() && watch.elapsed < const Duration(seconds: 45)) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(condition(), isTrue, reason: reason);
      }

      try {
        await tester.pumpWidget(
          buildIntegrationTestApp(
            home: AudioEditorScreen(
              mode: 'edit',
              projectDir: project,
              evaluationController: editor,
            ),
          ),
        );
        await waitFor(
          () => editor.isAttached && editor.snapshot()['project_ready'] == true,
          'Local project should open',
        );
        debugPrint('Opened ordinary local project.');
        final add = find
            .byWidgetPredicate(
              (widget) =>
                  widget is EditorBottomIcon &&
                  widget.kind == EditorBottomIconKind.add,
            )
            .hitTestable();
        if (Platform.isMacOS) {
          await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
        } else {
          await tester.tap(add.first);
          final instrument = find.byKey(
            const ValueKey('editor_add_action_instrument'),
          );
          await waitFor(
            () => instrument.hitTestable().evaluate().isNotEmpty,
            'Add Instrument Lane',
          );
          await tester.tap(instrument);
        }
        final dialog = find.byType(Dialog);
        await waitFor(
          () => find.text('Choose Instrument').evaluate().isNotEmpty,
          'The instrument picker should open',
        );
        debugPrint('Opened the instrument picker.');
        await tester.tap(find.text('General MIDI').first);
        await tester.pump();
        await tester.enterText(
          find.descendant(of: dialog, matching: find.byType(EditableText)),
          'GM Violin',
        );
        final option = find.byWidgetPredicate(
          (widget) =>
              widget is EditorInstrumentPickerRow &&
              widget.name == 'GM Violin' &&
              !widget.isLocked,
        );
        await waitFor(
          () => option.hitTestable().evaluate().isNotEmpty,
          'Verified GM bank should be selectable without AI',
        );
        debugPrint('Verified GM preset is visible and unlocked.');
        await tester.tap(option);
        final id = ComposerGmPatch.palette
            .singleWhere((p) => p.program == 40)
            .id;
        await waitFor(
          () => (editor.snapshot()['rows'] as List).length == 2,
          'Picking the preset should create an instrument lane',
        );
        debugPrint('Added GM lane.');
        await tester.runAsync(
          () => editor.midiFixture('save').timeout(const Duration(seconds: 20)),
        );
        final saved = await ProjectManager.readProjectJson(project);
        expect((saved['rows'] as List).last['instrumentId'], id);

        debugPrint('Saved the selected GM lane in an ordinary local project.');
        await tester.runAsync(() async {
          // A newly created lane must play its GM instrument before it has a clip.
          final rowId = (saved['rows'] as List).last['rowId'] as int;
          if (Platform.isAndroid) {
            expect(await JuceAudioEngine.validatePlaybackV2(), isTrue);
            expect(
              await JuceAudioEngine.preparePlaybackGraph(reason: 'midiPreview'),
              isTrue,
            );
          }
          final before = await JuceAudioEngine.getEngineDiagnostics();
          expect(
            await JuceAudioEngine.armLiveMidiInstrumentRow(
              rowId: rowId,
              instrumentId: id,
              instrumentName: 'GM Violin',
              generalMidiBankPath: const String.fromEnvironment(
                'MIXROOM_DEV_GM_BANK',
              ),
            ),
            isTrue,
          );
          await JuceAudioEngine.setMasterMeterEnabled(true);
          expect(
            await JuceAudioEngine.sendLiveMidiInputEvent(
              noteOn: true,
              channel: 1,
              pitch: 74,
              velocity: .9,
            ),
            isTrue,
          );
          try {
            final watch = Stopwatch()..start();
            var peak = 0.0;
            while (watch.elapsedMilliseconds < 2000 && peak <= .001) {
              for (final sample
                  in (await JuceAudioEngine.getMasterMeterValues()).take(2)) {
                if (sample > peak) peak = sample;
              }
              await Future<void>.delayed(const Duration(milliseconds: 20));
            }
            final after = await JuceAudioEngine.getEngineDiagnostics();
            debugPrint(
              'GM row audition peak=$peak, callbacks=${after.realtimeCallbackCount - before.realtimeCallbackCount}, device=${after.outputDeviceName}, rate=${after.sampleRate}.',
            );
            expect(
              peak,
              greaterThan(.001),
              reason: 'Empty GM lane must produce audio',
            );
          } finally {
            await JuceAudioEngine.sendLiveMidiInputEvent(
              noteOn: false,
              channel: 1,
              pitch: 74,
              velocity: 0,
            );
            await JuceAudioEngine.setMasterMeterEnabled(false);
          }
        });
        final midi = File('${scratch.path}/bell.mid');
        await midi.writeAsBytes(
          buildComposerGmSchedule(
            [
              MidiNote(
                id: 'bell',
                pitch: 76,
                startBeat: 0,
                lengthBeats: 1,
                velocity: .8,
              ),
            ],
            120,
            9,
            false,
          )!,
        );
        final originalPicker = FilePicker.platform;
        FilePicker.platform = MidiTestPicker()..input = midi.path;
        addTearDown(() => FilePicker.platform = originalPicker);
        await waitFor(
          () => add.evaluate().isNotEmpty,
          'The Add menu should be visible',
        );
        await tester.tap(add.first);
        final import = find.byKey(
          const ValueKey('editor_add_action_import_midi'),
        );
        await waitFor(
          () => import.hitTestable().evaluate().isNotEmpty,
          'Import MIDI should be available on the Add menu',
        );
        await tester.tap(import);
        debugPrint('Opened the MIDI import command.');
        final gm = find.widgetWithText(
          CheckboxListTile,
          'Use General MIDI instruments',
        );
        await waitFor(
          () => gm.evaluate().isNotEmpty,
          'GM file import should be available',
        );
        await tester.ensureVisible(gm);
        expect(tester.widget<CheckboxListTile>(gm).value, isTrue);
        await tester.tap(find.text('Import').last);
        await waitFor(
          () => (editor.snapshot()['realtime_midi_clips'] as Map).length == 1,
          'The imported clip should be using the native GM graph',
        );
        await tester.runAsync(() => editor.midiFixture('save'));
        final imported = await ProjectManager.readProjectJson(project);
        expect(
          (imported['rows'] as List).last['instrumentId'],
          ComposerGmPatch.forChannel(1, 9).id,
        );
        if (Platform.isMacOS) {
          await DesktopFileIngressService.init();
          final messenger = tester.binding.defaultBinaryMessenger;
          const codec = StandardMethodCodec();
          await messenger.handlePlatformMessage(
            'mixroom/finder_drop',
            codec.encodeMethodCall(
              MethodCall('deliverFinderDrop', {
                'items': [
                  {'kind': 'midi', 'path': midi.path},
                ],
              }),
            ),
            (_) {},
          );
          await waitFor(
            () => gm.evaluate().isNotEmpty,
            'A Finder drop should open import',
          );
          expect(tester.widget<CheckboxListTile>(gm).value, isTrue);
          await tester.tap(find.text('Import').last);
          await waitFor(
            () => (editor.snapshot()['realtime_midi_clips'] as Map).length == 2,
            'Dropped MIDI should automatically keep its file sound',
          );
        }
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(
          () => editor.waitForEditorShutdown().timeout(
            const Duration(seconds: 30),
          ),
        );
      }
    },
    semanticsEnabled: false,
    skip: !const bool.fromEnvironment('MIXROOM_LOCAL_GM'),
  );
}
