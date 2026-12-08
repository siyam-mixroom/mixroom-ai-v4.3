"""Generate original musical and stress sources for General MIDI QA."""

from pathlib import Path
from struct import pack
import sys


def variable_length(value: int) -> bytes:
    result = bytearray([value & 0x7F])
    while value >= 128:
        value >>= 7
        result.insert(0, (value & 0x7F) | 0x80)
    return bytes(result)


def track(events: list[tuple[int, bytes]]) -> bytes:
    data = bytearray()
    previous = 0
    for tick, message in sorted(events, key=lambda event: event[0]):
        data.extend(variable_length(tick - previous) + message)
        previous = tick
    data.extend(b"\x00\xff\x2f\x00")
    return b"MTrk" + pack(">I", len(data)) + data


def lane(program: int, channel: int, register: int, notes_per_beat: int,
         beats: int, polyphony: int, controller_bursts: bool) -> bytes:
    step = 480 // notes_per_beat
    events = [(0, bytes([0xC0 | channel, program])),
              (0, bytes([0xB0 | channel, 7, 86]))]
    if controller_bursts:
        for beat in range(0, beats, 4):
            for depth in range(0, 48, 3):
                events.extend([
                    (beat * 480, bytes([0xB0 | channel, 1, depth])),
                    (beat * 480, bytes([0xB0 | channel, 11, 95 + depth // 3])),
                    (beat * 480, bytes([0xE0 | channel, 0, 64 + depth // 6])),
                ])
    for i in range(beats * notes_per_beat):
        tick = i * step
        motif = [0, 4, 7, 9, 7, 4, 2, 7]
        pitch = register + motif[(i + channel) % len(motif)]
        velocity = 83 if i % 4 == 0 else 66
        for interval in (0, 4, 7, 12)[:polyphony]:
            events.extend([
                (tick, bytes([0x90 | channel, pitch + interval, velocity])),
                (tick + step * 3 // 4, bytes([0x80 | channel, pitch + interval, 0])),
            ])
    return track(events)


def score(programs: list[int], density: int, beats: int = 16,
          polyphony: int = 1, controller_bursts: bool = False) -> bytes:
    conductor = track([
        (0, b"\xff\x51\x03\x07\xa1\x20"),  # 120 BPM
        (0, b"\xff\x58\x04\x04\x02\x18\x08"),
    ])
    melodic_channels = [channel for channel in range(16) if channel != 9]
    lanes = []
    for index, program in enumerate(programs):
        channel = melodic_channels[index % len(melodic_channels)]
        lanes.append(lane(program, channel, 48 + (index % 3) * 12, density,
                          beats, polyphony, controller_bursts))
    lanes.append(lane(0, 9, 35, max(2, density), beats, 1, False))
    return b"MThd" + pack(">IHHH", 6, 1, len(lanes) + 1, 480) + conductor + b"".join(lanes)


def voice_budget_score() -> bytes:
    # The reference SF3's drawbar organ has one matching region per
    # key at velocity 73 across this range. Each chord uses 64 voices.
    events = [
        (0, b"\xff\x51\x03\x07\xa1\x20"),
        (0, b"\xff\x58\x04\x04\x02\x18\x08"),
        (0, bytes([0xc0, 16])),
        (0, bytes([0xb0, 7, 24])),
    ]
    for start in range(0, 16 * 480, 960):
        for key in range(24, 88):
            events.append((start, bytes([0x90, key, 73])))
            events.append((start + 840, bytes([0x80, key, 0])))
    return b"MThd" + pack(">IHHH", 6, 0, 1, 480) + track(events)


if __name__ == "__main__":
    output = Path(sys.argv[1])
    output.mkdir(parents=True, exist_ok=True)
    for name, programs, density in [
        ("acoustic", [0, 24, 32], 1),
        ("orchestral", [48, 41, 60, 68, 73], 2),
        ("electronic", [81, 38, 90, 98, 10, 88, 94, 80], 8),
        ("pop", [0, 27, 33, 50, 71, 82], 4),
    ]:
        (output / f"{name}.mid").write_bytes(score(programs, density))
    (output / "dense.mid").write_bytes(
        score([0] * 31, 4, polyphony=4, controller_bursts=True),
    )
    (output / "maximum-lanes.mid").write_bytes(score([16] * 31, 1))
    (output / "long.mid").write_bytes(score([0, 24, 48], 1, beats=392))
    (output / "polyphony.mid").write_bytes(voice_budget_score())
