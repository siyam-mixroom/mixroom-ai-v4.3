import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:mixroom/helpers/midi_performance.dart';
import 'package:mixroom/helpers/midi_performance_channel.dart';
import 'package:mixroom/helpers/midi_performance_import.dart';
import 'package:mixroom/helpers/standard_midi_file.dart';
import 'package:mixroom/models/models.dart';

typedef MidiPerformanceExportClip = ({
  String name,
  MidiPerformanceImport? archive,
  MidiPerformanceClipBinding? binding,
  List<MidiNote> notes,
  double startSec,
  double trimSec,
  double lengthSec,
  double noteBpm,
  bool drums,
});

typedef _Event = ({double seconds, int order, List<int> bytes});

const _maxEvents = MidiPerformance.maxEvents;
// One of the importer-supported 128 tracks is reserved for the conductor.
const _maxEditedClips = 127;
const _percussionChannel = 9;

Uint8List buildEditedMidiPerformanceFile(
  List<MidiPerformanceExportClip> clips, {
  required double bpm,
  required int numerator,
  required int denominator,
}) {
  if (clips.isEmpty ||
      clips.length > _maxEditedClips ||
      !bpm.isFinite ||
      bpm <= 0 ||
      numerator < 1 ||
      numerator > 255 ||
      denominator < 1 ||
      denominator > 128 ||
      (denominator & (denominator - 1)) != 0) {
    throw const MidiFileException(
      'This MIDI selection exceeds the export budget.',
    );
  }

  for (final clip in clips) {
    _validateTiming(clip);
  }
  final clock = _ExportClock(clips, bpm);
  final tracks = <Uint8List>[
    _encodeTrack(clock.temposAndMeters(numerator, denominator), clock.tick),
  ];
  final occupiedThrough = List<int?>.filled(16, null);
  final sortedClips = clips.indexed.toList()
    ..sort((a, b) {
      final start = a.$2.startSec.compareTo(b.$2.startSec);
      return start == 0 ? a.$1.compareTo(b.$1) : start;
    });
  var eventCount = 0;
  for (final (_, clip) in sortedClips) {
    final firstTick = clock.tick(clip.startSec);
    final lastTick = clock.tick(clip.startSec + clip.lengthSec);
    final preferred = clip.drums
        ? _percussionChannel
        : (clip.binding?.channel ?? 1) - 1;
    final available = [
      for (var channel = 0; channel < occupiedThrough.length; channel++)
        if (channel != _percussionChannel &&
            (occupiedThrough[channel] ?? -1) < firstTick)
          channel,
    ];
    var channel = preferred;
    if (!clip.drums &&
        (!available.contains(preferred) ||
            occupiedThrough[preferred] != null)) {
      // Preserve one track per clip and unused channels when possible.
      channel =
          available.where((c) => occupiedThrough[c] == null).firstOrNull ??
          (available.contains(preferred) ? preferred : available.firstOrNull) ??
          -1;
    }
    if (channel < 0 || (occupiedThrough[channel] ?? -1) >= firstTick) {
      throw MidiFileException(
        clip.drums
            ? 'Independent percussion clips need channel 10 at the same MIDI tick. Export them separately or export the original MIDI.'
            : 'This mix needs more than 15 independent melodic channels at the same MIDI tick. Export a smaller selection or export the original MIDI.',
      );
    }
    final reused = occupiedThrough[channel] != null;
    occupiedThrough[channel] = lastTick;

    final events = _projectClip(clip, channel, clock.tick, reused: reused);
    eventCount += events.length + 1;
    if (eventCount > _maxEvents - 1024) {
      throw const MidiFileException(
        'The edited MIDI export has too many events.',
      );
    }
    tracks.add(_encodeTrack(events, clock.tick, name: clip.name));
  }
  final header = ByteData(14)
    ..setUint32(0, 0x4d546864)
    ..setUint32(4, 6)
    ..setUint16(8, 1)
    ..setUint16(10, tracks.length)
    ..setUint16(12, clock.ppq);
  final result = BytesBuilder(copy: false)..add(header.buffer.asUint8List());
  for (final track in tracks) {
    result.add(track);
  }
  return result.takeBytes();
}

class _ExportClock {
  _ExportClock(List<MidiPerformanceExportClip> clips, this.bpm) {
    endSec = clips
        .map((clip) => clip.startSec + clip.lengthSec)
        .reduce(math.max);
    final first = clips.first;
    final archive = first.archive;
    origin = first.startSec - first.trimSec;
    if (archive != null &&
        archive.keepFileTiming &&
        clips.every(
          (clip) =>
              clip.archive?.id == archive.id &&
              (clip.startSec - clip.trimSec - origin).abs() < 1e-5,
        )) {
      source = archive.performance;
      ppq = source!.ppq;
      final multiple = 9600 ~/ ppq;
      if (multiple > 1) ppq *= multiple;
    }
  }

  final double bpm;
  MidiPerformance? source;
  double origin = 0;
  late final double endSec;
  int ppq = 9600;

