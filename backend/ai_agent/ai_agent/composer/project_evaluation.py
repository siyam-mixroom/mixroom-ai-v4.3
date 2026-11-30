"""Read a bounded, revision-consistent group of existing MIDI clips."""
from __future__ import annotations

import math
from collections import Counter, defaultdict
from itertools import pairwise
from typing import Any

from ..bridge.daw_bridge import DawBridge
from .brief import project_key
from .context import build_context
from .evaluate import arrangement_evidence, evaluate
from .models import Candidate, MidiNote, MidiTrack
from .refine import repeated_phrase_pairs
from .source import IncompleteSource, source_notes
from .theory import beats_per_bar

_MAX_CLIPS = 8
_MAX_NOTES = 4096
_MAX_WINDOWS = 24


def _role(clip: dict[str, Any], rows: dict[int, dict[str, Any]]) -> str | None:
    row = rows.get(clip["row_id"], {})
    instrument = str(clip.get("instrument_id") or row.get("instrument_id") or "").lower()
    role = row.get("musical_role") or row.get("role")
    if "drum_kit" in instrument or role in {"kick", "snare", "hat", "hats", "percussion"}:
        return "drums"
    if not role:
        role = ("bass" if "bass" in instrument else "chords" if any(word in instrument for word in ("piano", "keys"))
                else "pad" if "pad" in instrument else "lead" if "lead" in instrument else None)
    return role


def _clip_preferences(track: MidiTrack, bar: float, full_clip: bool) -> list[dict[str, Any]]:
    notes = track.notes
    start = track.project_start_beat
    shared = {"clip_id": track.track_id, "confidence": "heuristic", "severity": "preference",
              "coverage": {"scope": "full_clip" if full_clip else "observed_section",
                           "range_beats": [start, start + track.length_beats]}}

    def finding(code: str, beats: list[float], evidence: dict[str, Any], message: str, correction: str) -> dict[str, Any]:
        return {**shared, "code": code, "beats": [round(start + beat, 5) for beat in beats[:12]],
                "evidence": evidence, "message": message, "correction": correction}

    findings = []
    if full_clip and (repeats := repeated_phrase_pairs(notes, bar, track.length_beats)):
        findings.append(finding(
            "repeated_phrase_shape", repeats, {"identical_adjacent_bars": len(repeats), "fields": ["pitch", "onset", "duration"]},
            "Adjacent bars repeat the same phrase shape. This may be intentional.",
            "If variation was requested, try a different release on the final repeat.",
        ))
    if track.role in {"melody", "lead"}:
        ordered = sorted(notes, key=lambda note: note.start_beat)
        if len(ordered) >= 6 and all(left.end_beat <= right.start_beat + 1e-6 for left, right in pairwise(ordered)):
            leaps = [(right.start_beat, abs(right.pitch - left.pitch)) for left, right in pairwise(ordered)]
            large = [beat for beat, interval in leaps if interval >= 12]
            pitches = [note.pitch for note in ordered]
            if large:
                findings.append(finding(
                    "octave_leaps", large, {"count": len(large), "largest_semitones": max(interval for _, interval in leaps)},
                    "The melody jumps at least an octave at the marked attacks.",
                    "Audition these attacks in context. If the melody needs a smoother contour, try smaller intervals.",
                ))
            elif max(pitches) - min(pitches) <= 2 and track.length_beats >= 2 * bar:
                findings.append(finding(
                    "narrow_contour", [ordered[0].start_beat], {"span_semitones": max(pitches) - min(pitches), "notes": len(pitches)},
                    "The measured phrase stays within a whole tone.",
                    "If the brief asks for more movement, use a contrasting contour while retaining the opening motif.",
                ))
    if track.role in {"chords", "pad"}:
        low_onsets: dict[float, list[MidiNote]] = defaultdict(list)
        for note in notes:
            if note.pitch < 48 and note.length_beats >= .5:
                low_onsets[round(note.start_beat, 4)].append(note)
        tight = [beat for beat, group in low_onsets.items()
                 if any(0 < high - low < 4 for low, high in pairwise(sorted({note.pitch for note in group})))]
        if tight:
            findings.append(finding(
                "tight_low_voicing", sorted(tight), {"low_close_attacks": len(tight), "pitch_ceiling_exclusive": 48},
                "Sustained chord tones start together in a close low voicing at the marked beats.",
                "If the low register sounds crowded, audition a wider inversion against the bass.",
            ))
    return findings


