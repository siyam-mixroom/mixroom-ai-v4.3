"""Seeded MIDI timing and dynamics that stay inside the clip."""
from __future__ import annotations

import random
from collections import defaultdict
from typing import Any

from .models import MidiNote


def humanize(notes: list[MidiNote], *, length: float, beat_seconds: float, bar_beats: float, seed: int,
             controls: dict[str, Any], percussion: bool = False) -> list[MidiNote]:
    amount = float(controls.get("humanize") or 0)
    swing = float(controls.get("swing") or 0)
    push = float(controls.get("timing_offset_ms") or 0) / (1000 * beat_seconds)
    curve = controls.get("velocity_curve", "flat")
    strum = float(controls.get("strum_ms") or 0) / (1000 * beat_seconds)
    if not (amount or swing or push or strum or curve != "flat"):
        return list(notes)
    randomizer = random.Random(seed)
    ordered = sorted(notes, key=lambda note: (note.start_beat, note.pitch))
    by_onset: dict[float, list[MidiNote]] = defaultdict(list)
    limits: dict[int, float] = defaultdict(lambda: length)
    original_limits: dict[int, float] = defaultdict(lambda: length)
    previous: dict[int, float] = {}
    minimum_starts: dict[tuple[float, int], float] = {}
    for note in ordered:
        by_onset[note.start_beat].append(note)
        before = previous.get(note.pitch, 0.)
        minimum_starts[note.start_beat, note.pitch] = before if before <= note.start_beat else 0.
        previous[note.pitch] = note.end_beat
    changed = []
    # Move common onsets together, then keep equal pitches separated going backward.
    for onset, group in reversed(list(by_onset.items())):
        timing = (randomizer.uniform(-.035, .035) * amount if amount else 0) + push
        eighth = round(onset * 2)
        if swing and not percussion and eighth % 2 and abs(onset * 2 - eighth) < 1e-4:
            timing += .25 * swing
        for index, note in enumerate(group):
            stop = min(length, limits[note.pitch]) if original_limits[note.pitch] >= note.end_beat else length
            latest = max(0.0, stop - note.length_beats)
            start = min(latest, max(minimum_starts[onset, note.pitch], onset + timing + index * strum))
            change = randomizer.uniform(-.12, .12) * amount if amount else 0
            if curve == "accent_downbeats" and abs(onset % bar_beats) < 1e-4:
                change += .09
            if curve in {"crescendo", "decrescendo"}:
                change += .22 * ((onset / length) - .5) * (1 if curve == "crescendo" else -1)
            velocity = min(1., max(.01, note.velocity + change)) if note.velocity else 0.
            changed.append(note.model_copy(update={"start_beat": start, "velocity": velocity}))
            limits[note.pitch] = start
            original_limits[note.pitch] = onset
    return sorted(changed, key=lambda note: (note.start_beat, note.pitch))
