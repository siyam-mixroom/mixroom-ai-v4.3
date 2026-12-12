import 'dart:convert';
import 'dart:typed_data';

import 'package:mixroom/helpers/midi_performance.dart';
import 'package:mixroom/helpers/standard_midi_file.dart';

/// Source-event ownership for an ordinary editable MIDI clip. The IDs are in
/// the order of the importer projection and remain useful after note edits.
typedef MidiPerformanceClipBinding = ({
  String clipId,
  int track,
  int channel,
  int? program,
  List<String> originalNoteIds,
  String? fallbackInstrumentId,
  bool rowOwnsVolume,
  bool rowOwnsPan,
});

/// The archived source for an import in the isolated development library.
/// Playback and export still read the editor's ordinary notes.
class MidiPerformanceImport {
  MidiPerformanceImport({
    required this.id,
    required this.bankSha256,
    this.bankId,
    this.bankVersion,
    required this.keepFileTiming,
    required this.projectionBpm,
    required this.performance,
    this.originalSmfBase64,
    required List<MidiPerformanceClipBinding> clips,
    Map<String, Object?>? persistedSource,
  }) : _persistedSource = persistedSource == null
           ? null
           : Map.unmodifiable(persistedSource),
       clips = List.unmodifiable([
         for (final clip in clips)
           (
             clipId: clip.clipId,
             track: clip.track,
             channel: clip.channel,
             program: clip.program,
             originalNoteIds: List<String>.unmodifiable(clip.originalNoteIds),
             fallbackInstrumentId: clip.fallbackInstrumentId,
             rowOwnsVolume: clip.rowOwnsVolume,
             rowOwnsPan: clip.rowOwnsPan,
           ),
       ]);

  static const projectKey = 'midiPerformanceImports';
  static const version = 1;
  static const maxImports = 8;
  static const maxNotes = 50000;
  static final _bankDigestPattern = RegExp(r'^[a-f0-9]{64}$');

  final Map<String, Object?>? _persistedSource;
  final String id;
  final String bankSha256;
  final String? bankId;
  final String? bankVersion;
  final bool keepFileTiming;
  final double projectionBpm;
  final MidiPerformance performance;
  final String? originalSmfBase64;
  final List<MidiPerformanceClipBinding> clips;

  Uint8List? originalSmfBytes() => _readOriginal(originalSmfBase64);

  static Uint8List? _readOriginal(Object? encoded) {
    if (encoded is! String ||
        encoded.length > ((maxArchivedMidiSourceBytes + 2) ~/ 3) * 4) {
      return null;
    }
    try {
      final bytes = base64Decode(encoded);
      if (bytes.length < 14 ||
          bytes.length > maxArchivedMidiSourceBytes ||
          ascii.decode(bytes.take(4).toList(), allowInvalid: true) != 'MThd') {
        return null;
      }
      return bytes;
    } on FormatException {
      return null;
    }
  }

  static bool _validId(Object? value) =>
      value is String && value.isNotEmpty && value.length <= 128;

  static MidiPerformanceImport? tryRead(Object? raw) {
    if (raw is! Map || raw['version'] != version) return null;
    final id = raw['id'];
    final digest = raw['bankSha256'];
    final bankId = raw['bankId'];
    final bankVersion = raw['bankVersion'];
    final keepFileTiming = raw['keepFileTiming'];
    final bpm = raw['projectionBpm'];
    final rawClips = raw['clips'];
    final original = raw['originalSmfBase64'];
    if (id is! String ||
        !_validId(id) ||
        digest is! String ||
        !_bankDigestPattern.hasMatch(digest) ||
        ((bankId != null || bankVersion != null) &&
            (!_validId(bankId) || !_validId(bankVersion))) ||
        keepFileTiming is! bool ||
        bpm is! num ||
        !bpm.isFinite ||
        bpm <= 0 ||
        rawClips is! List ||
        rawClips.isEmpty ||
        rawClips.length > 128) {
      return null;
    }
    if (original != null && _readOriginal(original) == null) return null;
    final performance = MidiPerformance.tryRead(raw['performance']);
    if (performance == null ||
        performance.events.isEmpty ||
        performance.events.any((event) => event.port != 0) ||
        (keepFileTiming && performance.conflictingMetadata)) {
      return null;
    }

    final clips = <MidiPerformanceClipBinding>[];
    final clipIds = <String>{};
    final noteIds = <String>{};
    for (final rawClip in rawClips) {
      if (rawClip is! Map) return null;
      final clipId = rawClip['clipId'];
      final track = rawClip['track'];
      final channel = rawClip['channel'];
      final program = rawClip['program'];
      final rawNotes = rawClip['originalNoteIds'];
      final instrument = rawClip['fallbackInstrumentId'];
      if (instrument != null &&
          (instrument is! String ||
              instrument.isEmpty ||
              instrument.length > 256)) {
        return null;
      }
      if (clipId is! String ||
          !_validId(clipId) ||
          !clipIds.add(clipId) ||
          track is! int ||
          track < 0 ||
          track >= 128 ||
          channel is! int ||
          channel < 1 ||
          channel > 16 ||
          (program != null &&
              (program is! int || program < 0 || program > 127)) ||
          rawNotes is! List ||
          rawNotes.isEmpty ||
          rawNotes.length > maxNotes - noteIds.length) {
        return null;
      }
      final ids = <String>[];
      for (final noteId in rawNotes) {
        if (noteId is! String || !_validId(noteId) || !noteIds.add(noteId)) {
          return null;
        }
        ids.add(noteId);
      }
      clips.add((
        clipId: clipId,
        track: track,
        channel: channel,
        program: program as int?,
        originalNoteIds: ids,
        fallbackInstrumentId: instrument as String?,
        rowOwnsVolume: rawClip['rowOwnsVolume'] == true,
        rowOwnsPan: rawClip['rowOwnsPan'] == true,
      ));
    }

    return MidiPerformanceImport(
      id: id,
      bankSha256: digest,
      bankId: bankId as String?,
      bankVersion: bankVersion as String?,
      keepFileTiming: keepFileTiming,
      projectionBpm: bpm.toDouble(),
      performance: performance,
      originalSmfBase64: original as String?,
      clips: clips,
      persistedSource: Map<String, Object?>.from(raw),
    );
  }

  Map<String, Object?> toJson() =>
      _persistedSource ??
      {
        'version': version,
        'id': id,
        'bankSha256': bankSha256,
        if (bankId != null) 'bankId': bankId,
        if (bankVersion != null) 'bankVersion': bankVersion,
        'keepFileTiming': keepFileTiming,
        'projectionBpm': projectionBpm,
        'performance': performance.toJson(),
        if (originalSmfBase64 != null) 'originalSmfBase64': originalSmfBase64,
        'clips': [
          for (final clip in clips)
            {
              'clipId': clip.clipId,
              'track': clip.track,
              'channel': clip.channel,
              'program': clip.program,
              'originalNoteIds': clip.originalNoteIds,
              if (clip.fallbackInstrumentId != null)
                'fallbackInstrumentId': clip.fallbackInstrumentId,
              if (clip.rowOwnsVolume) 'rowOwnsVolume': true,
              if (clip.rowOwnsPan) 'rowOwnsPan': true,
            },
        ],
      };
}
