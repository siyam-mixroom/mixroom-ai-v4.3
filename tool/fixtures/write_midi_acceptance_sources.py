"""Generate original acoustic, orchestral and electronic MIDI QA sources."""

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


def lane(program: int, channel: int, register: int, notes_per_beat: int) -> bytes:
    step = 480 // notes_per_beat
    events = [(0, bytes([0xC0 | channel, program])),
              (0, bytes([0xB0 | channel, 7, 86]))]
    for i in range(16 * notes_per_beat):
        tick = i * step
        motif = [0, 4, 7, 9, 7, 4, 2, 7]
        pitch = register + motif[(i + channel) % len(motif)]
        velocity = 83 if i % 4 == 0 else 66
        events.extend([
            (tick, bytes([0x90 | channel, pitch, velocity])),
            (tick + step * 3 // 4, bytes([0x80 | channel, pitch, 0])),
        ])
    return track(events)


def score(programs: list[int], density: int) -> bytes:
    conductor = track([
        (0, b"\xff\x51\x03\x07\xa1\x20"),  # 120 BPM
        (0, b"\xff\x58\x04\x04\x02\x18\x08"),
    ])
    lanes = [
        lane(program, channel, 48 + (channel % 3) * 12, density)
        for channel, program in enumerate(programs)
    ]
    lanes.append(lane(0, 9, 35, max(2, density)))
    return b"MThd" + pack(">IHHH", 6, 1, len(lanes) + 1, 480) + conductor + b"".join(lanes)


if __name__ == "__main__":
    output = Path(sys.argv[1])
    output.mkdir(parents=True, exist_ok=True)
    for name, programs, density in [
        ("acoustic", [0, 24, 32], 1),
        ("orchestral", [48, 41, 60, 68, 73], 2),
        ("electronic", [81, 38, 90, 98, 10, 88, 94, 80], 8),
    ]:
        (output / f"{name}.mid").write_bytes(score(programs, density))
