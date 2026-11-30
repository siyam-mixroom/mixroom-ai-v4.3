import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:juce_audio_engine/juce_audio_engine.dart';
import 'package:mixroom/models/models.dart';
import 'package:path/path.dart' as p;

const midiFileExtensions = ['mid', 'midi'];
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

class MidiFilePart {
  MidiFilePart.fromJson(Map<String, dynamic> data, int ppq)
    : name = data['name'] as String,
      sourceTrack = data['track'] as int,
      channel = data['channel'] as int,
      program = (data['program'] as int) < 0 ? null : data['program'] as int,
      endBeat = (data['end'] as int) / ppq,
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
  final List<MidiNote> notes;
}

class MidiFilePreview {
  MidiFilePreview.fromJson(Map<String, dynamic> data)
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
      ignoredEvents = data['ignored'] as int;

  final List<MidiFilePart> parts;
  final double durationSeconds;
  final double bpm;
  final int numerator;
  final int denominator;
  final bool hasMapChanges;
  final int incompleteNotes;
  final int ignoredEvents;

  int get musicalTrackCount =>
      parts.map((part) => part.sourceTrack).toSet().length;
}

Future<MidiFilePreview> readStandardMidiFile(String path) async {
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
  );
  return Isolate.run(() {
    final data = _decodeMidiResponse(output);
    return MidiFilePreview.fromJson(data);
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
    required this.offsetBeat,
    required this.trimStartBeat,
    required this.trimEndBeat,
    required this.notes,
  });

  final double offsetBeat;
  final double trimStartBeat;
  final double trimEndBeat;
  final List<MidiNote> notes;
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
      end = math.max(end, tick(clip.offsetBeat + duration));
      for (final note in clip.notes) {
        final start = math.max(note.startBeat, clip.trimStartBeat);
        final stop = math.min(
          note.startBeat + note.lengthBeats,
          clip.trimEndBeat,
        );
        if (stop <= start || note.velocity <= 0) continue;
        final first = tick(clip.offsetBeat + (start - clip.trimStartBeat));
        final next = tick(clip.offsetBeat + (stop - clip.trimStartBeat));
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
          note.midiProgram ?? -1,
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
