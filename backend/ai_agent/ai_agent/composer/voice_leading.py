"""Bounded voicing search with playable ranges and optional slash bass."""
from __future__ import annotations

from typing import Any


def pitch_ranges(instrument: dict[str, Any] | None) -> list[tuple[int, int]]:
    ranges = []
    for item in (instrument or {}).get("playable_pitch_ranges") or []:
        low, high = (item["low"], item["high"]) if isinstance(item, dict) else item
        ranges.append((low, high))
    return ranges


def voice(classes: list[int], octave: int, style: str, ranges: list[tuple[int, int]], previous: list[int] | None = None,
          *, force_bass: bool = False, root_position: bool = False) -> list[int]:
    pcs = list(dict.fromkeys(classes))
    if not pcs:
        return []
    ranges = ranges or [(0, 127)]
    center = 12 * (octave + 1)
    desired_width = 18 if style in {"spread", "pad"} else 10
    allowed_basses = pcs[:1] if force_bass or root_position else pcs
    prior = previous or []
    selections = []
    for bass in allowed_basses:
        order = sorted(pcs, key=lambda pc: (pc - bass) % 12)
        paths: list[tuple[float, tuple[int, ...]]] = [(0., ())]
        for index, pc in enumerate(order):
            desired = center - desired_width / 2 + index * desired_width / max(1, len(pcs) - 1)
            supported = [pitch for pitch in range(pc, 128, 12) if any(low <= pitch <= high for low, high in ranges)]
            nearest = sorted(supported, key=lambda pitch: (abs(pitch - desired), pitch))[:4]
            next_paths = []
            for value, path in paths:
                for pitch in nearest:
                    if path and pitch - path[-1] < (3 if path[-1] < 49 else 1):
                        continue
                    distance = abs(pitch - desired) * .6
                    motion = abs(pitch - prior[min(index, len(prior) - 1)]) if prior else 0
                    held = 3 if pitch in prior else 0
                    next_paths.append((value + distance + motion - held, (*path, pitch)))
            paths = sorted(next_paths)[:24]
        selections.extend((value + abs(path[-1] - path[0] - desired_width) * .2, path)
                          for value, path in paths if path)
    if not selections:
        raise ValueError("the requested voicing does not fit the instrument range")
    return list(min(selections)[1])
