"""Mode -> handler registry used by the worker.

The agent registers itself when a job runs. A mode with no handler gets the
skeleton: a short streamed reply and a project snapshot, and no model call.
"""
from __future__ import annotations

import asyncio
from collections.abc import Awaitable, Callable
from dataclasses import dataclass, field
from typing import Any

from ..bridge.daw_bridge import BridgeError, DawBridge


@dataclass
class JobContext:
    run_id: str
    session_id: str
    user_id: str
    project_id: str
    mode: str
    locale: str
    tier: str
    manifest: dict[str, Any]
    payload: dict[str, Any]
    bridge: DawBridge
    budget_usd: float | None = None
    meta: dict[str, Any] = field(default_factory=dict)


@dataclass
class JobOutcome:
    text: str
    receipts: list[dict[str, Any]] = field(default_factory=list)
    summary: str | None = None
    usage: dict[str, Any] = field(default_factory=lambda: {"input_tokens": 0, "output_tokens": 0, "cached_tokens": 0, "cost_usd": 0.0})
    waiting_user: bool = False  # True when the graph paused on an interrupt
    phase: str | None = None
    latency_ms: dict[str, int] = field(default_factory=dict)
    details: dict[str, Any] = field(default_factory=dict)  # what a caller graph records about this run


Handler = Callable[[JobContext], Awaitable[JobOutcome]]
_HANDLERS: dict[str, Handler] = {}
_RESUME: dict[str, Handler] = {}


def register(mode: str, handler: Handler, resume: Handler | None = None) -> None:
    _HANDLERS[mode] = handler
    if resume:
        _RESUME[mode] = resume


def handler_for(mode: str, *, resume: bool = False) -> Handler:
    table = _RESUME if resume else _HANDLERS
    if mode in table:
        return table[mode]
    return skeleton


async def skeleton(ctx: JobContext) -> JobOutcome:
    """No-model placeholder. Streams a short reply after reading the project snapshot."""
    b = ctx.bridge
    message_id = ctx.payload.get("message_id", ctx.run_id)
    await b.status("running", mode=ctx.mode, phase="skeleton", progress=0.2, message="skeleton handler")
    text = f"[skeleton] mode={ctx.mode} received: {ctx.payload.get('text', '')!r}. "
    try:
        snap = await b.snapshot("essential")
        rows = snap.get("rows", [])
        text += f"Project {snap['project'].get('project_id')} at {snap['project'].get('tempo_bpm')} BPM in {snap['project'].get('key')} with {len(rows)} row(s): " + ", ".join(r["name"] for r in rows[:6]) + "."
    except BridgeError as e:
        text += f"(snapshot failed: {e.code} {e.message})"
    for i in range(0, len(text), 40):
        await b.delta(message_id, text[i:i + 40])
        await asyncio.sleep(0.02)
    await b.status("running", mode=ctx.mode, phase="skeleton", progress=0.9, message="done")
    return JobOutcome(text=text, summary="skeleton reply")
