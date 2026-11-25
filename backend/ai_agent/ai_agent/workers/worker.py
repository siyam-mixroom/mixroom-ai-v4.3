"""Agent worker: consumes jobs:agent and runs the agent graph.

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
from typing import Any

from redis.asyncio import Redis

from .. import __version__
from ..bridge import relay
from ..config import get_settings
from ..contracts import get_contracts
from ..observability.logging import configure_logging, get_logger
from ..quota.service import QuotaService
from ..storage import db as database
from .runner import execute_job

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
        self._next_retention = time.time()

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
        ordered = {s: ">" for s in self.streams}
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

    async def _handle(self, stream: str, msg_id: str, job: dict[str, Any]) -> None:
        keepalive = asyncio.create_task(self._keepalive(stream, msg_id))
        ack = True
        try:
            await execute_job(self.redis, job, quota=self.quota, contracts=self.contracts)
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


def main() -> None:
    asyncio.run(Worker().start())


if __name__ == "__main__":
    main()
