"""Job context and handler registration for the primary runtime."""
from __future__ import annotations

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
    handler = table.get(mode)
    if handler is None:
        raise BridgeError("invalid_args", "The queued AI job uses an unsupported mode.")
    return handler
