"""Drop agent history older than the retention window (PLAN.md §9).

Users, manifests, docs, and the pattern library stay. A run's steps, feedback,
usage events, and model-call rows go with it.
"""
from __future__ import annotations

from datetime import UTC, datetime, timedelta

from .observability.logging import get_logger

log = get_logger("retention")
DEFAULT_DAYS = 90


def expired_ids(rows: list[tuple[str, datetime | None]], *, now: datetime, max_age: timedelta) -> list[str]:
    """Ids whose timestamp is at or before now - max_age."""
    cutoff = now - max_age
    return [item_id for item_id, created in rows if created is not None and created <= cutoff]


async def purge_expired(*, now: datetime | None = None, max_age: timedelta | None = None) -> int:
    """Delete finished history past the retention window. Returns the run count."""
    from sqlalchemy import delete, func, select

    from .config import get_settings
    from .storage import db as database
    from .storage.models import Feedback, LlmCall, Run, RunStep, UsageEvent

    now = now or datetime.now(UTC)
    max_age = max_age or timedelta(days=get_settings().retention_days)
    cutoff = now - max_age
    async with database.session() as session:
        run_ids = list((await session.scalars(select(Run.run_id).where(
            Run.status.in_(("done", "failed", "cancelled", "abandoned")),
            func.coalesce(Run.finished_at, Run.created_at) <= cutoff,
        ))).all())
        if not run_ids:
            return 0
        await session.execute(delete(RunStep).where(RunStep.run_id.in_(run_ids)))
        await session.execute(delete(Feedback).where(Feedback.run_id.in_(run_ids)))
        await session.execute(delete(UsageEvent).where(UsageEvent.run_id.in_(run_ids)))
        await session.execute(delete(LlmCall).where(LlmCall.run_id.in_(run_ids)))
        await session.execute(delete(Run).where(Run.run_id.in_(run_ids)))
    log.info("retention.purged", runs=len(run_ids), cutoff=cutoff.isoformat())
    return len(run_ids)
