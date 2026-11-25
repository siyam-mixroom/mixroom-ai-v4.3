"""Every tool the agent model sees in one turn.

Queries and docs_search run when the model calls them. Command tools only carry
the catalog schema: the graph collects the calls of one model message into a
CommandBatch, checks it, and applies it as one undo step. compose and produce
are handled by the graph as well.
"""
from __future__ import annotations

from dataclasses import dataclass, field, replace
from typing import Any

from langchain_core.tools import StructuredTool

from ...bridge.daw_bridge import DawBridge
from ...composer.brief import ROLES
from ...contracts import Contracts
from ...docs.search import DocStore
from ...tools.langchain_tools import make_tools
from ...tools.specs import ToolSpec, build_tool_specs
from .check import can_mutate
from .readers import conversation_tools

COMPOSE = "compose"
PRODUCE = "produce"
ASK = "ask_user"
DECIDE = "produce_decide"

_COMPOSE_SCHEMA: dict[str, Any] = {
    "type": "object",
    "properties": {
        "role": {"type": "string", "enum": sorted(ROLES), "description": "The part to write."},
        "style_tags": {"type": "array", "items": {"type": "string"}, "maxItems": 8, "description": "Style words, for example lofi or dark."},
        "length_bars": {"type": "integer", "minimum": 1, "maximum": 32, "description": "Bars to write. 8 when the user did not say."},
        "start_beat": {"type": "number", "minimum": 0, "description": "Beat where the clip starts. 0 is the song start."},
        "density": {"type": "string", "enum": ["low", "med", "high"]},
        "row_id": {"type": "integer", "description": "Existing MIDI row from the snapshot. Leave out to use or create a row for the role."},
        "new_row_name": {"type": "string", "description": "Name for a new row when the part must not go on an existing one."},
    },
    "required": ["role"],
    "additionalProperties": False,
}

_PRODUCE_SCHEMA: dict[str, Any] = {
    "type": "object",
    "properties": {
        "request": {
            "type": "string",
            "description": "The full brief, written from the whole chat. 'Make it darker' after a lofi beat becomes 'Make the lofi beat darker'.",
        },
        "kind": {
            "type": "string",
            "enum": ["new_song", "improve"],
            "description": "new_song writes a new piece. improve mixes and masters the open project.",
        },
        "genre": {
            "type": "string",
            "maxLength": 40,
            "description": "The style the user named, implied, or chose, for example rock, lofi, or synthwave. Leave out to let the planner choose.",
        },
        "length_seconds": {
            "type": "integer",
            "minimum": 10,
            "maximum": 1200,
            "description": "Only when the user asked for a length: 180 for '3 min', 90 for 'a minute and a half'.",
        },
    },
    "required": ["request", "kind"],
    "additionalProperties": False,
}

_ASK_SCHEMA: dict[str, Any] = {
    "type": "object",
    "properties": {
        "question": {"type": "string", "minLength": 1, "maxLength": 600, "description": "One short question in the user's language."},
        "options": {
            "type": "array",
            "minItems": 2,
            "maxItems": 5,
            "items": {"type": "string", "minLength": 1, "maxLength": 80},
            "description": "2 to 5 answers written for this request. The first is the one you recommend.",
        },
        "allow_free_text": {"type": "boolean", "description": "Let the user type their own answer. True unless only these answers make sense."},
    },
    "required": ["question", "options"],
    "additionalProperties": False,
}

_DECIDE_SCHEMA: dict[str, Any] = {
    "type": "object",
    "properties": {
        "decision": {
            "type": "string",
            "enum": ["build", "revise", "cancel"],
            "description": "build runs the plan as it is. revise plans again with note. cancel drops it.",
        },
        "note": {"type": "string", "maxLength": 600, "description": "For revise: the change the user asked for, in their words."},
    },
    "required": ["decision"],
    "additionalProperties": False,
}


@dataclass
class AgentTools:
    tools: list[StructuredTool]
    readers: dict[str, StructuredTool] = field(default_factory=dict)
    commands: dict[str, ToolSpec] = field(default_factory=dict)

    def kind_of(self, name: str) -> str:
        if name in self.readers:
            return "read"
        if name in self.commands or name == COMPOSE:
            return "command"
        if name == PRODUCE:
            return "produce"
        if name == ASK:
            return "ask"
        if name == DECIDE:
            return "decide"
        return "unknown"


async def _not_called(**_kwargs: Any) -> str:
    raise RuntimeError("the agent graph runs this tool itself")


def object_schema(schema: dict[str, Any]) -> dict[str, Any]:
    """Providers want an object at the root. A catalog anyOf becomes one object with every branch's fields.

    The catalog schema still checks the call before anything is applied.
    """
    if schema.get("type") == "object":
        return schema
    branches = [branch for branch in schema.get("anyOf") or schema.get("oneOf") or [] if isinstance(branch, dict)]
    objects = [branch for branch in branches if branch.get("type") == "object"]
    if not objects:
        return {"type": "object", "properties": {}}
    properties: dict[str, Any] = {}
    for branch in objects:
        for key, value in (branch.get("properties") or {}).items():
            properties.setdefault(key, value)
    required = set.intersection(*(set(branch.get("required") or []) for branch in objects))
    choices = "; ".join(" + ".join(branch.get("required") or []) or "no fields" for branch in objects)
    return {
        "type": "object",
        "description": f"Send one of these field sets: {choices}.",
        "properties": properties,
        "required": sorted(required),
        "additionalProperties": False,
    }


def agent_tools(manifest: dict[str, Any], contracts: Contracts, bridge: DawBridge, store: DocStore | None, *,
                language: str | None, app_version: str | None) -> AgentTools:
    readers = conversation_tools(manifest, contracts, bridge, store, language=language, app_version=app_version)
    mutable = can_mutate(manifest)
    specs = [
        replace(spec, parameters=object_schema(spec.parameters))
        for spec in build_tool_specs(contracts, manifest, include_queries=False)
        if mutable or not contracts.commands[spec.target].mutating
    ]
    tools = list(readers) + make_tools(specs, bridge)
    available = set(manifest.get("commands") or [])
    if mutable and "midi.create_clip" in available:
        tools.append(StructuredTool(
            name=COMPOSE,
            description="Write one new musical part (drums, bass, chords, pad, melody, lead, or arp) into the open song. The composer writes the notes.",
            args_schema=_COMPOSE_SCHEMA, coroutine=_not_called, func=None,
        ))
    if mutable and available & {"midi.create_clip", "mix.apply_goal"}:
        tools.append(StructuredTool(
            name=PRODUCE,
            description="Plan a whole new song or beat, or a mix and master of the whole open project. Returns the plan; nothing changes until produce_decide says build.",
            args_schema=_PRODUCE_SCHEMA, coroutine=_not_called, func=None,
        ))
        tools.append(StructuredTool(
            name=DECIDE,
            description="Answer the plan produce returned, with the user's choice: build it, revise it, or cancel it.",
            args_schema=_DECIDE_SCHEMA, coroutine=_not_called, func=None,
        ))
    tools.append(StructuredTool(
        name=ASK,
        description="Ask the user one question with answers you write for this situation. The user taps one or types their own. Use it whenever you need the user to decide.",
        args_schema=_ASK_SCHEMA, coroutine=_not_called, func=None,
    ))
    return AgentTools(
        tools=tools,
        readers={tool.name: tool for tool in readers},
        commands={spec.name: spec for spec in specs},
    )
