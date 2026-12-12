"""docs_search plus the device's read-only query tools. No command tools."""
from __future__ import annotations

import json
from typing import Any

from langchain_core.tools import StructuredTool

from ...bridge.daw_bridge import DawBridge
from ...contracts import Contracts
from ...docs.search import DocStore, search_documents
from ...tools.langchain_tools import make_tools
from ...tools.specs import build_tool_specs

_DOCS_SCHEMA: dict[str, Any] = {
    "type": "object",
    "properties": {
        "query": {
            "type": "string", "minLength": 1, "maxLength": 2000,
            "description": "Search terms for approved Mixroom product help and practical music guidance. Semantic search accepts the customer's language or English; the articles are English.",
        },
    },
    "required": ["query"],
    "additionalProperties": False,
}


def conversation_tools(manifest: dict[str, Any], contracts: Contracts, bridge: DawBridge, store: DocStore | None, *,
                      language: str | None, app_version: str | None) -> list[StructuredTool]:
    specs = build_tool_specs(contracts, manifest, include_queries=True, command_filter=set())
    tools = make_tools(specs, bridge)

    instruments = manifest.get("instruments") or []
    if len(instruments) > 24:
        async def find_instrument(query: str) -> str:
            words = query.casefold().split()
            found = [{"instrument_id": item["instrument_id"], "name": item.get("name")}
                     for item in instruments if item.get("instrument_id") and words
                     and all(word in str(item.get("name") or "").casefold()
                             or word in item["instrument_id"].casefold() for word in words)]
            return json.dumps({"matches": found[:16], "total": len(found)})

        tools.append(StructuredTool(name="find_instrument", description="Find exact available instrument IDs by name or family.",
            args_schema={"type": "object", "properties": {"query": {"type": "string", "minLength": 1, "maxLength": 120}},
                         "required": ["query"], "additionalProperties": False}, coroutine=find_instrument, func=None))

    async def docs_search(query: str, audience: str = "user") -> str:
        import json

        result = await search_documents(
            query, store, audience=audience, language=language,
            app_version=app_version,
        )
        return json.dumps(result.to_json(), ensure_ascii=False)

    tools.append(StructuredTool(
        name="docs_search",
        description=(
            "Search Mixroom's approved help articles: how app features work (projects, sharing, recording, MIDI, mixer, "
            "effects, export, the assistant), troubleshooting, and practical music, arrangement and mixing guidance. "
            "Returns matching passages with titles, or a status of no_match or unavailable. "
            "Use it before saying a feature exists or explaining app steps. Answer only from the passages; no_match or "
            "unavailable is not evidence that a feature exists or not. It knows nothing about the open project; the "
            "snapshot and query tools do."
        ),
        args_schema=_DOCS_SCHEMA,
        coroutine=docs_search,
        func=None,
    ))
    return tools
