"""Build a CompositionBrief from a compose call and the snapshot.

The agent names the role, the feel and the target. Key, meter, tempo, and the
destination come from the project, not from the model. With clip_id the brief
rewrites that clip: its notes are the source, and its row, instrument, start and
length stay.
"""
from __future__ import annotations

import math
import re
from typing import Any

from ..graphs.common import stable_id
from .motifs import KINDS
from .render import drum_lane_pitches
from .source import replacement_limit
from .theory import beats_per_bar, project_key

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
        return "composer_unavailable: compose can't write sample or fx parts; sample_place with query_library_search places library sounds."
    if role not in ROLES:
        return f"compose role must be one of {', '.join(sorted(ROLES))}"
    if "hat_phrasing" in args:
        phrase = args["hat_phrasing"]
        if (not isinstance(phrase, dict) or role != "drums" or not args.get("clip_id")
                or set(phrase) != {"interval_bars", "ending_fill"}
                or type(phrase["interval_bars"]) is not int or not 1 <= phrase["interval_bars"] <= 32
                or type(phrase["ending_fill"]) is not bool):
            return "Hat phrasing needs an existing drum clip, a 1–32 bar interval, and an explicit ending-fill choice."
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
    if args.get("clip_id") is not None and not (isinstance(args["clip_id"], str) and args["clip_id"].strip()):
        return "compose clip_id must be the id of a MIDI clip from the snapshot"
    if args.get("brief") is not None and not isinstance(args["brief"], str):
        return "compose brief must be text"
    if args.get("provider") not in (None, "llm", "rules", "midi_llm", "hybrid", "direct_midi"):
        return "compose provider is unavailable"
    if args.get("operation") not in (None, "humanize", "variation", "harmonize", "reharmonize"):
        return "compose source operation is unsupported"
    kind = args.get("variation_kind")
    amount = args.get("variation_amount")
    if kind is not None and (kind not in KINDS or args.get("operation") != "variation"):
        return "compose variation_kind requires an explicit variation operation"
    if amount is not None and (kind not in {"chromatic", "diatonic", "register"} or
                               type(amount) is not int or not -12 <= amount <= 12 or (kind == "register" and abs(amount) > 3)):
        return "variation_amount must fit the requested degree, chromatic or octave shift"
    cycles = args.get("refinement_cycles", 0)
    if not isinstance(cycles, int) or isinstance(cycles, bool) or not 0 <= cycles <= 2:
        return "compose refinement_cycles must be an integer from 0 to 2"
    references = args.get("reference_clip_ids", [])
    if (not isinstance(references, list) or len(references) > 8
            or any(not isinstance(ref, str) or not 1 <= len(ref) <= 160 for ref in references)
            or len(set(references)) != len(references)):
        return "compose reference_clip_ids must contain up to eight distinct MIDI clip IDs"
    for field in ("start_beat", "energy"):
        if field in args and (type(args[field]) not in (int, float) or not math.isfinite(args[field])):
            return f"compose {field} must be finite"
    return None


