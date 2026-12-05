import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/midi_performance.dart';
import 'package:mixroom/helpers/standard_midi_file.dart';

void main() {
  Map<String, Object?> fixture() => {
    'version': 1,
    'limited': false,
    'format': 1,
    'ppq': 480,
    'endTick': 1920,
    'events': [
      [0, 1, 0, 0xc0, 9, 0],
      [480, 2, 0, 0x90, 76, 90],
      [480, 2, 0, 0xb0, 64, 127],
      [720, 2, 0, 0xe0, 0, 80],
      [1440, 2, 0, 0x80, 76, 0],
      [1920, 2, 0, 0xb0, 64, 0],
    ],
    'tempos': [
      [0, 500000],
      [960, 1000000],
    ],
    'meters': [
      [0, 4, 4],
      [960, 3, 4],
    ],
    'markers': [
      [960, 0, 'Variation'],
    ],
    'unsupportedDeviceMessages': 0,
    'conflictingMetadata': false,
    'unmatchedNotes': 0,
  };

  test('preserves source timing and supports project-grid timing', () {
    final data = fixture();
    final performance = MidiPerformance.tryRead(data)!;
    expect(performance.secondsAtTick(480), .5);
    expect(performance.secondsAtTick(960), 1);
    expect(performance.secondsAtTick(1440), 2);
    expect(performance.secondsAtTick(1920), 3);
    expect(performance.secondsAtTick(1920, projectBpm: 120), 2);
    expect(performance.toJson(), data);
  });

  test(
    'projects source-clock notes into an editable lane without changing BPM',
    () {
      final performance = MidiPerformance.tryRead(fixture())!;
      final part = MidiFilePart.fromJson({
        'name': 'Bell lead',
        'track': 2,
        'channel': 1,
        'program': 9,
        'end': 1920,
        'notes': [
          [76, 480, 960, 90],
        ],
      }, 480);
      final placed = part.preserveTiming(performance, 120);
      expect(part.endBeat, 4);
      expect(placed.endBeat, 6);
      expect(placed.notes.single.startBeat, 1);
      expect(placed.notes.single.lengthBeats, 3);
      expect(placed.notes.single.midiProgram, 9);
      expect(placed.notes.single.velocity, 90 / 127);
    },
  );

  test('invalid or future performance data leaves the fallback available', () {
    expect(MidiPerformance.tryRead({...fixture(), 'version': 999}), isNull);
    expect(MidiPerformance.tryRead({...fixture(), 'limited': true}), isNull);
    expect(MidiPerformance.tryRead({...fixture(), 'endTick': 700}), isNull);
    expect(
      MidiPerformance.tryRead({
        ...fixture(),
        'tempos': [
          [960, 500000],
          [480, 1000000],
        ],
      }),
      isNull,
    );
  });
}
