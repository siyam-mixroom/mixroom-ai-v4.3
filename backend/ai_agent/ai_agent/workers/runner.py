"""Runs one queued agent job."""
from __future__ import annotations

import time
from datetime import UTC, datetime
from typing import Any

from redis.asyncio import Redis
from sqlalchemy import select

from ..bridge import relay
from ..bridge.daw_bridge import BridgeError, DawBridge
from ..config import get_settings
from ..contracts import get_contracts
from ..graphs import dispatch
from ..graphs.agent import register_agent
from ..observability.logging import bind, get_logger, unbind
from ..quota.service import QuotaService
from ..storage import db as database
from ..storage.models import CapabilityManifest, Run, RunStep

log = get_logger("worker")


async def execute_job(redis: Redis, job: dict[str, Any], *, quota: QuotaService | None = None, contracts: Any = None) -> None:
    register_agent()
    settings = get_settings()
    quota = quota or QuotaService()
    contracts = contracts or get_contracts()
    run_id, session_id, kind, payload = job["run_id"], job["session_id"], job["kind"], job["payload"]
    queue_ms = _queue_ms(job)
    bind(run_id=run_id, session_id=session_id)
    try:
        meta = await relay.get_session_meta(redis, session_id)
        if not meta:
            log.warning("worker.no_session_meta")
            return
        async with database.session() as s:
            run = await s.get(Run, run_id)
            if run is None:
                log.warning("worker.run_missing")
                return
            if run.status in ("cancelled", "done", "failed"):
                return
            run.status, run.started_at = "running", run.started_at or datetime.now(UTC)
            run.last_heartbeat_at = datetime.now(UTC)
            mode, user_id, project_id, budget = run.mode, run.user_id, run.project_id, run.budget_usd
            if kind == "resume" and run.conversation_id and not payload.get("conversation_id"):
                # A resume carries only the answer. The agent thread is keyed by the chat.
                payload = {**payload, "conversation_id": run.conversation_id}
            cm = await s.get(CapabilityManifest, meta["manifest_hash"])
            manifest = cm.manifest if cm else {"commands": [], "queries": []}
            seq_start = (await s.execute(select(RunStep.seq).where(RunStep.run_id == run_id).order_by(RunStep.seq.desc()).limit(1))).scalar() or 0
        bind(user_id=user_id, mode=mode)
        if queue_ms is not None:
            log.info("worker.dequeue", mode=mode, kind=kind, queue_ms=queue_ms)
        seq = {"n": seq_start}

        async def on_step(step_kind: str, step_payload: dict, result: dict | None, ok: bool, duration_ms: int) -> None:
            seq["n"] += 1
            async with database.session() as s2:
                s2.add(RunStep(run_id=run_id, seq=seq["n"], kind=step_kind, payload=step_payload, result=result, ok=ok, duration_ms=duration_ms))
                r2 = await s2.get(Run, run_id)
                if r2:
                    r2.last_heartbeat_at = datetime.now(UTC)

        bridge = DawBridge(
            redis, session_id, run_id, contracts,
            command_timeout=settings.command_timeout_seconds,
            query_timeout=settings.query_timeout_seconds,
            job_timeout=settings.job_timeout_seconds,
            on_step=on_step,
        )
        ctx = dispatch.JobContext(
            run_id=run_id, session_id=session_id, user_id=user_id, project_id=project_id, mode=mode,
            locale=meta.get("locale", "en"), tier=meta.get("tier", "free"), manifest=manifest, payload=payload,
            bridge=bridge, budget_usd=budget,
        )
        handler = dispatch.handler_for(mode, resume=(kind == "resume"))
        started = time.monotonic()
        async with bridge:
            conversation_id = payload.get("conversation_id")
            try:
                outcome = await handler(ctx)
            except BridgeError as e:
                await _fail(quota, run_id, user_id, mode, bridge, e.code, e.message, retryable=e.retryable)
                await relay.release_turn(redis, user_id, conversation_id, run_id)
                return
            except Exception as e:
                log.exception("worker.handler_error")
                await _fail(quota, run_id, user_id, mode, bridge, "internal", str(e)[:300])
                await relay.release_turn(redis, user_id, conversation_id, run_id)
                return
            await _complete(quota, run_id, user_id, mode, bridge, outcome, payload, int((time.monotonic() - started) * 1000), queue_ms)
            if not outcome.waiting_user:
                await relay.release_turn(redis, user_id, conversation_id, run_id)
    finally:
        unbind("run_id", "session_id", "user_id", "mode")


def _queue_ms(job: dict[str, Any]) -> int | None:
    raw = job.get("enqueued_at")
    if not raw:
        return None
    try:
        return max(0, int((time.time() - float(raw)) * 1000))
    except ValueError:
        return None


async def _complete(quota: QuotaService, run_id: str, user_id: str, mode: str, bridge: DawBridge, outcome: dispatch.JobOutcome,
                    payload: dict, duration_ms: int, queue_ms: int | None) -> None:
    async with database.session() as s:
        run = await s.get(Run, run_id)
        if run is None:
            return
        if outcome.phase:
            run.current_node = outcome.phase
        if outcome.waiting_user:
            run.status = "waiting_user"
            return
        run.status, run.finished_at, run.summary = "done", datetime.now(UTC), outcome.summary
        u = outcome.usage
        run.input_tokens += int(u.get("input_tokens", 0))
        run.output_tokens += int(u.get("output_tokens", 0))
        run.cached_tokens += int(u.get("cached_tokens", 0))
        run.cost_usd += float(u.get("cost_usd", 0.0))
        await quota.finalize(s, user_id, mode, run_id, tokens=run.input_tokens + run.output_tokens, cost_usd=run.cost_usd)
        limits = (await quota.status(s, user_id)).compact()
    await bridge.done(
        payload.get("message_id", run_id), outcome.text, conversation_id=payload.get("conversation_id"),
        receipts=outcome.receipts, usage=outcome.usage, limits=limits,
    )
    await bridge.status("done", mode=mode, progress=1.0, message="done", cost_usd=float(outcome.usage.get("cost_usd", 0.0)))
    log.info("worker.done", duration_ms=duration_ms, queue_ms=queue_ms, cost_usd=outcome.usage.get("cost_usd", 0.0), latency=outcome.latency_ms)


async def _fail(quota: QuotaService, run_id: str, user_id: str, mode: str, bridge: DawBridge, code: str, message: str, *, retryable: bool = False) -> None:
    async with database.session() as s:
        run = await s.get(Run, run_id)
        if run:
            run.status, run.finished_at, run.error = "failed", datetime.now(UTC), {"code": code, "message": message}
        await quota.release(s, user_id, mode, run_id)
    await bridge.error(code, message, retryable=retryable)
    await bridge.status("failed", mode=mode, progress=1.0, message=message)
    log.warning("worker.failed", code=code, message=message)
