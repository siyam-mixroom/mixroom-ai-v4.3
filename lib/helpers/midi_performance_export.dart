import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:mixroom/helpers/midi_performance.dart';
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

typedef _Event = ({double seconds, int priority, int order, List<int> bytes});

const _maxEvents = MidiPerformance.maxEvents;

Uint8List buildEditedMidiPerformanceFile(
  List<MidiPerformanceExportClip> clips, {
  required double bpm,
  required int numerator,
  required int denominator,
}) {
  if (clips.isEmpty ||
      clips.length > 16 ||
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

  final clock = _ExportClock(clips, bpm);
  final tracks = <Uint8List>[
    _encodeTrack(clock.temposAndMeters(numerator, denominator), clock.tick),
  ];
  final used = <int>{};
  var eventCount = 0;
  for (final clip in clips) {
    final preferred = clip.drums ? 9 : (clip.binding?.channel ?? 1) - 1;
    var channel = preferred;
    if (!clip.drums && (channel == 9 || used.contains(channel))) {
      channel = List.generate(
        16,
        (index) => index,
      ).indexWhere((value) => value != 9 && !used.contains(value));
    }
    if (channel < 0 || !used.add(channel)) {
      throw const MidiFileException(
        'This selection needs independent MIDI output channels. Export fewer clips together.',
      );
    }

    final events = _projectClip(clip, channel, clock.tick);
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
    if (map == null || seconds < origin)
      return (seconds * bpm * ppq / 60).round();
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
          priority: 0,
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

List<_Event> _projectClip(
  MidiPerformanceExportClip clip,
  int channel,
  int Function(double) tick,
) {
  final start = clip.trimSec;
  final end = start + clip.lengthSec;
  if (!start.isFinite ||
      start < 0 ||
      !end.isFinite ||
      end <= start ||
      !clip.startSec.isFinite ||
      clip.startSec < 0 ||
      !clip.noteBpm.isFinite ||
      clip.noteBpm <= 0) {
    throw const MidiFileException('The MIDI clip has invalid timing.');
  }

  final events = <_Event>[];
  void add(double sourceSeconds, int priority, List<int> bytes) {
    final at =
        clip.startSec + (sourceSeconds - start).clamp(0.0, clip.lengthSec);
    events.add((
      seconds: at,
      priority: priority,
      order: events.length,
      bytes: bytes,
    ));
  }

  final archive = clip.archive;
  final binding = clip.binding;
  var pedalDown = false;
  var heldSince = double.infinity;
  if (archive != null && binding != null) {
    final source = archive.performance;
    if (source.unsupportedDeviceMessages != 0 ||
        source.conflictingMetadata ||
        source.unmatchedNotes != 0) {
      throw const MidiFileException(
        'This source contains MIDI events that cannot be exported faithfully.',
      );
    }
    for (final event in source.events) {
      final kind = event.status & 0xf0;
      if (kind == 0x80 ||
          kind == 0x90 ||
          (kind != 0xf0 && (event.status & 15) != binding.channel - 1))
        continue;
      final seconds = source.secondsAtTick(
        event.tick,
        projectBpm: archive.keepFileTiming ? null : clip.noteBpm,
      );
      if (seconds >= end) break;
      final messages = kind == 0xf0
          ? [
              [0xb0 | channel, 120, 0],
              [0xb0 | channel, 121, 0],
              [0xb0 | channel, 64, 0],
              [0xb0 | channel, 7, 100],
              [0xe0 | channel, 0, 64],
              [0xc0 | channel, 0],
            ]
          : [
              [
                kind | channel,
                event.data1,
                if (kind != 0xc0 && kind != 0xd0) event.data2,
              ],
            ];
      for (final message in messages) {
        add(seconds, seconds < start ? 1 : 3, message);
      }
      if (seconds < start) {
        if (kind == 0xf0 || (kind == 0xb0 && event.data1 == 121)) {
          pedalDown = false;
          heldSince = double.infinity;
        }
        if (kind == 0xb0 && event.data1 == 64) {
          final down = event.data2 >= 64;
          if (down && !pedalDown) heldSince = seconds;
          pedalDown = down;
        }
        if (kind == 0xb0 && (event.data1 == 120 || event.data1 == 123)) {
          heldSince = seconds;
        }
      }
    }
  } else {
    final programs = clip.notes
        .map((note) => note.midiProgram)
        .whereType<int>()
        .toSet();
    if (programs.length > 1) {
      throw const MidiFileException(
        'This editable clip has conflicting program assignments.',
      );
    }
    if (programs.isNotEmpty) add(start, 1, [0xc0 | channel, programs.single]);
  }

  final notes = clip.notes.toList()
    ..sort((a, b) => a.startBeat.compareTo(b.startBeat));
  final previousEnds = <int, double>{};
  var audible = 0;
  for (final note in notes) {
    final on = note.startBeat * 60 / clip.noteBpm;
    final off = on + note.lengthBeats * 60 / clip.noteBpm;
    if (!on.isFinite ||
        !off.isFinite ||
        on < 0 ||
        off <= on ||
        !note.velocity.isFinite ||
        note.pitch < 0 ||
        note.pitch > 127) {
      throw const MidiFileException('An edited MIDI note has invalid data.');
    }
    if (on >= end || note.velocity <= 0) continue;
    if (off <= start && (!pedalDown || off < heldSince)) continue;

    final first = math.max(start, on);
    final last = math.max(start, math.min(end, off));
    if ((previousEnds[note.pitch] ?? 0) > last + 1e-7) {
      throw const MidiFileException(
        'Overlapping notes of the same pitch cannot retain their release order.',
      );
    }
    if (last > first &&
        tick(clip.startSec + last - start) <=
            tick(clip.startSec + first - start)) {
      throw const MidiFileException(
        'An edited note is shorter than the MIDI clock resolution.',
      );
    }
    previousEnds[note.pitch] = last;
    final velocity = (note.velocity * 127).round().clamp(1, 127);
    add(first, 4, [0x90 | channel, note.pitch, velocity]);
    add(last, last == first ? 5 : 2, [0x80 | channel, note.pitch, 0]);
    ++audible;
  }
  if (audible == 0)
    throw const MidiFileException(
      'There are no audible notes in this selection.',
    );
  add(end, 6, [0xb0 | channel, 120, 0]);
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
    final priority = left.priority.compareTo(right.priority);
    return priority == 0 ? left.order.compareTo(right.order) : priority;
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
