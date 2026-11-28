"""Bounded project comparisons scoped to the agent's conversation checkpoint."""
from __future__ import annotations

from collections import Counter
from typing import Any

from ...bridge.daw_bridge import BridgeError, DawBridge
from .snapshot import NOT_REPORTED, compact_snapshot

MAX_CHECKPOINTS = 4
MAX_NOTE_CLIPS = 6
MAX_NOTES = 256
MAX_GROUPS = 64
_PROJECT_FIELDS = ("tempo_bpm", "key", "key_source", "meter")
_GROUP_FIELDS = ("group_id", "name", "row_ids", "gain_db", "muted", "soloed")


def _note_key(note: object) -> tuple[float, ...] | None:
    if isinstance(note, dict):
        values = [note.get(key) for key in ("pitch", "start_beat", "length_beats", "velocity")]
    elif isinstance(note, (tuple, list)):
        values = note
    else:
        return None
    numbers = [value for value in values if isinstance(value, (int, float))]
    if len(values) != 4 or len(numbers) != 4:
        return None
    return tuple(numbers)


async def capture(bridge: DawBridge, clip_ids: list[str], *, preview: bool) -> dict[str, Any]:
    initial = await bridge.snapshot("essential")
    snapshot = compact_snapshot(initial)
    digest = snapshot.get("state_digest")
    if not digest:
        raise BridgeError("unverified_state", "The editor did not report a project revision.")
    groups = initial.get("groups")
    if isinstance(groups, list):
        items = [group for group in groups if isinstance(group, dict) and isinstance(group.get("group_id"), str)]
        snapshot["groups"] = [{field: group[field] for field in _GROUP_FIELDS if field in group} for group in items[:MAX_GROUPS]]
        snapshot["groups_coverage"] = "complete" if len(groups) == len(snapshot["groups"]) else "bounded"
    else:
        snapshot["groups_coverage"] = "unavailable"
    notes: dict[str, list] = {}
    unmeasured: list[str] = []
    for clip_id in dict.fromkeys(clip_ids[:MAX_NOTE_CLIPS]):
        try:
            reply = await bridge.query("clip.notes", {"clip_id": clip_id})
        except BridgeError:
            unmeasured.append(clip_id)
            continue
        values = reply.get("notes")
        if reply.get("truncated") or not isinstance(values, list) or len(values) > MAX_NOTES:
            unmeasured.append(clip_id)
        else:
            keys = [_note_key(note) for note in values]
            if any(key is None for key in keys):
                unmeasured.append(clip_id)
            else:
                notes[clip_id] = keys
    measurement = None
    if preview:
        try:
            result = await bridge.query("analysis.master", {"range": None, "upload_preview": False})
            analysis = result.get("analysis") or {}
            if analysis.get("source") == "export":
                measurement = {key: analysis[key] for key in ("integrated_lufs_est", "sample_peak_dbfs", "active_rms_range_db",
                              "full_scale_sample_ratio", "internal_silence_seconds", "true_peak_dbfs")
                               if isinstance(analysis.get(key), (int, float))}
        except BridgeError:
            pass
    if (clip_ids or preview) and (await bridge.snapshot("essential")).get("state_digest") != digest:
        raise BridgeError("stale_state", "The project changed while the checkpoint was being read.")
    return {"snapshot": snapshot, "notes": notes, "unmeasured_clips": unmeasured, "preview": measurement}


def _changes(old: list[dict], new: list[dict], key: str, *, complete: bool) -> dict[str, Any]:
    before = {item[key]: item for item in old if item.get(key) is not None}
    after = {item[key]: item for item in new if item.get(key) is not None}
    changed = [{key: name, "fields": sorted(field for field in before[name].keys() | after[name].keys()
                                           if before[name].get(field) != after[name].get(field))}
               for name in sorted(before.keys() & after.keys()) if before[name] != after[name]]
    return {"changed": changed, "complete": complete, **({
        "added": sorted(after.keys() - before.keys()), "removed": sorted(before.keys() - after.keys()),
    } if complete else {})}


def compare(before: dict[str, Any], after: dict[str, Any]) -> dict[str, Any]:
    left, right = before["snapshot"], after["snapshot"]
    changes = {"revision_before": left["state_digest"], "revision_after": right["state_digest"]}
    old_project, new_project = left["project"], right["project"]
    reported = [field for field in _PROJECT_FIELDS
                if old_project.get(field, NOT_REPORTED) != NOT_REPORTED and new_project.get(field, NOT_REPORTED) != NOT_REPORTED]
    changes["project"] = {
        "changed": {field: {"before": old_project[field], "after": new_project[field]}
                    for field in reported if old_project[field] != new_project[field]},
        "unavailable": [field for field in _PROJECT_FIELDS if field not in reported],
    }
    group_coverage = {snap.get("groups_coverage", "unavailable") for snap in (left, right)}
    coverage = "unavailable" if "unavailable" in group_coverage else ("bounded" if "bounded" in group_coverage else "complete")
    changes["groups"] = {"coverage": coverage}
    if coverage != "unavailable":
        changes["groups"].update(_changes(left["groups"], right["groups"], "group_id", complete=coverage == "complete"))
    for entity, key in (("rows", "row_id"), ("clips", "clip_id")):
        complete = left["totals"][entity] == len(left[entity]) and right["totals"][entity] == len(right[entity])
        changes[entity] = _changes(left[entity], right[entity], key, complete=complete)
    left_effects = {row["row_id"]: row["effects"] for row in left["rows"] if isinstance(row["effects"], list)}
    right_effects = {row["row_id"]: row["effects"] for row in right["rows"] if isinstance(row["effects"], list)}
    effects = {}
    for row_id in sorted(left_effects.keys() & right_effects.keys()):
        old_effects, new_effects = left_effects[row_id], right_effects[row_id]
        if old_effects != new_effects:
            effects[row_id] = _changes(old_effects, new_effects, "effect_instance_id", complete=True)
            old_order = [effect.get("effect_instance_id") for effect in old_effects]
            new_order = [effect.get("effect_instance_id") for effect in new_effects]
            if old_order != new_order:
                effects[row_id]["order_before"] = old_order
                effects[row_id]["order_after"] = new_order
    midi = {}
    for clip in sorted(before["notes"].keys() & after["notes"].keys()):
        old = Counter(tuple(note) for note in before["notes"][clip])
        new = Counter(tuple(note) for note in after["notes"][clip])
        if old != new:
            midi[clip] = {"removed": list((old - new).elements())[:12], "added": list((new - old).elements())[:12],
                          "removed_count": (old - new).total(), "added_count": (new - old).total()}
    return {**changes, "effects": effects, "effect_scope": "reported row effect identity, order and bypass state",
            "midi": midi, "compared_note_clips": sorted(before["notes"].keys() & after["notes"].keys()),
            "unmeasured_clips": sorted(set(before["unmeasured_clips"] + after["unmeasured_clips"])),
            "preview_before": before["preview"], "preview_after": after["preview"]}
