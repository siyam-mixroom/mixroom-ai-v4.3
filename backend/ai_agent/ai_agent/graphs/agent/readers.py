"""docs_search plus the device's read-only query tools. No command tools."""
from __future__ import annotations

from typing import Any

from langchain_core.tools import StructuredTool

from ...bridge.daw_bridge import DawBridge
from ...contracts import Contracts
from ...docs.search import DocStore, lookup
from ...tools.langchain_tools import make_tools
from ...tools.specs import build_tool_specs

_DOCS_SCHEMA: dict[str, Any] = {
    "type": "object",
    "properties": {
        "query": {"type": "string", "description": "Words to look up in the user manual or the engineering docs."},
        "audience": {
            "type": "string",
            "enum": ["user", "engineering", "any"],
            "description": "user is the manual. engineering is for how a feature is built. any searches both.",
        },
    },
    "required": ["query"],
    "additionalProperties": False,
}


def conversation_tools(manifest: dict[str, Any], contracts: Contracts, bridge: DawBridge, store: DocStore | None, *,
                      language: str | None, app_version: str | None) -> list[StructuredTool]:
    specs = build_tool_specs(contracts, manifest, include_queries=True, command_filter=set())
    tools = make_tools(specs, bridge)

    async def docs_search(query: str, audience: str = "user") -> str:
        import json

        hits = await lookup(
            query, store, manifest, contracts, audience=audience or "user", language=language,
            app_version=app_version,
        )
        return json.dumps({"results": [hit.to_json() for hit in hits]}, ensure_ascii=False)

    tools.append(StructuredTool(
        name="docs_search",
        description="Look up Mixroom's user manual and, for how-it-works questions, the engineering docs. Use this before claiming a feature exists.",
        args_schema=_DOCS_SCHEMA,
        coroutine=docs_search,
        func=None,
    ))
    return tools
