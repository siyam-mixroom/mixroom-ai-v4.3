"""LangChain `StructuredTool`s over the tool specs, bound to a DawBridge.

Command tools do NOT execute immediately by default: in Quick Action the model
produces a CommandBatch that is executed as one transaction, and in Goal phases
the executor collects tool calls per phase. `execute_immediately=True` runs each
command as a batch of one (used by read-write phases that need live feedback).
Query tools always execute immediately.
"""
from __future__ import annotations

import json
from typing import Any

from langchain_core.tools import StructuredTool

from ..bridge.daw_bridge import BridgeError, Command, DawBridge
from .results import fit_json
from .specs import ToolSpec


class CollectedCommand(dict):
    """Marker for a command the model asked for but which is executed later as part of a batch."""


def _json_schema_tool(spec: ToolSpec, coroutine) -> StructuredTool:
    # LangChain accepts a JSON Schema dict as args_schema (>= 0.3); keep strict object shape.
    return StructuredTool(name=spec.name, description=spec.description, args_schema=spec.parameters, coroutine=coroutine,
                          func=None, metadata={"target": spec.target, "kind": spec.kind, "destructive": spec.destructive, "execution": spec.execution})


def make_tools(specs: list[ToolSpec], bridge: DawBridge, *, execute_immediately: bool = False, collector: list[Command] | None = None) -> list[StructuredTool]:
    tools: list[StructuredTool] = []
    for spec in specs:
        if spec.kind == "query":
            tools.append(_json_schema_tool(spec, _query_runner(spec, bridge)))
        elif execute_immediately:
            tools.append(_json_schema_tool(spec, _command_runner(spec, bridge)))
        else:
            tools.append(_json_schema_tool(spec, _command_collector(spec, collector if collector is not None else [])))
    return tools


def _query_runner(spec: ToolSpec, bridge: DawBridge):
    async def run(**kwargs: Any) -> str:
        try:
            result = await bridge.query(spec.target, kwargs)
        except BridgeError as e:
            return json.dumps({"error": e.code, "message": e.message})
        return fit_json(result, 60_000)
    return run


def _command_runner(spec: ToolSpec, bridge: DawBridge):
    async def run(**kwargs: Any) -> str:
        try:
            res = await bridge.batch([Command(spec.target, kwargs)], label=f"AI: {spec.target}")
        except BridgeError as e:
            return json.dumps({"ok": False, "error": e.code, "message": e.message})
        return json.dumps({"ok": res.ok, "receipts": res.receipts, "error": res.error, "state_digest": res.state_digest}, separators=(",", ":"))
    return run


def _command_collector(spec: ToolSpec, collector: list[Command]):
    async def run(**kwargs: Any) -> str:
        cmd = Command(spec.target, kwargs)
        collector.append(cmd)
        return json.dumps({"queued": True, "command_id": cmd.command_id, "name": spec.target})
    return run
