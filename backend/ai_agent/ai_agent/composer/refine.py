"""Try a small, targeted change to a generated part before any DAW write."""
from __future__ import annotations

import math
from itertools import pairwise
from typing import Any

from ..graphs.common import stable_id
from .models import Candidate, Finding, MidiNote
from .theory import chord_classes
from .voice_leading import pitch_ranges


def repeated_phrase_pairs(notes: list[MidiNote], bar: float, length: float) -> list[float]:
    """Locate adjacent complete bars with the same pitches, onsets and durations."""
    if not math.isfinite(bar) or bar <= 0 or not math.isfinite(length):
        return []
    patterns: dict[int, list[tuple[float, int, float]]] = {}
    crossed: list[tuple[int, int]] = []
    for note in sorted(notes, key=lambda item: (item.start_beat, item.pitch, item.length_beats)):
        index = int(note.start_beat / bar)
        start = index * bar
        if note.end_beat > start + bar + 1e-6:
            crossed.append((index, math.floor((note.end_beat - 1e-6) / bar)))
        elif (index + 1) * bar <= length + 1e-6:
            patterns.setdefault(index, []).append((round(note.start_beat - start, 5), note.pitch, round(note.length_beats, 5)))
    return [index * bar for index, pattern in sorted(patterns.items())
            if len(pattern) >= 3 and patterns.get(index - 1) == pattern
            and not any(first <= index and last >= index - 1 for first, last in crossed)]


def vary_repeated_ending(notes: list[MidiNote], bar: float, length: float) -> tuple[list[MidiNote], dict[str, Any]] | None:
    """Change a single release on a repeated monophonic phrase without moving its attacks."""
    repeats = repeated_phrase_pairs(notes, bar, length)
    if not repeats or len(repeats) > 12:
        return None
    ordered = sorted(notes, key=lambda note: note.start_beat)
    if any(left.end_beat > right.start_beat + 1e-6 for left, right in pairwise(ordered)):
        return None
    start = repeats[-1]
    index = max(i for i, note in enumerate(ordered) if start <= note.start_beat < start + bar)
    last = ordered[index]
    boundary = min(start + bar, ordered[index + 1].start_beat if index + 1 < len(ordered) else length)
    extra = min(.5, boundary - last.end_beat)
    shortening = min(.25, last.length_beats - .125)
    delta = extra if extra >= .125 else -shortening
    if abs(delta) < .125:
        return None
    revised = ordered.copy()
    revised[index] = last.model_copy(update={"length_beats": round(last.length_beats + delta, 6)})
    after = repeated_phrase_pairs(revised, bar, length)
    if len(after) >= len(repeats):
        return None
    return revised, {
        "criterion": "fewer identical adjacent phrase shapes", "confidence": "heuristic",
        "before": len(repeats), "after": len(after),
        "phrase_range_beats": [start, start + bar], "changed_note_at_beat": last.start_beat,
        "release_change_beats": round(delta, 6),
        "preserved": ["pitch sequence", "note onsets", "velocities", "clip length"],
    }


def align_bass_attack(candidate: Candidate, brief: dict[str, Any]) -> Candidate | None:
    """Move one nearby bass attack onto a measured kick, preserving the phrase."""
    if brief["role"] != "bass" or brief.get("source") or not (
        brief.get("lock_bass_to_staged_kick") or any(item["relation"] == "lock_to_groove" for item in brief.get("relationships") or [])
    ):
        return None
    kicks = {beat for part in brief["musical_context"].get("parts") or []
             if part.get("role") == "drums" and not part.get("reference_only") for beat in part.get("kick_onsets") or []}
    track = candidate.tracks[0]
    for index, note in enumerate(track.notes):
        near = [beat for beat in kicks if .07 <= abs(beat - note.start_beat) <= .15]
        if not near or any(abs(beat - note.start_beat) < .07 for beat in kicks):
            continue
        beat = min(near, key=lambda point: (abs(point - note.start_beat), point))
        end = beat + note.length_beats
        if end > track.length_beats or any(i != index and other.pitch == note.pitch and beat < other.end_beat and end > other.start_beat
                                           for i, other in enumerate(track.notes)):
            continue
        notes = list(track.notes)
        notes[index] = note.model_copy(update={"start_beat": beat})
        return candidate.model_copy(update={
            "candidate_id": stable_id(candidate.candidate_id, f"aligned-bass:{index}:{beat}"),
            "tracks": [track.model_copy(update={"notes": notes})],
            "findings": [*candidate.findings, Finding(code="refined_bass_kick_alignment", severity="info", track_id=track.track_id,
                                                      message="Moved one nearby bass attack onto the measured kick.", beats=[beat])],
        })
    return None


def reduce_strong_beat_tension(candidate: Candidate, report: dict[str, Any], brief: dict[str, Any],
                               instrument: dict[str, Any]) -> Candidate | None:
    if brief.get("source") or brief["role"] not in {"melody", "lead", "bass", "arp"}:
        return None
    finding = next((item for item in report["findings"] if item["code"] == "strong_beat_tension"), None)
    if not finding:
        return None
    project = brief["project"]
    spans = (brief.get("musical_context") or {}).get("harmony_spans", [])
    track = candidate.tracks[0]
    notes = list(track.notes)
    ranges = pitch_ranges(instrument) or [(0, 127)]
    for beat in finding["beats"]:
        span = next((item for item in spans if item["start_beat"] <= beat < item["end_beat"]), None)
        if span is None:
            continue
        allowed = chord_classes(span["chord"], project["key"], project["scale"])
        for index, note in enumerate(notes):
            if note.start_beat != beat or note.pitch % 12 in allowed:
                continue
            options = [pitch for pitch in range(max(0, note.pitch - 3), min(127, note.pitch + 3) + 1)
                       if pitch % 12 in allowed and any(low <= pitch <= high for low, high in ranges)
                       and not any(other.pitch == pitch and note.end_beat > other.start_beat and other.end_beat > note.start_beat
                                   for other in notes)]
            if not options:
                continue
            pitch = min(options, key=lambda value: (abs(value - note.pitch), value))
            notes[index] = note.model_copy(update={"pitch": pitch})
            return candidate.model_copy(update={
                "candidate_id": stable_id(candidate.candidate_id, f"harmonic-revision:{beat}:{pitch}"),
                "tracks": [track.model_copy(update={"notes": notes})],
                "findings": [*candidate.findings, Finding(code="refined_chord_tone", track_id=track.track_id,
                    message=f"Adjusted one strong-beat note from {note.pitch} to {pitch} for the supplied harmony.",
                    severity="info", confidence="heuristic", beats=[beat])],
            })
    return None
