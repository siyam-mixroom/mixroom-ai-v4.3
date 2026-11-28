"""Worker-side bridge: the DAW as awaitable Python calls (PLAN.md §3.2).

    bridge = DawBridge(redis, session_id, run_id, contracts)
    async with bridge:                      # starts the reply listener
        res = await bridge.batch([Command("project.set_tempo", {"bpm": 120})], label="AI: tempo")
        snap = await bridge.query("project.snapshot", {"profile": "essential"})

Every batch/query gets a UUID; a client that replays the same batch_id returns
the original result (duplicate=True), so retries after reconnects are safe.
"""
from __future__ import annotations

import asyncio
import json
import time
import uuid
from dataclasses import dataclass, field
from typing import Any

from redis.asyncio import Redis

from ..contracts import Contracts
from ..observability.logging import get_logger
from . import relay

log = get_logger("bridge")

# The client may answer these by rendering audio, which outlasts the plain query timeout.
RENDERED_QUERIES = frozenset({"analysis.master", "analysis.clip", "analysis.rows"})


class BridgeError(Exception):
    def __init__(self, code: str, message: str, *, retryable: bool = False, details: dict[str, Any] | None = None):
        super().__init__(message)
        self.code, self.message, self.retryable, self.details = code, message, retryable, details or {}


@dataclass
class Command:
    name: str
    args: dict[str, Any]
    command_id: str = field(default_factory=lambda: str(uuid.uuid4()))

    def to_frame(self) -> dict[str, Any]:
        return {"command_id": self.command_id, "name": self.name, "args": self.args}


@dataclass
class BatchResult:
    batch_id: str
    ok: bool
    receipts: list[dict[str, Any]]
    state_digest: str
    failed_command_id: str | None = None
    rolled_back: bool = False
    user_declined: bool = False
    duplicate: bool = False
    error: dict[str, Any] | None = None
    duration_ms: int = 0

    def outputs(self) -> dict[str, dict[str, Any]]:
        return {r["command_id"]: r.get("outputs", {}) for r in self.receipts if r.get("ok")}

    def summary(self) -> str:
        if self.ok:
            return f"{len(self.receipts)} command(s) applied"
        if self.user_declined:
            return "the user declined the change"
        return f"failed at {self.failed_command_id}: {(self.error or {}).get('message', 'unknown error')}"


