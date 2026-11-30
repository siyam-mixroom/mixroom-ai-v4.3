"""Scope hosted house evidence to the rows and ranges actually produced."""
from __future__ import annotations

import math
from collections import defaultdict
from typing import Any

from ai_agent.bridge.daw_bridge import BridgeError, DawBridge

ROLES = {"bass", "drums"}
Window = tuple[float, float]
Scope = tuple[str, int, Window]


def house_scopes(placement: dict[str, Any], snapshot: dict[str, Any]) -> set[Scope]:
    tempo = snapshot["project"]["tempo_bpm"]
    clips = {item["clip_id"]: item for item in snapshot["clips"]}
    scopes: set[Scope] = set()
    notes: dict[str, dict[str, int]] = defaultdict(dict)
    rows: dict[int, str] = {}
    for part in placement.get("parts", []):
        role = part.get("role")
        if role not in ROLES:
            continue
        left, right = part["range_beats"]
        if not 0 <= left < right <= placement["end_beat"] + .002 or not part["clip_ids"]:
            raise ValueError("Invalid verified house placement range")
        for clip_id in part["clip_ids"]:
            clip = clips.get(clip_id, {})
            if clip.get("kind") != "midi" or clip.get("note_count", 0) < 1:
                raise ValueError("A required house clip has no live MIDI notes")
            row, start = clip["row_id"], clip["start_beat"]
            end = start + clip["length_beats"]
            if rows.setdefault(row, role) != role or not left - .002 <= start < end <= right + .002:
                raise ValueError("A required house row or range cannot isolate its role")
            notes[role][clip_id] = clip["note_count"]
            if (end - start) * 60 / tempo > 30 + 1e-6:
                raise ValueError("A required house placement exceeds the scoped measurement window")
            scopes.add((role, row, (round(start, 6), round(end, 6))))
    # One short loop should fit within the editor's bounded row analysis.
    if len(scopes) > 8 or any(sum(notes[role].values()) < 2 for role in ROLES):
        raise ValueError("House requires meaningful bass and drum MIDI within eight scoped windows")
    for role, row, (left, right) in scopes:
        if any(clip["row_id"] == row and clip["clip_id"] not in notes[role]
               and clip["start_beat"] < right - .002 and clip["start_beat"] + clip["length_beats"] > left + .002
               for clip in clips.values()):
            raise ValueError("Other clips overlap a required role's scoped window")
    return scopes


def house_audibility(scopes: set[Scope], responses: dict[Window, Any], *, revision: str, run_id: str) -> dict[str, Any]:
    observed = []
    for role, row_id, window in sorted(scopes):
        payload = responses.get(window) or {}
        rows = [row for row in payload.get("rows", []) if row.get("row_id") == row_id]
        analysis = (rows[0].get("analysis") or {}) if len(rows) == 1 else {}
        waveform = analysis.get("waveform") or {}
        bounds = waveform.get("range_beats") or []
        loudness = (waveform.get("loudness") or {}).get("integrated_lufs")
        valid = (analysis.get("source") == "render" and len(bounds) == 2
                 and all(abs(a - b) <= 1e-6 for a, b in zip(window, bounds, strict=True))
                 and waveform.get("project_revision") == revision and waveform.get("run_id") == run_id
                 and waveform.get("scope") and waveform.get("query_id") and waveform.get("sha256")
                 and waveform.get("render_config") == "juce_solo_pre_master_pcm16_v1")
        audible = valid and isinstance(loudness, (int, float)) and math.isfinite(loudness)
        observed.append({"role": role, "row_id": row_id, "range_beats": window,
                         "status": "audible" if audible else "silent" if valid else "unavailable",
                         "query_failure": payload.get("query_failure"),
                         "waveform": waveform if valid else None})
    statuses = {item["status"] for item in observed}
    status = ("unavailable" if "unavailable" in statuses or {item["role"] for item in observed} != ROLES else
              "failed" if "silent" in statuses else "verified")
    return {"status": status, "revision": revision, "windows": observed}


async def measure_house(bridge: DawBridge, placement: dict[str, Any]) -> dict[str, Any]:
    try:
        snapshot = await bridge.snapshot("essential")
        revision = snapshot["state_digest"]
        scopes = house_scopes(placement, snapshot)
        grouped: dict[Window, set[int]] = defaultdict(set)
        for _, row, window in scopes:
            grouped[window].add(row)
        responses = {}
        for (start, end), rows in sorted(grouped.items()):
            try:
                responses[start, end] = await bridge.query("analysis.rows", {
                    "row_ids": sorted(rows), "range": {"start_beat": start, "end_beat": end},
                }, timeout_s=35)
            except BridgeError as error:
                responses[start, end] = {"query_failure": error.code}
        if (await bridge.snapshot("essential"))["state_digest"] != revision:
            return {"status": "unavailable", "reason": "revision_changed_during_scoped_capture"}
        return house_audibility(scopes, responses, revision=revision, run_id=bridge.run_id)
    except (BridgeError, KeyError, TypeError, ValueError):
        return {"status": "unavailable", "reason": "required_placement_scope_unavailable"}
