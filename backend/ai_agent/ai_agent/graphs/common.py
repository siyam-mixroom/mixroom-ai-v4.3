"""Shared graph helpers: stable command ids, interrupt extraction, prose streaming.

Quick Action streams the user-facing sentence after the batch is known. Planner
JSON is not forwarded as assistant.delta; that text is a schema, not a reply.
"""
from __future__ import annotations

import time
import uuid
from typing import Any


def stable_id(run_id: str, kind: str) -> str:
    """Same id for the same run and purpose, so a replayed node is a client no-op."""
    return str(uuid.uuid5(uuid.NAMESPACE_URL, f"mixroom.ai_agent:{run_id}:{kind}"))


def interrupt_value(result: dict[str, Any]) -> dict[str, Any] | None:
    """LangGraph puts a paused `interrupt()` payload on `__interrupt__`."""
    raw = result.get("__interrupt__")
    if not raw:
        return None
    item = raw[0] if isinstance(raw, (list, tuple)) else raw
    value = getattr(item, "value", item)
    if isinstance(value, dict):
        return value
    return {"prompt": str(value), "kind": "clarify", "options": [], "allow_free_text": True}


def merge_usage(prior: dict[str, Any] | None, extra: dict[str, Any] | None) -> dict[str, Any]:
    a = prior or {}
    b = extra or {}
    return {
        "input_tokens": int(a.get("input_tokens", 0)) + int(b.get("input_tokens", 0)),
        "output_tokens": int(a.get("output_tokens", 0)) + int(b.get("output_tokens", 0)),
        "cached_tokens": int(a.get("cached_tokens", 0)) + int(b.get("cached_tokens", 0)),
        "cost_usd": round(float(a.get("cost_usd", 0.0)) + float(b.get("cost_usd", 0.0)), 6),
    }


async def stream_text(bridge: Any, message_id: str, text: str, *, chunk: int = 120) -> None:
    if not text:
        return
    for i in range(0, len(text), chunk):
        await bridge.delta(message_id, text[i:i + chunk])


def stream_tool_name(chunk: Any) -> str | None:
    """Name of a tool the model just started. Empty when this chunk is prose."""
    chunks = list(getattr(chunk, "tool_call_chunks", None) or [])
    calls = chunks + list(getattr(chunk, "tool_calls", None) or [])
    for raw in calls:
        name = raw.get("name") if isinstance(raw, dict) else getattr(raw, "name", None)
        if name:
            return str(name)
    return None


def visible_stream_text(chunk: Any) -> str:
    """User-facing text in one model chunk. Tool-call chunks contribute nothing."""
    if stream_tool_name(chunk):
        return ""
    return _content_text(getattr(chunk, "content", None))


async def stream_model(ctx: Any, runnable: Any, prompt: list[Any], *, metadata: dict[str, Any] | None = None,
                       stream_reply: bool = True) -> Any:
    """Stream text tokens. Tool JSON stays out of the bubble; the graph still sees the tool call."""
    from langchain_core.messages import AIMessage

    message_id = ctx.payload.get("message_id") or ctx.run_id
    assembled = None
    announced: set[str] = set()
    shown = ""
    tool_started = False
    started = time.monotonic()
    latency = ctx.meta.setdefault("latency_ms", {})
    stream = runnable.astream(prompt, config={"metadata": metadata}) if metadata else runnable.astream(prompt)
    async for chunk in stream:
        latency.setdefault("model_first_chunk", round((time.monotonic() - started) * 1000))
        assembled = chunk if assembled is None else assembled + chunk
        name = stream_tool_name(chunk)
        if getattr(chunk, "tool_call_chunks", None) or getattr(chunk, "tool_calls", None):
            tool_started = True
        text = visible_stream_text(chunk) if stream_reply and not tool_started else ""
        if shown and text.startswith(shown):
            text = text[len(shown):]
        if text:
            shown += text
            ctx.meta["streamed_reply"] = f"{ctx.meta.get('streamed_reply') or ''}{text}"
            await ctx.bridge.delta(message_id, text)
        if name and name not in announced:
            announced.add(name)
            await ctx.bridge.status("running", mode=ctx.mode, phase=f"tool:{name}", progress=0.45, message=f"Using {name}")
    latency["model_stream_total"] = latency.get("model_stream_total", 0) + round((time.monotonic() - started) * 1000)
    if isinstance(assembled, AIMessage):
        return assembled
    if assembled is None:
        return AIMessage(content="")
    content = getattr(assembled, "content", "") or ""
    calls = list(getattr(assembled, "tool_calls", None) or [])
    return AIMessage(content=content, tool_calls=calls)


def _content_text(content: Any) -> str:
    if content is None:
        return ""
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        parts: list[str] = []
        for block in content:
            if isinstance(block, str):
                parts.append(block)
            elif isinstance(block, dict) and block.get("type") in {None, "text"}:
                parts.append(str(block.get("text") or ""))
        return "".join(parts)
    return ""
