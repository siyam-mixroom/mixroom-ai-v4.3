"""Time-aligned symbolic observations for a bounded section, independent of playback."""
from __future__ import annotations

import math
from collections import Counter
from itertools import combinations, pairwise
from typing import Any

from .context import harmony_spans
from .harmonic_fit import assess_harmony
from .models import MidiNote
from .theory import beats_per_bar

_MAX_CELLS = 128


def occupancy(notes: list[MidiNote], start: float, window: tuple[float, float]) -> dict[str, Any]:
    left, right = window
    if right <= left:
        return {"step": .5, "pitches": [], "attacks": []}
    step = max(.5, (right - left) / _MAX_CELLS)
    cells: list[set[int]] = [set() for _ in range(min(_MAX_CELLS, math.ceil((right - left) / step)))]
    onsets: set[int] = set()
    for note in notes:
        begin = start + note.start_beat - left
        end = start + note.end_beat - left
        if 0 <= begin < right - left:
            onsets.add(min(len(cells) - 1, round(begin / step)))
        for index in range(max(0, int(begin // step)), min(len(cells), math.ceil(end / step - 1e-8))):
            cells[index].add(note.pitch)
    return {"step": step, "pitches": [sorted(pitches) for pitches in cells], "attacks": sorted(onsets)}


def compare_cells(left: dict[str, Any], right: dict[str, Any]) -> dict[str, Any]:
    if left["step"] != right["step"] or len(left["pitches"]) != len(right["pitches"]):
        return {}
    paired = [(index, a, b) for index, (a, b) in enumerate(zip(left["pitches"], right["pitches"], strict=True)) if a and b]
    if not paired:
        return {"shared_cells": 0, "same_pitch_cells": 0, "near_register_cells": 0, "shared_attack_ratio": 0.}
    a_attacks, b_attacks = set(left["attacks"]), set(right["attacks"])
    same = sum(bool(set(a).intersection(b)) for _, a, b in paired)
    close = sum(any(abs(pitch - other) <= 3 for pitch in a for other in b) for _, a, b in paired)
    return {"shared_cells": len(paired), "same_pitch_cells": same, "near_register_cells": close,
            "shared_attack_ratio": round(len(a_attacks & b_attacks) / max(1, len(a_attacks | b_attacks)), 3)}


def motif_contour(notes: list[MidiNote], window: float) -> tuple[int, ...]:
    attacks: dict[float, int] = {}
    for note in sorted(notes, key=lambda item: (item.start_beat, -item.pitch)):
        if note.start_beat >= window:
            break
        attacks.setdefault(round(note.start_beat, 2), note.pitch)
        if len(attacks) >= 6:
            break
    return tuple(right - left for left, right in pairwise(attacks.values()))


def section_review(sections: list[dict[str, Any]], project: dict[str, Any], phrase_bars: int) -> dict[str, Any]:
    """Compare real, section-relative note vectors, with explicit missing-part coverage."""
    bar = beats_per_bar(project["meter"])
    reports = []
    for section in sections:
        length = float(section["length_bars"] * bar)
        tracks: dict[str, tuple[str, list[MidiNote]]] = section["tracks"]
        cells = {name: occupancy(notes, 0., (0., length)) for name, (_, notes) in tracks.items()}
        spans = harmony_spans(section["harmony"], length) if section.get("harmony") else []
        roles = {}
        findings: list[dict[str, Any]] = []
        for name, (role, notes) in tracks.items():
            grid = cells[name]
            phrases = []
            for offset in range(0, section["length_bars"], phrase_bars):
                left, right = offset * bar, min(length, (offset + phrase_bars) * bar)
                starts = [note for note in notes if left <= note.start_beat < right]
                intersecting = [note for note in notes if note.start_beat < right and note.end_beat > left]
                pitches = [note.pitch for note in intersecting]
                phrases.append({"range_beats": [left, right], "attacks": len({round(note.start_beat, 2) for note in starts}),
                                "silence": not intersecting, "register": [min(pitches), max(pitches)] if pitches else [],
                                "contour": motif_contour(starts, right), "velocity_mean": round(sum(note.velocity for note in starts) / len(starts), 3)
                                if starts else None})
            harmony = assess_harmony(notes, spans, project) if spans and role != "drums" else None
            if (harmony and harmony["compared_note_beats"] >= 4 and harmony["chord_tone_duration_ratio"] is not None
                    and harmony["chord_tone_duration_ratio"] < .25):
                findings.append({"code": "sustained_harmonic_mismatch", "tracks": [name], "range_beats": [0., length],
                                 "confidence": "symbolic", "evidence": {"chord_tone_duration_ratio": harmony["chord_tone_duration_ratio"],
                                                                         "compared_note_beats": harmony["compared_note_beats"]},
                                 "correction": "Check held notes against the approved progression and preserve intentional passing tones."})
            roles[name] = {"role": role, "phrases": phrases, "active_cells": sum(bool(cell) for cell in grid["pitches"]),
                           "duration_harmony": harmony}
        comparisons = []
        for a, b in combinations(tracks, 2):
            roles_ab = {tracks[a][0], tracks[b][0]}
            if "drums" in roles_ab:
                if roles_ab == {"bass", "drums"}:
                    kick, bass = (a, b) if tracks[a][0] == "drums" else (b, a)
                    kick_attacks = {round(note.start_beat * 8) for note in tracks[kick][1]
                                    if note.pitch in section.get("kick_pitches", {}).get(kick, ())}
                    bass_attacks = {round(note.start_beat * 8) for note in tracks[bass][1]}
                    comparisons.append({"tracks": [kick, bass], "matched_kick_bass_attacks": len(kick_attacks & bass_attacks)
                                        if kick_attacks else None, "observed_kick_attacks": len(kick_attacks)})
                continue
            metrics = compare_cells(cells[a], cells[b])
            comparisons.append({"tracks": [a, b], **metrics})
            if metrics.get("shared_cells", 0) < 4:
                continue
            if roles_ab == {"chords", "pad"} and metrics["shared_attack_ratio"] >= .65 and metrics["same_pitch_cells"] * 2 >= metrics["shared_cells"]:
                findings.append({"code": "possible_redundant_doubling", "tracks": [a, b], "range_beats": [0., length],
                                 "confidence": "symbolic", "evidence": metrics,
                                 "correction": "Check whether the layer is intentional. Otherwise sustain across the chord attacks or move the voicing."})
            elif roles_ab == {"chords", "pad"} and metrics["same_pitch_cells"] >= max(4, .9 * len(cells[a]["pitches"])):
                findings.append({"code": "continuous_shared_pitches", "tracks": [a, b], "range_beats": [0., length],
                                 "confidence": "symbolic", "evidence": metrics,
                                 "correction": "Audition the layer as a texture. Try a distinct register if the voices blur together."})
            if roles_ab & {"melody", "lead"} and metrics["near_register_cells"] * 4 >= metrics["shared_cells"] * 3:
                findings.append({"code": "possible_motif_masking", "tracks": [a, b], "range_beats": [0., length],
                                 "confidence": "symbolic", "evidence": metrics,
                                 "correction": "Listen for masking. If it obscures the motif, leave a gap or separate the accompaniment register."})
        density = Counter(sum(bool(pitches) for pitches in cell) for cell in zip(*(grid["pitches"] for grid in cells.values()), strict=True))
        missing = sorted(set(section["expected_tracks"]) - tracks.keys())
        reports.append({"section": section["name"], "range_beats": [section["start_beat"], section["start_beat"] + length],
                        "planned_energy": section.get("energy"), "coverage": "bounded" if missing else "complete",
                        "missing_tracks": missing, "planned_copies": section.get("planned_copies", []),
                        "planned_transitions": section.get("transitions", []), "roles": roles, "comparisons": comparisons, "findings": findings,
                        "simultaneous_role_histogram": dict(density), "attacks_per_beat": round(sum(
                            len(grid["attacks"]) for grid in cells.values()) / length, 3),
                        "entering_tracks": sorted(name for name, grid in cells.items() if any(grid["pitches"][:2])),
                        "exiting_tracks": sorted(name for name, grid in cells.items() if any(grid["pitches"][-2:]))})
    transitions = []
    for previous, current in pairwise(reports):
        shared_motifs = [name for name in previous["roles"].keys() & current["roles"].keys()
                         if previous["roles"][name]["role"] in {"melody", "lead"}
                         and (contour := previous["roles"][name]["phrases"][0]["contour"]) and len(contour) >= 2
                         and contour == current["roles"][name]["phrases"][0]["contour"]]
        transitions.append({"from": previous["section"], "to": current["section"],
                            "gap_beats": current["range_beats"][0] - previous["range_beats"][1],
                            "continuing_at_boundary": sorted(set(previous["exiting_tracks"]) & set(current["entering_tracks"])),
                            "density_delta": round(current["attacks_per_beat"] - previous["attacks_per_beat"], 3),
                            "shared_opening_motif_contours": sorted(shared_motifs)})
    return {"basis": "symbolic_midi", "max_cells_per_track": _MAX_CELLS, "sections": reports, "transitions": transitions}
