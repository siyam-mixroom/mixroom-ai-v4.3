import 'dart:math' as math;
import 'dart:typed_data';

import 'package:mixroom/helpers/midi_performance.dart';
import 'package:mixroom/helpers/midi_performance_import.dart';
import 'package:mixroom/models/models.dart';

/// A single-channel edition of an archived General MIDI performance.
/// Ticks in the resulting SMF correspond to 48 kHz render frames.
/// A clip export keeps the source mixer controls and ends at the clip boundary.
Uint8List? buildMidiPerformanceTimelineSource({
  required MidiPerformanceImport archive,
  required MidiPerformanceClipBinding binding,
  required List<MidiNote> notes,
  required double sourceTempoBpm,
  Duration? clipExportDuration,
  bool realtime = false,
}) {
  const rate = 48000;
  final maxFrames = (realtime ? 30 * 60 : 120) * rate;
  final exportFrames = clipExportDuration == null
      ? null
      : (clipExportDuration.inMicroseconds * rate / 1000000).round();
  final source = archive.performance;
  if (source.unsupportedDeviceMessages != 0 ||
      source.unmatchedNotes != 0 ||
      source.conflictingMetadata ||
      !sourceTempoBpm.isFinite ||
      sourceTempoBpm <= 0 ||
      (exportFrames != null &&
          (exportFrames <= 0 || exportFrames > maxFrames)) ||
      (!realtime &&
          archive.clips
                  .where((clip) => clip.channel == binding.channel)
                  .length !=
              1)) {
    return null;
  }
  final channel = binding.channel - 1;
  final framesPerBeat = rate * 60 / sourceTempoBpm;
  final events = <({int frame, int priority, int order, List<int> bytes})>[];
  void add(int frame, int priority, List<int> bytes) {
    events.add((
      frame: frame,
      priority: priority,
      order: events.length,
      bytes: bytes,
    ));
  }

  int sourceFrame(int tick) =>
      (source.secondsAtTick(
                tick,
                projectBpm: archive.keepFileTiming ? null : sourceTempoBpm,
              ) *
              rate)
          .round();

  final lastSourceFrame = sourceFrame(source.endTick);
  if (exportFrames == null && lastSourceFrame > maxFrames) return null;
  var lastFrame = exportFrames ?? lastSourceFrame;
  var volumeNeutralized = false;
  var panNeutralized = false;
  for (final event in source.events) {
    final kind = event.status & 0xf0;
    if (kind != 0xf0 && (event.status & 15) != channel) continue;
    if (kind == 0x80 || kind == 0x90) continue;
    final frame = sourceFrame(event.tick);
    if (exportFrames != null && frame >= exportFrames) break;
    if (kind == 0xf0) {
      add(frame, 1, [0xf0, 5, 0x7e, 0x7f, 9, 1, 0xf7]);
      volumeNeutralized = false;
      panNeutralized = false;
      continue;
    }
    switch (kind) {
      case 0xb0:
        if (!_supportedControl(event)) return null;
        var value = event.data2;
        if (exportFrames == null && event.data1 == 7 && binding.rowOwnsVolume) {
          if (volumeNeutralized) continue;
          volumeNeutralized = true;
          value = 127;
        } else if (exportFrames == null &&
            event.data1 == 10 &&
            binding.rowOwnsPan) {
          if (panNeutralized) continue;
          panNeutralized = true;
          value = 64;
        }
        add(frame, 1, [event.status, event.data1, value]);
      case 0xc0:
        add(frame, 1, [event.status, event.data1]);
      case 0xe0:
        add(frame, 1, [event.status, event.data1, event.data2]);
      default:
        return null;
    }
  }

  // The editable notes own key, onset, duration and velocity. The source channel
  // owns controller state. Off edges precede on edges where two notes touch.
  final orderedNotes = notes.indexed.toList()
    ..sort((a, b) {
      final onset = a.$2.startBeat.compareTo(b.$2.startBeat);
      return onset == 0 ? a.$1.compareTo(b.$1) : onset;
    });
  final previousEnds = <int, int>{};
  for (final (_, note) in orderedNotes) {
    if (!note.startBeat.isFinite ||
        !note.lengthBeats.isFinite ||
        !note.velocity.isFinite ||
        note.startBeat < 0 ||
        note.lengthBeats <= 0 ||
        note.pitch < 0 ||
        note.pitch > 127) {
      return null;
    }
    final velocity = (note.velocity.clamp(0.0, 1.0) * 127).round();
    if (velocity == 0) continue;
    final start = (note.startBeat * framesPerBeat).round();
    if (exportFrames != null && start >= exportFrames) continue;
    var end = math.max(
      start + 1,
      ((note.startBeat + note.lengthBeats) * framesPerBeat).round(),
    );
    if (exportFrames != null) end = math.min(end, exportFrames);
    if (end > maxFrames) return null;
    // MIDI 1.0 releases the oldest outstanding note of a key on this lane.
    // A nested edit would release a different note from the one in the editor.
    if ((previousEnds[note.pitch] ?? 0) > end) return null;
    previousEnds[note.pitch] = end;
    add(start, 2, [0x90 | channel, note.pitch, velocity]);
    add(end, 0, [0x80 | channel, note.pitch, 0]);
    lastFrame = math.max(lastFrame, end);
  }
  if (exportFrames != null) {
    if (!events.any((event) => event.bytes[0] == (0x90 | channel))) return null;
    // A note can still be held by the source pedal at the clip boundary.
    add(exportFrames, 3, [0xb0 | channel, 120, 0]);
  }
  // The SMF also contains the tempo and end-of-track events.
  if (events.length > MidiPerformance.maxEvents - 2 || lastFrame <= 0) {
    return null;
  }
  events.sort((a, b) {
    final time = a.frame.compareTo(b.frame);
    if (time != 0) return time;
    final priority = a.priority.compareTo(b.priority);
    return priority == 0 ? a.order.compareTo(b.order) : priority;
  });

  final track = BytesBuilder(copy: false)
    ..add([0, 0xff, 0x51, 3, 0x07, 0xa1, 0x20]); // 500,000 µs per quarter.
  final keysDown = <int>{};
  var previousFrame = 0;
  for (final event in events) {
    final kind = event.bytes[0] & 0xf0;
    if (!realtime && kind == 0x90 && !keysDown.add(event.bytes[1])) return null;
    if (kind == 0x80) keysDown.remove(event.bytes[1]);

    _writeVariableLength(track, event.frame - previousFrame);
    track.add(event.bytes);
    previousFrame = event.frame;
  }
  _writeVariableLength(track, lastFrame - previousFrame);
  track.add([0xff, 0x2f, 0]);
  final header = ByteData(22)
    ..setUint32(0, 0x4d546864) // MThd
    ..setUint32(4, 6)
    ..setUint16(10, 1)
    ..setUint16(12, rate ~/ 2)
    ..setUint32(14, 0x4d54726b) // MTrk
    ..setUint32(18, track.length);
  return (BytesBuilder(copy: false)
        ..add(header.buffer.asUint8List())
        ..add(track.takeBytes()))
      .takeBytes();
}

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

void _writeVariableLength(BytesBuilder output, int value) {
  final bytes = [value & 127];
  for (value >>= 7; value > 0; value >>= 7) {
    bytes.add(128 | (value & 127));
  }
  output.add(bytes.reversed.toList());
}
