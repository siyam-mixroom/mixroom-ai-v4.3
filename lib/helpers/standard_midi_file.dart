import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:juce_audio_engine/juce_audio_engine.dart';
import 'package:mixroom/ai/ai_gain_units.dart';
import 'package:mixroom/helpers/midi_performance.dart';
import 'package:mixroom/models/models.dart';
import 'package:path/path.dart' as p;

const midiFileExtensions = ['mid', 'midi'];
const maxArchivedMidiSourceBytes = 64 * 1024;
const _maxBytes = 8 * 1024 * 1024;
const _maxNotes = 50000;
const _maxTick = 0x0fffffff;
const _defaultExportPpq = 9600;

bool isStandardMidiPath(String path) =>
    midiFileExtensions.any((ext) => p.extension(path).toLowerCase() == '.$ext');

class MidiFileException implements Exception {
  const MidiFileException(this.message);
  final String message;
}

class MidiInitialMix {
  const MidiInitialMix({
    required this.volume,
    required this.pan,
    required this.events,
  });

  final int? volume;
  final int? pan;
  final int events;

  static MidiInitialMix? fromJson(Object? json) {
    if (json is! Map) return null;
    int? controller(Object? value) =>
        value is int && value >= 0 && value <= 127 ? value : null;
    final volume = controller(json['volume']);
    final pan = controller(json['pan']);
    final events = json['events'];
    if (events is! int || events <= 0 || (volume == null && pan == null)) {
      return null;
    }
    return MidiInitialMix(volume: volume, pan: pan, events: events);
  }

  double? get gainUi {
    final value = volume;
    if (value == null) return null;
    if (value == 0) return 0;
    return rowGainDbToUi(40 * math.log(value / 127) / math.ln10);
  }

  double? get panUi {
    final value = pan;
    if (value == null) return null;
    return 0.5 + (value - 64) / (value <= 64 ? 128 : 126);
  }
}

class MidiFilePart {
  MidiFilePart._({
    required this.name,
    required this.sourceTrack,
    required this.channel,
    required this.program,
    required this.endBeat,
    required this.initialMix,
    required this.notes,
  });

  MidiFilePart.fromJson(Map<String, dynamic> data, int ppq)
    : name = data['name'] as String,
      sourceTrack = data['track'] as int,
      channel = data['channel'] as int,
      program = (data['program'] as int) < 0 ? null : data['program'] as int,
      endBeat = (data['end'] as int) / ppq,
      initialMix = MidiInitialMix.fromJson(data['initialMix']),
      notes = List.unmodifiable([
        for (final (index, List<dynamic> note)
            in (data['notes'] as List).indexed)
          MidiNote(
            id: 'smf_${data['track']}_${data['channel']}_${data['program']}_$index',
            pitch: note[0] as int,
            startBeat: (note[1] as int) / ppq,
            lengthBeats: (note[2] as int) / ppq,
            velocity: (note[3] as int) / 127,
            midiChannel: data['channel'] as int,
            midiProgram: (data['program'] as int) < 0
                ? null
                : data['program'] as int,
            midiFilePpq: ppq,
          ),
      ]);

  final String name;
  final int sourceTrack;
  final int channel;
  final int? program;
  final double endBeat;
  final MidiInitialMix? initialMix;
  final List<MidiNote> notes;

  String get requestedSound => generalMidiSoundName(channel, program);

  String? get exactBundledInstrument => channel == 10
      ? null
      : switch (program) {
          9 when notes.every((note) => note.pitch >= 67 && note.pitch <= 96) =>
            'sfz.vsco.glockenspiel',
          45 when notes.every((note) => note.pitch >= 55 && note.pitch <= 86) =>
            'sfz.vsco.violin_ens_pizz',
          _ => null,
        };

  /// Project the original clock into ordinary editor beats at import.
  /// The returned notes keep their original channel and program. Export can
  /// use its normal high resolution for the projected beats.
  MidiFilePart preserveTiming(MidiPerformance performance, double projectBpm) {
    if (performance.conflictingMetadata ||
        !projectBpm.isFinite ||
        projectBpm <= 0) {
      throw const MidiFileException('The source MIDI timing is unavailable.');
    }
    double projectBeat(double sourceBeat) =>
        performance.secondsAtTick((sourceBeat * performance.ppq).round()) *
        projectBpm /
        60;
    return MidiFilePart._(
      name: name,
      sourceTrack: sourceTrack,
      channel: channel,
      program: program,
      endBeat: projectBeat(endBeat),
      initialMix: initialMix,
      notes: List.unmodifiable([
        for (final note in notes)
          MidiNote(
            id: note.id,
            pitch: note.pitch,
            startBeat: projectBeat(note.startBeat),
            lengthBeats:
                projectBeat(note.startBeat + note.lengthBeats) -
                projectBeat(note.startBeat),
            velocity: note.velocity,
            midiChannel: note.midiChannel,
            midiProgram: note.midiProgram,
          ),
      ]),
    );
  }
}

