import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/mutable_midi_notes.dart';
import 'package:mixroom/models/models.dart';

void main() {
  test('copied empty MIDI state remains growable for the next take', () {
    final notes = copyMidiNotesForEditing(const <MidiNote>[]);

    notes.add(
      MidiNote(
        id: 'recorded-note',
        pitch: 60,
        velocity: 0.8,
        startBeat: 0,
        lengthBeats: 1,
      ),
    );

    expect(notes, hasLength(1));
  });

  test('copy does not alias notes from undo state', () {
    final source = MidiNote(
      id: 'source-note',
      pitch: 60,
      velocity: 0.8,
      startBeat: 0,
      lengthBeats: 1,
    );

    final notes = copyMidiNotesForEditing(<MidiNote>[source]);

    expect(notes.single, isNot(same(source)));
  });

  test('replacement retains imported identities for exact and unambiguous hits', () {
    MidiNote hit(String id, int channel, double velocity) => MidiNote(
        id: id, midiChannel: channel, midiProgram: 5, midiFilePpq: 960,
        pitch: 42, startBeat: .241, lengthBeats: .018, velocity: velocity);
    final source = [hit('a', 10, .8), hit('b', 11, .6), hit('c', 10, .8)];
    final result = reconcileMidiReplacement(source, [
      hit('new-b', 1, .7), hit('new-a', 1, .8), hit('new-c', 1, .8),
    ]);
    expect(result.map((n) => n.id), ['b', 'a', 'c']);
    expect(result.first.toJson(), (source[1].copy()..velocity = .7).toJson());
    expect(source[1].velocity, .6);
    expect(result[1].toJson(), source[0].toJson());
    expect(result[2].toJson(), source[2].toJson());
    final ambiguous = reconcileMidiReplacement(source, [hit('new', 1, .4)]);
    expect(ambiguous.single.id, 'new');
  });
}