def _sample_rows(clips: list[dict[str, Any]], rows: dict[int, dict[str, Any]], selection: dict[str, Any],
                 start: float, window: float) -> list[dict[str, Any]]:
    known_rows = set(selection.get("row_ids") or [])
    known_clips = set(selection.get("clip_ids") or [])
    roles_by_window: dict[int, set[str | None]] = defaultdict(set)
    observed_roles: set[str | None] = set()
    remaining = clips.copy()
    sampled = []
    while remaining and len(sampled) < _MAX_CLIPS:
        spread = len(sampled) < 3 or len(sampled) % 2 == 0
        prefer_selected = len(sampled) < 2

        def score(clip: dict[str, Any], spread: bool = spread, prefer_selected: bool = prefer_selected) -> tuple[Any, ...]:
            section = int((max(start, clip["start_beat"]) - start) / window)
            role = _role(clip, rows)
            nearest = min((abs(section - measured) for measured in roles_by_window), default=0)
            overlaps = any(clip["row_id"] != prior["row_id"]
                           and max(clip["start_beat"], prior["start_beat"]) < min(
                               clip["start_beat"] + clip["length_beats"], prior["start_beat"] + prior["length_beats"])
                           for prior in sampled)
            return (prefer_selected and clip["clip_id"] not in known_clips, prefer_selected and clip["row_id"] not in known_rows,
                    section in roles_by_window if spread else not overlaps, -nearest if spread else 0,
                    role is None or role in observed_roles, role in roles_by_window.get(section, ()),
                    role not in {"chords", "pad", "bass", "drums", "melody", "lead"},
                    clip["start_beat"], str(clip["clip_id"]))

        chosen = min(remaining, key=score)
        remaining.remove(chosen)
        sampled.append(chosen)
        section = int((max(start, chosen["start_beat"]) - start) / window)
        role = _role(chosen, rows)
        roles_by_window[section].add(role)
        observed_roles.add(role)
    return sampled


