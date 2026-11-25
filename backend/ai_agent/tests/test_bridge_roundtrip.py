"""Worker-side DawBridge <-> fake client over (fake) Redis pub/sub.

Simulates what the gateway does: forward `session:{sid}` frames to the client,
and publish the client's replies on `reply:{sid}`. Requires fakeredis (dev extra).
"""
from __future__ import annotations

import asyncio
import json

import pytest

fakeredis = pytest.importorskip("fakeredis")
from fakeredis import aioredis as fakeredis_aio  # noqa: E402

from ai_agent.bridge import relay  # noqa: E402
from ai_agent.bridge.daw_bridge import BridgeError, Command, DawBridge  # noqa: E402
from ai_agent.contracts import get_contracts  # noqa: E402
from fake_daw import FakeDaw  # noqa: E402

SID, RID = "sess-1", "run-1"


async def gateway_sim(redis, daw: FakeDaw, stop: asyncio.Event) -> None:
    pubsub = redis.pubsub()
    await pubsub.subscribe(relay.session_channel(SID))
    try:
        while not stop.is_set():
            msg = await pubsub.get_message(ignore_subscribe_messages=True, timeout=0.05)
            if not msg:
                await asyncio.sleep(0.005)
                continue
            frame = json.loads(msg["data"])
            reply = daw.handle_frame(frame)
            if reply is not None:
                if reply.get("type") == "command.result":
                    await relay.set_digest(redis, SID, reply["state_digest"])
                assert await relay.publish_reply(redis, reply), "reply must be routable to its run"
    finally:
        await pubsub.unsubscribe(relay.session_channel(SID))
        await pubsub.aclose()


@pytest.fixture
async def env():
    redis = fakeredis_aio.FakeRedis()
    daw = FakeDaw.demo_project()
    stop = asyncio.Event()
    task = asyncio.create_task(gateway_sim(redis, daw, stop))
    steps: list[tuple] = []

    async def on_step(kind, payload, result, ok, duration_ms):
        steps.append((kind, ok))

    await relay.set_run_session(redis, RID, SID)  # what the gateway does on user.message / resume
    bridge = DawBridge(redis, SID, RID, get_contracts(), command_timeout=2, query_timeout=2, job_timeout=2, on_step=on_step)
    async with bridge:
        yield redis, daw, bridge, steps
    stop.set()
    await task
    await redis.aclose()


async def test_query_and_batch_roundtrip(env):
    redis, daw, bridge, steps = env
    snap = await bridge.snapshot("essential")
    assert snap["project"]["tempo_bpm"] == 90
    res = await bridge.batch([Command("project.set_tempo", {"bpm": 100, "time_stretch_audio": False, "preserve_pitch": True}),
                              Command("row.create", {"name": "Pad", "lane": {"kind": "midi", "instrument_id": "mixroom.warm_pad"}, "position": {"kind": "end"}})],
                             label="AI: tempo + pad")
    assert res.ok and daw.project.tempo_bpm == 100
    assert "row" in list(res.outputs().values())[1]
    assert bridge.last_state_digest == daw.project.state_digest()
    assert await relay.get_digest(redis, SID) == daw.project.state_digest()
    assert await relay.pending_outbox(redis, RID) == []  # acknowledged
    assert [k for k, _ in steps] == ["query", "batch"]


async def test_batch_failure_reports_and_rolls_back(env):
    _, daw, bridge, _ = env
    before = daw.project.state_digest()
    res = await bridge.batch([Command("row.set_gain_db", {"row_id": 0, "gain_db": -6}), Command("row.delete", {"row_id": 999})])
    assert not res.ok and res.rolled_back and res.failed_command_id == res.receipts[-1]["command_id"]
    assert daw.project.state_digest() == before
    assert "failed at" in res.summary()


async def test_invalid_args_never_reach_client(env):
    _, daw, bridge, steps = env
    with pytest.raises(BridgeError) as ei:
        await bridge.command("project.set_tempo", {"bpm": "fast"})
    assert ei.value.code == "invalid_args" and steps == []


async def test_destructive_requires_confirmation_flag(env):
    _, daw, bridge, _ = env
    daw.auto_confirm = False
    res = await bridge.command("clip.delete", {"clip_id": "clip_vox_1"})
    assert res.user_declined and not res.ok and "clip_vox_1" in daw.project.clips


async def test_cancel_blocks_new_batches(env):
    redis, _, bridge, _ = env
    await relay.set_cancel(redis, RID)
    with pytest.raises(BridgeError):
        await bridge.command("transport.restart", {})


async def test_timeout_when_client_silent(env):
    redis, daw, bridge, _ = env
    await relay.set_run_session(redis, RID, "nobody")  # client reconnected elsewhere; no gateway listens there
    bridge.query_timeout = 0.2
    with pytest.raises(BridgeError) as ei:
        await bridge.query("analysis.key_tempo", {"clip_id": None})
    assert ei.value.retryable


async def test_reconnect_follows_run_session(env):
    """After the client reconnects with a new session id, frames for the run go to the new session."""
    redis, daw, bridge, _ = env
    new_sid = "sess-2"
    stop = asyncio.Event()

    async def gateway2():
        pubsub = redis.pubsub()
        await pubsub.subscribe(relay.session_channel(new_sid))
        try:
            while not stop.is_set():
                msg = await pubsub.get_message(ignore_subscribe_messages=True, timeout=0.05)
                if msg:
                    reply = daw.handle_frame(json.loads(msg["data"]))
                    if reply:
                        await relay.publish_reply(redis, reply)
                await asyncio.sleep(0.005)
        finally:
            await pubsub.aclose()

    task = asyncio.create_task(gateway2())
    await asyncio.sleep(0.05)
    await relay.set_run_session(redis, RID, new_sid)
    snap = await bridge.snapshot("essential")
    assert snap["project"]["tempo_bpm"] == 90
    stop.set()
    await task


async def test_outbox_tracks_unacknowledged_questions(env):
    redis, _, bridge, _ = env
    await bridge.ask("q1", "clarify", "Which tempo?", [{"option_id": "a", "label": "90"}])
    pending = await relay.pending_outbox(redis, RID)
    assert pending and pending[0]["question_id"] == "q1"
    await relay.acknowledge(redis, RID, "question_id", "q1")
    assert await relay.pending_outbox(redis, RID) == []


async def test_job_queue_roundtrip(env):
    redis, _, _, _ = env
    await relay.ensure_group(redis, "jobs:agent")
    await relay.enqueue_job(redis, "jobs:agent", {"kind": "user_message", "run_id": RID, "session_id": SID, "payload": {"text": "hi", "mode": "auto"}})
    batches = await redis.xreadgroup("workers", "c1", {"jobs:agent": ">"}, count=1)
    _, messages = batches[0]
    job = relay.decode_job(messages[0][1])
    assert job["payload"]["text"] == "hi" and job["run_id"] == RID
