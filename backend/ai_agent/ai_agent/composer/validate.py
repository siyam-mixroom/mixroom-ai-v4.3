"""Deterministic checks before a spec is allowed to touch the project.

The renderer expands the notation. These checks then refuse an instrument the
device does not have, a pitch outside that instrument, a part that misses the
requested bars, or a pitched part that leaves the key.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any

from .render import render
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
    if kind != expected:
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
    notes = bundle["notes"]
    if not notes:
        errors.append("the part rendered no notes")
    limit = int((brief.get("constraints") or {}).get("max_notes") or 256)
    limit = min(limit, int((manifest.get("limits") or {}).get("max_notes_per_command") or 256))
    if len(notes) > limit:
        errors.append(f"the part has {len(notes)} notes; the limit is {limit}")
    ranges = (instrument or {}).get("playable_pitch_ranges") or []
    for note in notes:
        if ranges and not any(lo <= note["pitch"] <= hi for lo, hi in ranges):
            errors.append(f"pitch {note['pitch']} is outside the instrument range")
            break
        if note["start_beat"] + note["length_beats"] > bundle["length_beats"] + 1e-3:
            errors.append("a note ends after the requested bars")
            break
    project = brief["project"]
    bars = max(1, int(brief["target"]["length_bars"]))
    per_bar = len(notes) / bars
    density = brief.get("density") or "med"
    if per_bar > _DENSITY_MAX.get(density, 32):
        errors.append(f"density {density} but the part has {per_bar:.1f} notes per bar")
    allowed = scale_classes(project["key"], project["scale"])
    pitched = [note for note in notes if kind in _PITCHED]
    in_key = 1.0
    if pitched:
        hits = sum(1 for note in pitched if note["pitch"] % 12 in allowed)
        in_key = hits / len(pitched)
        if in_key < 0.9:
            errors.append(f"only {in_key:.0%} of the notes are in {project['key']} {project['scale']}")
    length = bars * beats_per_bar(project["meter"])
    if notes and max(note["start_beat"] for note in notes) < length * 0.5:
        errors.append("the part covers less than half of the requested bars")
    return Validation(not errors, list(dict.fromkeys(errors)), notes, in_key, per_bar)


def insertion_commands(brief: dict[str, Any], spec: dict[str, Any], notes: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """One midi.create_clip, or one midi.replace_notes when the brief rewrites a clip. At most 256 notes."""
    payload = [_payload_note(note) for note in notes[:256]]
    source = brief.get("source") or {}
    clip_id = (brief["target"]["destination"] or {}).get("clip_id")
    if clip_id:
        end = float(source.get("length_beats") or _length(brief))
        fitted = []
        for note in payload:
            if note["start_beat"] >= end - 1e-6:
                continue
            fitted.append({**note, "length_beats": round(min(note["length_beats"], end - note["start_beat"]), 4)})
        return [{"name": "midi.replace_notes", "args": {"clip_id": clip_id, "notes": fitted}}]
    destination = _destination(brief, spec)
    return [{
        "name": "midi.create_clip",
        "args": {
            "destination": destination,
            "start_beat": float(brief["target"]["start_beat"]),
            "length_beats": _length(brief),
            "notes": payload,
        },
    }]


def _payload_note(note: dict[str, Any]) -> dict[str, Any]:
    out = {"pitch": int(note["pitch"]), "start_beat": note["start_beat"], "length_beats": note["length_beats"]}
    if isinstance(note.get("velocity"), (int, float)):
        out["velocity"] = round(min(1.0, max(0.0, float(note["velocity"]))), 3)
    return out


def _length(brief: dict[str, Any]) -> float:
    return int(brief["target"]["length_bars"]) * beats_per_bar(brief["project"]["meter"])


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
