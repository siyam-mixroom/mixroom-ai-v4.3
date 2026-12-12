"""Compact project text the agent puts in the prompt and in batch checks."""
from __future__ import annotations

from typing import Any


def instrument_catalog_text(manifest: dict[str, Any]) -> str:
    instruments = manifest.get("instruments") or []
    if len(instruments) > 24:
        return f"{len(instruments)} instruments. Call find_instrument with a name or family to get exact IDs."
    lines = []
    for instrument in manifest.get("instruments") or []:
        if not isinstance(instrument, dict):
            continue
        instrument_id = str(instrument.get("instrument_id") or "").strip()
        if not instrument_id:
            continue
        name = str(instrument.get("name") or instrument_id).strip()
        lines.append(f"- {instrument_id}: {name}")
    lines.sort()
    return "\n".join(lines)


MAX_ROWS = 64
MAX_CLIPS = 48
NOT_REPORTED = "not_reported"


def compact_snapshot(snap: dict[str, Any], selection: dict[str, Any] | None = None) -> dict[str, Any]:
    """Drop note lists and effect parameters; keep identity, levels, mix state and selection.

    selection is what the user had selected when they sent the message. It wins
    over the snapshot's own selection. Selected rows and clips are always kept,
    even past the caps. A field the app didn't send is "not_reported", never a guess.
    """
    project = snap.get("project") or {}
    all_rows = [_row(r) for r in snap.get("rows") or [] if isinstance(r, dict)]
    all_clips = [_clip(c) for c in snap.get("clips") or [] if isinstance(c, dict)]
    chosen = resolve_selection(selection or snap.get("selection"), all_rows, all_clips, project.get("playhead_beat"))
    keep_rows = {r["row_id"] for r in chosen["rows"]} | {c["row_id"] for c in chosen["clips"]}
    keep_clips = {c["clip_id"] for c in chosen["clips"]}
    rows = [r for i, r in enumerate(all_rows) if i < MAX_ROWS or r["row_id"] in keep_rows]
    clips = [c for i, c in enumerate(all_clips) if i < MAX_CLIPS or c["clip_id"] in keep_clips]
    groups = []
    for g in snap.get("groups") or []:
        if isinstance(g, dict) and g.get("group_id"):
            groups.append({"group_id": g["group_id"], "name": g.get("name"), "row_ids": _reported(g, "row_ids")})
    out_project = {k: _reported(project, k) for k in ("project_id", "tempo_bpm", "key", "meter", "playhead_beat")}
    if "key_source" in project:
        out_project["key_source"] = project["key_source"]
    out: dict[str, Any] = {
        "state_digest": snap.get("state_digest"),
        "project": out_project,
        "selection": chosen,
        "rows": rows,
        "clips": clips,
        "groups": groups,
        "totals": {"rows": len(all_rows), "clips": len(all_clips)},
    }
    if len(rows) < len(all_rows) or len(clips) < len(all_clips):
        out["totals"]["shown"] = {"rows": len(rows), "clips": len(clips)}
    return out


def _reported(source: dict[str, Any], key: str) -> Any:
    return source[key] if key in source else NOT_REPORTED


def _row(r: dict[str, Any]) -> dict[str, Any]:
    row = {k: _reported(r, k) for k in ("row_id", "name", "kind", "gain_db", "pan", "muted", "soloed")}
    if r.get("instrument_id"):
        row["instrument_id"] = r["instrument_id"]
    for key in ("role", "group_id"):
        if r.get(key):
            row[key] = r[key]
    effects = r.get("effects")
    if isinstance(effects, list):
        row["effects"] = [
            {k: e.get(k) for k in ("effect_instance_id", "effect_id", "bypassed") if k in e}
            for e in effects if isinstance(e, dict)
        ]
    else:
        row["effects"] = NOT_REPORTED
    if isinstance(r.get("automation_targets"), list) and r["automation_targets"]:
        row["automation_targets"] = r["automation_targets"]
    return row


def _clip(c: dict[str, Any]) -> dict[str, Any]:
    clip = {k: c.get(k) for k in ("clip_id", "row_id", "kind", "name", "start_beat", "length_beats")}
    if c.get("instrument_id"):
        clip["instrument_id"] = c["instrument_id"]
    if c.get("kind") == "midi":
        notes = c.get("midi_notes")
        clip["note_count"] = c.get("note_count", len(notes) if isinstance(notes, list) else NOT_REPORTED)
    return clip


def resolve_selection(raw: Any, rows: list[dict[str, Any]], clips: list[dict[str, Any]], playhead: Any = None) -> dict[str, Any]:
    """Selected rows and clips with their names and positions. Ids that are not in the snapshot are dropped."""
    selection = raw if isinstance(raw, dict) else {}
    by_row = {r["row_id"]: r for r in rows if isinstance(r.get("row_id"), int)}
    by_clip = {c["clip_id"]: c for c in clips if isinstance(c.get("clip_id"), str) and c["clip_id"]}
    out_rows = []
    for row_id in _ids(selection.get("row_ids"), int):
        row = by_row.get(row_id)
        if row is not None:
            out_rows.append({k: row.get(k) for k in ("row_id", "name", "kind", "instrument_id")})
    out_clips = []
    for clip_id in _ids(selection.get("clip_ids"), str):
        clip = by_clip.get(clip_id)
        if clip is None:
            continue
        row = by_row.get(clip.get("row_id")) or {}
        picked = {
            "clip_id": clip_id, "row_id": clip.get("row_id"), "row_name": row.get("name"), "name": clip.get("name"),
            "kind": clip.get("kind"), "start_beat": clip.get("start_beat"), "length_beats": clip.get("length_beats"),
        }
        if isinstance(clip.get("note_count"), int):
            picked["note_count"] = clip["note_count"]
        out_clips.append(picked)
    beat = selection.get("playhead_beat", playhead)
    out: dict[str, Any] = {"rows": out_rows, "clips": out_clips}
    if isinstance(beat, (int, float)) and not isinstance(beat, bool) and beat >= 0:
        out["playhead_beat"] = round(float(beat), 3)
    return out


def _ids(raw: Any, kind: type) -> list[Any]:
    seen: list[Any] = []
    for value in raw if isinstance(raw, list) else []:
        if isinstance(value, kind) and not isinstance(value, bool) and value not in seen:
            seen.append(value)
    return seen[:16]
