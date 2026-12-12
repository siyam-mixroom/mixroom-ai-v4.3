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

    channel_mode = mido.MidiFile(directory / "edited-channel-mode.mid")
    assert len(channel_mode.tracks) == 3
    all_channels = set()
    for lane in channel_mode.tracks[1:]:
        program = 0
        absolute = 0
        attacks = []
        releases = []
        controls = []
        for message in lane:
            absolute += message.time
            if message.type == "program_change":
                program = message.program
            elif message.type == "note_on":
                attacks.append((absolute, message.note, message.velocity, program))
                all_channels.add(message.channel)
            elif message.type == "note_off":
                releases.append((absolute, message.note))
            elif message.type == "control_change":
                controls.append((absolute, message.control, message.value))
        zero = attacks[0][0]
        assert attacks == [(zero, 64, 89, 9), (zero, 60, 102, 24), (zero + 7200, 60, 64, 40)]
        assert releases == [(zero, 64), (zero, 60), (zero + 12960, 60)]
        assert (zero, 11, 63) in controls
        assert (zero, 1, 17) in controls
        assert (zero + 4800, 64, 0) in controls
        assert any(m.type == "pitchwheel" and m.pitch == 1280 for m in lane)
    assert len(all_channels) == 2
    print("Mido verified trim, controller releases, held programs, note lengths, tempo and channel isolation.")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
