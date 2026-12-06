"""Independently read back the files emitted by midi_performance_export_test.dart."""

from pathlib import Path
import sys

import mido


def main(directory: Path) -> None:
    source = mido.MidiFile(directory / "edited-source.mid")
    assert source.ticks_per_beat == 9600
    conductor, lane = source.tracks
    assert [m.tempo for m in conductor if m.type == "set_tempo"] == [500000, 1000000]
    assert [(m.numerator, m.denominator) for m in conductor if m.type == "time_signature"] == [
        (4, 4), (7, 8)
    ]
    assert [m.value for m in lane if m.type == "control_change" and m.control == 7] == [85]
    assert [m.value for m in lane if m.type == "control_change" and m.control == 64] == [127, 0]
    note = next(m for m in lane if m.type == "note_on")
    assert (note.note, note.velocity, note.channel) == (76, 102, 3)
    assert next(m for m in lane if m.type == "pitchwheel").pitch == 1280
    assert abs(source.length - 1.7) < 0.001

    mixed = mido.MidiFile(directory / "edited-mixed.mid")
    assert len(mixed.tracks) == 3
    assert [m.tempo for m in mixed.tracks[0] if m.type == "set_tempo"] == [666667]
    assert len({next(m.channel for m in track if m.type == "note_on") for track in mixed.tracks[1:]}) == 2
    print("Mido verified edited notes, trim state, tempo, meter, bend and channel remapping.")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
