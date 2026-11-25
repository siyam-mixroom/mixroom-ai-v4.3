"""Reject model output that is not a manifest command with schema-valid args.

The check is deterministic. Destructive confirmation is decided here from the
catalog flag, never from a field the model emits. A batch that fails is not
executed, including when only one command in it is bad.
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field
from typing import Any

from ...contracts import Contracts
from .batch import CommandBatch

COMPOSE_NAMES = frozenset({"compose", "daw.compose", "composer.compose"})
ROW_KEYS = frozenset({"row_id", "destination_row_id"})
CLIP_KEYS = frozenset({"clip_id"})
COMPOSER_UNAVAILABLE = "Writing that kind of part isn't available yet, so I didn't change the project."
VIEW_ONLY = "This project is view-only, so I didn't change it."
UNSAFE = "I couldn't make that change safely, so I didn't change the project."


@dataclass
class BatchCheck:
    commands: list[dict[str, Any]] = field(default_factory=list)
    errors: list[str] = field(default_factory=list)
    destructive: bool = False
    mutating: bool = False

    @property
    def ok(self) -> bool:
        return not self.errors


def can_mutate(manifest: dict[str, Any]) -> bool:
    access = manifest.get("access") or {}
    return bool(access.get("can_mutate", True))


def check_batch(batch: CommandBatch, manifest: dict[str, Any], contracts: Contracts, snapshot: dict[str, Any]) -> BatchCheck:
    allowed = set(manifest.get("commands") or [])
    limit = int((manifest.get("limits") or {}).get("max_commands_per_batch") or 16)
    errors: list[str] = []
    normalized: list[dict[str, Any]] = []
    if len(batch.commands) > limit:
        errors.append(f"too many commands ({len(batch.commands)} > {limit})")
    for i, cmd in enumerate(batch.commands):
        name = (cmd.name or "").strip()
        if name in COMPOSE_NAMES:
            from ...composer.brief import compose_problem

            try:
                args = cmd.parsed_args()
            except ValueError as e:
                errors.append(f"commands[{i}] compose: {e}")
                continue
            problem = compose_problem(args)
            if problem:
                errors.append(problem)
                continue
            normalized.append({"name": "compose", "args": args})
            continue
        if name not in allowed or name not in contracts.commands:
            errors.append(f"commands[{i}] unknown command {name!r}")
            continue
        try:
            args = normalize_args(name, cmd.parsed_args(), manifest)
        except ValueError as e:
            errors.append(f"commands[{i}] {name}: {e}")
            continue
        arg_errors = contracts.validate_args(name, args)
        if arg_errors:
            errors.append(f"commands[{i}] {name}: {arg_errors[0]}")
            continue
        normalized.append({"name": name, "args": args})
    if not errors:
        errors.extend(reference_errors(normalized, snapshot, manifest))
    if errors:
        return BatchCheck(errors=list(dict.fromkeys(errors)))
    specs = [contracts.commands[c["name"]] for c in normalized if c["name"] not in COMPOSE_NAMES]
    return BatchCheck(
        commands=normalized,
        destructive=any(s.destructive for s in specs),
        mutating=any(s.mutating for s in specs) or any(c["name"] in COMPOSE_NAMES for c in normalized),
    )


def normalize_args(name: str, args: dict[str, Any], manifest: dict[str, Any]) -> dict[str, Any]:
    """Repair the shapes models abbreviate. The catalog still has the last word."""
    if name != "row.create":
        return args
    out = dict(args)
    instruments = [item for item in manifest.get("instruments") or [] if isinstance(item, dict) and item.get("instrument_id")]
    hint = " ".join(str(out.get(key) or "") for key in ("name", "instrument_id"))
    lane = out.get("lane")
    if isinstance(lane, str):
        if lane.strip().lower() == "audio":
            out["lane"] = {"kind": "audio"}
        else:
            picked = _match_instrument(f"{hint} {lane}", instruments)
            if picked:
                out["lane"] = {"kind": "midi", "instrument_id": picked}
    elif isinstance(lane, dict):
        lane = dict(lane)
        kind = str(lane.get("kind") or "").strip().lower()
        if kind == "audio" and not lane.get("instrument_id"):
            out["lane"] = {"kind": "audio"}
        else:
            instrument_id = str(lane.get("instrument_id") or "").strip()
            known = {str(item["instrument_id"]) for item in instruments}
            if instrument_id not in known:
                instrument_id = _match_instrument(f"{hint} {instrument_id} {kind}", instruments) or ""
            if instrument_id:
                out["lane"] = {"kind": "midi", "instrument_id": instrument_id}
    position = out.get("position")
    if isinstance(position, str) or position is None:
        out["position"] = {"kind": "end"}
    elif isinstance(position, dict):
        kind = str(position.get("kind") or "end")
        if kind == "end" or not isinstance(position.get("row_id"), int):
            out["position"] = {"kind": "end"}
        else:
            out["position"] = {"kind": kind, "row_id": position["row_id"]}
    if not str(out.get("name") or "").strip():
        out["name"] = "MIDI" if isinstance(out.get("lane"), dict) and out["lane"].get("kind") == "midi" else "Audio"
    return out


def _match_instrument(hint: str, instruments: list[dict[str, Any]]) -> str | None:
    if not instruments:
        return None
    tokens = [token for token in re.split(r"[^a-z0-9]+", hint.lower()) if len(token) > 2 and token not in {"midi", "audio", "track", "lane", "row"}]

    def score(item: dict[str, Any]) -> int:
        blob = f"{item.get('instrument_id', '')} {item.get('name', '')}".lower()
        return sum(1 for token in tokens if token in blob)
    best = max(instruments, key=score)
    if tokens and score(best) > 0:
        return str(best["instrument_id"])
    for word in ("piano", "keys", "poly"):
        for item in instruments:
            blob = f"{item.get('instrument_id', '')} {item.get('name', '')}".lower()
            if word in blob:
                return str(item["instrument_id"])
    return str(instruments[0]["instrument_id"])


def reference_errors(commands: list[dict[str, Any]], snapshot: dict[str, Any], manifest: dict[str, Any]) -> list[str]:
    """Ids have to already exist. The model does not get to mint them."""
    rows = {r["row_id"] for r in snapshot.get("rows") or [] if isinstance(r, dict) and "row_id" in r}
    clips = {c["clip_id"] for c in snapshot.get("clips") or [] if isinstance(c, dict) and c.get("clip_id")}
    groups: set[str] = set()
    for g in snapshot.get("groups") or []:
        if isinstance(g, str):
            groups.add(g)
        elif isinstance(g, dict) and g.get("group_id"):
            groups.add(g["group_id"])
    instruments = {i["instrument_id"] for i in manifest.get("instruments") or [] if isinstance(i, dict) and i.get("instrument_id")}
    effects = {e["effect_id"] for e in manifest.get("effects") or [] if isinstance(e, dict) and e.get("effect_id")}
    plugins = {p["plugin_id"] for p in manifest.get("hosted_plugins") or [] if isinstance(p, dict) and p.get("plugin_id")}
    errors: list[str] = []

    def walk(node: Any, key: str | None = None) -> None:
        if isinstance(node, dict):
            for k, v in node.items():
                walk(v, k)
            return
        if isinstance(node, list):
            for item in node:
                walk(item, key)
            return
        if key in ROW_KEYS and isinstance(node, int) and node not in rows:
            errors.append(f"{key} {node} is not a row in the snapshot")
        elif key in CLIP_KEYS and isinstance(node, str) and node not in clips:
            errors.append(f"{key} {node!r} is not a clip in the snapshot")
        elif key == "group_id" and isinstance(node, str) and node not in groups:
            errors.append(f"group_id {node!r} is not in the snapshot")
        elif key == "instrument_id" and isinstance(node, str) and node not in instruments:
            errors.append(f"instrument_id {node!r} is not on this device")
        elif key == "effect_id" and isinstance(node, str) and node not in effects:
            errors.append(f"effect_id {node!r} is not on this device")
        elif key == "plugin_id" and isinstance(node, str) and node not in plugins:
            errors.append(f"plugin_id {node!r} is not on this device")

    for cmd in commands:
        walk(cmd.get("args") or {})
    return list(dict.fromkeys(errors))


def composer_error(errors: list[str]) -> bool:
    return any(e.startswith("composer_unavailable") for e in errors)
