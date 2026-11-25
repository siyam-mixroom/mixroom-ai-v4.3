"""Compact project text the agent puts in the prompt and in batch checks."""
from __future__ import annotations

from typing import Any


def instrument_catalog_text(manifest: dict[str, Any]) -> str:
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


def compact_snapshot(snap: dict[str, Any]) -> dict[str, Any]:
    """Drop note lists and automation. The checker needs identity, levels, and selection."""
    project = snap.get("project") or {}
    rows = []
    for r in (snap.get("rows") or [])[:64]:
        if not isinstance(r, dict):
            continue
        rows.append({
            "row_id": r.get("row_id"),
            "name": r.get("name"),
            "kind": r.get("kind"),
            "instrument_id": r.get("instrument_id"),
            "gain_db": r.get("gain_db"),
            "pan": r.get("pan"),
            "muted": r.get("muted"),
            "soloed": r.get("soloed"),
            "effects": r.get("effects") if isinstance(r.get("effects"), list) else [],
        })
    clips = []
    for c in (snap.get("clips") or [])[:48]:
        if not isinstance(c, dict):
            continue
        clips.append({k: c.get(k) for k in ("clip_id", "row_id", "kind", "name", "start_beat", "length_beats", "instrument_id")})
    groups = []
    for g in snap.get("groups") or []:
        if isinstance(g, dict) and g.get("group_id"):
            groups.append({"group_id": g["group_id"], "name": g.get("name")})
    return {
        "state_digest": snap.get("state_digest"),
        "project": {k: project.get(k) for k in ("project_id", "tempo_bpm", "key", "meter", "playhead_beat", "row_count")},
        "selection": snap.get("selection") or {},
        "rows": rows,
        "clips": clips,
        "groups": groups,
    }
