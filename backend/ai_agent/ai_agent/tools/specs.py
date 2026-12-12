"""Turn a capability manifest into provider-neutral tool specs.

Pure Python (no LangChain import) so it can be unit-tested anywhere; the
LangChain `StructuredTool` wrappers live in tools/langchain_tools.py.

Rules:
- Only commands/queries the manifest lists become tools (intersection with the catalog).
- Instrument / effect / asset enums are injected into argument schemas where the
  catalog uses free strings, so the model can only pick things this device has.
- Each tool spec carries the catalog metadata (destructive, execution) the
  graphs use for confirmation and job handling.
"""
from __future__ import annotations

import copy
from dataclasses import dataclass, field
from typing import Any

from ..composer.audio_evidence import MASTER_GAIN_COMMAND, MIDI_TRIAL_QUERY, PEAK_TRIAL_QUERY, WHOLE_SONG_PEAK_QUERY
from ..composer.source import replacement_limit
from ..contracts import Contracts

INSTRUMENT_ID_FIELDS = {"instrument_id"}
EFFECT_ID_FIELDS = {"effect_id"}
ASSET_ID_FIELDS = {"asset_id"}
PLUGIN_ID_FIELDS = {"plugin_id"}


@dataclass(frozen=True)
class ToolSpec:
    name: str              # tool name as the model sees it (e.g. "row_create", "query_project_snapshot")
    target: str            # catalog command/query name (e.g. "row.create")
    kind: str              # "command" | "query"
    description: str
    parameters: dict[str, Any]
    destructive: bool = False
    execution: str = "transactional"
    output: str | None = None


@dataclass
class DeviceContext:
    manifest: dict[str, Any]
    instrument_ids: list[str] = field(default_factory=list)
    effect_ids: list[str] = field(default_factory=list)
    effect_parameters: dict[str, list[str]] = field(default_factory=dict)
    plugin_ids: list[str] = field(default_factory=list)
    platform: str = "unknown"

    @classmethod
    def from_manifest(cls, manifest: dict[str, Any]) -> DeviceContext:
        return cls(
            manifest=manifest,
            instrument_ids=[i["instrument_id"] for i in manifest.get("instruments", [])],
            effect_ids=[e["effect_id"] for e in manifest.get("effects", [])],
            effect_parameters={e["effect_id"]: [p["parameter_id"] for p in e.get("parameters", [])] for e in manifest.get("effects", [])},
            plugin_ids=[p["plugin_id"] for p in manifest.get("hosted_plugins", [])],
            platform=manifest.get("platform", "unknown"),
        )


def tool_name_for(target: str, kind: str) -> str:
    base = target.replace(".", "_")
    return f"query_{base}" if kind == "query" else base


def _inject_enums(schema: dict[str, Any], device: DeviceContext) -> dict[str, Any]:
    """Recursively replace free-string id fields with enums of what the device has."""
    def walk(node: Any, key: str | None = None) -> Any:
        if isinstance(node, dict):
            if key in INSTRUMENT_ID_FIELDS and node.get("type") == "string" and device.instrument_ids:
                return {**node, "enum": list(device.instrument_ids)}
            if key in EFFECT_ID_FIELDS and node.get("type") == "string" and device.effect_ids:
                return {**node, "enum": list(device.effect_ids)}
            if key in PLUGIN_ID_FIELDS and node.get("type") == "string" and device.plugin_ids:
                return {**node, "enum": list(device.plugin_ids)}
            return {k: walk(v, k if k not in ("properties", "items", "anyOf", "oneOf", "allOf") else None) if k != "properties" else {pk: walk(pv, pk) for pk, pv in v.items()} for k, v in node.items()}
        if isinstance(node, list):
            return [walk(x, key) for x in node]
        return node
    return walk(copy.deepcopy(schema))


def build_tool_specs(contracts: Contracts, manifest: dict[str, Any], *, include_queries: bool = True,
                     command_filter: set[str] | None = None, query_filter: set[str] | None = None) -> list[ToolSpec]:
    device = DeviceContext.from_manifest(manifest)
    specs: list[ToolSpec] = []
    for name in manifest.get("commands", []):
        if name == MASTER_GAIN_COMMAND:
            continue
        cmd = contracts.commands.get(name)
        if cmd is None or (command_filter is not None and name not in command_filter):
            continue
        desc = cmd.description
        if cmd.destructive:
            desc += " This is destructive: the user is asked to confirm before it runs."
        if cmd.execution == "staged_job":
            desc += " Runs as a background job and may take a while."
        parameters = _inject_enums(cmd.params, device)
        if name == "midi.replace_notes":
            field = parameters["properties"]["notes"]
            field["maxItems"] = replacement_limit(manifest)
            field["description"] = f"The complete new note set, up to {field['maxItems']} notes on this editor."
        specs.append(ToolSpec(
            name=tool_name_for(name, "command"), target=name, kind="command", description=desc,
            parameters=parameters, destructive=cmd.destructive, execution=cmd.execution, output=cmd.output,
        ))
    if include_queries:
        measured = set(manifest.get("measured_queries") or [])
        for name in manifest.get("queries", []):
            q = contracts.queries.get(name)
            if q is None or name in {PEAK_TRIAL_QUERY, MIDI_TRIAL_QUERY, WHOLE_SONG_PEAK_QUERY} or (query_filter is not None and name not in query_filter):
                continue
            desc = q.description if name in measured or not q.when_estimated else f"{q.description} {q.when_estimated}"
            specs.append(ToolSpec(name=tool_name_for(name, "query"), target=name, kind="query", description=desc,
                                  parameters=copy.deepcopy(q.params), execution="immediate"))
    return specs


def specs_by_name(specs: list[ToolSpec]) -> dict[str, ToolSpec]:
    return {s.name: s for s in specs}
