"""REST endpoints (PLAN.md §3.1). All under /v1/ai and bearer-authenticated."""
from __future__ import annotations

from datetime import UTC, datetime

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from sqlalchemy import select

from ..admin_api import (
    LIMIT_FIELDS,
    ROLES,
    AdminError,
    clean_limit_patch,
    editor_allowed,
    editor_emails,
    grant_count,
    runtime_feature,
    runtime_patch,
)
from ..auth import Principal, local_dev_token
from ..bridge import relay
from ..config import get_settings
from ..knowledge.preferences import PreferencesIn, clear_preferences, save_preferences, to_json
from ..mix.resolve import CONTRACT, MixResolveError
from ..mix.resolve import resolve as resolve_mix
from ..quota.service import QuotaService
from ..storage import db as database
from ..storage.models import AdminOverride, Feedback, Run, RunStep, UserPreferences
from .deps import Runtime, current_principal, runtime

router = APIRouter(prefix="/v1/ai", tags=["ai"])


@router.post("/dev/token")
async def dev_token():
    """Loopback debug helper so a Mixroom build can open the local socket.

    The production app token is signed with the App API secret. A local static
    session uses the dev secret, so a debug build asks for a token here instead
    of putting that secret in the app. Hidden once the session store is DynamoDB.
    """
    token = local_dev_token(get_settings())
    if not token:
        raise HTTPException(404, detail={"code": "not_found", "message": "Dev tokens are only minted by a local static session."})
    return {"access_token": token, "token_use": "access"}


@router.get("/me/quota")
async def my_quota(principal: Principal = Depends(current_principal), rt: Runtime = Depends(runtime)):
    async with database.session() as s:
        return (await rt.quota.status(s, principal.user_id)).to_json()


@router.get("/me/preferences")
async def my_preferences(principal: Principal = Depends(current_principal)):
    async with database.session() as s:
        return to_json(await s.get(UserPreferences, principal.user_id))


@router.put("/me/preferences")
async def put_preferences(body: PreferencesIn, principal: Principal = Depends(current_principal)):
    try:
        async with database.session() as s:
            return await save_preferences(s, principal.user_id, body)
    except ValueError as e:
        raise HTTPException(422, detail={"code": "invalid_preferences", "message": str(e)}) from e


@router.delete("/me/preferences")
async def delete_preferences(principal: Principal = Depends(current_principal)):
    async with database.session() as s:
        return await clear_preferences(s, principal.user_id)


@router.get("/runs/{run_id}")
async def get_run(run_id: str, principal: Principal = Depends(current_principal)):
    async with database.session() as s:
        run = await s.get(Run, run_id)
        if run is None or run.user_id != principal.user_id:
            raise HTTPException(404, detail={"code": "run_not_found", "message": "No such run."})
        steps = (await s.execute(select(RunStep).where(RunStep.run_id == run_id).order_by(RunStep.seq))).scalars().all()
        return {
            "run_id": run.run_id, "mode": run.mode, "status": run.status, "phase": run.current_node, "user_text": run.user_text,
            "summary": run.summary, "error": run.error, "cost_usd": run.cost_usd,
            "tokens": {"input": run.input_tokens, "output": run.output_tokens, "cached": run.cached_tokens},
            "started_at": run.started_at, "finished_at": run.finished_at,
            "steps": [{"seq": st.seq, "phase": st.phase, "kind": st.kind, "ok": st.ok, "duration_ms": st.duration_ms, "payload": st.payload, "result": st.result} for st in steps],
        }


@router.post("/runs/{run_id}/cancel", status_code=202)
async def cancel_run(run_id: str, principal: Principal = Depends(current_principal), rt: Runtime = Depends(runtime)):
    async with database.session() as s:
        run = await s.get(Run, run_id)
        if run is None or run.user_id != principal.user_id:
            raise HTTPException(404, detail={"code": "run_not_found", "message": "No such run."})
        if run.status in ("queued", "running", "waiting_user"):
            run.status = "cancelled"
            run.finished_at = datetime.now(UTC)
    await relay.set_cancel(rt.redis, run_id)
    return {"run_id": run_id, "status": "cancelled"}


class FeedbackIn(BaseModel):
    run_id: str
    rating: int = Field(ge=-1, le=1)
    text: str | None = Field(default=None, max_length=4000)


@router.post("/feedback", status_code=201)
async def post_feedback(body: FeedbackIn, principal: Principal = Depends(current_principal)):
    async with database.session() as s:
        run = await s.get(Run, body.run_id)
        if run is None or run.user_id != principal.user_id:
            raise HTTPException(404, detail={"code": "run_not_found", "message": "No such run."})
        s.add(Feedback(run_id=body.run_id, user_id=principal.user_id, rating=body.rating, text=body.text))
    return {"ok": True}