def build_brief(args: dict[str, Any], snapshot: dict[str, Any], manifest: dict[str, Any], *, user_text: str, digest: str | None, run_id: str,
                source_notes: list[dict[str, Any]] | None = None) -> dict[str, Any]:
    project = snapshot.get("project") or {}
    tonic, scale, key_known = project_key(project)
    approved = args.get("approved_project")
    if approved:
        tonic, scale, key_known = approved["key"], approved["scale"], True
    meter = project.get("meter") or {"numerator": 4, "denominator": 4}
    meter = {"numerator": int(meter.get("numerator") or 4), "denominator": int(meter.get("denominator") or 4)}
    role = str(args["role"])
    tags = [str(tag).strip()[:40] for tag in (args.get("style_tags") or []) if str(tag).strip()][:8]
    text = str(args.get("brief") or "").strip() or user_text
    clip = find_clip(snapshot, args.get("clip_id"))
    source: dict[str, Any] | None = None
    if clip is not None:
        row = next((r for r in snapshot.get("rows") or [] if isinstance(r, dict) and r.get("row_id") == clip.get("row_id")), {})
        instrument_id = clip.get("instrument_id") or row.get("instrument_id")
        length_beats = float(clip.get("length_beats") or beats_per_bar(meter) * 8)
        bars = max(1, min(32, math.ceil(length_beats / beats_per_bar(meter) - 1e-6)))
        start = float(clip.get("start_beat") or 0)
        destination: dict[str, Any] = {"clip_id": clip["clip_id"], "row_id": int(clip["row_id"])}
        source = {"clip_id": clip["clip_id"], "length_beats": length_beats, "notes": _note_rows(source_notes or [])}
    else:
        bars = int(args.get("length_bars") or 8)
        destination, instrument_id = _destination(args.get("destination"), role, snapshot, manifest, tags, args.get("instrument_id"))
        start = args.get("start_beat")
        if not isinstance(start, (int, float)) or isinstance(start, bool):
            playhead = project.get("playhead_beat", (snapshot.get("selection") or {}).get("playhead_beat"))
            start = playhead if isinstance(playhead, (int, float)) else 0
        start = max(0.0, float(start))
    constraints: dict[str, Any] = {"max_notes": replacement_limit(manifest) if source else 512, **(args.get("constraints") or {})}
    if isinstance(instrument_id, str) and instrument_id:
        constraints["instrument_id"] = instrument_id
    brief: dict[str, Any] = {
        "brief_id": stable_id(run_id, f"brief:{role}:{bars}:{start}:{args.get('clip_id') or destination}"),
        "project_digest": digest or snapshot.get("state_digest") or "",
        "project": {
            "key": tonic,
            "scale": scale,
            "key_known": key_known,
            "meter": meter,
            "tempo_bpm": float(project.get("tempo_bpm") or 120),
        },
        "target": {"destination": destination, "start_beat": start, "length_bars": bars},
        "role": role,
        "style_tags": tags,
        "mood_tags": [str(tag).strip()[:40] for tag in (args.get("mood_tags") or []) if str(tag).strip()][:8],
        "energy": float(args.get("energy", 0.5)),
        "density": args.get("density") or ((args.get("groove") or {}).get("density") if isinstance(args.get("groove"), dict) else None) or "med",
        "constraints": constraints,
        "user_text": text[:2000],
        "seed": int(args["seed"]) if isinstance(args.get("seed"), int) else sum(ord(ch) for ch in text) % 10_000,
    }
    if source is not None:
        brief["source"] = source
    for field in ("harmony", "groove", "relationships", "section", "n_candidates", "song_direction"):
        if args.get(field) is not None:
            brief[field] = args[field]
    return brief


def find_clip(snapshot: dict[str, Any], clip_id: Any) -> dict[str, Any] | None:
    if not isinstance(clip_id, str) or not clip_id:
        return None
    return next((c for c in snapshot.get("clips") or [] if isinstance(c, dict) and c.get("clip_id") == clip_id), None)


def _note_rows(notes: list[dict[str, Any]]) -> list[list[float]]:
    rows = []
    for note in notes:
        if isinstance(note, dict) and isinstance(note.get("pitch"), int):
            velocity = note.get("velocity")
            rows.append([note["pitch"], float(note.get("start_beat") or 0), float(note.get("length_beats") or 0),
                         float(velocity) if isinstance(velocity, (int, float)) else 0.8])
    return rows


def _destination(requested: dict[str, Any] | None, role: str, snapshot: dict[str, Any], manifest: dict[str, Any], tags: list[str],
                 instrument_id: Any = None) -> tuple[dict[str, Any], str | None]:
    if isinstance(requested, dict) and isinstance(requested.get("row_id"), int):
        row = next((item for item in snapshot.get("rows") or [] if isinstance(item, dict) and item.get("row_id") == requested["row_id"]), None)
        row_instrument = (row or {}).get("instrument_id")
        return {"row_id": int(requested["row_id"])}, row_instrument if isinstance(row_instrument, str) else None
    hint = str(instrument_id or "")
    name = _ROW_NAME.get(role, "Part")
    if isinstance(requested, dict) and isinstance(requested.get("new_row"), dict):
        hint = str(requested["new_row"].get("instrument_hint") or hint)
        name = str(requested["new_row"].get("name") or name)
    chosen = str(instrument_id) if instrument_id else choose_instrument(manifest, role, tags, hint)
    return {"new_row": {"name": name[:80], "instrument_hint": (hint or chosen or role)[:80]}}, chosen


_BACKGROUND_PALETTE = {
    "chords": ("mixroom.fm_keys", "sfz.vsco.upright_piano"),
    "pad": ("mixroom.sarah_harmonic",),
    "bass": ("mixroom.mellow_sub", "mixroom.duck_synth"),
    "melody": ("mixroom.gentle_pluck", "mixroom.air_pluck"),
    "lead": ("mixroom.gentle_pluck",),
    "arp": ("mixroom.air_pluck",),
    "drums": ("sfz.lmms.electronic_drum_kit", "sfz.virtuosity.mixroom_drum_kit"),
}
_HOUSE_PALETTE = {
    "chords": ("mixroom.house_organ", "mixroom.fm_keys"),
    "bass": ("mixroom.duck_synth", "mixroom.mellow_sub"),
    "lead": ("mixroom.neon_lead",),
    "drums": ("sfz.lmms.electronic_drum_kit",),
}


