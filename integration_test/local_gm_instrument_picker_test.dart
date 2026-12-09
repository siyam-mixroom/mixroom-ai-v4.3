import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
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
        await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
        final dialog = find.byType(Dialog);
        await waitFor(
          () => find.text('Choose Instrument').evaluate().isNotEmpty,
          'The instrument picker should open',
        );
        debugPrint('Opened the instrument picker.');
        await tester.enterText(
          find.descendant(of: dialog, matching: find.byType(EditableText)),
          'GM Electric Piano',
        );
        final option = find.byWidgetPredicate(
          (widget) =>
              widget is EditorInstrumentPickerRow &&
              widget.name == 'GM Electric Piano' &&
              !widget.isLocked,
        );
        await waitFor(
          () => option.hitTestable().evaluate().isNotEmpty,
          'Verified GM bank should be selectable without AI',
        );
        debugPrint('Verified GM preset is visible and unlocked.');
        await tester.tap(option);
        final id = ComposerGmPatch.palette
            .singleWhere((p) => p.program == 4)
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
        final add = find
            .byWidgetPredicate(
              (widget) =>
                  widget is EditorBottomIcon &&
                  widget.kind == EditorBottomIconKind.add,
            )
            .hitTestable();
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
        await tester.tap(gm);
        await tester.pump();
        expect(tester.widget<CheckboxListTile>(gm).value, isTrue);
        await tester.tap(find.text('Import').last);
        await waitFor(
          () => (editor.snapshot()['realtime_midi_clips'] as Map).length == 1,
          'The imported clip should be using the native GM graph',
        );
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
    skip: !Platform.isMacOS || !const bool.fromEnvironment('MIXROOM_LOCAL_GM'),
  );
}