  int tick(double seconds) {
    final map = source;
    if (map == null || seconds < origin) {
      return (seconds * bpm * ppq / 60).round();
    }
    final before = math.max(0.0, origin) * bpm / 60;
    final sourceZero = map.tickAtSeconds(math.max(0.0, -origin));
    return (before * ppq +
            (map.tickAtSeconds(seconds - origin) - sourceZero) * ppq / map.ppq)
        .round();
  }

  List<_Event> temposAndMeters(int numerator, int denominator) {
    final result = <_Event>[];
    void add(double seconds, List<int> bytes) {
      if (seconds <= endSec) {
        result.add((
          seconds: math.max(0, seconds),
          order: result.length,
          bytes: bytes,
        ));
      }
    }

    void tempo(double seconds, int us) =>
        add(seconds, [0xff, 0x51, 3, us >> 16, (us >> 8) & 255, us & 255]);
    void meter(double seconds, int n, int d) =>
        add(seconds, [0xff, 0x58, 4, n, d.bitLength - 1, 24, 8]);

    final map = source;
    tempo(0, (60000000 / bpm).round());
    meter(0, numerator, denominator);
    if (map != null) {
      final zero = map.tickAtSeconds(math.max(0.0, -origin));
      var initialTempo = 500000;
      var initialNumerator = 4;
      var initialDenominator = 4;
      for (final entry in map.tempos.where((entry) => entry.tick <= zero)) {
        initialTempo = entry.microsecondsPerQuarter;
      }
      for (final entry in map.meters.where((entry) => entry.tick <= zero)) {
        initialNumerator = entry.numerator;
        initialDenominator = entry.denominator;
      }
      if (origin <= 0) result.clear();
      tempo(origin, initialTempo);
      meter(origin, initialNumerator, initialDenominator);
      for (final entry in map.tempos.where((entry) => entry.tick > zero)) {
        tempo(
          origin + map.secondsAtTick(entry.tick),
          entry.microsecondsPerQuarter,
        );
      }
      for (final entry in map.meters.where((entry) => entry.tick > zero)) {
        meter(
          origin + map.secondsAtTick(entry.tick),
          entry.numerator,
          entry.denominator,
        );
      }
      for (final marker in map.markers.where((entry) => entry.tick >= zero)) {
        final name = utf8.encode(marker.name);
        final size = BytesBuilder();
        _writeDelta(size, name.length);
        add(origin + map.secondsAtTick(marker.tick), [
          0xff,
          6,
          ...size.takeBytes(),
          ...name,
        ]);
      }
    }
    return result;
  }
}

void _validateTiming(MidiPerformanceExportClip clip) {
  final start = clip.trimSec;
  final end = start + clip.lengthSec;
  if (!start.isFinite ||
      start < 0 ||
      !end.isFinite ||
      end <= start ||
      !clip.startSec.isFinite ||
      clip.startSec < 0 ||
      !(clip.startSec + clip.lengthSec).isFinite ||
      !clip.noteBpm.isFinite ||
      clip.noteBpm <= 0) {
    throw const MidiFileException('The MIDI clip has invalid timing.');
  }
}

class _HeldNote {
  _HeldNote(this.key, this.velocity, this.program);

  final int key;
  final int velocity;
  final int program;
  bool keyDown = true;
}

/// This is the wire-level counterpart of the JUCE channel checkpoint. Note
/// offs synthesized by collectMidiLaneEvents already implement CC123.
class _TrimmedChannel {
  final held = <_HeldNote>[];
  int program = 0;
  bool sustain = false;

  void apply(MidiLaneEvent event) {
    switch (event.status) {
      case 0x90:
        held.add(_HeldNote(event.data1, event.data2, program));
      case 0x80:
        final note = held
            .where((note) => note.keyDown && note.key == event.data1)
            .firstOrNull;
        if (note == null) return;
        if (sustain) {
          note.keyDown = false;
        } else {
          held.remove(note);
        }
      case 0xc0:
        program = event.data1;
      case 0xf0:
        program = 0;
        sustain = false;
        held.clear();
      case 0xb0:
        switch (event.data1) {
          case 120:
            held.clear();
          case 121:
            sustain = false;
            held.removeWhere((note) => !note.keyDown);
          case 64:
            sustain = event.data2 >= 64;
            if (!sustain) held.removeWhere((note) => !note.keyDown);
        }
    }
  }
}

/// A standalone SMF lane must never reset the other exported channels.
Iterable<List<int>> _resetChannel(int channel) => [
  [0xb0 | channel, 121, 0],
  [0xb0 | channel, 0, 0],
  [0xb0 | channel, 32, 0],
  [0xb0 | channel, 7, 100],
  [0xb0 | channel, 10, 64],
  [0xb0 | channel, 11, 127],
  [0xe0 | channel, 0, 64],
  [0xc0 | channel, 0],
];

