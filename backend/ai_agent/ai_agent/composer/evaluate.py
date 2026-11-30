"""Symbolic evidence for candidate selection and targeted musical improvement."""
from __future__ import annotations

from collections import Counter
from itertools import pairwise
from statistics import fmean
from typing import Any

from .harmonic_fit import assess_harmony
from .models import Candidate, Finding
from .section_evaluation import compare_cells, occupancy
from .theory import beats_per_bar, chord_classes, meter_pulses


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
    signed = [right.pitch - left.pitch for left, right in pairwise(notes) if left.start_beat < right.start_beat]
    meter = brief["project"]["meter"]
    accents = meter_pulses(meter)
    offbeat = sum(not any(abs(note.start_beat % bar - pulse) < .08 for pulse in accents) for note in notes)
    onsets: dict[float, list[int]] = {}
    for note in notes:
        onsets.setdefault(round(note.start_beat, 2), []).append(note.pitch)
    chords = [group for group in onsets.values() if len(group) >= 3] if not track.percussion else []
    voice_moves = [fmean(min(abs(pitch - other) for other in left) for pitch in right) for left, right in pairwise(chords)]
    metrics: dict[str, Any] = {
        "note_count": len(notes), "notes_per_bar": round(len(notes) / bars, 3),
        "active_bars": sum(bool(group) for group in groups.values()),
        "bar_density": [len(group) for group in groups.values()],
        "repeated_phrases": len(signatures) - len(set(signatures)),
        "groove_consistency": round(fmean(groove), 3) if groove else None,
        "peak_polyphony": peak, "mean_melodic_leap": round(fmean(leaps), 3) if leaps and not track.percussion else None,
        "velocity_span": round(max((note.velocity for note in notes), default=0) - min((note.velocity for note in notes), default=0), 3),
        "offbeat_note_ratio": round(offbeat / len(notes), 3) if notes else None,
        "large_leap_rate": round(sum(leap > 7 for leap in leaps) / len(leaps), 3) if leaps and not track.percussion else None,
        "pitch_direction_changes": sum(a * b < 0 for a, b in pairwise(step for step in signed if step)) if signed and not track.percussion else None,
        "voice_leading_motion": round(fmean(voice_moves), 3) if voice_moves else None,
        "register": [min(note.pitch for note in notes), max(note.pitch for note in notes)] if notes and not track.percussion else None,
    }
    context = brief.get("musical_context") or {}
    findings = []
    metrics["strong_beat_chord_tone_rate"] = None
    if not track.percussion:
        _harmony(notes, track.track_id, brief, context, metrics, findings)
    if (len(signatures) > 3 and metrics["repeated_phrases"] == len(signatures) - 1
            and track.role not in {"bass", "drums"} and (brief.get("section") or {}).get("function") != "loop"):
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
        drum_onsets = {round(beat * 8) for part in related if part.get("role") == "drums" and not part.get("reference_only")
                       for beat in part.get("kick_onsets", [])}
        if track.role == "bass" and drum_onsets:
            overlap = sum(round(note.start_beat * 8) in drum_onsets for note in notes)
            metrics["bass_drum_onset_matches"] = overlap
            metrics["bass_kick_alignment"] = round(overlap / len(notes), 3)
    if brief.get("song_direction") and not track.percussion:
        own = occupancy(notes, 0., (0., track.length_beats))
        comparisons = {}
        for part in related:
            other = part.get("role")
            if part.get("reference_only") or not part.get("occupancy") or other in {"drums", None}:
                continue
            measured = compare_cells(own, part["occupancy"])
            if measured:
                comparisons[other] = measured
        if comparisons:
            metrics["part_relationships"] = comparisons
    if source := brief.get("source"):
        expected = Counter(row[0] for row in source["notes"])
        actual = Counter(note.pitch for note in notes)
        metrics["source_pitch_multiset_preserved"] = expected == actual
    return {"coverage": context.get("coverage", "unavailable"), "harmony_coverage": context.get("harmony_coverage"),
            "constraints": {"source_pitches_preserved": metrics.get("source_pitch_multiset_preserved"),
                            "harmony_source": context.get("harmony_source", "unavailable"),
                            "provider_validated": candidate.provider != "project_snapshot",
                            "evidence_origin": "observed_project_midi" if candidate.provider == "project_snapshot" else "generated_candidate"},
            "metrics": metrics,
            "findings": [finding.model_dump(exclude_none=True) for finding in [*candidate.findings, *findings]]}


