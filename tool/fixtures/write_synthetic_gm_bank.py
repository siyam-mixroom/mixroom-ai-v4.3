"""Write an original sine-wave SF2 for GM integrity and native scheduling tests."""

from math import pi, sin
from pathlib import Path
from struct import pack
import sys


def chunk(tag: bytes, data: bytes) -> bytes:
    return tag + pack("<I", len(data)) + data + bytes(len(data) % 2)


def soundfont() -> bytes:
    count = 129
    cycle = 100
    frames = 8 * cycle
    samples = [
        round(18000 * sin(2 * pi * frame / cycle)) for frame in range(frames)
    ] + [0] * 46
    presets = b"".join(
        pack("<20sHHHIII", f"Fixture {index}".encode(), index % 128,
             128 if index == 128 else 0, index, 0, 0, 0)
        for index in range(count)
    ) + pack("<20sHHHIII", b"EOP", 0, 0, count, 0, 0, 0)
    sample = pack("<20sIIIIIBbHH", b"Sine", 0, frames, cycle, frames - cycle,
                  44000, 69, 0, 0, 1)
    sample_end = pack("<20sIIIIIBbHH", b"EOS", frames, frames, frames, frames,
                      44000, 69, 0, 0, 1)
    table = [
        (b"phdr", presets),
        (b"pbag", b"".join(pack("<HH", i, 0) for i in range(count + 1))),
        (b"pmod", bytes(10)),
        (b"pgen", pack("<HH", 41, 0) * count + bytes(4)),
        (b"inst", pack("<20sH20sH", b"Sine", 0, b"EOI", 1)),
        (b"ibag", pack("<HHHH", 0, 0, 2, 0)),
        (b"imod", bytes(10)),
        (b"igen", pack("<HHHHHH", 54, 1, 53, 0, 0, 0)),
        (b"shdr", sample + sample_end),
    ]
    return chunk(
        b"RIFF",
        b"sfbk"
        + chunk(b"LIST", b"INFO" + chunk(b"ifil", pack("<HH", 2, 1))
                + chunk(b"INAM", b"Mixroom synthetic GM fixture\0"))
        + chunk(b"LIST", b"sdta" + chunk(b"smpl", pack(f"<{len(samples)}h", *samples)))
        + chunk(b"LIST", b"pdta" + b"".join(chunk(tag, data) for tag, data in table)),
    )


if __name__ == "__main__":
    Path(sys.argv[1]).write_bytes(soundfont())
