import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/daw_add_menu_config.dart';
import 'package:mixroom/helpers/desktop_file_ingress_service.dart';
import 'package:mixroom/helpers/standard_midi_file.dart';
import 'package:mixroom/widgets/midi_file_import_dialog.dart';

import 'standard_midi_file_test.dart' show midiPreviewFixture;

void main() {
  Future<void> open(
    WidgetTester tester,
    void Function(MidiImportOptions?) receive, {
    bool hasMapChanges = false,
    bool canPrepareAiReference = false,
    bool allowGeneralMidiPlayback = false,
    int? preferredRowId,
    Map<String, dynamic>? data,
    Future<({String id, String name})?> Function()? chooseInstrument,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                receive(
                  await showMidiImportOptions(
                    context,
                    name: 'Quartet.mid',
                    preview: MidiFilePreview.fromJson(
                      data ?? midiPreviewFixture(hasMapChanges: hasMapChanges),
                    ),
                    startBeat: 4,
                    instruments: const ['Grand Piano', 'Drum Kit'],
                    destinations: const {7: 'Existing keys'},
                    preferredRowId: preferredRowId,
                    canAdoptTempo: !hasMapChanges,
                    canPrepareAiReference: canPrepareAiReference,
                    allowGeneralMidiPlayback: allowGeneralMidiPlayback,
                    chooseInstrument: chooseInstrument,
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'eligible full imports default to file sounds and can explicitly opt out',
    (tester) async {
      MidiImportOptions? result;
      await open(tester, (value) => result = value);
      final option = find.widgetWithText(
        CheckboxListTile,
        'Use General MIDI instruments',
      );
      expect(option, findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      await open(
        tester,
        (value) => result = value,
        allowGeneralMidiPlayback: true,
      );
      await tester.ensureVisible(option);
      expect(tester.widget<CheckboxListTile>(option).value, isTrue);
      await tester.tap(find.text('Import'));
      await tester.pumpAndSettle();
      expect(result?.useGeneralMidiPlayback, isTrue);

      await open(
        tester,
        (value) => result = value,
        allowGeneralMidiPlayback: true,
      );
      await tester.ensureVisible(option);
      await tester.tap(option);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Import'));
      await tester.pumpAndSettle();
      expect(result?.useGeneralMidiPlayback, isFalse);

      await open(
        tester,
        (value) => result = value,
        allowGeneralMidiPlayback: true,
      );
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Drums'));
      await tester.pumpAndSettle();
      expect(option, findsNothing);
      await tester.tap(find.text('Import'));
      await tester.pumpAndSettle();
      expect(result?.useGeneralMidiPlayback, isFalse);
    },
  );

  testWidgets(
    'single-track drop prefers its file sound and allows an explicit destination',
    (tester) async {
      final preview = midiPreviewFixture();
      (preview['parts'] as List).removeLast();
      (preview['parts'] as List).first['program'] = 40;
      MidiImportOptions? plan;
      await open(
        tester,
        (result) => plan = result,
        data: preview,
        preferredRowId: 7,
        allowGeneralMidiPlayback: true,
      );
      expect(find.text('Channel 1 · Violin'), findsOneWidget);
      final destination = find.byType(DropdownButton<int>);
      expect(tester.widget<DropdownButton<int>>(destination).value, -1);
      await tester.ensureVisible(destination);
      await tester.tap(destination);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Existing keys').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Import'));
      await tester.pumpAndSettle();
      expect(plan?.useGeneralMidiPlayback, isFalse);
      expect(plan?.destinationRowId, 7);
    },
  );

  testWidgets(
    'selects a MIDI part, destination, and exact arrangement position',
    (tester) async {
      MidiImportOptions? selected;
      await open(tester, (value) => selected = value);
      expect(find.text('Quartet.mid'), findsOneWidget);
      expect(find.textContaining('2 musical tracks'), findsOneWidget);
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Drums'));
      await tester.pumpAndSettle();
      final dropdown = find.byType(DropdownButton<int>);
      await tester.ensureVisible(dropdown);
      await tester.tap(dropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Existing keys').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), '6.125');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Import'));
      await tester.pumpAndSettle();
      expect(selected?.partIndices, [0]);
      expect(selected?.destinationRowId, 7);
      expect(selected?.startBeat, 6.125);
      expect(selected?.adoptTempo, false);
      expect(selected?.prepareAiReference, false);
      expect(find.text('Import as AI reference'), findsNothing);
    },
  );

  testWidgets(
    'reference import requires a single part and explicit selection',
    (tester) async {
      MidiImportOptions? result;
      await open(
        tester,
        (value) => result = value,
        canPrepareAiReference: true,
        allowGeneralMidiPlayback: true,
      );
      final reference = find.widgetWithText(
        TextButton,
        'Import as AI reference',
      );
      expect(tester.widget<TextButton>(reference).onPressed, isNull);
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Drums'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextButton>(reference).onPressed, isNotNull);
      await tester.tap(reference);
      await tester.pumpAndSettle();
      expect(result?.partIndices, [0]);
      expect(result?.prepareAiReference, true);
      expect(result?.useGeneralMidiPlayback, false);
    },
  );

  testWidgets('can keep source note timing and override one new lane', (
    tester,
  ) async {
    MidiImportOptions? choice;
    final data = midiPreviewFixture();
    data['performance'] = {
      'version': 1,
      'limited': false,
      'format': 1,
      'ppq': 997,
      'endTick': 1994,
      'events': [
        [11, 1, 0, 0x90, 60, 61],
      ],
      'tempos': [
        [0, 500000],
        [997, 1000000],
      ],
      'meters': [],
      'markers': [],
      'unsupportedDeviceMessages': 0,
      'conflictingMetadata': false,
      'unmatchedNotes': 0,
    };
    await open(
      tester,
      (value) => choice = value,
      data: data,
      allowGeneralMidiPlayback: true,
      chooseInstrument: () async =>
          (id: 'sfz.vsco.glockenspiel', name: 'Glockenspiel'),
    );
    final sound = find.widgetWithText(TextButton, 'Change sound').first;
    await tester.ensureVisible(sound);
    await tester.tap(sound);
    await tester.pumpAndSettle();
    expect(find.text('Channel 1 · Glockenspiel'), findsOneWidget);
    final timing = find.widgetWithText(
      CheckboxListTile,
      'Keep file note timing',
    );
    await tester.ensureVisible(timing);
    await tester.tap(timing);
    await tester.pumpAndSettle();
    expect(find.text('Use file tempo for the whole project'), findsNothing);
    await tester.tap(find.text('Import'));
    await tester.pumpAndSettle();
    expect(choice?.keepFileTiming, isTrue);
    expect(choice?.adoptTempo, isFalse);
    expect(choice?.useGeneralMidiPlayback, isFalse);
    expect(choice?.instrumentOverrides, {0: 'sfz.vsco.glockenspiel'});
  });

  testWidgets('discloses map limitations and cancellation returns no plan', (
    tester,
  ) async {
    final results = <MidiImportOptions?>[];
    await open(tester, results.add, hasMapChanges: true);
    expect(
      find.text(
        'Tempo and time-signature changes in this file will be skipped.',
      ),
      findsOneWidget,
    );
    expect(find.text('Use file tempo for the whole project'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(results, [null]);
  });

  test('supported add menu inserts MIDI without replacing audio entry', () {
    final actions = buildDawAddMenuActions(
      usesTabletAddMenu: false,
      selectedGroupRowCount: 0,
      rowGroupingSelectionMode: false,
      showMidiImport: true,
    );
    expect(
      actions.map((action) => action.id),
      containsAll(['audio', 'import_midi']),
    );
  });

  test(
    'Finder MIDI classification preserves mixed audio and ignores directories',
    () {
      final event = DesktopFileDragEvent.fromRaw(DesktopFileDragPhase.dropped, {
        'location': {'x': 142.25, 'y': 77.0},
        'items': [
          {'path': '/song.MID', 'kind': 'midi'},
          {'path': '/loop.wav', 'kind': 'audio'},
          {'path': '/folder.mid', 'kind': 'midi', 'isDirectory': true},
          {'path': '/something.bin', 'kind': 'unknown'},
        ],
      })!;
      expect(event.location, const Offset(142.25, 77));
      expect(event.midiItems.single.path, '/song.MID');
      expect(event.audioItems.single.path, '/loop.wav');
    },
  );
}