async def evaluate_project_midi(bridge: DawBridge, args: dict[str, Any], selection: Any) -> dict[str, Any]:
    snapshot = await bridge.snapshot("essential")
    revision = snapshot.get("state_digest")
    if not revision:
        return {"ok": False, "error": "missing_revision"}
    scope = args.get("scope")
    clips = [clip for clip in snapshot.get("clips") or [] if clip.get("kind") == "midi"]
    window = None
    if scope == "selected":
        actual = selection if isinstance(selection, dict) else snapshot.get("selection") or {}
        clip_ids = actual.get("clip_ids") or []
        row_ids = actual.get("row_ids") or []
        clips = [clip for clip in clips if clip["clip_id"] in clip_ids or (not clip_ids and clip["row_id"] in row_ids)]
    elif scope == "clip":
        clips = [clip for clip in clips if clip["clip_id"] == args.get("clip_id")]
    elif scope == "track":
        clips = [clip for clip in clips if clip["row_id"] == args.get("row_id")]
    elif scope == "section":
        start, end = args.get("start_beat"), args.get("end_beat")
        if (not isinstance(start, (int, float)) or not isinstance(end, (int, float)) or isinstance(start, bool)
                or isinstance(end, bool) or not math.isfinite(start) or not math.isfinite(end) or not 0 <= start < end):
            return {"ok": False, "error": "invalid_window", "message": "Supply an increasing start and end beat."}
        window = (start, end)
        clips = [clip for clip in clips if clip["start_beat"] < end and clip["start_beat"] + clip["length_beats"] > start]
    elif scope != "arrangement":
        return {"ok": False, "error": "unknown_scope"}
    if not clips:
        return {"ok": False, "error": "no_midi_in_scope"}
    clips.sort(key=lambda clip: (clip["start_beat"], clip["row_id"], clip["clip_id"]))
    project = snapshot.get("project") or {}
    key, scale, known = project_key(project)
    meter = project.get("meter")
    if not isinstance(meter, dict) or not all(isinstance(meter.get(field), int) and meter[field] > 0 for field in ("numerator", "denominator")):
        return {"ok": False, "error": "meter_unavailable"}
    rows = {row["row_id"]: row for row in snapshot.get("rows") or []}
    selected = selection if isinstance(selection, dict) else snapshot.get("selection") or {}
    left, right = window or (min(clip["start_beat"] for clip in clips),
                             max(clip["start_beat"] + clip["length_beats"] for clip in clips))
    bar = beats_per_bar(meter)
    window_length = bar * max(4, math.ceil((right - left) / (bar * _MAX_WINDOWS)))
    sampled = _sample_rows(clips, rows, selected, left, window_length)
    parts = []
    observed = []
    unavailable = []
    budget = _MAX_NOTES

    async def read_notes(clip_id: str) -> Any:
        return await bridge.query("clip.notes", {"clip_id": clip_id})

    for clip in sampled:
        if type(clip.get("note_count")) is int and clip["note_count"] > min(2048, budget):
            unavailable.append(clip["clip_id"])
            continue
        try:
            notes = await source_notes(clip, read_notes)
        except IncompleteSource:
            unavailable.append(clip["clip_id"])
            continue
        if len(notes) > min(2048, budget):
            unavailable.append(clip["clip_id"])
            continue
        budget -= len(notes)
        if window:
            origin = clip["start_beat"]
            clip_left = max(0., window[0] - origin)
            clip_right = min(clip["length_beats"], window[1] - origin)
            notes = [note.model_copy(update={"start_beat": max(clip_left, note.start_beat) - clip_left,
                                            "length_beats": min(clip_right, note.end_beat) - max(clip_left, note.start_beat)})
                     for note in notes if note.end_beat > clip_left and note.start_beat < clip_right]
            clip = {**clip, "start_beat": origin + clip_left, "length_beats": clip_right - clip_left}
        observed.append((clip, notes))
    if (await bridge.snapshot("essential")).get("state_digest") != revision:
        return {"ok": False, "error": "stale_state", "message": "The project changed while reading MIDI."}
    context_clips = [{**other, "midi_notes": [note.model_dump() for note in events], "note_count": len(events), "truncated": False}
                     for other, events in observed]
    counts_by_window: list[dict[str, Any]] = []
    for start in (left + index * window_length for index in range(math.ceil((right - left) / window_length))):
        end = min(right, start + window_length)
        expected = [clip for clip in clips if clip["start_beat"] < end and clip["start_beat"] + clip["length_beats"] > start]
        measured = [(clip, notes) for clip, notes in observed
                    if clip["start_beat"] < end and clip["start_beat"] + clip["length_beats"] > start]
        sounding = [note for clip, notes in measured for note in notes
                    if clip["start_beat"] + note.start_beat < end and clip["start_beat"] + note.end_beat > start]
        measured_ids = {clip["clip_id"] for clip, _ in measured}
        unmeasured_ids = [clip["clip_id"] for clip in expected if clip["clip_id"] not in measured_ids]
        counts_by_window.append({"range_beats": [start, end], "eligible_clips": len(expected), "measured_clips": len(measured),
                                 "unmeasured_clips": len(unmeasured_ids), "unmeasured_clip_ids": unmeasured_ids[:_MAX_CLIPS],
                                 "measured_roles": sorted({role for clip, _ in measured if (role := _role(clip, rows))}),
                                 "note_density": round(len(sounding) / (end - start) * bar, 3) if measured else None,
                                 "mean_velocity": round(sum(note.velocity for note in sounding) / len(sounding), 3) if sounding else None})
    motifs: dict[tuple[int, tuple[Any, ...]], list[float]] = defaultdict(list)
    phrases: dict[int, list[dict[str, Any]]] = defaultdict(list)
    for clip, notes in observed:
        row = rows.get(clip["row_id"], {})
        instrument = clip.get("instrument_id") or row.get("instrument_id")
        role = _role(clip, rows)
        length = clip["length_beats"]
        track = MidiTrack(track_id=clip["clip_id"], role=role, instrument_id=instrument, percussion=role == "drums",
                          project_start_beat=clip["start_beat"], length_beats=length, notes=notes)
        candidate = Candidate(candidate_id=track.track_id, provider="project_snapshot", project_revision=revision,
                              context_ref=revision, tracks=[track])
        brief = {"project": {"key": key, "scale": scale, "key_known": known, "meter": meter},
                 "target": {"start_beat": track.project_start_beat}, "source": {"clip_id": track.track_id, "length_beats": length}}
        # Measure neighboring material already read for this request. Never make further note queries.
        context = await build_context(brief, {**snapshot, "clips": context_clips}, None)
        del brief["source"]
        report = evaluate(candidate, {**brief, "musical_context": context})
        preferences = _clip_preferences(track, bar, window is None) if not track.percussion else []
        findings = [{**finding, "row_id": clip["row_id"]} for finding in preferences]
        findings.extend(report["findings"])
        signature = tuple(sorted((round(note.start_beat, 4), note.pitch, round(note.length_beats, 4)) for note in notes))
        if signature:
            motifs[clip["row_id"], signature].append(clip["start_beat"])
            if not track.percussion and role in {"bass", "melody", "lead", "arp"} and len(signature) >= 3:
                phrases[clip["row_id"]].append({
                    "clip_id": track.track_id, "start": track.project_start_beat,
                    "first_attack": track.project_start_beat + signature[0][0],
                    "last_release": track.project_start_beat + max(note.end_beat for note in notes),
                    "signature": signature[:32],
                })
        parts.append({"section": scope, "clip_id": track.track_id, "row_id": clip["row_id"], "role": role,
                      "start_beat": track.project_start_beat, "length_beats": track.length_beats,
                      "constraints": report["constraints"],
                      "metrics": report["metrics"], "findings": findings[:4]})
    transitions = [{"at_beat": right_window["range_beats"][0],
                    "density_change": round(right_window["note_density"] - left_window["note_density"], 3),
                    "partial": bool(left_window["unmeasured_clips"] or right_window["unmeasured_clips"]),
                    "roles_entered": sorted(set(right_window["measured_roles"]) - set(left_window["measured_roles"])),
                    "roles_left": sorted(set(left_window["measured_roles"]) - set(right_window["measured_roles"]))}
                   for left_window, right_window in pairwise(counts_by_window)
                   if left_window["measured_clips"] and right_window["measured_clips"]]
    omitted = Counter(clip["kind"] for clip in snapshot.get("clips") or [] if clip.get("kind") and clip["kind"] != "midi")
    boundaries = []
    for row_id, phrases_on_row in phrases.items():
        for before, after in pairwise(sorted(phrases_on_row, key=lambda phrase: phrase["start"])):
            if not 0 < after["start"] - before["start"] <= window_length * 2:
                continue
            a, b = before["signature"], after["signature"]
            prefix = 0
            pitch_shift = b[0][1] - a[0][1]
            for (a_beat, a_pitch, a_length), (b_beat, b_pitch, b_length) in zip(a, b, strict=False):
                if (round(a_beat - a[0][0], 3) != round(b_beat - b[0][0], 3)
                        or b_pitch - a_pitch != pitch_shift or a_length != b_length):
                    break
                prefix += 1
            boundaries.append({"row_id": row_id, "from_clip": before["clip_id"], "to_clip": after["clip_id"],
                               "sounding_gap_beats": round(after["first_attack"] - before["last_release"], 3),
                               "motif_prefix_notes": prefix if prefix >= 3 else None,
                               "remaining_notes_differ": 3 <= prefix < max(len(a), len(b)),
                               "sampled": True})
    return {"ok": bool(parts), "scope": scope, "project_revision": revision, "window_quarter_beats": window,
            "unavailable_clips": unavailable, "clip_limit": _MAX_CLIPS,
            "analysis_window_coverage": counts_by_window, "measured_transitions": transitions,
            "motif_repeats": [{"row_id": row_id, "starts_at_beats": starts} for (row_id, _), starts in motifs.items() if len(starts) > 1],
            "sampled_phrase_boundaries": boundaries,
            "unmeasured_windows": [item["range_beats"] for item in counts_by_window if item["eligible_clips"] and not item["measured_clips"]],
            "notes_read": _MAX_NOTES - budget, "unmeasured_clip_types": dict(omitted),
            "unsupported": ["rendered_audio", "authored_section_labels", "original_vs_copied_provenance", "perceived_energy"],
            "whole_song_comprehensive": scope == "arrangement" and len(parts) == len(clips) and not omitted,
            **arrangement_evidence(parts, expected=len(clips))}
