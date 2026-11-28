"""Symbolic evidence for candidate selection and targeted musical improvement."""
from __future__ import annotations

from collections import Counter
from itertools import pairwise
from statistics import fmean
from typing import Any

from .models import Candidate, Finding
from .theory import beats_per_bar, chord_classes


def evaluate(candidate: Candidate, brief: dict[str, Any]) -> dict[str, Any]:
    track = candidate.tracks[0]
    notes = sorted(track.notes, key=lambda note: (note.start_beat, note.pitch))
    bar = beats_per_bar(brief["project"]["meter"])
    bars = max(1, round(track.length_beats / bar))
    groups = {index: [] for index in range(bars)}
    for note in notes:
        index = min(bars - 1, int(note.start_beat / bar))
        groups[index].append(note)
    signatures = [tuple((note.pitch, round(note.start_beat - index * bar, 2)) for note in group)
                  for index, group in groups.items() if group]
    onset_grid = [{round((note.start_beat - index * bar) * 4) for note in group} for index, group in groups.items() if group]
    groove = [len(left & right) / max(1, len(left | right)) for left, right in pairwise(onset_grid)]
    events = sorted((beat, change) for note in notes for beat, change in ((note.start_beat, 1), (note.end_beat, -1)))
    peak, active = 0, 0
    for _beat, change in events:
        active += change
        peak = max(peak, active)
    leaps = [abs(left.pitch - right.pitch) for left, right in pairwise(notes) if left.start_beat < right.start_beat]
    metrics: dict[str, Any] = {
        "note_count": len(notes), "notes_per_bar": round(len(notes) / bars, 3),
        "active_bars": sum(bool(group) for group in groups.values()),
        "bar_density": [len(group) for group in groups.values()],
        "repeated_phrases": len(signatures) - len(set(signatures)),
        "groove_consistency": round(fmean(groove), 3) if groove else None,
        "peak_polyphony": peak, "mean_melodic_leap": round(fmean(leaps), 3) if leaps and not track.percussion else None,
        "velocity_span": round(max((note.velocity for note in notes), default=0) - min((note.velocity for note in notes), default=0), 3),
    }
    context = brief.get("musical_context") or {}
    findings = []
    metrics["strong_beat_chord_tone_rate"] = None
    if not track.percussion:
        _harmony(notes, track.track_id, brief, context, metrics, findings)
    if len(signatures) > 3 and metrics["repeated_phrases"] == len(signatures) - 1:
        findings.append(Finding(code="exact_repetition", severity="preference", track_id=track.track_id, confidence="heuristic",
                                message="All active bars repeat the same pitches and onset pattern.",
                                correction="If the brief calls for development, vary the final bar while retaining the motif."))
    related = [part for part in context.get("parts", []) if part.get("register") and part.get("role") != track.role]
    if notes and related and not track.percussion:
        low, high = min(note.pitch for note in notes), max(note.pitch for note in notes)
        overlaps = [part.get("role") or "existing part" for part in related if part.get("role") != "drums"
                    and max(low, part["register"][0]) <= min(high, part["register"][1])]
        if overlaps:
            findings.append(Finding(code="register_overlap", severity="info", track_id=track.track_id, confidence="heuristic",
                                    message=f"Register overlaps {', '.join(dict.fromkeys(overlaps))}. Listen for masking or intentional doubling."))
        drum_onsets = {round(beat * 8) for part in related if part.get("role") == "drums" for beat in part.get("onsets", [])}
        if track.role == "bass" and drum_onsets:
            overlap = sum(round(note.start_beat * 8) in drum_onsets for note in notes)
            metrics["bass_drum_onset_matches"] = overlap
    if source := brief.get("source"):
        expected = Counter(row[0] for row in source["notes"])
        actual = Counter(note.pitch for note in notes)
        metrics["source_pitch_multiset_preserved"] = expected == actual
    return {"coverage": context.get("coverage", "unavailable"), "metrics": metrics,
            "findings": [finding.model_dump(exclude_none=True) for finding in [*candidate.findings, *findings]]}


def _harmony(notes, track_id, brief, context, metrics, findings) -> None:
    strong = [note for note in notes if abs(note.start_beat - round(note.start_beat)) < .05]
    spans = [(span["start_beat"], span["end_beat"], set(chord_classes(span["chord"], brief["project"]["key"], brief["project"]["scale"])))
             for span in context.get("harmony_spans", [])]
    matched = 0
    tension = []
    for note in strong:
        classes = next((classes for start, end, classes in spans if start <= note.start_beat < end), None)
        if classes is None:
            continue
        matched += 1
        if note.pitch % 12 not in classes:
            tension.append(note.start_beat)
    if matched:
        metrics["strong_beat_chord_tone_rate"] = round(1 - len(tension) / matched, 3)
        metrics["strong_beat_notes_compared"] = matched
    if tension:
        findings.append(Finding(code="strong_beat_tension", severity="preference", track_id=track_id, confidence="heuristic",
                                message=f"{len(tension)} of {matched} strong-beat notes are outside the supplied chord tones.",
                                beats=sorted(set(tension))[:12], correction="Review these notes in context for intentional tensions or passing motion."))


def rank(report: dict[str, Any], brief: dict[str, Any]) -> tuple[float, ...]:
    metrics = report["metrics"]
    density = {"low": 3., "med": 7., "high": 16.}[brief.get("density", "med")]
    distance = abs(metrics["notes_per_bar"] - density)
    harmony = metrics.get("strong_beat_chord_tone_rate")
    preserve = metrics.get("source_pitch_multiset_preserved", True)
    return float(preserve), harmony if harmony is not None else .5, -distance
