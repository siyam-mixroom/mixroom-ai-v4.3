"""Worker-side bridge: the DAW as awaitable Python calls (PLAN.md §3.2).

    bridge = DawBridge(redis, session_id, run_id, contracts)
    async with bridge:
        res = await bridge.batch([Command("project.set_tempo", {"bpm": 120})], label="AI: tempo")
        snap = await bridge.query("project.snapshot", {"profile": "essential"})

Every batch/query gets a UUID; a client that replays the same batch_id returns
the original result (duplicate=True), so retries after reconnects are safe.
"""
from __future__ import annotations

import asyncio
import hashlib
import json
import time
import uuid
from dataclasses import dataclass, field
from typing import Any

from redis.asyncio import Redis

from ..composer.audio_evidence import ANALYSIS_QUERIES, scope_waveforms
from ..contracts import Contracts
from ..observability.logging import get_logger
from . import relay

log = get_logger("bridge")

# The client may answer these by rendering audio, which outlasts the plain query timeout.
RENDERED_QUERIES = ANALYSIS_QUERIES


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
                 on_step: Any = None, on_plan: Any = None, read_steering: Any = None,
                 on_operation: Any = None, read_receipt: Any = None,
                 lease: str | None = None, manifest: dict[str, Any] | None = None,
                 project_scope: tuple[str, str] | None = None):
        self.redis, self.session_id, self.run_id, self.contracts = redis, session_id, run_id, contracts
        self.command_timeout, self.query_timeout, self.job_timeout = command_timeout, query_timeout, job_timeout
        self.on_step = on_step  # async callable(kind, payload, result, ok, duration_ms) for the audit trail
        self.on_plan = on_plan
        self.read_steering = read_steering
        self.on_operation, self.read_receipt = on_operation, read_receipt
        self.lease = lease
        self.manifest = manifest
        self.project_scope = hashlib.sha256(json.dumps([*project_scope, run_id]).encode()).hexdigest() if project_scope else None
        self.last_state_digest: str | None = None

    async def __aenter__(self) -> DawBridge:
        return self

    async def __aexit__(self, *exc) -> None:
        pass

    async def _await(self, key: str, timeout_s: float, *, mutation: bool = False) -> dict[str, Any]:
        try:
            async with asyncio.timeout(timeout_s):
                while True:
                    if reply := await relay.operation_result(self.redis, self.run_id, key):
                        return reply
                    if await relay.is_cancelled(self.redis, self.run_id):
                        raise BridgeError("cancelled", "Run cancelled.")
                    await relay.wait_for_receipt(self.redis, self.run_id, key)
        except TimeoutError as exc:
            if mutation:
                if self.read_receipt and (recorded := await self.read_receipt(key)) is not None:
                    return recorded
                raise BridgeError(
                    "unknown_outcome",
                    "The DAW did not confirm this edit. It may have applied. Check the project before retrying.",
                    details={"batch_id": key},
                ) from exc
            raise BridgeError("query_failed", f"The DAW did not answer within {timeout_s:g}s.", retryable=True) from exc

    async def _record(self, kind: str, payload: dict, result: dict | None, ok: bool, started: float) -> None:
        if self.on_step:
            await self.on_step(kind, payload, result, ok, int((time.monotonic() - started) * 1000))

    # ---- commands ----------------------------------------------------------------
    def _validate(self, commands: list[Command]) -> None:
        for c in commands:
            if c.name not in self.contracts.commands:
                raise BridgeError("unknown_command", f"unknown command {c.name}")
            if self.manifest is not None:
                if c.name not in (self.manifest.get("commands") or []):
                    raise BridgeError("unknown_command", f"The connected DAW does not support {c.name}.")
                if self.contracts.commands[c.name].mutating and not (self.manifest.get("access") or {}).get("can_mutate", True):
                    raise BridgeError("forbidden_viewer", "The active project is view-only.")
            supports_row_ref = self.manifest is None or self.manifest.get("midi_create_clip_row_ref") is True
            errors = self.contracts.validate_args(c.name, c.args, internal=supports_row_ref)
            if errors:
                raise BridgeError("invalid_args", f"{c.name}: {errors[0]}", details={"command": c.name, "errors": errors})

    def requires_confirmation(self, commands: list[Command]) -> bool:
        return any(self.contracts.commands[c.name].destructive for c in commands)

    async def batch(self, commands: list[Command], *, label: str = "AI changes", transaction_id: str | None = None,
                    expected_state_digest: str | None = None, timeout_s: float | None = None,
                    batch_id: str | None = None, already_confirmed: bool = False,
                    midi_refinement: dict[str, Any] | None = None) -> BatchResult:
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
            **({"midi_refinement": midi_refinement} if midi_refinement is not None else {}),
        }
        started = time.monotonic()
        timeout = timeout_s or (self.job_timeout if has_job else self.command_timeout)
        if self.on_operation and not await self.on_operation(frame, timeout):
            raise BridgeError("operation_conflict", "The edit is no longer current or its operation ID has different content.")
        reply = await self.read_receipt(batch_id) if self.read_receipt else None
        if reply is None:
            if not await relay.publish_to_client(self.redis, self.session_id, frame, run_id=self.run_id, track=True, delivery_seconds=timeout, lease=self.lease):
                raise BridgeError("operation_conflict", "The edit was cancelled or its operation ID already has different content.")
            reply = await self._await(batch_id, timeout, mutation=True)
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
        if self.manifest is not None and name not in (self.manifest.get("queries") or []):
            raise BridgeError("query_failed", f"The connected DAW does not support {name}.")
        errors = self.contracts.validate_query_args(name, args)
        if errors:
            raise BridgeError("invalid_args", f"{name}: {errors[0]}")
        query_id = str(uuid.uuid4())
        frame = {"type": "query.exec", "v": 1, "query_id": query_id, "run_id": self.run_id, "name": name, "args": args}
        started = time.monotonic()
        timeout = timeout_s or (self.job_timeout if name in RENDERED_QUERIES else self.query_timeout)
        if not await relay.publish_to_client(self.redis, self.session_id, frame, run_id=self.run_id, track=True, delivery_seconds=timeout, lease=self.lease):
            raise BridgeError("cancelled", "Run cancelled.")
        reply = await self._await(query_id, timeout)
        await relay.acknowledge(self.redis, self.run_id, "query_id", query_id)
        ok = bool(reply.get("ok"))
        await self._record("query", {"name": name, "args": args}, {"ok": ok, "bytes": len(json.dumps(reply.get("result", {})))}, ok, started)
        if not ok:
            err = reply.get("error") or {}
            raise BridgeError(err.get("code", "query_failed"), err.get("message", "query failed"), retryable=bool(err.get("retryable")))
        result = reply.get("result")
        if name == "project.snapshot" and isinstance(result, dict):
            self.last_state_digest = result.get("state_digest") or self.last_state_digest
        if name in ANALYSIS_QUERIES:
            result = scope_waveforms(name, result, revision=self.last_state_digest, scope=self.project_scope,
                                     run_id=self.run_id, query_id=query_id, args=args)
        return result

    async def snapshot(self, profile: str = "essential") -> dict[str, Any]:
        return await self.query("project.snapshot", {"profile": profile})

    async def steering(self, seen: list[str], *, close_if_empty: bool = False) -> list[dict[str, str]]:
        return await self.read_steering(seen, close_if_empty) if self.read_steering else []

    # ---- status to the client -------------------------------------------------
    async def status(self, state: str, *, mode: str, phase: str | None = None, progress: float = 0.0, message: str = "",
                     cost_usd: float = 0.0, task_plan: dict[str, Any] | None = None) -> None:
        if task_plan and self.on_plan and not await self.on_plan(task_plan):
            return
        await relay.publish_to_client(self.redis, self.session_id, run_id=self.run_id, frame={
            "type": "run.status", "v": 1, "run_id": self.run_id, "mode": mode, "state": state,
            "phase": phase, "progress": max(0.0, min(1.0, progress)), "message": message, "cost_usd": cost_usd,
            **({"task_plan": task_plan} if task_plan else {}),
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
        if self.on_operation and not await self.on_operation(frame, relay.OUTBOX_TTL_SECONDS):
            raise BridgeError("operation_conflict", "This approval is no longer current.")
        await relay.publish_to_client(self.redis, self.session_id, frame, run_id=self.run_id, track=True,
                                      delivery_seconds=relay.OUTBOX_TTL_SECONDS, lease=self.lease)

    async def error(self, code: str, message: str, *, retryable: bool = False) -> None:
        await relay.publish_to_client(self.redis, self.session_id, run_id=self.run_id, frame={"type": "error", "v": 1, "run_id": self.run_id, "error": {"code": code, "message": message, "retryable": retryable}})
