"""Agent worker: consumes jobs:agent and runs the agent graph.

    python -m ai_agent.workers.worker

Pending job deliveries can be reclaimed. A run whose worker died during
execution closes with an unknown outcome, so an earlier edit cannot be retried.
"""
from __future__ import annotations

import asyncio
import os
import signal
import socket
import time
import uuid
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

from redis.asyncio import Redis
from redis.exceptions import RedisError, ResponseError
from redis.typing import KeyT, StreamIdT
from sqlalchemy import select

from .. import __version__
from ..bridge import relay
from ..config import get_settings
from ..contracts import get_contracts
from ..observability.logging import configure_logging, get_logger
from ..quota.service import QuotaService
from ..storage import db as database
from ..storage import delivery
from ..storage.models import Run, RunOperation
from .runner import LEASE_SECONDS, LeaseBusy, execute_job

log = get_logger("worker")
GROUP = "workers"
MAX_INFLIGHT = 8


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
        self._next_retention = time.time()
        self._next_heartbeat = 0.0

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
                await self._heartbeat()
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

    async def _heartbeat(self) -> None:
        path = self.settings.worker_heartbeat_file
        if not path or time.monotonic() < self._next_heartbeat:
            return
        self._next_heartbeat = time.monotonic() + 5
        try:
            await asyncio.wait_for(self.redis.ping(), timeout=2)
            await asyncio.to_thread(Path(path).touch)
        except (OSError, TimeoutError, RedisError):
            log.warning("worker.heartbeat_unavailable")

    async def _poll_once(self) -> None:
        capacity = MAX_INFLIGHT - len(self._inflight)
        if capacity <= 0:
            await asyncio.wait(self._inflight, return_when=asyncio.FIRST_COMPLETED, timeout=1)
            return
        ordered: dict[KeyT, StreamIdT] = {stream: ">" for stream in self.streams}
        try:
            batches = await self.redis.xreadgroup(GROUP, self.consumer, ordered, count=min(capacity, 4), block=1000)
        except Exception as e:  # pragma: no cover
            log.warning("worker.xread_error", error=str(e))
            if isinstance(e, ResponseError) and "NOGROUP" in str(e):
                await self._restore_groups()
            await asyncio.sleep(1)
            return
        for stream, messages in batches if isinstance(batches, list) else []:
            for msg_id, fields in messages:
                self._spawn(stream, msg_id, fields)

    async def _restore_groups(self) -> None:
        try:
            for stream in self.streams:
                await relay.ensure_group(self.redis, stream, GROUP)
            await self._recover_queued()
            await self._recover_approvals()
        except Exception:
            log.exception("worker.stream_recovery_failed")

    async def _reclaim_stale(self) -> None:
        """Reclaim idle jobs. The run lease still protects a live handler."""
        for stream in self.streams:
            capacity = MAX_INFLIGHT - len(self._inflight)
            if capacity <= 0:
                break
            try:
                res = await self.redis.xautoclaim(stream, GROUP, self.consumer, min_idle_time=self.settings.stream_claim_idle_ms, count=capacity)
            except Exception as e:
                log.warning("worker.xautoclaim_error", stream=stream, error=str(e))
                continue
            messages = res[1] if isinstance(res, (list, tuple)) and len(res) >= 2 else []
            for msg_id, fields in messages:
                log.info("worker.reclaim", stream=stream, msg_id=msg_id)
                self._spawn(stream, msg_id, fields)
        try:
            await self._recover_queued()
            await self._recover_approvals()
            await self._recover_interrupted()
        except Exception:
            log.exception("worker.queued_recovery_failed")
        try:
            from ..graphs.goal.sweeper import abandon_idle_runs

            await abandon_idle_runs(quota=self.quota)
        except Exception as exc:
            log.warning("worker.sweep_error", error=str(exc))
        if time.time() >= self._next_retention:
            self._next_retention = time.time() + 3600
            try:
                from ..retention import purge_expired

                await purge_expired()
            except Exception as exc:
                log.warning("worker.retention_error", error=str(exc))

    async def _recover_queued(self) -> None:
        async with database.session() as db:
            runs = (await db.scalars(select(Run).where(Run.status == "queued", Run.request_payload.is_not(None))
                                     .order_by(Run.created_at).limit(100))).all()
        for run in runs:
            if run.session_id and run.request_payload and run.mode in self.settings.job_streams:
                await relay.enqueue_turn(self.redis, self.settings.job_streams[run.mode], run.run_id, run.session_id, run.request_payload)

    async def _recover_approvals(self) -> None:
        now = datetime.now(UTC)
        async with database.session() as db:
            waiting = (await db.execute(select(Run, RunOperation).join(
                RunOperation, (RunOperation.run_id == Run.run_id) & (RunOperation.operation_id == Run.pending_question_id),
            ).where(Run.status == "waiting_user", RunOperation.expires_at > now)
                .order_by(RunOperation.expires_at).limit(100))).all()
        for run, operation in waiting:
            remaining = delivery.remaining(operation)
            if not run.session_id or run.mode not in self.settings.job_streams or remaining <= 0:
                continue
            if operation.receipt is not None:
                await relay.enqueue_approval(self.redis, self.settings.job_streams[run.mode], run.run_id,
                                             run.session_id, operation.operation_id, operation.receipt["answer"])
            else:
                await relay.publish_to_client(self.redis, run.session_id, operation.frame, run_id=run.run_id,
                                              track=True, delivery_seconds=remaining)

    async def _recover_interrupted(self) -> None:
        """Resolve runs whose queue delivery disappeared along with Redis state."""
        cutoff = datetime.now(UTC) - timedelta(seconds=LEASE_SECONDS)
        async with database.session() as db:
            runs = (await db.execute(select(Run.run_id, Run.session_id).where(
                Run.status == "running", Run.last_heartbeat_at < cutoff,
            ).order_by(Run.last_heartbeat_at).limit(100))).all()
        for run_id, session_id in runs:
            if await self.redis.exists(relay.lease_key(run_id)):
                continue
            try:
                await execute_job(self.redis, {"run_id": run_id, "session_id": session_id or "", "kind": "recovery", "payload": {}},
                                  quota=self.quota, contracts=self.contracts)
            except LeaseBusy:
                continue

    def _spawn(self, stream: Any, msg_id: Any, fields: dict) -> None:
        stream_s = stream.decode() if isinstance(stream, bytes) else stream
        msg_s = msg_id.decode() if isinstance(msg_id, bytes) else msg_id
        task = asyncio.create_task(self._handle(stream_s, msg_s, relay.decode_job(fields)))
        self._inflight.add(task)
        task.add_done_callback(self._inflight.discard)

    async def _handle(self, stream: str, msg_id: str, job: dict[str, Any]) -> None:
        ack = True
        try:
            await execute_job(self.redis, job, quota=self.quota, contracts=self.contracts)
        except LeaseBusy:
            ack = False
        except Exception as e:
            # Infrastructure failure before/around the handler (DB or Redis down): leave the message
            # pending so another worker reclaims it instead of silently losing the job.
            ack = False
            log.exception("worker.job_infra_error", error=str(e))
        finally:
            if ack:
                try:
                    async with self.redis.pipeline() as pipe:
                        pipe.xack(stream, GROUP, msg_id)
                        pipe.xdel(stream, msg_id)
                        await pipe.execute()
                except Exception as e:  # pragma: no cover
                    log.warning("worker.xack_error", error=str(e))


def main() -> None:
    asyncio.run(Worker().start())


if __name__ == "__main__":
    main()
