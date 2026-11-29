"""Assess the time a note sounds against each known harmonic span."""
from __future__ import annotations

from typing import Any

from .models import MidiNote
from .theory import chord_classes


def assess_harmony(notes: list[MidiNote], spans: list[tuple[float, float, str]], project: dict[str, Any]) -> dict[str, Any]:
    ordered = sorted(notes, key=lambda note: (note.start_beat, note.pitch))
    harmony = [(start, end, symbol, set(chord_classes(symbol, project["key"], project["scale"])))
               for start, end, symbol in spans]
    compared = consonant = 0.
    tensions = []
    for index, (start, end, symbol, tones) in enumerate(harmony):
        previous = harmony[index - 1] if index else None
        following = harmony[index + 1] if index + 1 < len(harmony) else None
        span = end - start
        for note in ordered:
            overlap = min(note.end_beat, end) - max(note.start_beat, start)
            if overlap <= 1e-6:
                continue
            compared += overlap
            pitch = note.pitch % 12
            if pitch in tones:
                consonant += overlap
                continue
            resolution_window = min(.75, span * .6)
            approach_window = min(.25, span * .35)
            if (following and abs(following[0] - end) < .001 and end - note.start_beat <= approach_window
                    and pitch in following[3]):
                kind = "anticipation"
            elif (previous and abs(previous[1] - start) < .001 and note.start_beat < start and pitch in previous[3]
                  and overlap <= resolution_window and any(
                      -1e-4 <= later.start_beat - note.end_beat <= .15 and later.start_beat < end
                      and later.pitch % 12 in tones and 0 < abs(later.pitch - note.pitch) <= 2 for later in ordered)):
                kind = "resolved_suspension"
            elif overlap <= approach_window + .001:
                kind = "brief_tension"
            elif (note.start_beat < start + .12 or overlap >= span * .45) and overlap >= min(.25, span * .4):
                kind = "prominent_unresolved_tension"
            else:
                kind = "unresolved_tension"
            if len(tensions) < 16 or kind == "prominent_unresolved_tension" and not any(
                item["kind"] == "prominent_unresolved_tension" for item in tensions
            ):
                tensions.append({"kind": kind, "chord": symbol, "span_start_beat": start,
                                 "start_beat": max(start, note.start_beat), "pitch": note.pitch,
                                 "duration_beats": round(overlap, 5)})
    return {"compared_note_beats": round(compared, 5),
            "chord_tone_duration_ratio": round(consonant / compared, 4) if compared else None,
            "tensions": tensions}
