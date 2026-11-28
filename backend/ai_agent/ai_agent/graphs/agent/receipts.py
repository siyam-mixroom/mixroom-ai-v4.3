"""What a batch actually changed, read from the project before and after it.

The editor's receipts say which commands ran; the snapshot diff says what is now
different, so the model reports results rather than its own plan.
"""
from __future__ import annotations

from typing import Any

from ...tools.specs import tool_name_for

_ROW_FIELDS = ("name", "kind", "instrument_id", "gain_db", "pan", "muted", "soloed", "group_id")
_CLIP_FIELDS = ("row_id", "name", "start_beat", "length_beats", "instrument_id", "note_count")
_PROJECT_FIELDS = ("tempo_bpm", "key", "meter")
_MAX_CHANGES = 40


def command_receipts(commands: list[dict[str, Any]], receipts: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """One entry per command, named by the agent tool that asked for it, with the ids it created."""
    by_id = {r.get("command_id"): r for r in receipts if isinstance(r, dict)}
    out = []
    for command in commands[:16]:
        receipt = by_id.get(command.get("command_id")) or {}
        entry: dict[str, Any] = {"tool": tool_name_for(command["name"], "command"), "ok": bool(receipt.get("ok", True))}
        outputs = {k: v for k, v in (receipt.get("outputs") or {}).items() if v not in (None, "", [], {})}
        if outputs:
            entry["created"] = outputs
        readback = receipt.get("readback")
        if isinstance(readback, dict) and readback and len(str(readback)) <= 400:
            entry["readback"] = readback
        if receipt.get("error"):
            entry["error"] = receipt["error"]
        out.append(entry)
    return out


def snapshot_changes(before: dict[str, Any], after: dict[str, Any]) -> list[dict[str, Any]]:
    """Field-level differences between two compact snapshots."""
    changes: list[dict[str, Any]] = []
    project_a, project_b = before.get("project") or {}, after.get("project") or {}
    for key in _PROJECT_FIELDS:
        if project_a.get(key) != project_b.get(key):
            changes.append({"project": key, "from": project_a.get(key), "to": project_b.get(key)})
    changes += _diff_items("row", "row_id", before.get("rows"), after.get("rows"), _ROW_FIELDS, _row_effects)
    changes += _diff_items("clip", "clip_id", before.get("clips"), after.get("clips"), _CLIP_FIELDS, None)
    changes += _diff_items("group", "group_id", before.get("groups"), after.get("groups"), ("name", "row_ids"), None)
    if len(changes) > _MAX_CHANGES:
        return changes[:_MAX_CHANGES] + [{"more_changes": len(changes) - _MAX_CHANGES}]
    return changes


def _diff_items(kind: str, key: str, before: Any, after: Any, fields: tuple[str, ...], extra) -> list[dict[str, Any]]:
    a = {item[key]: item for item in before or [] if isinstance(item, dict) and key in item}
    b = {item[key]: item for item in after or [] if isinstance(item, dict) and key in item}
    out: list[dict[str, Any]] = []
    for ident, item in b.items():
        if ident not in a:
            out.append({kind: ident, "added": {f: item.get(f) for f in fields if item.get(f) not in (None, "not_reported")}})
    for ident in a:
        if ident not in b:
            out.append({kind: ident, "removed": a[ident].get("name") or True})
    for ident, old in a.items():
        new = b.get(ident)
        if new is None:
            continue
        changed = {f: {"from": old.get(f), "to": new.get(f)} for f in fields if old.get(f) != new.get(f)}
        if extra is not None:
            changed.update(extra(old, new))
        if changed:
            out.append({kind: ident, "changed": changed})
    return out


def _row_effects(old: dict[str, Any], new: dict[str, Any]) -> dict[str, Any]:
    a, b = old.get("effects"), new.get("effects")
    if not isinstance(a, list) or not isinstance(b, list) or a == b:
        return {}
    ids_a = {e.get("effect_instance_id"): e for e in a if isinstance(e, dict)}
    ids_b = {e.get("effect_instance_id"): e for e in b if isinstance(e, dict)}
    out: dict[str, Any] = {}
    added = [e.get("effect_id") for i, e in ids_b.items() if i not in ids_a]
    removed = [e.get("effect_id") for i, e in ids_a.items() if i not in ids_b]
    bypass = [{"effect_id": e.get("effect_id"), "bypassed": e.get("bypassed")} for i, e in ids_b.items()
              if i in ids_a and ids_a[i].get("bypassed") != e.get("bypassed")]
    if added:
        out["effects_added"] = added
    if removed:
        out["effects_removed"] = removed
    if bypass:
        out["effects_bypass"] = bypass
    if not out:
        out["effects"] = "settings changed"
    return out
