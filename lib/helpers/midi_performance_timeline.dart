import 'dart:math' as math;
import 'dart:typed_data';

import 'package:mixroom/helpers/midi_performance.dart';
import 'package:mixroom/helpers/midi_performance_channel.dart';
import 'package:mixroom/helpers/midi_performance_import.dart';
import 'package:mixroom/helpers/standard_midi_file.dart';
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
  const rate = midiPerformanceFrameRate;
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
  final lastSourceFrame =
      (source.secondsAtTick(
                source.endTick,
                projectBpm: archive.keepFileTiming ? null : sourceTempoBpm,
              ) *
              rate)
          .round();
  if (exportFrames == null &&
      (lastSourceFrame > maxFrames ||
          notes.any(
            (note) =>
                (note.startBeat + note.lengthBeats) *
                    rate *
                    60 /
                    sourceTempoBpm >=
                maxFrames + .5,
          ))) {
    return null;
  }

  final List<MidiLaneEvent> events;
  try {
    events = collectMidiLaneEvents(
      archive: archive,
      binding: binding,
      notes: notes,
      noteBpm: sourceTempoBpm,
      endFrame: exportFrames ?? maxFrames + 1,
      useRowMix: exportFrames == null,
    );
  } on MidiFileException {
    return null;
  }

  var lastFrame = math.max(lastSourceFrame, events.lastOrNull?.frame ?? 0);
  if (exportFrames != null) {
    if (!events.any((event) => event.status == 0x90)) return null;
    lastFrame = exportFrames;
    events.add((frame: exportFrames, status: 0xb0, data1: 120, data2: 0));
  }
  // The SMF also contains the tempo and end-of-track events.
  if (events.length > MidiPerformance.maxEvents - 2 || lastFrame <= 0) {
    return null;
  }

  return _encodeSchedule(events, channel, lastFrame, realtime);
}

/// Generated clips store the patch in their instrument ID. Use the same frame
/// clock, note ownership and native schedule format as the import renderer.
Uint8List? buildComposerGmSchedule(List<MidiNote> notes, double bpm, int program, bool drums) {
  if (!bpm.isFinite || bpm <= 0 || program < 0 || program > 127) return null;
  const maxFrames = 30 * 60 * midiPerformanceFrameRate;
  if (notes.length > (MidiPerformance.maxEvents - 3) ~/ 2 ||
      notes.any((n) => !n.startBeat.isFinite || !n.lengthBeats.isFinite ||
          (n.startBeat + n.lengthBeats) * 60 / bpm * midiPerformanceFrameRate > maxFrames)) {
    return null;
  }
  final events = collectMidiLaneEvents(archive: null, binding: null, notes: notes,
      noteBpm: bpm, endFrame: maxFrames + 1)
    ..removeWhere((event) => event.status == 0xc0)
    ..insert(0, (frame: 0, status: 0xc0, data1: program, data2: 0));
  return _encodeSchedule(events, drums ? 9 : 0, math.max(1, events.last.frame), true);
}

Uint8List? _encodeSchedule(List<MidiLaneEvent> events, int channel, int lastFrame, bool realtime) {
  const rate = midiPerformanceFrameRate;
  final track = BytesBuilder(copy: false)
    ..add([0, 0xff, 0x51, 3, 0x07, 0xa1, 0x20]); // 500,000 µs per quarter.
  final keysDown = <int>{};
  var previousFrame = 0;
  for (final event in events) {
    if (!realtime && event.status == 0x90 && !keysDown.add(event.data1)) {
      return null;
    }
    if (event.status == 0x80) keysDown.remove(event.data1);

    _writeVariableLength(track, event.frame - previousFrame);
    track.add(encodeMidiLaneEvent(event, channel));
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

void _writeVariableLength(BytesBuilder output, int value) {
  final bytes = [value & 127];
  for (value >>= 7; value > 0; value >>= 7) {
    bytes.add(128 | (value & 127));
  }
  output.add(bytes.reversed.toList());
}
