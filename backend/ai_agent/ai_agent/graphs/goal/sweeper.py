"""Mark Goal runs that have been waiting on the user for too long.

A paused phone leaves the checkpoint where it is. The quota reservation is
released so the daily goal count is not held forever.
"""
from __future__ import annotations

from datetime import UTC, datetime, timedelta
from typing import Any

from ...observability.logging import get_logger

log = get_logger("goal.sweeper")
IDLE = timedelta(hours=24)


def idle_run_ids(runs: list[tuple[str, str, datetime | None]], *, now: datetime, max_idle: timedelta = IDLE) -> list[str]:
    """Ids of waiting runs whose last heartbeat is older than max_idle."""
    cutoff = now - max_idle
    return [run_id for run_id, status, heartbeat in runs if status == "waiting_user" and heartbeat is not None and heartbeat <= cutoff]


async def abandon_idle_runs(*, now: datetime | None = None, max_idle: timedelta = IDLE, quota: Any = None) -> list[str]:
    """Set waiting runs past max_idle to abandoned and release their reservation."""
    from sqlalchemy import select

    from ...quota.service import QuotaService
    from ...storage import db as database
    from ...storage.models import Run

    now = now or datetime.now(UTC)
    cutoff = now - max_idle
    quota = quota or QuotaService()
    async with database.session() as session:
        rows = (await session.execute(
            select(Run.run_id, Run.user_id, Run.mode).where(
                Run.status == "waiting_user", Run.last_heartbeat_at.is_not(None), Run.last_heartbeat_at <= cutoff,
            )
        )).all()
    abandoned: list[str] = []
    for run_id, user_id, mode in rows:
        try:
            async with database.session() as session:
                run = await session.get(Run, run_id, with_for_update=True)
                if run is None or run.status != "waiting_user":
                    continue
                run.status = "abandoned"
                run.finished_at = now
                run.summary = "Abandoned after waiting too long."
                await quota.release(session, user_id, mode, run_id)
        except Exception as exc:
            log.warning("goal.sweep_run_failed", run_id=run_id, error=str(exc))
            continue
        abandoned.append(run_id)
        log.info("goal.abandoned", run_id=run_id)
    return abandoned
