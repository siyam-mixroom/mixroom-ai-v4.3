"""Deterministic checks before a spec is allowed to touch the project.

The renderer expands the notation. These checks then refuse an instrument the
device does not have, a pitch outside that instrument, a part that misses the
requested bars, or a pitched part that leaves the key.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any

from ..graphs.common import stable_id
from .context import harmony_spans
from .harmonic_fit import assess_harmony
from .models import contract_problems
from .render import render
from .source import IncompleteSource, note_limit, parse_notes, replacement_limit
from .theory import beats_per_bar, scale_classes

_PITCHED = frozenset({"chords", "line", "arp"})
_ROLE_KIND = {
    "drums": "drums",
    "bass": "line",
    "melody": "line",
    "lead": "line",
    "chords": "chords",
    "pad": "chords",
    "arp": "arp",
    "fx": "samples",
    "samples": "samples",
}
_DENSITY_MAX = {"low": 6.0, "med": 12.0, "high": 32.0}


def density_note_limit(brief: dict[str, Any]) -> int:
    bars = max(1.0, _length(brief) / beats_per_bar(brief["project"]["meter"]))
    return int(bars * _DENSITY_MAX.get(brief.get("density") or "med", 32))


@dataclass
class Validation:
    ok: bool
    errors: list[str] = field(default_factory=list)
    notes: list[dict[str, Any]] = field(default_factory=list)
    in_key_ratio: float = 1.0
    notes_per_bar: float = 0.0


def validate(spec: dict[str, Any], brief: dict[str, Any], manifest: dict[str, Any]) -> Validation:
    errors: list[str] = []
    kind = (spec.get("notation") or {}).get("kind")
    expected = _ROLE_KIND.get(brief.get("role") or spec.get("role") or "")
    if kind == "phrases":
        phrases = spec["notation"]["phrases"]
        if any(item.get("notation", {}).get("kind") not in {None, expected, "rest"} for item in phrases):
            errors.append(f"phrase notation does not match role {brief.get('role')}")
    elif kind != expected:
        errors.append(f"notation {kind} does not match role {brief.get('role')}")
    if kind == "samples":
        errors.append("sample placement is not available yet")
        return Validation(False, errors)
    instrument = _instrument(manifest, (spec.get("instrument") or {}).get("instrument_id"))
    if instrument is None:
        errors.append(f"instrument {(spec.get('instrument') or {}).get('instrument_id')!r} is not on this device")
    row_instrument = _row_instrument(brief, manifest)
    if row_instrument and instrument and row_instrument["instrument_id"] != instrument["instrument_id"]:
        errors.append(f"instrument must be {row_instrument['instrument_id']} for the chosen row")
        instrument = row_instrument
    try:
        bundle = render(spec, brief, instrument)
    except (KeyError, TypeError, ValueError, ZeroDivisionError) as exc:
        return Validation(False, errors + [f"notation could not be rendered: {exc}"])
    checked = validate_notes(bundle["notes"], brief, manifest, instrument, pitched=expected in _PITCHED)
    checked.errors[:0] = errors + contract_problems("GeneratedMusicBundle", bundle)
    checked.ok = not checked.errors
    return checked


def validate_notes(notes: list[dict[str, Any]], brief: dict[str, Any], manifest: dict[str, Any],
                   instrument: dict[str, Any] | None, *, pitched: bool = True,
                   enforce_style_heuristics: bool = True) -> Validation:
    errors = []
    try:
        validated = parse_notes(notes, _length(brief))
    except IncompleteSource as exc:
        return Validation(False, [str(exc).replace("source note", "generated note")])
    if not validated:
        return Validation(False, ["Silent phrases can contain rests, but the editor requires a note to create or replace a clip."])
    constraints = brief.get("constraints") or {}
    limit = int(constraints.get("max_notes") or 512)
    limit = min(limit, replacement_limit(manifest) if brief["target"]["destination"].get("clip_id") else 512)
    if len(validated) > limit:
        errors.append(f"the part has {len(validated)} notes; the limit is {limit}")
    ranges = []
    for item in (instrument or {}).get("playable_pitch_ranges") or []:
        low, high = (item.get("low"), item.get("high")) if isinstance(item, dict) else item
        ranges.append((low, high))
    requested_range = constraints.get("pitch_range")
    excluded = set(constraints.get("avoid_pitch_classes") or [])
    for note in validated:
        if ranges and not any(low <= note.pitch <= high for low, high in ranges):
            errors.append(f"pitch {note.pitch} is outside the instrument range")
            break
        if requested_range and not requested_range[0] <= note.pitch <= requested_range[1]:
            errors.append(f"pitch {note.pitch} is outside the requested range")
            break
        if note.pitch % 12 in excluded:
            errors.append(f"pitch {note.pitch} violates a requested pitch-class restriction")
            break
    project = brief["project"]
    bars = max(1.0, _length(brief) / beats_per_bar(project["meter"]))
    per_bar = len(validated) / bars
    density = brief.get("density") or "med"
    if enforce_style_heuristics and len(validated) > max(density_note_limit(brief), len((brief.get("source") or {}).get("notes") or [])):
        errors.append(f"density {density} but the part has {per_bar:.1f} notes per bar")
    in_key = 1.0
    if pitched and constraints.get("diatonic_only") and not project.get("key_known", True):
        errors.append("the explicitly requested diatonic restriction needs a known project key")
    elif pitched and project.get("key_known", True):
        allowed = scale_classes(project["key"], project["scale"])
        in_key = sum(note.pitch % 12 in allowed for note in validated) / len(validated)
        if constraints.get("diatonic_only") and in_key < 1:
            errors.append(f"the part includes pitches outside the explicitly requested {project['key']} {project['scale']}")
    role = brief["role"]
    harmony_roles = {"bass", "chords", "pad", "arp"}
    background_motif = role in {"melody", "lead"} and (brief.get("song_direction") or {}).get("intended_use") == "background"
    if enforce_style_heuristics and pitched and (role in harmony_roles or background_motif):
        if brief.get("harmony_origin") in {"explicit", "approved_plan"}:
            spans = harmony_spans(brief["harmony"], _length(brief))
        elif any(item["relation"] == "follow_harmony" for item in brief.get("relationships") or []):
            spans = [(span["start_beat"], span["end_beat"], span["chord"])
                     for span in (brief.get("musical_context") or {}).get("harmony_spans") or []]
        else:
            spans = []
        duration_fit = assess_harmony(validated, spans, project)
        conflict = next((item for item in duration_fit["tensions"] if item["kind"] == "prominent_unresolved_tension"), None)
        ratio = duration_fit["chord_tone_duration_ratio"]
        sustained_mismatch = ratio is not None and ratio < .25 and duration_fit["compared_note_beats"] >= 4.
        if conflict and (role in harmony_roles or sustained_mismatch):
            errors.append(f"the {role} at beat {conflict['start_beat']:g} does not fit the requested {conflict['chord']} "
                          f"for {conflict['duration_beats']:g} sounding beats")
    return Validation(not errors, errors, [note.model_dump() for note in validated], in_key, per_bar)


def insertion_commands(brief: dict[str, Any], spec: dict[str, Any], notes: list[dict[str, Any]],
                       manifest: dict[str, Any] | None = None, *, share_new_row: bool = False) -> list[dict[str, Any]]:
    length = _length(brief)
    payload = sorted(parse_notes(notes, length), key=lambda note: (note.start_beat, note.pitch))
    clip_id = brief["target"]["destination"].get("clip_id")
    if clip_id:
        limit = replacement_limit(manifest or {})
        if len(payload) > limit:
            raise ValueError(f"full-clip replacement supports at most {limit} notes")
        return [{"name": "midi.replace_notes", "args": {"clip_id": clip_id, "notes": [note.model_dump() for note in payload]}}]
    limit = note_limit(manifest or {})
    segments = []
    start = 0.0
    while payload:
        if len(payload) <= limit:
            end, split = length, len(payload)
        else:
            split = limit
            while split and max(note.end_beat for note in payload[:split]) > payload[split].start_beat:
                split -= 1
            if not split:
                raise ValueError("a phrase exceeds the note limit without a boundary that preserves held notes")
            end = payload[split].start_beat
            bar = beats_per_bar(brief["project"]["meter"])
            preceding_bar = (end // bar) * bar
            if preceding_bar >= max(note.end_beat for note in payload[:split]):
                end = preceding_bar
        segments.append((start, end, [
            {**note.model_dump(), "start_beat": note.start_beat - start} for note in payload[:split]
        ]))
        payload = payload[split:]
        start = end
    destination = _destination(brief, spec)
    commands = []
    supports_row_ref = (manifest or {}).get("midi_create_clip_row_ref") is True and "row.create" in (manifest or {}).get("commands", [])
    if "new_row" in destination and len(segments) > 1 and not share_new_row and supports_row_ref:
        row = destination["new_row"]
        row_command = stable_id(brief["brief_id"], "create_composition_row")
        commands.append({"name": "row.create", "command_id": row_command, "args": {
            "name": row["name"], "lane": {"kind": "midi", "instrument_id": row["instrument_id"]}, "position": {"kind": "end"},
        }})
        destination = {"row_ref": {"command_id": row_command, "output": "row"}}
    for index, (start, end, segment_notes) in enumerate(segments, 1):
        placed = destination
        if "new_row" in destination and len(segments) > 1 and not share_new_row:
            row = destination["new_row"]
            suffix = f" ({index})"
            placed = {"new_row": {**row, "name": row["name"][:80 - len(suffix)] + suffix}}
        commands.append({"name": "midi.create_clip", "args": {
            "destination": placed,
            "start_beat": float(brief["target"]["start_beat"]) + start,
            "length_beats": end - start,
            "notes": segment_notes,
        }})
    return commands


def _length(brief: dict[str, Any]) -> float:
    return (brief.get("source") or {}).get("length_beats") or int(brief["target"]["length_bars"]) * beats_per_bar(brief["project"]["meter"])


def _destination(brief: dict[str, Any], spec: dict[str, Any]) -> dict[str, Any]:
    destination = brief["target"]["destination"]
    if "row_id" in destination:
        return {"row_id": int(destination["row_id"])}
    new_row = destination.get("new_row") or {}
    return {"new_row": {"name": str(new_row.get("name") or _title(brief.get("role") or "Part")), "instrument_id": spec["instrument"]["instrument_id"]}}


def _title(role: str) -> str:
    return {"drums": "Drums", "bass": "Bass", "chords": "Chords", "pad": "Pad", "melody": "Melody", "lead": "Lead", "arp": "Arp"}.get(role, "Part")


def _instrument(manifest: dict[str, Any], instrument_id: str | None) -> dict[str, Any] | None:
    for instrument in manifest.get("instruments") or []:
        if isinstance(instrument, dict) and instrument.get("instrument_id") == instrument_id:
            return instrument
    return None


def _row_instrument(brief: dict[str, Any], manifest: dict[str, Any]) -> dict[str, Any] | None:
    destination = (brief.get("target") or {}).get("destination") or {}
    return None if "row_id" not in destination else _instrument(manifest, (brief.get("constraints") or {}).get("instrument_id"))