class DawBridge:
    def __init__(self, redis: Redis, session_id: str, run_id: str, contracts: Contracts, *,
                 command_timeout: float = 30.0, query_timeout: float = 20.0, job_timeout: float = 600.0,
                 on_step: Any = None):
        self.redis, self.session_id, self.run_id, self.contracts = redis, session_id, run_id, contracts
        self.command_timeout, self.query_timeout, self.job_timeout = command_timeout, query_timeout, job_timeout
        self.on_step = on_step  # async callable(kind, payload, result, ok, duration_ms) for the audit trail
        self._pending: dict[str, asyncio.Future] = {}
        self._pubsub = None
        self._listener: asyncio.Task | None = None
        self.last_state_digest: str | None = None

    # ---- lifecycle --------------------------------------------------------------
    async def __aenter__(self) -> DawBridge:
        self._pubsub = self.redis.pubsub()
        await self._pubsub.subscribe(relay.reply_channel(self.run_id))
        self._listener = asyncio.create_task(self._listen(), name=f"bridge-listen-{self.run_id[:8]}")
        return self

    async def __aexit__(self, *exc) -> None:
        if self._listener:
            self._listener.cancel()
        if self._pubsub:
            await self._pubsub.unsubscribe(relay.reply_channel(self.run_id))
            await self._pubsub.aclose()
        for fut in self._pending.values():
            if not fut.done():
                fut.set_exception(BridgeError("internal", "bridge closed"))

    async def _listen(self) -> None:
        assert self._pubsub is not None
        try:
            async for message in self._pubsub.listen():
                if message.get("type") != "message":
                    continue
                try:
                    frame = json.loads(message["data"])
                except (TypeError, json.JSONDecodeError):
                    continue
                if frame.get("type") == "job.status":
                    continue  # progress only; the final receipt arrives as command.result
                key = frame.get("batch_id") or frame.get("query_id")
                fut = self._pending.get(key) if key else None
                if fut and not fut.done():
                    fut.set_result(frame)
        except asyncio.CancelledError:
            raise
        except Exception as e:  # pragma: no cover - surfaces as timeouts otherwise
            log.exception("bridge.listener_failed", error=str(e))
            for fut in self._pending.values():
                if not fut.done():
                    fut.set_exception(BridgeError("internal", f"reply listener failed: {e}", retryable=True))

    def _register(self, key: str) -> asyncio.Future:
        fut: asyncio.Future = asyncio.get_running_loop().create_future()
        self._pending[key] = fut
        return fut

    async def _await(self, key: str, fut: asyncio.Future, timeout_s: float) -> dict[str, Any]:
        try:
            return await asyncio.wait_for(fut, timeout=timeout_s)
        except TimeoutError as e:
            raise BridgeError("internal", f"client did not answer within {timeout_s:.0f}s", retryable=True) from e
        finally:
            self._pending.pop(key, None)

    async def _record(self, kind: str, payload: dict, result: dict | None, ok: bool, started: float) -> None:
        if self.on_step:
            await self.on_step(kind, payload, result, ok, int((time.monotonic() - started) * 1000))

    # ---- commands ----------------------------------------------------------------
    def _validate(self, commands: list[Command]) -> None:
        for c in commands:
            if c.name not in self.contracts.commands:
                raise BridgeError("unknown_command", f"unknown command {c.name}")
            errors = self.contracts.validate_args(c.name, c.args)
            if errors:
                raise BridgeError("invalid_args", f"{c.name}: {errors[0]}", details={"command": c.name, "errors": errors})

    def requires_confirmation(self, commands: list[Command]) -> bool:
        return any(self.contracts.commands[c.name].destructive for c in commands)

    async def batch(self, commands: list[Command], *, label: str = "AI changes", transaction_id: str | None = None,
                    expected_state_digest: str | None = None, timeout_s: float | None = None,
                    batch_id: str | None = None, already_confirmed: bool = False) -> BatchResult:
        if not commands:
            raise BridgeError("invalid_args", "empty batch")
        self._validate(commands)
        if await relay.is_cancelled(self.redis, self.run_id):
            raise BridgeError("internal", "run cancelled")
        batch_id = batch_id or str(uuid.uuid4())
        has_job = any(self.contracts.commands[c.name].execution == "staged_job" for c in commands)
        # already_confirmed: Quick Action asked in the chat. The client sheet is the
        # safety net for callers that did not confirm yet, so it is not shown twice.
        frame = {
            "type": "command.exec_batch", "v": 1, "batch_id": batch_id, "run_id": self.run_id,
            "transaction_id": transaction_id or self.run_id, "label": label[:80],
            "expected_state_digest": expected_state_digest, "commands": [c.to_frame() for c in commands],
            "requires_confirmation": self.requires_confirmation(commands) and not already_confirmed,
        }
        started = time.monotonic()
        fut = self._register(batch_id)
        await relay.publish_to_client(self.redis, self.session_id, frame, run_id=self.run_id, track=True)
        try:
            reply = await self._await(batch_id, fut, timeout_s or (self.job_timeout if has_job else self.command_timeout))
        finally:
            await relay.acknowledge(self.redis, self.run_id, "batch_id", batch_id)
        result = BatchResult(
            batch_id=batch_id, ok=bool(reply.get("ok")), receipts=reply.get("receipts", []), state_digest=reply.get("state_digest", ""),
            failed_command_id=reply.get("failed_command_id"), rolled_back=bool(reply.get("rolled_back")),
            user_declined=bool(reply.get("user_declined")), duplicate=bool(reply.get("duplicate")), error=reply.get("error"),
            duration_ms=int((time.monotonic() - started) * 1000),
        )
        self.last_state_digest = result.state_digest or self.last_state_digest
        await self._record("batch", {"label": label, "commands": frame["commands"]}, reply, result.ok, started)
        return result

    async def command(self, name: str, args: dict[str, Any], **kw) -> BatchResult:
        return await self.batch([Command(name, args)], **kw)

    # ---- queries -----------------------------------------------------------------
    async def query(self, name: str, args: dict[str, Any] | None = None, *, timeout_s: float | None = None) -> Any:
        args = args or {}
        if name not in self.contracts.queries:
            raise BridgeError("query_failed", f"unknown query {name}")
        errors = self.contracts.validate_query_args(name, args)
        if errors:
            raise BridgeError("invalid_args", f"{name}: {errors[0]}")
        query_id = str(uuid.uuid4())
        frame = {"type": "query.exec", "v": 1, "query_id": query_id, "run_id": self.run_id, "name": name, "args": args}
        started = time.monotonic()
        fut = self._register(query_id)
        await relay.publish_to_client(self.redis, self.session_id, frame, run_id=self.run_id)
        reply = await self._await(query_id, fut, timeout_s or (self.job_timeout if name in RENDERED_QUERIES else self.query_timeout))
        ok = bool(reply.get("ok"))
        await self._record("query", {"name": name, "args": args}, {"ok": ok, "bytes": len(json.dumps(reply.get("result", {})))}, ok, started)
        if not ok:
            err = reply.get("error") or {}
            raise BridgeError(err.get("code", "query_failed"), err.get("message", "query failed"), retryable=bool(err.get("retryable")))
        result = reply.get("result")
        if name == "project.snapshot" and isinstance(result, dict):
            self.last_state_digest = result.get("state_digest") or self.last_state_digest
        return result

    async def snapshot(self, profile: str = "essential") -> dict[str, Any]:
        return await self.query("project.snapshot", {"profile": profile})

    # ---- status to the client -------------------------------------------------
    async def status(self, state: str, *, mode: str, phase: str | None = None, progress: float = 0.0, message: str = "", cost_usd: float = 0.0) -> None:
        await relay.publish_to_client(self.redis, self.session_id, run_id=self.run_id, frame={
            "type": "run.status", "v": 1, "run_id": self.run_id, "mode": mode, "state": state,
            "phase": phase, "progress": max(0.0, min(1.0, progress)), "message": message, "cost_usd": cost_usd,
        })

    async def delta(self, message_id: str, text: str) -> None:
        await relay.publish_to_client(self.redis, self.session_id, run_id=self.run_id, frame={"type": "assistant.delta", "v": 1, "run_id": self.run_id, "message_id": message_id, "text": text})

    async def done(self, message_id: str, text: str, *, conversation_id: str | None = None, receipts: list | None = None,
                   usage: dict | None = None, limits: dict | None = None) -> None:
        frame = {"type": "assistant.done", "v": 1, "run_id": self.run_id, "message_id": message_id, "conversation_id": conversation_id, "text": text}
        if receipts is not None:
            frame["receipts"] = receipts
        if usage is not None:
            frame["usage"] = usage
        if limits is not None:
            frame["limits"] = limits
        await relay.publish_to_client(self.redis, self.session_id, frame, run_id=self.run_id)

    async def ask(self, question_id: str, kind: str, prompt: str, options: list[dict[str, Any]], *, allow_free_text: bool = True, plan: dict | None = None) -> None:
        frame = {"type": "ask.user", "v": 1, "run_id": self.run_id, "question_id": question_id, "kind": kind, "prompt": prompt,
                 "options": options, "allow_free_text": allow_free_text}
        if plan is not None:
            frame["plan"] = plan
        await relay.publish_to_client(self.redis, self.session_id, frame, run_id=self.run_id, track=True)

    async def error(self, code: str, message: str, *, retryable: bool = False) -> None:
        await relay.publish_to_client(self.redis, self.session_id, run_id=self.run_id, frame={"type": "error", "v": 1, "run_id": self.run_id, "error": {"code": code, "message": message, "retryable": retryable}})
