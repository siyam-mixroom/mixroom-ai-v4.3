"""Agent worker: consumes jobs:chat / jobs:quick / jobs:goal and runs the mode handlers.

    python -m ai_agent.workers.worker

At-least-once delivery: a message is acknowledged only after the handler
finishes; stale pending messages (worker died) are reclaimed with XAUTOCLAIM
and re-run. Handlers are idempotent because every client batch carries a UUID
and LangGraph resumes from its checkpoint.
"""
from __future__ import annotations

import asyncio
import os
import signal
import socket
import time
import uuid
from datetime import UTC, datetime
from typing import Any

from redis.asyncio import Redis
from sqlalchemy import select

from .. import __version__
from ..bridge import relay
from ..bridge.daw_bridge import BridgeError, DawBridge
from ..config import get_settings
from ..contracts import get_contracts
from ..graphs import dispatch
from ..observability.logging import bind, configure_logging, get_logger, unbind
from ..quota.service import QuotaService
from ..storage import db as database
from ..storage.models import CapabilityManifest, Run, RunStep

log = get_logger("worker")
GROUP = "workers"


class Worker:
    def __init__(self) -> None:
        self.settings = get_settings()
        self.redis = Redis.from_url(self.settings.redis_url)
        self.contracts = get_contracts()
        self.quota = QuotaService()
        self.consumer = f"{socket.gethostname()}-{os.getpid()}-{uuid.uuid4().hex[:4]}"
        self.streams = list(self.settings.job_streams.values())
        self._stop = asyncio.Event()
        self._inflight: set[asyncio.Task] = set()

    async def start(self) -> None:
        configure_logging(self.settings.log_level, json_output=not self.settings.is_local)
        for stream in self.streams:
            await relay.ensure_group(self.redis, stream, GROUP)
        database.engine()
        log.info("worker.start", version=__version__, consumer=self.consumer, streams=self.streams)
        loop = asyncio.get_running_loop()
        for sig in (signal.SIGINT, signal.SIGTERM):
            try:
                loop.add_signal_handler(sig, self._stop.set)
            except NotImplementedError:  # pragma: no cover (Windows)
                pass
        reclaim_at = time.time() + 30
        try:
            while not self._stop.is_set():
                await self._poll_once()
                if time.time() >= reclaim_at:
                    await self._reclaim_stale()
                    reclaim_at = time.time() + 30
            if self._inflight:
                log.info("worker.drain", inflight=len(self._inflight))
                await asyncio.gather(*self._inflight, return_exceptions=True)
        finally:
            await self.redis.aclose()
            await database.dispose()
            log.info("worker.stop")

    async def _poll_once(self) -> None:
        # jobs:quick first so quick actions are never starved by goal runs
        ordered = {s: ">" for s in sorted(self.streams, key=lambda s: 0 if s.endswith("quick") else 1)}
        try:
            batches = await self.redis.xreadgroup(GROUP, self.consumer, ordered, count=4, block=1000)
        except Exception as e:  # pragma: no cover
            log.warning("worker.xread_error", error=str(e))
            await asyncio.sleep(1)
            return
        for stream, messages in batches or []:
            for msg_id, fields in messages:
                self._spawn(stream, msg_id, fields)

    async def _reclaim_stale(self) -> None:
        """Take over messages whose consumer stopped refreshing them (see _keepalive)."""
        for stream in self.streams:
            try:
                res = await self.redis.xautoclaim(stream, GROUP, self.consumer, min_idle_time=self.settings.stream_claim_idle_ms, count=10)
            except Exception as e:
                log.warning("worker.xautoclaim_error", stream=stream, error=str(e))
                continue
            messages = res[1] if isinstance(res, (list, tuple)) and len(res) >= 2 else []
            for msg_id, fields in messages:
                log.info("worker.reclaim", stream=stream, msg_id=msg_id)
                self._spawn(stream, msg_id, fields)

    async def _keepalive(self, stream: str, msg_id: str) -> None:
        """Re-claim our own in-flight message every 20 s so its idle time never reaches
        stream_claim_idle_ms while a long run (goal phases, staged jobs) is still executing."""
        interval = max(5, self.settings.stream_claim_idle_ms // 3000)
        while True:
            await asyncio.sleep(interval)
            try:
                await self.redis.xclaim(stream, GROUP, self.consumer, min_idle_time=0, message_ids=[msg_id], justid=True)
            except Exception as e:  # pragma: no cover
                log.warning("worker.keepalive_error", error=str(e))

    def _spawn(self, stream: Any, msg_id: Any, fields: dict) -> None:
        stream_s = stream.decode() if isinstance(stream, bytes) else stream
        msg_s = msg_id.decode() if isinstance(msg_id, bytes) else msg_id
        task = asyncio.create_task(self._handle(stream_s, msg_s, relay.decode_job(fields)))
        self._inflight.add(task)
        task.add_done_callback(self._inflight.discard)

    # ---- one job -------------------------------------------------------------------
    async def _handle(self, stream: str, msg_id: str, job: dict[str, Any]) -> None:
        keepalive = asyncio.create_task(self._keepalive(stream, msg_id))
        ack = True
        try:
            await self._handle_job(job)
        except Exception as e:
            # Infrastructure failure before/around the handler (DB or Redis down): leave the message
            # pending so another worker reclaims it instead of silently losing the job.
            ack = False
            log.exception("worker.job_infra_error", error=str(e))
        finally:
            keepalive.cancel()
            if ack:
                try:
                    await self.redis.xack(stream, GROUP, msg_id)
                except Exception as e:  # pragma: no cover
                    log.warning("worker.xack_error", error=str(e))

    async def _handle_job(self, job: dict[str, Any]) -> None:
        run_id, session_id, kind, payload = job["run_id"], job["session_id"], job["kind"], job["payload"]
        bind(run_id=run_id, session_id=session_id)
        try:
            meta = await relay.get_session_meta(self.redis, session_id)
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
                cm = await s.get(CapabilityManifest, meta["manifest_hash"])
                manifest = cm.manifest if cm else {"commands": [], "queries": []}
                seq_start = (await s.execute(select(RunStep.seq).where(RunStep.run_id == run_id).order_by(RunStep.seq.desc()).limit(1))).scalar() or 0
            bind(user_id=user_id, mode=mode)
            seq = {"n": seq_start}

            async def on_step(step_kind: str, step_payload: dict, result: dict | None, ok: bool, duration_ms: int) -> None:
                seq["n"] += 1
                async with database.session() as s2:
                    s2.add(RunStep(run_id=run_id, seq=seq["n"], kind=step_kind, payload=step_payload, result=result, ok=ok, duration_ms=duration_ms))
                    r2 = await s2.get(Run, run_id)
                    if r2:
                        r2.last_heartbeat_at = datetime.now(UTC)

            bridge = DawBridge(self.redis, session_id, run_id, self.contracts, command_timeout=self.settings.command_timeout_seconds,
                               query_timeout=self.settings.query_timeout_seconds, job_timeout=self.settings.job_timeout_seconds, on_step=on_step)
            ctx = dispatch.JobContext(run_id=run_id, session_id=session_id, user_id=user_id, project_id=project_id, mode=mode,
                                      locale=meta.get("locale", "en"), tier=meta.get("tier", "free"), manifest=manifest, payload=payload,
                                      bridge=bridge, budget_usd=budget)
            handler = dispatch.handler_for(mode, resume=(kind == "resume"))
            started = time.monotonic()
            async with bridge:
                try:
                    outcome = await handler(ctx)
                except BridgeError as e:
                    await self._fail(run_id, user_id, mode, bridge, e.code, e.message, retryable=e.retryable)
                    return
                except Exception as e:
                    log.exception("worker.handler_error")
                    await self._fail(run_id, user_id, mode, bridge, "internal", str(e)[:300])
                    return
                await self._complete(run_id, user_id, mode, bridge, outcome, payload, int((time.monotonic() - started) * 1000))
        finally:
            unbind("run_id", "session_id", "user_id", "mode")

    async def _complete(self, run_id: str, user_id: str, mode: str, bridge: DawBridge, outcome: dispatch.JobOutcome, payload: dict, duration_ms: int) -> None:
        async with database.session() as s:
            run = await s.get(Run, run_id)
            if run is None:
                return
            if outcome.waiting_user:
                run.status = "waiting_user"
                await bridge.status("waiting_user", mode=mode, phase=run.current_node, progress=0.5, message="waiting for your answer")
                return
            run.status, run.finished_at, run.summary = "done", datetime.now(UTC), outcome.summary
            u = outcome.usage
            run.input_tokens += int(u.get("input_tokens", 0))
            run.output_tokens += int(u.get("output_tokens", 0))
            run.cached_tokens += int(u.get("cached_tokens", 0))
            run.cost_usd += float(u.get("cost_usd", 0.0))
            await self.quota.finalize(s, user_id, mode, run_id, tokens=run.input_tokens + run.output_tokens, cost_usd=run.cost_usd)
            limits = (await self.quota.status(s, user_id)).compact()
        await bridge.done(payload.get("message_id", run_id), outcome.text, conversation_id=payload.get("conversation_id"),
                          receipts=outcome.receipts, usage=outcome.usage, limits=limits)
        await bridge.status("done", mode=mode, progress=1.0, message="done", cost_usd=float(outcome.usage.get("cost_usd", 0.0)))
        log.info("worker.done", duration_ms=duration_ms, cost_usd=outcome.usage.get("cost_usd", 0.0))

    async def _fail(self, run_id: str, user_id: str, mode: str, bridge: DawBridge, code: str, message: str, *, retryable: bool = False) -> None:
        async with database.session() as s:
            run = await s.get(Run, run_id)
            if run:
                run.status, run.finished_at, run.error = "failed", datetime.now(UTC), {"code": code, "message": message}
            await self.quota.release(s, user_id, mode, run_id)
        await bridge.error(code, message, retryable=retryable)
        await bridge.status("failed", mode=mode, progress=1.0, message=message)
        log.warning("worker.failed", code=code, message=message)


def main() -> None:
    asyncio.run(Worker().start())


if __name__ == "__main__":
    main()
