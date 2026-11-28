"""Run one agent turn against the fake DAW, the way the gateway would.

The fake client answers frames over an in-memory Redis. Questions the agent
asks are answered by the case's answer policy, so a run ends with a reply.
"""
from __future__ import annotations

import asyncio
import json
import uuid
from dataclasses import dataclass, field
from typing import Any

from fake_daw import FakeDaw, Project

SID = "sess-eval"
MAX_ANSWERS = 4


@dataclass
class Run:
    before: Project
    daw: FakeDaw
    reply: str
    asked: list[dict[str, Any]] = field(default_factory=list)
    error: str | None = None


def answer_for(question: dict[str, Any], policy: str) -> dict[str, Any]:
    """accept takes the first offered answer (confirm, approve, the recommended option); decline cancels."""
    if policy == "decline":
        return {"kind": "cancel"}
    options = [option for option in question.get("options") or [] if isinstance(option, dict) and option.get("option_id")]
    if not options:
        return {"kind": "text", "text": "Yes, go ahead."}
    return {"kind": "option", "option_id": options[0]["option_id"]}


async def run_case(daw: FakeDaw, text: str, *, selection: dict[str, Any] | None = None, policy: str = "accept",
                   meta: dict[str, Any] | None = None, turn_seconds: float = 240.0) -> Run:
    from fakeredis import aioredis as fakeredis_aio
    from langgraph.checkpoint.memory import MemorySaver

    from ...bridge import relay
    from ...bridge.daw_bridge import DawBridge
    from ...contracts import get_contracts
    from ...docs.chunk import load_corpus
    from ...docs.search import MemoryDocStore
    from ...graphs.agent.graph import resume_agent, run_agent
    from ...graphs.dispatch import JobContext

    before = daw.project.clone()
    redis = fakeredis_aio.FakeRedis()
    stop = asyncio.Event()
    asked: list[dict[str, Any]] = []

    async def client() -> None:
        pubsub = redis.pubsub()
        await pubsub.subscribe(relay.session_channel(SID))
        try:
            while not stop.is_set():
                message = await pubsub.get_message(ignore_subscribe_messages=True, timeout=0.05)
                if not message:
                    await asyncio.sleep(0.005)
                    continue
                frame = json.loads(message["data"])
                if frame.get("type") == "ask.user":
                    asked.append(frame)
                reply = daw.handle_frame(frame)
                if reply is not None:
                    if reply.get("type") == "command.result":
                        await relay.set_digest(redis, SID, reply["state_digest"])
                    await relay.publish_reply(redis, reply)
        finally:
            await pubsub.unsubscribe(relay.session_channel(SID))
            await pubsub.aclose()

    async def no_charge(_ctx: Any) -> None:
        return None

    run_id = str(uuid.uuid4())
    task = asyncio.create_task(client())
    await relay.set_run_session(redis, run_id, SID)
    bridge = DawBridge(redis, SID, run_id, get_contracts(), command_timeout=30, query_timeout=30, job_timeout=120)
    await bridge.__aenter__()
    conversation = f"eval-{run_id}"
    payload: dict[str, Any] = {"text": text, "message_id": f"m-{run_id}", "conversation_id": conversation}
    if selection is not None:
        payload["selection"] = selection
    ctx = JobContext(
        run_id=run_id, session_id=SID, user_id="eval-user", project_id=daw.project.project_id, mode="agent",
        locale="en", tier="producer", manifest=daw.manifest(), payload=payload, bridge=bridge,
        meta={
            "checkpointer": MemorySaver(), "doc_store": MemoryDocStore(load_corpus()[0]), "persist_usage": False,
            "disable_tracing": True, "preferences": {}, "charge_goal": no_charge, **(meta or {}),
        },
    )
    try:
        async with asyncio.timeout(turn_seconds):
            outcome = await run_agent(ctx)
        for _ in range(MAX_ANSWERS):
            if not outcome.waiting_user or not asked:
                break
            ctx.payload = {"answer": answer_for(asked[-1], policy), "conversation_id": conversation}
            async with asyncio.timeout(turn_seconds):
                outcome = await resume_agent(ctx)
        return Run(before, daw, outcome.text or "", asked)
    except Exception as exc:
        return Run(before, daw, "", asked, error=f"{type(exc).__name__}: {exc}"[:400])
    finally:
        stop.set()
        await bridge.__aexit__(None, None, None)
        await task
        await redis.aclose()
