/// The definition of a decoded Standard MIDI File performance. This data is
/// independent of the fallback instrument and timing of ordinary MIDI clips.
class MidiPerformance {
  MidiPerformance._({
    required this.format,
    required this.ppq,
    required this.endTick,
    required this.events,
    required this.tempos,
    required this.meters,
    required this.markers,
    required this.unsupportedDeviceMessages,
    required this.conflictingMetadata,
    required this.unmatchedNotes,
  }) : _tempoPoints = _buildTempoPoints(ppq, tempos);

  static const version = 1;
  static const maxEvents = 100000;
  static const maxTick = 0x0fffffff;

  final int format;
  final int ppq;
  final int endTick;
  final List<MidiPerformanceEvent> events;
  final List<({int tick, int microsecondsPerQuarter})> tempos;
  final List<({int tick, int numerator, int denominator})> meters;
  final List<({int tick, int track, String name})> markers;
  final int unsupportedDeviceMessages;
  final bool conflictingMetadata;
  final int unmatchedNotes;
  final List<({int tick, double seconds, double secondsPerTick})> _tempoPoints;

  int get eventCount =>
      events.length + tempos.length + meters.length + markers.length;

  /// An unsupported revision or bounded payload leaves ordinary import usable.
  static MidiPerformance? tryRead(Object? raw) {
    if (raw is! Map || raw['version'] != version || raw['limited'] != false) {
      return null;
    }
    try {
      int value(Object? input, int low, int high) {
        if (input is! int || input < low || input > high) {
          throw const FormatException('Invalid MIDI performance value.');
        }
        return input;
      }

      Iterable<List<Object?>> rows(Object? raw, int width, int limit) sync* {
        if (raw is! List || raw.length > limit) {
          throw const FormatException('Invalid MIDI performance list.');
        }
        for (final row in raw) {
          if (row is! List || row.length != width) {
            throw const FormatException('Invalid MIDI performance event.');
          }
          yield row.cast<Object?>();
        }
      }

      final endTick = value(raw['endTick'], 1, maxTick);
      final ppq = value(raw['ppq'], 1, 32767);
      var previousEventTick = 0;
      final events = [
        for (final row in rows(raw['events'], 6, maxEvents))
          MidiPerformanceEvent(
            tick: previousEventTick = value(row[0], previousEventTick, endTick),
            track: value(row[1], 0, 127),
            port: value(row[2], 0, 127),
            status: value(row[3], 0x80, 0xf0),
            data1: value(row[4], 0, 127),
            data2: value(row[5], 0, 127),
          ),
      ];
      var previousTempoTick = -1;
      final tempos = [
        for (final row in rows(raw['tempos'], 2, maxEvents))
          (
            tick: previousTempoTick = value(
              row[0],
              previousTempoTick + 1,
              endTick,
            ),
            microsecondsPerQuarter: value(row[1], 1, 0xffffff),
          ),
      ];
      var previousMeterTick = -1;
      final meters = [
        for (final row in rows(raw['meters'], 3, maxEvents))
          (
            tick: previousMeterTick = value(
              row[0],
              previousMeterTick + 1,
              endTick,
            ),
            numerator: value(row[1], 1, 255),
            denominator: value(row[2], 1, 128),
          ),
      ];
      String markerName(Object? raw) {
        if (raw is! String || raw.length > 320) {
          throw const FormatException('Invalid MIDI marker name.');
        }
        return raw;
      }

      return MidiPerformance._(
        format: value(raw['format'], 0, 1),
        ppq: ppq,
        endTick: endTick,
        events: List.unmodifiable(events),
        tempos: List.unmodifiable(tempos),
        meters: List.unmodifiable(meters),
        markers: List.unmodifiable([
          for (final row in rows(raw['markers'], 3, 512))
            (
              tick: value(row[0], 0, endTick),
              track: value(row[1], 0, 127),
              name: markerName(row[2]),
            ),
        ]),
        unsupportedDeviceMessages: value(
          raw['unsupportedDeviceMessages'],
          0,
          200000,
        ),
        conflictingMetadata: raw['conflictingMetadata'] as bool,
        unmatchedNotes: value(raw['unmatchedNotes'], 0, 200000),
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  double tickAtSeconds(double seconds) {
    var low = 0;
    var high = _tempoPoints.length;
    while (high - low > 1) {
      final middle = (low + high) ~/ 2;
      if (_tempoPoints[middle].seconds > seconds) {
        high = middle;
      } else {
        low = middle;
      }
    }
    final point = _tempoPoints[low];
    return point.tick + (seconds - point.seconds) / point.secondsPerTick;
  }

  double secondsAtTick(int tick, {double? projectBpm}) {
    if (projectBpm != null) {
      if (!projectBpm.isFinite || projectBpm <= 0) {
        throw ArgumentError.value(projectBpm, 'projectBpm');
      }
      return (tick / ppq) * 60 / projectBpm;
    }

    var low = 0;
    var high = _tempoPoints.length;
    while (low + 1 < high) {
      final middle = low + (high - low) ~/ 2;
      if (_tempoPoints[middle].tick > tick) {
        high = middle;
      } else {
        low = middle;
      }
    }
    final point = _tempoPoints[low];
    return point.seconds + (tick - point.tick) * point.secondsPerTick;
  }

  static List<({int tick, double seconds, double secondsPerTick})>
  _buildTempoPoints(
    int ppq,
    List<({int tick, int microsecondsPerQuarter})> tempos,
  ) {
    var previous = (tick: 0, seconds: 0.0, secondsPerTick: .5 / ppq);
    final points = [previous];
    for (final change in tempos) {
      final seconds =
          previous.seconds +
          (change.tick - previous.tick) * previous.secondsPerTick;
      previous = (
        tick: change.tick,
        seconds: seconds,
        secondsPerTick: change.microsecondsPerQuarter / (ppq * 1000000),
      );
      points.add(previous);
    }
    return List.unmodifiable(points);
  }

  Map<String, Object?> toJson() => {
    'version': version,
    'limited': false,
    'format': format,
    'ppq': ppq,
    'endTick': endTick,
    'events': [
      for (final event in events)
        [
          event.tick,
          event.track,
          event.port,
          event.status,
          event.data1,
          event.data2,
        ],
    ],
    'tempos': [
      for (final tempo in tempos) [tempo.tick, tempo.microsecondsPerQuarter],
    ],
    'meters': [
      for (final meter in meters)
        [meter.tick, meter.numerator, meter.denominator],
    ],
    'markers': [
      for (final marker in markers) [marker.tick, marker.track, marker.name],
    ],
    'unsupportedDeviceMessages': unsupportedDeviceMessages,
    'conflictingMetadata': conflictingMetadata,
    'unmatchedNotes': unmatchedNotes,
  };
}

class MidiPerformanceEvent {
  const MidiPerformanceEvent({
    required this.tick,
    required this.track,
    required this.port,
    required this.status,
    required this.data1,
    required this.data2,
  });

  final int tick;
  final int track;
  final int port;
  final int status;
  final int data1;
  final int data2;
}