List<_Event> _projectClip(
  MidiPerformanceExportClip clip,
  int channel,
  int Function(double) tick, {
  required bool reused,
}) {
  final start = (clip.trimSec * midiPerformanceFrameRate).round();
  final end = ((clip.trimSec + clip.lengthSec) * midiPerformanceFrameRate)
      .round();
  final source = collectMidiLaneEvents(
    archive: clip.archive,
    binding: clip.binding,
    notes: clip.notes,
    noteBpm: clip.noteBpm,
    endFrame: end,
  );
  final events = <_Event>[];
  double at(int frame) =>
      clip.startSec +
      ((frame - start) / midiPerformanceFrameRate).clamp(0.0, clip.lengthSec);
  void add(int frame, List<int> bytes) =>
      events.add((seconds: at(frame), order: events.length, bytes: bytes));
  void emit(MidiLaneEvent event) {
    if (event.status == 0xf0) {
      // The native GM reset silences every voice of its private synth.
      add(event.frame, [0xb0 | channel, 120, 0]);
      for (final message in _resetChannel(channel)) {
        add(event.frame, message);
      }
    } else {
      add(event.frame, encodeMidiLaneEvent(event, channel));
    }
  }

  if (reused) {
    for (final message in _resetChannel(channel)) {
      add(start, message);
    }
  }

  final state = _TrimmedChannel();
  var cursor = 0;
  while (cursor < source.length && source[cursor].frame < start) {
    final event = source[cursor++];
    if (event.status != 0x80 && event.status != 0x90) emit(event);
    state.apply(event);
  }

  // The sound of a held note comes from the program at its original onset.
  // Restore that program for its attack, then restore the current program
  // before the remaining source and edited events.
  var activeProgram = state.program;
  var audible = 0;
  final keys = <int, ListQueue<int?>>{};
  final skippedDrumKeys = <int, int>{};
  for (final note in state.held) {
    if (clip.drums) {
      // JUCE also avoids retriggering percussion across a seek or trim.
      if (note.keyDown) {
        skippedDrumKeys.update(
          note.key,
          (count) => count + 1,
          ifAbsent: () => 1,
        );
      }
      continue;
    }
    if (activeProgram != note.program) {
      add(start, [0xc0 | channel, note.program]);
      activeProgram = note.program;
    }
    add(start, [0x90 | channel, note.key, note.velocity]);
    if (note.keyDown) {
      (keys[note.key] ??= ListQueue()).add(null);
    } else {
      add(start, [0x80 | channel, note.key, 0]);
    }
    ++audible;
  }
  if (activeProgram != state.program) {
    add(start, [0xc0 | channel, state.program]);
  }

  for (; cursor < source.length; ++cursor) {
    final event = source[cursor];
    final key = event.data1;
    if (event.status == 0x90) {
      (keys[key] ??= ListQueue()).add(tick(at(event.frame)));
      ++audible;
    } else if (event.status == 0x80) {
      final skipped = skippedDrumKeys[key] ?? 0;
      if (skipped > 0) {
        skippedDrumKeys[key] = skipped - 1;
        continue;
      }
      final down = keys[key];
      if (down != null && down.isNotEmpty) {
        final pressed = down.removeFirst();
        if (pressed != null && tick(at(event.frame)) <= pressed) {
          throw const MidiFileException(
            'An edited note is shorter than the MIDI clock resolution.',
          );
        }
      }
    }
    emit(event);
  }
  if (audible == 0) {
    throw const MidiFileException(
      'There are no audible notes in this selection.',
    );
  }
  // Use the exact clip end so disjoint channel reuse cannot share this tick.
  events.add((
    seconds: clip.startSec + clip.lengthSec,
    order: events.length,
    bytes: [0xb0 | channel, 120, 0],
  ));
  return events;
}

Uint8List _encodeTrack(
  List<_Event> events,
  int Function(double) tick, {
  String? name,
}) {
  events.sort((left, right) {
    final time = tick(left.seconds).compareTo(tick(right.seconds));
    if (time != 0) return time;
    final seconds = left.seconds.compareTo(right.seconds);
    return seconds == 0 ? left.order.compareTo(right.order) : seconds;
  });
  final data = BytesBuilder(copy: false);
  if (name != null) {
    final bytes = utf8.encode(String.fromCharCodes(name.runes.take(80)));
    data.add([0, 0xff, 3]);
    _writeDelta(data, bytes.length);
    data.add(bytes);
  }
  var previous = 0;
  for (final event in events) {
    final current = tick(event.seconds);
    if (current < previous || current > MidiPerformance.maxTick) {
      throw const MidiFileException(
        'The MIDI export timeline exceeds the file format limit.',
      );
    }
    _writeDelta(data, current - previous);
    data.add(event.bytes);
    previous = current;
  }
  data.add([0, 0xff, 0x2f, 0]);
  final header = ByteData(8)
    ..setUint32(0, 0x4d54726b)
    ..setUint32(4, data.length);
  return (BytesBuilder(copy: false)
        ..add(header.buffer.asUint8List())
        ..add(data.takeBytes()))
      .takeBytes();
}

void _writeDelta(BytesBuilder output, int delta) {
  final bytes = [delta & 127];
  for (delta >>= 7; delta > 0; delta >>= 7) {
    bytes.add(128 | (delta & 127));
  }
  output.add(bytes.reversed.toList());
}