class MidiFilePreview {
  MidiFilePreview.fromJson(Map<String, dynamic> data, {this.originalSmfBase64})
    : parts = List.unmodifiable([
        for (final part in data['parts'] as List)
          MidiFilePart.fromJson(
            part as Map<String, dynamic>,
            data['ppq'] as int,
          ),
      ]),
      durationSeconds = (data['duration'] as num).toDouble(),
      bpm = (data['tempo'] as num).toDouble(),
      numerator = data['numerator'] as int,
      denominator = data['denominator'] as int,
      hasMapChanges = data['mapChanges'] as bool,
      incompleteNotes = data['unmatched'] as int,
      ignoredEvents = data['ignored'] as int,
      performance = MidiPerformance.tryRead(data['performance']);

  final List<MidiFilePart> parts;
  final double durationSeconds;
  final double bpm;
  final int numerator;
  final int denominator;
  final bool hasMapChanges;
  final int incompleteNotes;
  final int ignoredEvents;
  final MidiPerformance? performance;
  final String? originalSmfBase64;

  int get musicalTrackCount =>
      parts.map((part) => part.sourceTrack).toSet().length;
}

String generalMidiSoundName(int channel, int? program) => channel == 10
    ? 'General MIDI drums'
    : switch (program) {
        0 => 'Acoustic Grand Piano',
        8 => 'Celesta',
        9 => 'Glockenspiel',
        32 => 'Acoustic Bass',
        45 => 'Pizzicato Strings',
        48 => 'String Ensemble',
        final int value => 'GM program ${value + 1}',
        null => 'Default General MIDI piano',
      };

Future<MidiFilePreview> readStandardMidiFile(
  String path, {
  bool includePerformance = false,
  bool includeOriginal = false,
}) async {
  if (!isStandardMidiPath(path)) {
    throw const MidiFileException('Choose a .mid or .midi file.');
  }
  final input = await Isolate.run(() async {
    final file = File(path);
    if (await FileSystemEntity.type(path) != FileSystemEntityType.file) {
      throw const MidiFileException('That MIDI file is unavailable.');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in file.openRead(0, _maxBytes + 1)) {
      bytes.add(chunk);
    }
    if (bytes.length > _maxBytes) {
      throw const MidiFileException('MIDI files are limited to 8 MiB.');
    }
    return bytes.takeBytes();
  });
  final output = await JuceAudioEngine.processStandardMidiFile(
    input,
    importing: true,
    includePerformance: includePerformance,
  );
  return Isolate.run(() {
    final data = _decodeMidiResponse(output);
    return MidiFilePreview.fromJson(
      data,
      originalSmfBase64:
          includeOriginal && input.length <= maxArchivedMidiSourceBytes
          ? base64Encode(input)
          : null,
    );
  });
}

Map<String, dynamic> _decodeMidiResponse(Uint8List? output) {
  if (output == null || output.isEmpty) {
    throw const MidiFileException('The MIDI file could not be processed.');
  }
  final data = jsonDecode(utf8.decode(output)) as Map<String, dynamic>;
  final error = data['error'];
  if (error is String) throw MidiFileException(error);
  return data;
}

class MidiExportClip {
  const MidiExportClip({
    this.program,
    required this.offsetBeat,
    required this.trimStartBeat,
    required this.trimEndBeat,
    required this.notes,
    this.projectBeatsPerSourceBeat = 1,
  });

  final double offsetBeat;
  final int? program;
  final double trimStartBeat;
  final double trimEndBeat;
  final List<MidiNote> notes;
  final double projectBeatsPerSourceBeat;
}

class MidiExportTrack {
  const MidiExportTrack({
    required this.name,
    required this.defaultChannel,
    required this.clips,
  });

  final String name;
  final int defaultChannel;
  final List<MidiExportClip> clips;
}

