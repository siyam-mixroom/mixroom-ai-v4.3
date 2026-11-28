"""Bounded project facts and shared beat-based musical context."""
from __future__ import annotations

from collections import Counter
from typing import Any

from .models import MidiNote, contract_problems
from .source import IncompleteSource, NoteReader, source_notes
from .theory import beats_per_bar, chord_classes, degree_class

MAX_CONTEXT_CLIPS = 3
_NAMES = ("C", "Db", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B")
_TRIADS = {"": (0, 4, 7), "m": (0, 3, 7), "dim": (0, 3, 6), "aug": (0, 4, 8)}


def brief_length(brief: dict[str, Any]) -> float:
    return (brief.get("source") or {}).get("length_beats") or brief["target"]["length_bars"] * beats_per_bar(brief["project"]["meter"])


def default_harmony(project: dict[str, Any]) -> dict[str, Any]:
    mode = project["scale"]
    degrees = (1, 6, 3, 7) if "minor" in mode else (1, 6, 4, 5)
    pcs = [degree_class(degree, "", project["key"], mode) for degree in range(1, 8)]
    steps = [_NAMES[pcs[degree - 1]] + _triad_suffix(pcs, degree) for degree in degrees]
    return {"harmonic_rhythm_beats": beats_per_bar(project["meter"]), "progression": [{"chord": chord} for chord in steps]}


def _triad_suffix(pcs: list[int], degree: int) -> str:
    root, third, fifth = [pcs[(degree - 1 + offset) % 7] for offset in (0, 2, 4)]
    shape = (0, (third - root) % 12, (fifth - root) % 12)
    return next((suffix for suffix, intervals in _TRIADS.items() if intervals == shape), "m" if shape[1] == 3 else "")


def harmonize_motif(brief: dict[str, Any], *, alternate: bool) -> list[tuple[float, float, str]]:
    project = brief["project"]
    bar = beats_per_bar(project["meter"])
    length = brief_length(brief)
    context = brief.get("musical_context") or {}
    motif = [note for part in context.get("parts") or [] if part.get("role") not in {"bass", "drums", "chords", "pad"}
             for note in part.get("motif") or []]
    root, scale = project["key"], project["scale"]
    pcs = [degree_class(degree, "", root, scale) for degree in range(1, 8)]
    chords = [_NAMES[pcs[degree - 1]] + _triad_suffix(pcs, degree) for degree in (1, 4, 5, 6, 2, 3, 7)]
    classes = {symbol: set(chord_classes(symbol, root, scale)) for symbol in chords}
    spans = []
    for index in range(brief["target"]["length_bars"]):
        start = index * bar
        end = min(length, start + bar)
        points = [(pitch % 12, 2 if abs(onset - start) < .1 else 1) for pitch, onset, _ in motif if start <= onset < end]
        if not points:
            continue
        existing = next((span["chord"] for span in context.get("harmony_spans") or []
                         if span["start_beat"] <= start < span["end_beat"]), None)
        existing_classes = set(chord_classes(existing, root, scale)) if existing else set()
        ranked = sorted(chords, key=lambda chord: (
            -sum(weight for pc, weight in points if pc in classes[chord]),
            alternate and classes[chord] == existing_classes,
            chords.index(chord),
        ))
        if any(pc in classes[ranked[0]] for pc, _ in points):
            spans.append((start, end, ranked[0]))
    return spans


def harmony_problem(harmony: dict[str, Any], project: dict[str, Any]) -> str | None:
    problems = contract_problems("Harmony", harmony)
    if problems:
        return problems[0]
    try:
        for item in harmony["progression"]:
            chord_classes(item["chord"], project["key"], project["scale"])
    except ValueError as exc:
        return str(exc)
    return None


def harmony_spans(harmony: dict[str, Any], length: float, *, repeat: bool = True) -> list[tuple[float, float, str]]:
    """Spans are clip-local quarter-note beats. Repeating plans cycle at the last end."""
    spans = []
    at = 0.0
    progression = harmony["progression"]
    # Bound both the search and plan size even for tiny adversarial durations.
    while at < length - 1e-6 and len(spans) < 256:
        for item in progression:
            end = min(length, at + item.get("duration_beats", harmony["harmonic_rhythm_beats"]))
            if end <= at:
                raise ValueError("the harmony contains an invalid duration")
            spans.append((at, end, item["chord"]))
            at = end
            if at >= length - 1e-6 or len(spans) == 256:
                break
        if not repeat:
            break
    return spans


def describe_part(notes: list[MidiNote], *, role: str | None, start_beat: float, length_beats: float,
                  project_window: tuple[float, float], clip_id: str | None = None) -> dict[str, Any]:
    left, right = project_window
    overlapping = sorted((note for note in notes if start_beat + note.end_beat > left
                          and start_beat + note.start_beat < right), key=lambda note: (note.start_beat, note.pitch))
    pitch_counts = Counter(note.pitch % 12 for note in overlapping)
    return {
        "clip_id": clip_id, "role": role, "start_beat": start_beat, "length_beats": length_beats,
        "note_count": len(overlapping), "register": [min(note.pitch for note in overlapping), max(note.pitch for note in overlapping)] if overlapping else [],
        "pitch_classes": sorted(pitch_counts, key=lambda pitch: (-pitch_counts[pitch], pitch))[:8],
        "onsets": sorted({round(start_beat + note.start_beat - left, 4) for note in overlapping if start_beat + note.start_beat >= left})[:16],
        "motif": [[note.pitch, round(start_beat + note.start_beat - left, 4), note.length_beats] for note in overlapping[:8]],
    }


def _existing_harmony(notes: list[MidiNote], offset: float, length: float) -> list[tuple[float, float, str]]:
    # Group coincident starts, then corroborate the exact triad across the full span.
    by_onset: dict[float, list[MidiNote]] = {}
    for note in notes:
        by_onset.setdefault(note.start_beat, []).append(note)
    spans = []
    for start, chord in sorted(by_onset.items()):
        pcs = {note.pitch % 12 for note in chord}
        if len(pcs) != 3:
            continue
        at = max(0.0, start + offset)
        end = min(length, min(note.end_beat for note in chord) + offset)
        if end <= at or (spans and at < spans[-1][1]):
            continue
        bass = min(note.pitch for note in chord) % 12
        matches = [(root, suffix) for root in sorted(pcs) for suffix, intervals in _TRIADS.items()
                   if {(root + step) % 12 for step in intervals} == pcs]
        if len(matches) == 1:
            root, suffix = matches[0]
            inversion = f"/{_NAMES[bass]}" if bass != root else ""
            spans.append((at, end, f"{_NAMES[root]}{suffix}{inversion}"))
        if len(spans) >= 32:
            break
    return spans


async def build_context(brief: dict[str, Any], snapshot: dict[str, Any], read_notes: NoteReader | None,
                        staged: list[dict[str, Any]] | None = None) -> dict[str, Any]:
    left = brief["target"]["start_beat"]
    length = brief_length(brief)
    right = left + length
    source_id = (brief.get("source") or {}).get("clip_id")
    rows = {row.get("row_id"): row for row in snapshot.get("rows") or [] if isinstance(row, dict)}
    clips = [clip for clip in snapshot.get("clips") or [] if isinstance(clip, dict) and clip.get("kind") == "midi"
             and clip.get("clip_id") and clip["clip_id"] != source_id and isinstance(clip.get("start_beat"), (int, float))
             and isinstance(clip.get("length_beats"), (int, float))
             and clip["start_beat"] < right and clip["start_beat"] + clip["length_beats"] > left]
    clips.sort(key=lambda clip: (abs(clip["start_beat"] - left), str(clip["clip_id"])))
    parts = list(staged or [])[:8]
    unavailable = 0
    observed = []
    relationships = list(brief.get("relationships") or [])[:8]
    for clip in clips[:MAX_CONTEXT_CLIPS]:
        try:
            notes = await source_notes(clip, read_notes)
        except IncompleteSource:
            unavailable += 1
            continue
        row = rows.get(clip.get("row_id"), {})
        role = str(row.get("musical_role") or row.get("role") or "").lower() or None
        if role in {"kick", "snare", "hat", "hats", "percussion"}:
            role = "drums"
        part = describe_part(notes, role=role, start_beat=clip["start_beat"], length_beats=clip["length_beats"],
                             project_window=(left, right), clip_id=clip["clip_id"])
        if len(parts) < 8:
            parts.append(part)
        if role != "drums" and not observed:
            observed = _existing_harmony(notes, clip["start_beat"] - left, length)
        if len(relationships) < 8:
            relationships.append({"target": {"clip_id": clip["clip_id"]}, "relation": "lock_to_groove" if role == "drums" else "complement"})
    harmony = brief.get("harmony")
    spans = harmony_spans(harmony, length) if harmony else observed
    return {
        "coverage": "bounded" if unavailable or len(clips) > MAX_CONTEXT_CLIPS else "complete",
        "overlapping_clips": len(clips), "unavailable_clips": unavailable,
        "harmony_source": "plan" if harmony else "observed_triads" if spans else "unavailable",
        "harmony_spans": [{"start_beat": start, "end_beat": end, "chord": chord} for start, end, chord in spans],
        "parts": parts, "relationships": relationships,
    }
