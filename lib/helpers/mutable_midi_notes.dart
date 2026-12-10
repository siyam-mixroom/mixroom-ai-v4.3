import 'package:mixroom/models/models.dart';

List<MidiNote> copyMidiNotesForEditing(Iterable<MidiNote> notes) {
  return notes.map((note) => note.copy()).toList(growable: true);
}

/// Recover per-note interchange metadata omitted by the AI wire format.
List<MidiNote> reconcileMidiReplacement(List<MidiNote> source, List<MidiNote> replacement) {
  final exact = <(int, double, double, double), List<MidiNote>>{};
  for (final n in source.reversed) {
    (exact[(n.pitch, n.startBeat, n.lengthBeats, n.velocity)] ??= []).add(n);
  }

  final result = List<MidiNote?>.filled(replacement.length, null);
  final pending = <(int, double), List<int>>{};
  for (final (i, n) in replacement.indexed) {
    final matches = exact[(n.pitch, n.startBeat, n.lengthBeats, n.velocity)];
    if (matches != null && matches.isNotEmpty) {
      result[i] = matches.removeLast().copy();
    } else {
      (pending[(n.pitch, n.startBeat)] ??= []).add(i);
    }
  }

  final unused = <(int, double), List<MidiNote>>{};
  for (final n in exact.values.expand((notes) => notes)) {
    (unused[(n.pitch, n.startBeat)] ??= []).add(n);
  }
  for (final entry in pending.entries) {
    final candidates = unused[entry.key];
    for (final i in entry.value) {
      final n = replacement[i];
      // Only inherit identity for an unambiguous duration or velocity edit.
      result[i] = candidates?.length == 1 && entry.value.length == 1
          ? (candidates!.single.copy()
            ..lengthBeats = n.lengthBeats
            ..velocity = n.velocity)
          : n.copy();
    }
  }
  return result.cast<MidiNote>();
}
