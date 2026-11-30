"""Runs one queued agent job."""
from __future__ import annotations

import asyncio
import time
import uuid
from datetime import UTC, datetime
from typing import Any

from redis.asyncio import Redis
from sqlalchemy import func, select

from ..bridge import relay
from ..bridge.daw_bridge import BridgeError, DawBridge
from ..config import get_settings
from ..contracts import get_contracts
from ..graphs import dispatch
from ..graphs.agent import register_agent
from ..graphs.agent.graph import recover_agent, recover_approval
from ..observability.logging import bind, get_logger, unbind
from ..quota.service import QuotaService
from ..storage import db as database
from ..storage import delivery
from ..storage.models import CapabilityManifest, LlmCall, Run, RunOperation, RunStep, Session, User

log = get_logger("worker")


LEASE_SECONDS = 30


class LeaseBusy(Exception):
    pass


async def execute_job(redis: Redis, job: dict[str, Any], *, quota: QuotaService | None = None, contracts: Any = None) -> None:
    run_id = job["run_id"]
    lease = str(uuid.uuid4())
    deadline = time.monotonic() + 2
    while not await redis.set(relay.lease_key(run_id), lease, nx=True, ex=LEASE_SECONDS):
        if time.monotonic() >= deadline:
            raise LeaseBusy(run_id)
        await asyncio.sleep(0.1)
    work = asyncio.create_task(_execute_job(redis, job, lease, quota=quota, contracts=contracts))

    async def keepalive() -> None:
        renew_at = time.monotonic() + LEASE_SECONDS / 3
        while not work.done():
            await asyncio.sleep(1)
            if await relay.is_cancelled(redis, run_id):
                return
            if time.monotonic() >= renew_at:
                if not await relay.renew_lease(redis, run_id, lease, LEASE_SECONDS):
                    raise LeaseBusy(run_id)
                renew_at = time.monotonic() + LEASE_SECONDS / 3

    heartbeat = asyncio.create_task(keepalive())
    try:
        done, _ = await asyncio.wait((work, heartbeat), return_when=asyncio.FIRST_COMPLETED)
        for task in done:
            task.result()
    finally:
        for task in (work, heartbeat):
            task.cancel()
        await asyncio.gather(work, heartbeat, return_exceptions=True)
        await relay.release_lease(redis, run_id, lease)


