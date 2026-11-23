"""REST endpoints (PLAN.md §3.1). All under /v1/ai and bearer-authenticated."""
from __future__ import annotations

from datetime import datetime, timezone

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from sqlalchemy import select

from ..auth import Principal
from ..bridge import relay
from ..storage import db as database
from ..storage.models import Feedback, Run, RunStep
from .deps import Runtime, current_principal, runtime

router = APIRouter(prefix="/v1/ai", tags=["ai"])


@router.get("/me/quota")
async def my_quota(principal: Principal = Depends(current_principal), rt: Runtime = Depends(runtime)):
    async with database.session() as s:
        return (await rt.quota.status(s, principal.user_id)).to_json()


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
            run.finished_at = datetime.now(timezone.utc)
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
