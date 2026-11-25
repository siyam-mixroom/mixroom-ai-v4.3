"""Build a CompositionBrief from a Quick Action compose request and the snapshot.

The planner names the role and the feel. Key, meter, tempo, and the destination
row come from the project, not from the model.
"""
from __future__ import annotations

import re
from typing import Any

from ..graphs.common import stable_id
from .theory import parse_key

ROLES = frozenset({"drums", "bass", "chords", "pad", "melody", "lead", "arp"})
_ROLE_CATEGORY = {
    "drums": "drums",
    "bass": "bass",
    "chords": "chords",
    "pad": "pad",
    "melody": "lead",
    "lead": "lead",
    "arp": "arp",
}
_ROW_NAME = {"drums": "Drums", "bass": "Bass", "chords": "Chords", "pad": "Pad", "melody": "Melody", "lead": "Lead", "arp": "Arp"}


def compose_problem(args: dict[str, Any]) -> str | None:
    role = str(args.get("role") or "").strip()
    if role in {"samples", "fx"}:
        return "composer_unavailable: sample and fx parts are not available yet. Return an empty command list."
    if role not in ROLES:
        return "compose requires role drums, bass, chords, pad, melody, lead, or arp. Do not invent notes."
    bars = args.get("length_bars", 8)
    if isinstance(bars, float) and bars.is_integer():
        bars = int(bars)
    if not isinstance(bars, int) or not 1 <= bars <= 32:
        return "compose length_bars must be an integer from 1 to 32"
    tags = args.get("style_tags") or []
    if not isinstance(tags, list) or len(tags) > 8:
        return "compose style_tags must be a list of at most 8 strings"
    destination = args.get("destination")
    if destination is not None and not isinstance(destination, dict):
        return "compose destination must be a row_id or a new_row"
    return None


def build_brief(args: dict[str, Any], snapshot: dict[str, Any], manifest: dict[str, Any], *, user_text: str, digest: str | None, run_id: str) -> dict[str, Any]:
    project = snapshot.get("project") or {}
    tonic, scale = parse_key(str(project.get("key") or "C major"))
    meter = project.get("meter") or {"numerator": 4, "denominator": 4}
    role = str(args["role"])
    bars = int(args.get("length_bars") or 8)
    tags = [str(tag)[:40] for tag in (args.get("style_tags") or [])][:8]
    destination, instrument_id = _destination(args.get("destination"), role, snapshot, manifest, tags)
    constraints: dict[str, Any] = {"max_notes": 256}
    if instrument_id:
        constraints["instrument_id"] = instrument_id
    return {
        "brief_id": stable_id(run_id, f"brief:{role}:{bars}"),
        "project_digest": digest or snapshot.get("state_digest") or "",
        "project": {
            "key": tonic,
            "scale": scale,
            "meter": {"numerator": int(meter.get("numerator") or 4), "denominator": int(meter.get("denominator") or 4)},
            "tempo_bpm": float(project.get("tempo_bpm") or 120),
        },
        "target": {"destination": destination, "start_beat": float(args.get("start_beat") or 0), "length_bars": bars},
        "role": role,
        "style_tags": tags,
        "mood_tags": [],
        "energy": float(args.get("energy") or 0.5),
        "density": args.get("density") if args.get("density") in {"low", "med", "high"} else "med",
        "constraints": constraints,
        "user_text": user_text[:2000],
        "seed": int(args["seed"]) if isinstance(args.get("seed"), int) else sum(ord(ch) for ch in user_text) % 10_000,
    }


def _destination(requested: dict[str, Any] | None, role: str, snapshot: dict[str, Any], manifest: dict[str, Any], tags: list[str]) -> tuple[dict[str, Any], str | None]:
    if isinstance(requested, dict) and isinstance(requested.get("row_id"), int):
        row = next((item for item in snapshot.get("rows") or [] if isinstance(item, dict) and item.get("row_id") == requested["row_id"]), None)
        instrument_id = (row or {}).get("instrument_id")
        return {"row_id": int(requested["row_id"])}, instrument_id if isinstance(instrument_id, str) else None
    if isinstance(requested, dict) and isinstance(requested.get("new_row"), dict):
        hint = str(requested["new_row"].get("instrument_hint") or "")
        instrument_id = choose_instrument(manifest, role, tags, hint)
        name = str(requested["new_row"].get("name") or _ROW_NAME.get(role, "Part"))
        return {"new_row": {"name": name[:80], "instrument_hint": hint[:80]}}, instrument_id
    existing = _matching_row(snapshot, role)
    if existing is not None:
        return {"row_id": int(existing["row_id"])}, existing.get("instrument_id")
    instrument_id = choose_instrument(manifest, role, tags, "")
    return {"new_row": {"name": _ROW_NAME.get(role, "Part"), "instrument_hint": instrument_id or role}}, instrument_id


def _matching_row(snapshot: dict[str, Any], role: str) -> dict[str, Any] | None:
    needles = {
        "drums": ("drum",),
        "bass": ("bass",),
        "chords": ("key", "chord", "piano"),
        "pad": ("pad",),
        "melody": ("lead", "melody"),
        "lead": ("lead", "melody"),
        "arp": ("arp", "pluck"),
    }.get(role, (role,))
    for row in snapshot.get("rows") or []:
        if not isinstance(row, dict) or row.get("kind") not in {None, "midi"}:
            continue
        name = str(row.get("name") or "").lower()
        if row.get("instrument_id") and any(needle in name for needle in needles):
            return row
    return None


def choose_instrument(manifest: dict[str, Any], role: str, tags: list[str], hint: str) -> str | None:
    instruments = [item for item in manifest.get("instruments") or [] if isinstance(item, dict) and item.get("instrument_id")]
    hint_l = hint.lower()
    for instrument in instruments:
        if instrument["instrument_id"] == hint or hint_l and hint_l in str(instrument.get("name") or "").lower():
            return instrument["instrument_id"]
    category = _ROLE_CATEGORY.get(role, role)
    tagged = [item for item in instruments if category in (item.get("categories") or [])]
    if tagged:
        wanted = {tag.lower() for tag in tags}
        for instrument in tagged:
            categories = {str(item).lower() for item in instrument.get("categories") or []}
            if wanted & categories:
                return instrument["instrument_id"]
        return tagged[0]["instrument_id"]
    # The device catalog often has names and ids without role categories.
    aliases = {
        "drums": ("drum", "kit"),
        "bass": ("bass",),
        "chords": ("piano", "keys", "guitar"),
        "pad": ("pad", "string"),
        "melody": ("guitar", "lead", "piano"),
        "lead": ("guitar", "lead", "piano"),
        "arp": ("pluck", "arp"),
    }
    needles: list[str] = []
    for word in (*re.split(r"[^a-z0-9]+", hint_l), *aliases.get(role, ())):
        if word and word not in needles and (len(word) > 3 or word in {"pad", "arp", "kit"}):
            needles.append(word)
    for needle in needles:
        for instrument in instruments:
            blob = f"{instrument.get('name') or ''} {instrument['instrument_id']}".lower()
            if needle in blob:
                return instrument["instrument_id"]
    return None
