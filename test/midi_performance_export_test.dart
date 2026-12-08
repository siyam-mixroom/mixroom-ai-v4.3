import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/midi_performance.dart';
import 'package:mixroom/helpers/midi_performance_export.dart';
import 'package:mixroom/helpers/midi_performance_import.dart';
import 'package:mixroom/helpers/standard_midi_file.dart';
import 'package:mixroom/models/models.dart';

const binding = (
  clipId: 'source',
  track: 2,
  channel: 4,
  program: 9,
  originalNoteIds: ['note'],
  fallbackInstrumentId: null,
  rowOwnsVolume: false,
  rowOwnsPan: false,
);

MidiPerformanceImport archive(String id) => MidiPerformanceImport(
  id: id,
  keepFileTiming: true,
  bankSha256: 'a' * 64,
  projectionBpm: 120,
  clips: [binding],
  performance: MidiPerformance.tryRead({
    'version': 1,
    'format': 1,
    'ppq': 480,
    'endTick': 1920,
    'limited': false,
    'events': [
      [0, 0, 0, 0xc3, 9, 0],
      [0, 0, 0, 0xb3, 7, 85],
      [480, 1, 0, 0xb3, 64, 127],
      [960, 1, 0, 0xe3, 0, 74],
      [1440, 0, 0, 0xb3, 64, 0],
    ],
    'tempos': [
      [0, 500000],
      [960, 1000000],
    ],
    'meters': [
      [0, 4, 4],
      [960, 7, 8],
    ],
    'markers': [
      [960, 0, 'Change'],
    ],
    'unsupportedDeviceMessages': 0,
    'unmatchedNotes': 0,
    'conflictingMetadata': false,
  })!,
);

MidiPerformanceExportClip clip(
  MidiPerformanceImport performance, {
  double at = 0,
  bool drums = false,
  List<MidiNote>? notes,
}) => (
  name: 'Edited lane',
  archive: performance,
  binding: binding,
  notes:
      notes ??
      [
        MidiNote(
          id: 'note',
          pitch: 76,
          startBeat: 1.25,
          lengthBeats: 2,
          velocity: .8,
        ),
      ],
  startSec: at,
  trimSec: .5,
  lengthSec: 1.7,
  noteBpm: 120,
  drums: drums,
);

void main() {
  test('source-clock excerpt retains its tempo and meter changes', () async {
    final source = archive('source');
    expect(source.performance.tickAtSeconds(1.5), closeTo(1200, 1e-8));
    final bytes = buildEditedMidiPerformanceFile(
      [clip(source)],
      bpm: 90,
      numerator: 4,
      denominator: 4,
    );
    expect(bytes.sublist(8, 14), [0, 1, 0, 2, 0x25, 0x80]);
    expect(bytes, containsAllInOrder([0xff, 0x58, 4, 7, 3]));
    expect(bytes, containsAllInOrder([0x93, 76, 102]));
    final fixtureDir = Platform.environment['MIXROOM_MIDI_EXPORT_EVIDENCE'];
    if (fixtureDir != null) {
      await File('$fixtureDir/edited-source.mid').writeAsBytes(bytes);
      await File('$fixtureDir/edited-mixed.mid').writeAsBytes(
        buildEditedMidiPerformanceFile(
          [clip(source), clip(archive('other'), at: 2)],
          bpm: 90,
          numerator: 4,
          denominator: 4,
        ),
      );
    }
  });

  test(
    'independent percussion streams report the output channel collision',
    () {
      expect(
        () => buildEditedMidiPerformanceFile(
          [
            clip(archive('one'), drums: true),
            clip(archive('two'), drums: true),
          ],
          bpm: 90,
          numerator: 4,
          denominator: 4,
        ),
        throwsA(
          isA<MidiFileException>().having(
            (error) => error.message,
            'message',
            contains('channel 10'),
          ),
        ),
      );
    },
  );

  test('separated clips reuse channels without carrying controller state', () {
    final source = archive('source');
    final bytes = buildEditedMidiPerformanceFile(
      [
        for (var i = 0; i < 20; i++) clip(source, at: i * 2),
        clip(source, at: 2, drums: true),
        clip(source, at: 4, drums: true),
      ],
      bpm: 120,
      numerator: 4,
      denominator: 4,
    );
    expect(bytes.sublist(8, 12), [0, 1, 0, 23]);
    expect(bytes, containsAllInOrder([0xb9, 120, 0, 0xb9, 121, 0]));
    expect(bytes, containsAllInOrder([0xb9, 10, 64, 0xe9, 0, 64, 0xc9, 0]));
  });

  test('the sixteenth simultaneous melodic lane reports the output limit', () {
    final source = archive('source');
    expect(
      () => buildEditedMidiPerformanceFile(
        [for (var i = 0; i < 16; i++) clip(source)],
        bpm: 120,
        numerator: 4,
        denominator: 4,
      ),
      throwsA(
        isA<MidiFileException>().having(
          (error) => error.message,
          'message',
          contains('15 independent melodic channels'),
        ),
      ),
    );
  });

  test(
    'nested notes with an ambiguous repeated-pitch release are rejected',
    () {
      expect(
        () => buildEditedMidiPerformanceFile(
          [
            clip(
              archive('source'),
              notes: [
                MidiNote(
                  id: 'first',
                  pitch: 76,
                  startBeat: 1.25,
                  lengthBeats: 2,
                  velocity: .8,
                ),
                MidiNote(
                  id: 'nested',
                  pitch: 76,
                  startBeat: 1.5,
                  lengthBeats: .25,
                  velocity: .7,
                ),
              ],
            ),
          ],
          bpm: 90,
          numerator: 4,
          denominator: 4,
        ),
        throwsA(isA<MidiFileException>()),
      );
    },
  );
}
