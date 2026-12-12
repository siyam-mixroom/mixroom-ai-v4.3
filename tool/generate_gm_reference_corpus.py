"""Generate synthetic MIDI for repeatable SoundFont comparisons."""

import argparse
from pathlib import Path

import mido

SCENARIOS = {
    "acoustic": ([0, 24, 32], 12),
    "orchestral": ([45, 48, 60, 68, 9], 12),
    "electronic": ([38, 81, 89, 96], 12),
    "dense": ([0, 4, 9, 16, 24, 33, 45, 48, 56, 60, 68, 73, 81, 89, 96], 16),
}
CHANNELS = [channel for channel in range(16) if channel != 9]
SCALE = [0, 2, 4, 5, 7, 9, 11]


def pitches_for_beat(beat: int, part: int, dense: bool) -> list[int]:
    root = [0, 5, 7, 0][(beat // 4) % 4]
    if part == 1:
        return [43 + root]
    if dense or part == 0:
        return [55 + root, 59 + root, 62 + root]
    return [62 + root + SCALE[(beat + part) % len(SCALE)]]


def append_note_group(
    track: mido.MidiTrack,
    channel: int,
    pitches: list[int],
    velocity: int,
    rest_ticks: int,
    hold_ticks: int,
) -> None:
    for index, pitch in enumerate(pitches):
        track.append(
            mido.Message(
                "note_on",
                channel=channel,
                note=pitch,
                velocity=velocity,
                time=rest_ticks if index == 0 else 0,
            )
        )
    for index, pitch in enumerate(pitches):
        track.append(
            mido.Message(
                "note_off",
                channel=channel,
                note=pitch,
                time=hold_ticks if index == 0 else 0,
            )
        )


def build_fixture(name: str, programs: list[int], bars: int) -> mido.MidiFile:
    midi = mido.MidiFile(type=1, ticks_per_beat=480)
    conductor = midi.add_track()
    conductor.append(mido.MetaMessage("set_tempo", tempo=500000))
    conductor.append(mido.MetaMessage("time_signature", numerator=4, denominator=4))
    conductor.append(mido.MetaMessage("set_tempo", tempo=600000, time=bars * 960))
    dense = name == "dense"
    for part, program in enumerate(programs):
        channel = CHANNELS[part]
        track = midi.add_track()
        track.append(mido.Message("program_change", channel=channel, program=program))
        track.append(
            mido.Message(
                "control_change", channel=channel, control=7, value=65 if dense else 95
            )
        )
        pan = 24 + part * 73 // max(1, len(programs) - 1)
        track.append(
            mido.Message("control_change", channel=channel, control=10, value=pan)
        )
        for beat in range(bars * 4):
            append_note_group(
                track,
                channel,
                pitches_for_beat(beat, part, dense),
                velocity=65 + (beat + part) % 17,
                rest_ticks=80 if beat else 0,
                hold_ticks=400,
            )
    drums = midi.add_track()
    for beat in range(bars * 4):
        pitch = 36 if beat % 2 == 0 else 38
        append_note_group(
            drums,
            9,
            [pitch],
            velocity=60,
            rest_ticks=360 if beat else 0,
            hold_ticks=120,
        )
    return midi


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "directory", type=Path, help="New directory for synthetic MIDI files"
    )
    output = parser.parse_args().directory
    output.mkdir(parents=True, exist_ok=False)
    for name, (programs, bars) in SCENARIOS.items():
        build_fixture(name, programs, bars).save(output / f"{name}.mid")


if __name__ == "__main__":
    main()