async def _execute_job(redis: Redis, job: dict[str, Any], lease: str, *,
                       quota: QuotaService | None = None, contracts: Any = None) -> None:
    register_agent()
    settings = get_settings()
    quota = quota or QuotaService()
    contracts = contracts or get_contracts()
    run_id, kind, payload = job["run_id"], job["kind"], job["payload"]
    session_id = await relay.get_run_session(redis, run_id) or job["session_id"]
    queue_ms = _queue_ms(job)
    bind(run_id=run_id, session_id=session_id)
    try:
        async with database.session() as s:
            run = await s.get(Run, run_id, with_for_update=True)
            if run is None:
                log.warning("worker.run_missing")
                return
            if run.status in ("cancelled", "done", "failed", "abandoned"):
                return
            crashed = run.status == "running"
            if not crashed and (run.status != ("waiting_user" if kind == "resume" else "queued")):
                return
            owner = await s.get(Session, run.session_id) if run.session_id else None
            if not crashed and (owner is None or owner.user_id != run.user_id or owner.project_id != run.project_id):
                raise RuntimeError("Run has no matching session metadata.")
            if run.session_id:
                session_id = run.session_id
                await relay.set_run_session(redis, run_id, session_id)
            user = await s.get(User, run.user_id)
            mode, user_id, project_id, budget = run.mode, run.user_id, run.project_id, run.budget_usd
            recovery_receipts = None
            can_recover_approval = (crashed and mode == "agent" and owner is not None
                                    and owner.user_id == user_id and owner.project_id == project_id
                                    and run.request_payload is not None)
            if can_recover_approval and run.request_payload is not None:
                payload = run.request_payload
            if (crashed and mode == "agent" and owner is not None and owner.user_id == user_id and owner.project_id == project_id
                    and run.request_payload and run.pending_question_id is None and run.started_at is not None):
                recovery_receipts = await delivery.verified_edits(run_id)
                if recovery_receipts:
                    totals = (await s.execute(select(
                        func.sum(LlmCall.input_tokens), func.sum(LlmCall.output_tokens),
                        func.sum(LlmCall.cached_tokens), func.sum(LlmCall.cost_usd),
                    ).where(LlmCall.run_id == run_id))).one()
                    run.input_tokens = max(run.input_tokens, int(totals[0] or 0))
                    run.output_tokens = max(run.output_tokens, int(totals[1] or 0))
                    run.cached_tokens = max(run.cached_tokens, int(totals[2] or 0))
                    run.cost_usd = max(run.cost_usd, float(totals[3] or 0))
                    started = run.started_at.replace(tzinfo=run.started_at.tzinfo or UTC)
                    run.active_ms = max(run.active_ms, int((datetime.now(UTC) - started).total_seconds() * 1000))
                    payload = run.request_payload
            prior_usage = {"cost_usd": run.cost_usd, "tokens": run.input_tokens + run.output_tokens, "active_ms": run.active_ms}
            if kind == "resume":
                if run.pending_question_id:
                    if payload.get("question_id") != run.pending_question_id:
                        return
                    approval = await s.get(RunOperation, (run_id, run.pending_question_id))
                    if approval is None or approval.receipt is None or delivery.remaining(approval) <= 0:
                        return
                    payload = {**payload, "answer": approval.receipt["answer"]}
                payload = {**(run.request_payload or {}), "conversation_id": run.conversation_id, **payload}
            scope = relay.conversation_scope(project_id, run.conversation_id)
            if kind == "resume" and not crashed:
                ttl = int(max(settings.agent_production_timeout_seconds, settings.job_timeout_seconds)) + 120
                if not await relay.take_turn(redis, user_id, scope, run_id, holder=run_id, ttl_seconds=ttl):
                    if run.pending_question_id is None or await relay.claim_turn(redis, user_id, scope, run_id, ttl_seconds=ttl) is not None:
                        log.warning("worker.approval_no_longer_current")
                        run.status = "waiting_user"
                        return
                run.pending_question_id = None
            run.status, run.started_at = "running", run.started_at or datetime.now(UTC)
            run.last_heartbeat_at = datetime.now(UTC)
            run.worker_lease = lease
            cm = await s.get(CapabilityManifest, owner.manifest_hash) if owner else None
            manifest = cm.manifest if cm else {"commands": [], "queries": []}
            locale = owner.locale if owner else "en"
            tier = user.entitlement_tier if user else "free"
            seq_start = (await s.execute(select(RunStep.seq).where(RunStep.run_id == run_id).order_by(RunStep.seq.desc()).limit(1))).scalar() or 0
        bind(user_id=user_id, mode=mode)
        if queue_ms is not None:
            log.info("worker.dequeue", mode=mode, kind=kind, queue_ms=queue_ms)
        seq = {"n": seq_start}

        async def on_step(step_kind: str, step_payload: dict, result: dict | None, ok: bool, duration_ms: int) -> None:
            async with database.session() as s2:
                current = await s2.get(Run, run_id, with_for_update=True)
                if current is None or current.status != "running" or current.worker_lease != lease:
                    return
                seq["n"] += 1
                s2.add(RunStep(run_id=run_id, seq=seq["n"], kind=step_kind, payload=step_payload, result=result, ok=ok, duration_ms=duration_ms))
                current.last_heartbeat_at = datetime.now(UTC)

        async def on_plan(plan: dict[str, Any]) -> bool:
            async with database.session() as db:
                current = await db.get(Run, run_id, with_for_update=True)
                if current is None or current.status != "running" or current.worker_lease != lease or not await _owns_lease(bridge):
                    return False
                if int((current.task_plan or {}).get("revision", 0)) >= int(plan["revision"]):
                    return False
                current.task_plan = plan
                return True

        async def read_steering(seen: list[str], close_if_empty: bool) -> list[dict[str, str]]:
            async with database.session() as db:
                current = await db.get(Run, run_id, with_for_update=close_if_empty)
                if current is None or current.status != "running" or current.worker_lease != lease:
                    return []
                steering = current.steering or {}
                unread = [entry for entry in steering.get("entries", []) if entry["id"] not in seen]
                if close_if_empty and not unread and not steering.get("closed"):
                    current.steering = {**steering, "closed": True}
                return unread

        async def on_operation(frame: dict[str, Any], deadline_seconds: float) -> bool:
            return await _owns_lease(bridge) and await delivery.issue(run_id, frame, deadline_seconds, lease)

        bridge = DawBridge(
            redis, session_id, run_id, contracts,
            command_timeout=settings.command_timeout_seconds,
            query_timeout=settings.query_timeout_seconds,
            job_timeout=settings.job_timeout_seconds,
            on_step=on_step, on_plan=on_plan, read_steering=read_steering, on_operation=on_operation,
            read_receipt=lambda operation_id: delivery.receipt(run_id, operation_id), lease=lease, manifest=manifest,
            project_scope=(user_id, project_id),
        )
        ctx = dispatch.JobContext(
            run_id=run_id, session_id=session_id, user_id=user_id, project_id=project_id, mode=mode,
            locale=locale, tier=tier, manifest=manifest, payload=payload,
            bridge=bridge, budget_usd=budget, meta={"prior_usage": prior_usage, "defer_approval": True},
        )
        started = time.monotonic()
        async with bridge:
            try:
                remaining = settings.agent_production_timeout_seconds - prior_usage["active_ms"] / 1000
                if remaining <= 0:
                    raise BridgeError("budget_exceeded", "The assistant reached its time limit.")
                async with asyncio.timeout(remaining):
                    if crashed:
                        paused = await recover_approval(ctx) if can_recover_approval else None
                        if paused is not None:
                            outcome = paused
                        elif recovery_receipts:
                            outcome = await recover_agent(ctx, recovery_receipts)
                        else:
                            raise BridgeError("unknown_outcome", "The assistant was interrupted. Check the project for any edits already applied.")
                    else:
                        handler = dispatch.handler_for(mode, resume=(kind == "resume"))
                        outcome = await handler(ctx)
            except BridgeError as e:
                await _fail(quota, run_id, user_id, mode, bridge, e.code, e.message, retryable=e.retryable)
                await relay.release_turn(redis, user_id, scope, run_id)
                return
            except Exception:
                log.exception("worker.handler_error")
                await _fail(quota, run_id, user_id, mode, bridge, "internal", "The assistant stopped. Check the project for any edits already applied.")
                await relay.release_turn(redis, user_id, scope, run_id)
                return
            try:
                await _complete(quota, run_id, user_id, mode, bridge, outcome, payload, int((time.monotonic() - started) * 1000), queue_ms)
            except BridgeError as exc:
                await _fail(quota, run_id, user_id, mode, bridge, exc.code, exc.message)
                await relay.release_turn(redis, user_id, scope, run_id)
                return
            if outcome.waiting_user:
                await relay.take_turn(redis, user_id, scope, run_id, holder=run_id, ttl_seconds=relay.OUTBOX_TTL_SECONDS)
            else:
                await relay.release_turn(redis, user_id, scope, run_id)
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
    question = outcome.details.get("question") if outcome.waiting_user else None
    question_ttl = 0.0
    frame = None
    async with database.session() as s:
        run = await s.get(Run, run_id, with_for_update=True)
        if run is None or run.status != "running" or run.worker_lease != bridge.lease or not await _owns_lease(bridge):
            return
        if outcome.phase:
            run.current_node = outcome.phase
        u = outcome.usage
        run.input_tokens += int(u.get("input_tokens", 0))
        run.output_tokens += int(u.get("output_tokens", 0))
        run.cached_tokens += int(u.get("cached_tokens", 0))
        run.cost_usd += float(u.get("cost_usd", 0.0))
        run.active_ms += duration_ms
        if outcome.waiting_user:
            if question is None:
                run.status = "waiting_user"
                return
            operation = await delivery.pause_for_approval(s, run, question, bridge.lease or "", relay.OUTBOX_TTL_SECONDS)
            if operation is None:
                raise BridgeError("unknown_outcome", "The waiting approval could not be reconciled. Check the project before retrying.")
            if operation.receipt is None:
                question_ttl = delivery.remaining(operation)
        else:
            run.status, run.finished_at, run.summary = "done", datetime.now(UTC), outcome.summary
            if finished_plan := outcome.details.get("task_plan"):
                run.task_plan = finished_plan
            await quota.finalize(s, user_id, mode, run_id, tokens=run.input_tokens + run.output_tokens, cost_usd=run.cost_usd)
            limits = (await quota.status(s, user_id)).compact()
            frame = {"type": "assistant.done", "v": 1, "run_id": run_id, "message_id": run.message_id or run_id,
                     "conversation_id": run.conversation_id, "text": outcome.text, "receipts": outcome.receipts, "usage": {
                         "input_tokens": run.input_tokens, "output_tokens": run.output_tokens,
                         "cached_tokens": run.cached_tokens, "cost_usd": run.cost_usd,
                     }, "limits": limits}
            run.terminal_frame = frame
    if question is not None:
        if question_ttl > 0:
            await relay.publish_to_client(bridge.redis, bridge.session_id, question, run_id=run_id, track=True, delivery_seconds=question_ttl)
        return
    if frame is None:
        return
    await relay.publish_to_client(bridge.redis, bridge.session_id, frame, run_id=run_id, lease=bridge.lease)
    await bridge.status("done", mode=mode, progress=1.0, message="done", cost_usd=float(outcome.usage.get("cost_usd", 0.0)))
    log.info("worker.done", duration_ms=duration_ms, queue_ms=queue_ms, cost_usd=outcome.usage.get("cost_usd", 0.0), latency=outcome.latency_ms)


async def _owns_lease(bridge: DawBridge) -> bool:
    value = await bridge.redis.get(relay.lease_key(bridge.run_id))
    return bridge.lease is None or value == bridge.lease or value == bridge.lease.encode()


async def _fail(quota: QuotaService, run_id: str, user_id: str, mode: str, bridge: DawBridge, code: str, message: str, *, retryable: bool = False) -> None:
    frame = {"type": "error", "v": 1, "run_id": run_id, "error": {"code": code, "message": message, "retryable": retryable}}
    async with database.session() as s:
        run = await s.get(Run, run_id, with_for_update=True)
        if run is None or run.status != "running" or run.worker_lease != bridge.lease or not await _owns_lease(bridge):
            return
        run.status, run.finished_at, run.error, run.terminal_frame = "failed", datetime.now(UTC), frame["error"], frame
        await quota.release(s, user_id, mode, run_id)
    await relay.publish_to_client(bridge.redis, bridge.session_id, frame, run_id=run_id, lease=bridge.lease)
    await bridge.status("failed", mode=mode, progress=1.0, message=message)
    log.warning("worker.failed", code=code)