Future<Uint8List> buildStandardMidiFile(
  List<MidiExportTrack> tracks, {
  required double bpm,
  required int numerator,
  required int denominator,
}) async {
  final input = await Isolate.run(
    () => Uint8List.fromList(
      utf8.encode(
        jsonEncode(
          prepareMidiExport(
            tracks,
            bpm: bpm,
            numerator: numerator,
            denominator: denominator,
          ),
        ),
      ),
    ),
  );
  final result = await JuceAudioEngine.processStandardMidiFile(
    input,
    importing: false,
  );
  if (result == null ||
      result.length < 4 ||
      ascii.decode(result.take(4).toList(), allowInvalid: true) != 'MThd') {
    _decodeMidiResponse(result);
    throw const MidiFileException('The MIDI file could not be encoded.');
  }
  return result;
}

/// Convert visible clip material to absolute export ticks. Notes outside the
/// trim window are omitted, and notes at a trim boundary are clipped there.
Map<String, dynamic> prepareMidiExport(
  List<MidiExportTrack> tracks, {
  required double bpm,
  required int numerator,
  required int denominator,
}) {
  final divisions = {
    for (final track in tracks)
      for (final clip in track.clips)
        for (final note in clip.notes)
          if (note.midiFilePpq case final int ppq) ppq,
  };
  var ppq = divisions.isEmpty ? _defaultExportPpq : 1;
  for (final division in divisions) {
    ppq = ppq ~/ ppq.gcd(division) * division;
    if (ppq > 32767) {
      ppq = _defaultExportPpq;
      break;
    }
  }
  // Keep exact source ticks and give edited/new notes sufficiently fine timing.
  if (ppq < _defaultExportPpq) ppq *= (_defaultExportPpq ~/ ppq);

  int tick(double beat) {
    final value = beat * ppq;
    if (!value.isFinite || value < 0 || value > _maxTick) {
      throw const MidiFileException(
        'The MIDI timeline is too long or invalid.',
      );
    }
    return value.round();
  }

  final output = <Map<String, dynamic>>[];
  var total = 0;
  for (final track in tracks) {
    final notes = <List<int>>[];
    var end = 0;
    for (final clip in track.clips) {
      if (clip.notes.isEmpty) continue;
      final duration = clip.trimEndBeat - clip.trimStartBeat;
      if (duration <= 0) continue;
      int projectTick(double sourceBeat) => tick(
        clip.offsetBeat +
            (sourceBeat - clip.trimStartBeat) * clip.projectBeatsPerSourceBeat,
      );
      end = math.max(end, projectTick(clip.trimEndBeat));
      for (final note in clip.notes) {
        final start = math.max(note.startBeat, clip.trimStartBeat);
        final stop = math.min(
          note.startBeat + note.lengthBeats,
          clip.trimEndBeat,
        );
        if (stop <= start || note.velocity <= 0) continue;
        final first = projectTick(start);
        final next = projectTick(stop);
        if (next <= first) {
          throw const MidiFileException(
            'A MIDI note is shorter than the export timing resolution.',
          );
        }
        if (++total > _maxNotes) {
          throw const MidiFileException(
            'MIDI export is limited to 50,000 notes.',
          );
        }
        notes.add([
          note.pitch,
          first,
          next,
          (note.velocity * 127).round().clamp(1, 127),
          note.midiChannel ?? track.defaultChannel,
          clip.program ?? note.midiProgram ?? -1,
        ]);
      }
    }
    if (notes.isEmpty) continue;
    notes.sort(
      (a, b) => a[1] == b[1] ? a[2].compareTo(b[2]) : a[1].compareTo(b[1]),
    );
    output.add({'name': track.name, 'end': end, 'notes': notes});
  }
  if (output.isEmpty) {
    throw const MidiFileException(
      'There are no audible MIDI notes in this selection.',
    );
  }
  if (output.length > 127) {
    throw const MidiFileException(
      'MIDI export is limited to 127 musical tracks.',
    );
  }
  return {
    'ppq': ppq,
    'tempo': (60000000 / bpm).round(),
    'numerator': numerator,
    'denominator': denominator,
    'tracks': output,
  };
}

/// Stage in a sibling directory so errors leave an existing destination intact.
Future<void> writeStandardMidiFile(
  String path,
  Uint8List bytes, {
  required bool overwrite,
}) async {
  final file = File(path);
  final staging = await file.parent.createTemp('.mixroom-midi-');
  var reserved = false;
  try {
    final pending = await File(p.join(staging.path, 'export.mid'))
        .writeAsBytes(bytes, flush: true);
    if (!overwrite) {
      // Lock out a file created since the user chose their destination.
      await file.create(exclusive: true);
      reserved = true;
    }
    await pending.rename(file.path);
    reserved = false;
  } finally {
    if (reserved) await file.delete();
    await staging.delete(recursive: true);
  }
}