def choose_song_instrument(manifest: dict[str, Any], role: str, tags: list[str], hint: str, use: str, *,
                           user_request: str | None = None) -> str | None:
    instruments = {item["instrument_id"]: item for item in manifest.get("instruments", []) if item.get("instrument_id")}
    normalized = hint.strip().casefold()
    exact = next((identifier for identifier, item in instruments.items()
                  if normalized in {identifier.casefold(), str(item.get("name") or "").casefold()}), None)
    if exact and user_request is not None and not exact.startswith("mixroom.gm."):
        name = str(instruments[exact].get("name") or exact)
        explicit = any(value.casefold() in user_request.casefold() for value in (name, exact))
        if not explicit and (preferred := _preferred_gm(instruments.values(), role, name)):
            return preferred
    if exact is not None or "." in normalized and " " not in normalized:
        # An exact catalog choice should not be silently replaced.
        return choose_instrument(manifest, role, tags, exact) if exact is not None else None
    generic = {"keys", "soft keys", "warm keys", "chords", "pad", "warm pad", "bass", "round bass",
               "soft percussion", "drums", "melody", "lead", "arp", ""}
    wanted = _HOUSE_PALETTE.get(role, ()) if "house" in tags else _BACKGROUND_PALETTE.get(role, ()) if use == "background" else ()
    if matched := _preferred_gm(instruments.values(), role, hint):
        return matched
    if normalized in generic:
        for identifier in wanted:
            item = instruments.get(identifier)
            if item is not None and item.get("playable_pitch_ranges") and (
                    role != "drums" or {"kick", "snare"} <= drum_lane_pitches(item).keys()):
                return identifier
    return choose_instrument(manifest, role, tags, hint)


def _preferred_gm(instruments, role: str, hint: str) -> str | None:
    palette = [item for item in instruments if item["instrument_id"].startswith("mixroom.gm.")
               and item.get("playable_pitch_ranges") and (role == "drums") == item["instrument_id"].endswith(".kit")
               and (role != "drums" or {"kick", "snare"} <= drum_lane_pitches(item).keys())]
    if not palette:
        return None
    text = hint.casefold()
    for item in palette:
        name = str(item.get("name") or "").removeprefix("GM ").casefold()
        if name and name in text:
            return item["instrument_id"]
    for family in ("glockenspiel", "celesta", "vibraphone", "electric piano", "piano", "pizzicato", "strings", "guitar", "bass", "pad"):
        if family in text:
            return next((item["instrument_id"] for item in palette if family in str(item.get("name")).casefold()), None)
    default = {"drums": "kit", "bass": "32", "chords": "0", "melody": "11", "lead": "0", "pad": "89", "arp": "8"}.get(role)
    return next((item["instrument_id"] for item in palette if item["instrument_id"].rsplit(".", 1)[-1] == default), None)


def choose_instrument(manifest: dict[str, Any], role: str, tags: list[str], hint: str) -> str | None:
    instruments = [item for item in manifest.get("instruments") or [] if isinstance(item, dict) and item.get("instrument_id")]
    if role == "drums":
        explicit = next((item for item in instruments if item["instrument_id"] == hint), None)
        instruments = [item for item in instruments if {"kick", "snare"} <= drum_lane_pitches(item).keys()]
        if explicit is not None and explicit not in instruments:
            return None
    hint_l = hint.strip().lower()
    exact = next((item for item in instruments if hint_l in {item["instrument_id"].lower(), str(item.get("name") or "").lower()}), None)
    if exact:
        return exact["instrument_id"]
    if preferred := _preferred_gm(instruments, role, hint):
        return preferred
    for instrument in instruments:
        if instrument["instrument_id"] == hint or hint_l and hint_l in str(instrument.get("name") or "").lower():
            return instrument["instrument_id"]
    for instrument in instruments:
        name = str(instrument.get("name") or "").lower()
        if name and re.search(rf"\b{re.escape(name)}\b", hint_l):
            return instrument["instrument_id"]
    # Prefer an instrument family over a shared adjective such as "electric" or "synth".
    words = re.findall(r"[a-z0-9]+", hint_l)
    for family in ("piano", "keys", "pad", "pluck", "guitar", "bass"):
        if family not in words:
            continue
        for instrument in instruments:
            if family in re.findall(r"[a-z0-9]+", str(instrument.get("name") or "").lower()):
                return instrument["instrument_id"]
        # An unavailable named family should fall back by musical role.
        words = []
        break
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
    for word in (*words, *aliases.get(role, ())):
        if word and word not in needles and (len(word) > 3 or word in {"pad", "arp", "kit"}):
            needles.append(word)
    for needle in needles:
        for instrument in instruments:
            blob = f"{instrument.get('name') or ''} {instrument['instrument_id']}".lower()
            if needle in blob:
                return instrument["instrument_id"]
    return None
