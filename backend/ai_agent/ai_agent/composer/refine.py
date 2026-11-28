"""Try a small, targeted change to a generated part before any DAW write."""
from __future__ import annotations

from typing import Any

from ..graphs.common import stable_id
from .models import Candidate, Finding
from .theory import chord_classes
from .voice_leading import pitch_ranges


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
