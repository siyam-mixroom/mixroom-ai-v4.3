import 'dart:math' as math;

import 'package:mixroom/helpers/midi_performance.dart';
import 'package:mixroom/helpers/midi_performance_import.dart';
import 'package:mixroom/helpers/standard_midi_file.dart';
import 'package:mixroom/models/models.dart';

const midiPerformanceFrameRate = 48000;

typedef MidiLaneEvent = ({int frame, int status, int data1, int data2});

typedef _Edge = ({MidiLaneEvent event, int? note, int order});

int _phase(int status) => switch (status) {
  0x80 => 0,
  0x90 => 2,
  _ => 1,
};

/// Produces the same ordered single-channel input for JUCE and edited export.
/// The source supplies controls and the editor supplies note edges. A channel
/// mode message releases the keys it owns at that point, so an old key-up
/// cannot release a later note of the same pitch.
List<MidiLaneEvent> collectMidiLaneEvents({
  required MidiPerformanceImport? archive,
  required MidiPerformanceClipBinding? binding,
  required List<MidiNote> notes,
  required double noteBpm,
  required int endFrame,
  bool useRowMix = false,
}) {
  final edges = <_Edge>[];
  void add(int frame, int status, int data1, int data2, [int? note]) {
    if (edges.length >= MidiPerformance.maxEvents) {
      throw const MidiFileException('This MIDI clip has too many events.');
    }
    edges.add((
      event: (frame: frame, status: status, data1: data1, data2: data2),
      note: note,
      order: edges.length,
    ));
  }

  if (archive != null && binding != null) {
    final source = archive.performance;
    if (source.unsupportedDeviceMessages != 0 ||
        source.conflictingMetadata ||
        source.unmatchedNotes != 0) {
      throw const MidiFileException(
        'This source contains MIDI events that cannot be reproduced faithfully. Export the original MIDI if available.',
      );
    }
    var volumeNeutralized = false;
    var panNeutralized = false;
    for (final event in source.events) {
      final kind = event.status & 0xf0;
      if (kind == 0x80 ||
          kind == 0x90 ||
          (kind != 0xf0 && (event.status & 15) != binding.channel - 1)) {
        continue;
      }
      final frame =
          (source.secondsAtTick(
                    event.tick,
                    projectBpm: archive.keepFileTiming ? null : noteBpm,
                  ) *
                  midiPerformanceFrameRate)
              .round();
      if (frame >= endFrame) break;
      var value = event.data2;
      if (kind == 0xf0) {
        volumeNeutralized = false;
        panNeutralized = false;
      } else if (kind == 0xb0) {
        if (!_supportedControl(event)) {
          throw MidiFileException(
            'MIDI controller ${event.data1} is unsupported for edited performance. Export the original MIDI if available.',
          );
        }
        if (useRowMix && event.data1 == 7 && binding.rowOwnsVolume) {
          if (volumeNeutralized) continue;
          volumeNeutralized = true;
          value = 127;
        } else if (useRowMix && event.data1 == 10 && binding.rowOwnsPan) {
          if (panNeutralized) continue;
          panNeutralized = true;
          value = 64;
        }
      } else if (kind != 0xc0 && kind != 0xe0) {
        throw const MidiFileException(
          'This source uses unsupported channel messages. Export the original MIDI if available.',
        );
      }
      add(frame, kind, event.data1, value);
    }
  } else {
    final programs = notes
        .map((note) => note.midiProgram)
        .whereType<int>()
        .toSet();
    if (programs.length > 1) {
      throw const MidiFileException(
        'This editable clip has conflicting program assignments.',
      );
    }
    if (programs.isNotEmpty) add(0, 0xc0, programs.single, 0);
  }

  final framesPerBeat = midiPerformanceFrameRate * 60 / noteBpm;
  final orderedNotes = notes.indexed.toList()
    ..sort((left, right) {
      final time = left.$2.startBeat.compareTo(right.$2.startBeat);
      return time == 0 ? left.$1.compareTo(right.$1) : time;
    });
  final previousEnds = <int, int>{};
  for (final (index, note) in orderedNotes) {
    final startBeat = note.startBeat;
    final endBeat = startBeat + note.lengthBeats;
    if (!startBeat.isFinite ||
        !endBeat.isFinite ||
        !note.velocity.isFinite ||
        startBeat < 0 ||
        endBeat <= startBeat ||
        note.pitch < 0 ||
        note.pitch > 127) {
      throw const MidiFileException('An edited MIDI note has invalid data.');
    }
    if (note.velocity <= 0 || startBeat >= endFrame / framesPerBeat) continue;
    final start = (startBeat * framesPerBeat).round();
    if (start >= endFrame) continue;
    final end = endBeat >= endFrame / framesPerBeat
        ? endFrame
        : math.max(start + 1, (endBeat * framesPerBeat).round());
    if ((previousEnds[note.pitch] ?? 0) > end) {
      throw const MidiFileException(
        'Overlapping notes of the same pitch cannot retain their release order.',
      );
    }
    previousEnds[note.pitch] = end;
    final velocity = (note.velocity.clamp(0.0, 1.0) * 127).round().clamp(
      1,
      127,
    );
    add(start, 0x90, note.pitch, velocity, index);
    add(end, 0x80, note.pitch, 0, index);
  }

  edges.sort((left, right) {
    final time = left.event.frame.compareTo(right.event.frame);
    if (time != 0) return time;
    final phase = _phase(left.event.status)
        .compareTo(_phase(right.event.status));
    return phase == 0 ? left.order.compareTo(right.order) : phase;
  });

  final result = <MidiLaneEvent>[];
  final keyDown = <int, int>{};
  for (final edge in edges) {
    final event = edge.event;
    switch (event.status) {
      case 0x90:
        keyDown[edge.note!] = event.data1;
      case 0x80:
        if (keyDown.remove(edge.note) == null) continue;
      default:
        if (event.status == 0xf0 ||
            (event.status == 0xb0 &&
                (event.data1 == 120 || event.data1 == 123))) {
          for (final pitch in keyDown.values) {
            result.add((
              frame: event.frame,
              status: 0x80,
              data1: pitch,
              data2: 0,
            ));
          }
          keyDown.clear();
        }
    }
    result.add(event);
  }
  return result;
}

List<int> encodeMidiLaneEvent(MidiLaneEvent event, int channel) =>
    event.status == 0xf0
    ? [0xf0, 5, 0x7e, 0x7f, 9, 1, 0xf7]
    : [
        event.status | channel,
        event.data1,
        if (event.status != 0xc0) event.data2,
      ];

bool _supportedControl(MidiPerformanceEvent event) => switch (event.data1) {
  0 || 32 => event.data2 == 0,
  1 ||
  6 ||
  7 ||
  10 ||
  11 ||
  33 ||
  38 ||
  39 ||
  42 ||
  43 ||
  64 ||
  100 ||
  101 ||
  120 ||
  121 ||
  123 => true,
  _ => false,
};
