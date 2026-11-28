"""Usage limits: reserve -> finalize/release around each turn or run, same shape
as llm_proxy's AiUsageRepository but in Postgres (PLAN.md §3.9).
"""
from __future__ import annotations

from dataclasses import dataclass
from datetime import UTC, datetime
from pathlib import Path
from typing import Any

import yaml
from sqlalchemy import select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from ..config import get_settings
from ..storage.models import AdminOverride, UsageCounter, UsageEvent, User

LIMITS_PATH = Path(__file__).resolve().parent / "limits.yaml"
_LOCAL_GOAL_BUDGET_USD = 100.0


@dataclass
class PlanLimits:
    ai_prompts_daily: int | None
    ai_prompts_weekly: int | None
    ai_goal_runs_daily: int | None
    goal_budget_usd: float
    ai_model_tier: str


@dataclass
class QuotaStatus:
    tier: str
    daily: dict[str, Any]
    weekly: dict[str, Any]
    goal_runs: dict[str, Any]
    extra_prompts_remaining: int
    can_submit: bool
    blocked_by: str | None

    def to_json(self) -> dict[str, Any]:
        return {"tier": self.tier, "daily": self.daily, "weekly": self.weekly, "goal_runs": self.goal_runs,
                "extra_prompts_remaining": self.extra_prompts_remaining, "can_submit": self.can_submit, "blocked_by": self.blocked_by}

    def compact(self) -> dict[str, Any]:
        return {"prompts_remaining_today": self.daily["remaining"], "goal_runs_remaining_today": self.goal_runs["remaining"],
                "can_submit": self.can_submit, "blocked_by": self.blocked_by}


class QuotaExceeded(Exception):
    def __init__(self, blocked_by: str, status: QuotaStatus):
        super().__init__(blocked_by)
        self.blocked_by, self.status = blocked_by, status


def _periods(now: datetime | None = None) -> tuple[str, str]:
    now = now or datetime.now(UTC)
    iso = now.isocalendar()
    return f"d:{now:%Y-%m-%d}", f"w:{iso.year}-{iso.week:02d}"