def _require_editor(principal: Principal) -> None:
    settings = get_settings()
    if editor_allowed(principal.email, editor_emails(settings.admin_editor_emails), local=settings.is_local):
        return
    raise HTTPException(403, detail={"code": "forbidden", "message": "This account cannot edit AI settings."})


@router.post("/mix/resolve")
async def mix_resolve(body: dict, principal: Principal = Depends(current_principal)):
    del principal
    try:
        result = resolve_mix(body)
    except MixResolveError as exc:
        raise HTTPException(400, detail={"code": "invalid_mix", "message": str(exc)}) from exc
    return {**result, "contract": CONTRACT}


@router.get("/admin/limits")
async def admin_limits(principal: Principal = Depends(current_principal)):
    _require_editor(principal)
    enforced = QuotaService(unlimited=False)
    async with database.session() as session:
        stored = {
            row.key: row.value
            for row in (await session.execute(select(AdminOverride).where(AdminOverride.key.like("limits:%")))).scalars().all()
        }
    plans = {}
    for tier in enforced.plans:
        limits = enforced.limits_for(tier, stored.get(f"limits:{tier}"))
        plans[tier] = {field: getattr(limits, field) for field in (*LIMIT_FIELDS, "ai_model_tier")}
    free = plans["free"]
    return {
        "plans": plans,
        "settings": {
            "free_daily_prompt_limit": free["ai_prompts_daily"],
            "free_weekly_prompt_limit": free["ai_prompts_weekly"],
            "source": "remote" if "limits:free" in stored else "default",
        },
        "defaults": {"free_daily_prompt_limit": enforced.plans["free"].ai_prompts_daily, "free_weekly_prompt_limit": enforced.plans["free"].ai_prompts_weekly},
    }


@router.delete("/admin/limits")
async def delete_admin_limits(principal: Principal = Depends(current_principal)):
    _require_editor(principal)
    async with database.session() as session:
        row = await session.get(AdminOverride, "limits:free")
        if row is not None:
            await session.delete(row)
    return await admin_limits(principal)


@router.put("/admin/limits")
async def put_admin_limits(body: dict, principal: Principal = Depends(current_principal)):
    _require_editor(principal)
    try:
        cleaned = clean_limit_patch(body)
    except AdminError as exc:
        raise HTTPException(422, detail={"code": "invalid_limits", "message": str(exc)}) from exc
    key = f"limits:{cleaned['tier']}"
    async with database.session() as session:
        row = await session.get(AdminOverride, key)
        if row is None:
            session.add(AdminOverride(key=key, value=cleaned["patch"], updated_by=principal.user_id))
        else:
            row.value = {**row.value, **cleaned["patch"]}
            row.updated_by = principal.user_id
    return await admin_limits(principal)


@router.post("/admin/users/{user_id}/grant")
async def grant_prompts(user_id: str, body: dict, principal: Principal = Depends(current_principal)):
    _require_editor(principal)
    try:
        count = grant_count(body.get("prompt_count"))
    except AdminError as exc:
        raise HTTPException(422, detail={"code": "invalid_grant", "message": str(exc)}) from exc
    async with database.session() as session:
        await QuotaService()._adjust_grant(session, user_id, count)
        status = await QuotaService().status(session, user_id)
    return {"user_id": user_id, "granted_prompts": count, "extra_prompts_remaining": status.extra_prompts_remaining}


@router.get("/admin/runtime")
async def admin_runtime(principal: Principal = Depends(current_principal)):
    _require_editor(principal)
    async with database.session() as session:
        stored = {
            row.key.removeprefix("runtime:"): row.value
            for row in (await session.execute(select(AdminOverride).where(AdminOverride.key.like("runtime:%")))).scalars().all()
        }
    return {"settings": {"features": [runtime_feature(role, stored.get(role)) for role in ROLES]}, "can_edit": True}


@router.put("/admin/runtime")
async def put_admin_runtime(body: dict, principal: Principal = Depends(current_principal)):
    _require_editor(principal)
    try:
        value = runtime_patch(body)
    except AdminError as exc:
        raise HTTPException(422, detail={"code": "invalid_runtime", "message": str(exc)}) from exc
    value["updated_by_email"] = principal.email or ""
    key = f"runtime:{value['role']}"
    async with database.session() as session:
        row = await session.get(AdminOverride, key)
        if row is None:
            session.add(AdminOverride(key=key, value=value, updated_by=principal.user_id))
        else:
            row.value = value
            row.updated_by = principal.user_id
    return {"feature": runtime_feature(value["role"], value)}