def _harmony(notes, track_id, brief, context, metrics, findings) -> None:
    meter = brief["project"]["meter"]
    bar = beats_per_bar(meter)
    pulses = meter_pulses(meter)
    strong = [note for note in notes if any(abs(note.start_beat % bar - pulse) < .08 for pulse in pulses)]
    spelled = [(span["start_beat"], span["end_beat"], span["chord"]) for span in context.get("harmony_spans", [])]
    spans = [(start, end, set(chord_classes(chord, brief["project"]["key"], brief["project"]["scale"])))
             for start, end, chord in spelled]
    duration = assess_harmony(notes, spelled, brief["project"])
    if duration["compared_note_beats"]:
        metrics["harmonic_duration"] = duration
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


def preference_targets(report: dict[str, Any], brief: dict[str, Any]) -> dict[str, float]:
    metrics = report["metrics"]
    role = brief["role"]
    preferences: dict[str, float] = {}
    if metrics.get("source_pitch_multiset_preserved") is not None:
        preferences["source pitches"] = float(metrics["source_pitch_multiset_preserved"])
    harmony = metrics.get("strong_beat_chord_tone_rate")
    if harmony is not None and (role in {"bass", "chords", "pad", "arp"} or brief.get("refinement_cycles")):
        preferences["measured harmonic fit"] = harmony
    if role == "bass":
        if metrics.get("bass_kick_alignment") is not None and (
                brief.get("lock_bass_to_staged_kick") or any(item.get("relation") == "lock_to_groove" for item in brief.get("relationships") or [])):
            preferences["kick alignment"] = metrics["bass_kick_alignment"]
        preferences["bass polyphony"] = -max(0, metrics["peak_polyphony"] - 1)
    if (brief.get("song_direction") or {}).get("intended_use") == "background":
        relations = metrics.get("part_relationships", {})
        harmonic = "chords" if role == "pad" else "pad"
        if role in {"chords", "pad"} and harmonic in relations:
            relation = relations[harmonic]
            preferences["independent harmonic texture"] = -round(
                relation["shared_attack_ratio"] * relation["same_pitch_cells"] / max(1, relation["shared_cells"]), 1)
        if role in {"melody", "lead"} and "chords" in relations:
            relation = relations["chords"]
            preferences["separation from chord voicing"] = -round(
                relation["near_register_cells"] / max(1, relation["shared_cells"]), 1)
    if role in {"chords", "pad"} and metrics.get("voice_leading_motion") is not None:
        preferences["voice-leading motion"] = -metrics["voice_leading_motion"]
    if role in {"melody", "lead"} and metrics.get("large_leap_rate") is not None:
        preferences["contour with fewer large leaps"] = -metrics["large_leap_rate"]
    if role == "drums" and metrics.get("groove_consistency") is not None:
        style = set(brief.get("style_tags") or [])
        if style & {"house", "techno"} or (brief.get("section") or {}).get("function") == "loop":
            preferences["recurring groove"] = metrics["groove_consistency"]
    profiles = {"drums": (4, 11, 18), "bass": (2, 4, 8), "chords": (4, 8, 16), "pad": (3, 5, 8)}
    density = ("low", "med", "high").index(brief.get("density", "med"))
    preferences["role density"] = -abs(metrics["notes_per_bar"] - profiles.get(role, (3, 7, 12))[density])
    return preferences


def comparable_preferences(reports: list[dict[str, Any]], brief: dict[str, Any]) -> tuple[list[str], list[tuple[float, ...]]]:
    targets = [preference_targets(report, brief) for report in reports]
    common = [label for label in targets[0] if all(label in target for target in targets)] if targets else []
    return common, [tuple(target[label] for label in common) for target in targets]


def arrangement_evidence(parts: list[dict[str, Any]], *, expected: int) -> dict[str, Any]:
    """Summarize bounded independently measured parts without equating coverage and quality."""
    sections: dict[str, list[dict[str, Any]]] = {}
    for part in parts:
        sections.setdefault(part["section"], []).append(part)
    summaries = []
    for name, group in sections.items():
        roles = sorted({part["role"] for part in group if part["role"]})
        measured_harmony = [part["metrics"]["strong_beat_notes_compared"] for part in group
                            if "strong_beat_notes_compared" in part["metrics"]]
        rhythm = [part["metrics"]["bass_kick_alignment"] for part in group if "bass_kick_alignment" in part["metrics"]]
        summaries.append({"section": name, "roles": roles, "notes": sum(part["metrics"]["note_count"] for part in group),
                          "harmonic_onsets_compared": sum(measured_harmony) if measured_harmony else None,
                          "bass_kick_alignment": round(fmean(rhythm), 3) if rhythm else None})
    return {"coverage": "unavailable" if not parts else "complete" if len(parts) == expected else "partial",
            "expected_parts": expected, "evaluated_parts": len(parts), "sections": summaries[:16],
            "returned_parts": min(len(parts), 12), "parts": parts[:12]}