class QuotaService:
    def __init__(self, limits_path: Path = LIMITS_PATH, *, unlimited: bool | None = None):
        data = yaml.safe_load(limits_path.read_text())
        self.plans = {name: PlanLimits(**values) for name, values in data["plans"].items()}
        self.mode_kinds: dict[str, str] = data["mode_kinds"]
        # Local docker is for development. Plan caps stay in limits.yaml for staging and prod.
        self.unlimited = get_settings().is_local if unlimited is None else unlimited

    def limits_for(self, tier: str, overrides: dict[str, Any] | None = None) -> PlanLimits:
        base = self.plans.get(tier) or self.plans["free"]
        if overrides:
            base = PlanLimits(**{**base.__dict__, **{k: v for k, v in overrides.items() if k in base.__dict__}})
        if not self.unlimited:
            return base
        return PlanLimits(
            ai_prompts_daily=None,
            ai_prompts_weekly=None,
            ai_goal_runs_daily=None,
            goal_budget_usd=max(base.goal_budget_usd, _LOCAL_GOAL_BUDGET_USD),
            ai_model_tier=base.ai_model_tier,
        )

    async def _overrides(self, db: AsyncSession, user_id: str, tier: str) -> tuple[dict[str, Any], int]:
        rows = (await db.execute(select(AdminOverride).where(AdminOverride.key.in_([f"limits:{tier}", f"limits:user:{user_id}", f"grant:{user_id}"])))).scalars().all()
        limit_overrides: dict[str, Any] = {}
        grant = 0
        for row in rows:
            if row.key.startswith("limits:"):
                limit_overrides.update(row.value)
            elif row.key.startswith("grant:"):
                grant = int(row.value.get("remaining", 0))
        return limit_overrides, grant

    async def _counter(self, db: AsyncSession, user_id: str, period: str, kind: str) -> UsageCounter:
        stmt = insert(UsageCounter).values(user_id=user_id, period=period, kind=kind, used=0, reserved=0).on_conflict_do_nothing()
        await db.execute(stmt)
        row = (await db.execute(select(UsageCounter).where(UsageCounter.user_id == user_id, UsageCounter.period == period, UsageCounter.kind == kind).with_for_update())).scalar_one()
        return row

    async def status(self, db: AsyncSession, user_id: str) -> QuotaStatus:
        user = await db.get(User, user_id)
        tier = user.entitlement_tier if user else "free"
        overrides, grant = await self._overrides(db, user_id, tier)
        lim = self.limits_for(tier, overrides)
        day, week = _periods()
        counters = {(c.period, c.kind): c for c in (await db.execute(select(UsageCounter).where(UsageCounter.user_id == user_id, UsageCounter.period.in_([day, week])))).scalars().all()}

        def block(period: str, kind: str, limit: int | None) -> dict[str, Any]:
            c = counters.get((period, kind))
            used = (c.used + c.reserved) if c else 0
            remaining = None if limit is None else max(0, limit - used)
            return {"used": used, "limit": limit, "remaining": remaining if remaining is not None else 10**9, "unlimited": limit is None}

        daily, weekly, goal = block(day, "prompts", lim.ai_prompts_daily), block(week, "prompts", lim.ai_prompts_weekly), block(day, "goal_runs", lim.ai_goal_runs_daily)
        blocked_by = None
        if daily["remaining"] == 0 and grant == 0:
            blocked_by = "daily_prompt_limit"
        elif weekly["remaining"] == 0 and grant == 0:
            blocked_by = "weekly_prompt_limit"
        return QuotaStatus(tier, daily, weekly, goal, grant, blocked_by is None, blocked_by)

    async def reserve(self, db: AsyncSession, user_id: str, mode: str, run_id: str, project_id: str | None) -> QuotaStatus:
        """Atomically reserve one unit for the mode; raises QuotaExceeded."""
        await db.get(User, user_id, with_for_update=True)
        kind = self.mode_kinds[mode]
        if await self._reservation(db, run_id):
            return await self.status(db, user_id)
        st = await self.status(db, user_id)
        day, week = _periods()
        funded_by = "counter"
        if kind == "prompts":
            if st.daily["remaining"] == 0 or st.weekly["remaining"] == 0:
                if st.extra_prompts_remaining > 0:
                    await self._adjust_grant(db, user_id, -1)
                    funded_by = "grant"
                else:
                    raise QuotaExceeded("daily_prompt_limit" if st.daily["remaining"] == 0 else "weekly_prompt_limit", st)
            else:
                for period in (day, week):
                    c = await self._counter(db, user_id, period, "prompts")
                    c.reserved += 1
        else:
            if st.goal_runs["remaining"] == 0:
                raise QuotaExceeded("daily_goal_run_limit", st)
            c = await self._counter(db, user_id, day, "goal_runs")
            c.reserved += 1
        db.add(UsageEvent(user_id=user_id, run_id=run_id, project_id=project_id, kind=kind, mode=mode, status=f"reserved_{funded_by}"))
        await db.flush()
        return await self.status(db, user_id)

    async def _adjust_grant(self, db: AsyncSession, user_id: str, delta: int) -> None:
        row = (await db.execute(select(AdminOverride).where(AdminOverride.key == f"grant:{user_id}").with_for_update())).scalar_one_or_none()
        if row is None:
            if delta > 0:
                db.add(AdminOverride(key=f"grant:{user_id}", value={"remaining": delta}))
            return
        row.value = {**row.value, "remaining": max(0, int(row.value.get("remaining", 0)) + delta)}  # new dict so JSON change is detected

    async def _reservation(self, db: AsyncSession, run_id: str) -> UsageEvent | None:
        latest = (await db.execute(select(UsageEvent).where(UsageEvent.run_id == run_id)
                                   .order_by(UsageEvent.id.desc()).limit(1).with_for_update())).scalar_one_or_none()
        return latest if latest is not None and latest.status.startswith("reserved_") else None

    async def _return_unit(self, db: AsyncSession, user_id: str, reservation: UsageEvent) -> None:
        if reservation.status == "reserved_grant":
            await self._adjust_grant(db, user_id, +1)
            return
        day, week = _periods(reservation.created_at)
        for period in (day, week) if reservation.kind == "prompts" else (day,):
            c = await self._counter(db, user_id, period, reservation.kind)
            c.reserved = max(0, c.reserved - 1)

    async def move_to_goal_run(self, db: AsyncSession, user_id: str, mode: str, run_id: str, project_id: str | None) -> QuotaStatus:
        """Swap a prompt reservation for a goal run when the agent starts a build. Raises QuotaExceeded."""
        reservation = await self._reservation(db, run_id)
        if reservation is None:
            raise RuntimeError("Production requires an active quota reservation.")
        if reservation.kind == "goal_runs":
            return await self.status(db, user_id)
        st = await self.status(db, user_id)
        if st.goal_runs["remaining"] == 0:
            raise QuotaExceeded("daily_goal_run_limit", st)
        await self._return_unit(db, user_id, reservation)
        day, _week = _periods()
        c = await self._counter(db, user_id, day, "goal_runs")
        c.reserved += 1
        db.add(UsageEvent(user_id=user_id, run_id=run_id, project_id=project_id, kind="goal_runs", mode=mode, status="reserved_counter"))
        await db.flush()
        return await self.status(db, user_id)

    async def finalize(self, db: AsyncSession, user_id: str, mode: str, run_id: str, *, tokens: int = 0, cost_usd: float = 0.0) -> None:
        reservation = await self._reservation(db, run_id)
        if reservation is None:
            return
        kind = reservation.kind
        if reservation.status == "reserved_counter":
            day, week = _periods(reservation.created_at)
            for period in (day, week) if kind == "prompts" else (day,):
                c = await self._counter(db, user_id, period, kind)
                c.reserved = max(0, c.reserved - 1)
                c.used += 1
        db.add(UsageEvent(user_id=user_id, run_id=run_id, kind=kind, mode=mode, status="finalized", tokens=tokens, cost_usd=cost_usd))

    async def release(self, db: AsyncSession, user_id: str, mode: str, run_id: str) -> None:
        reservation = await self._reservation(db, run_id)
        if reservation is None:
            return
        await self._return_unit(db, user_id, reservation)
        db.add(UsageEvent(user_id=user_id, run_id=run_id, kind=reservation.kind, mode=mode, status="released"))

    def goal_budget_usd(self, tier: str) -> float:
        return self.limits_for(tier).goal_budget_usd
