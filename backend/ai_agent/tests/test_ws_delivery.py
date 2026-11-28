"""Deterministic gateway/worker faults with disposable in-memory storage."""
from __future__ import annotations

import asyncio
import json
from contextlib import asynccontextmanager
from datetime import UTC, datetime, timedelta

import pytest
from fakeredis import aioredis
from sqlalchemy import BigInteger, func, select
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine
from sqlalchemy.ext.compiler import compiles

from ai_agent.api.deps import Runtime
from ai_agent.api.ws import WsSession
from ai_agent.auth import StaticSessionStore, TokenVerifier, mint_token
from ai_agent.bridge import relay
from ai_agent.bridge.daw_bridge import BridgeError, DawBridge
from ai_agent.contracts import get_contracts
from ai_agent.quota.service import QuotaService
from ai_agent.retention import purge_expired
from ai_agent.storage import db, delivery
from ai_agent.storage.models import Base, Run, UsageEvent
from ai_agent.workers.runner import execute_job
from ai_agent.workers.worker import Worker
from fake_daw import FakeDaw


@compiles(BigInteger, "sqlite")
def _sqlite_integer(_type, _compiler, **_kw):
    return "INTEGER"


class Socket:
    def __init__(self, hello):
        self.hello = hello
        self.frames = []
        self.close_code = None

    async def receive_text(self):
        return json.dumps(self.hello)

    async def send_text(self, text):
        self.frames.append(json.loads(text))

    async def close(self, code):
        self.close_code = code


@pytest.fixture
async def runtime(monkeypatch):
    from ai_agent.config import get_settings

    monkeypatch.setattr(get_settings(), "entitlements_base_url", "")
    engine = create_async_engine("sqlite+aiosqlite://")
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
    sessions = async_sessionmaker(engine, expire_on_commit=False)

    @asynccontextmanager
    async def session():
        async with sessions.begin() as transaction:
            yield transaction

    monkeypatch.setattr(db, "session", session)
    redis = aioredis.FakeRedis()
    rt = Runtime(redis, TokenVerifier("test-key", "mixroom-native-auth", "mixroom-app", StaticSessionStore()),
                 get_contracts(), QuotaService(unlimited=False), "gateway-test")
    try:
        yield rt
    finally:
        await redis.aclose()
        await engine.dispose()


async def connect(runtime, *, project="project-a", device="installation-a", auth_session="login-a", resume=None):
    manifest = FakeDaw.demo_project().manifest()
    manifest["device_id"] = device
    hello = {"type": "hello", "v": 1, "project_id": project, "locale": "en",
             "access_token": mint_token("test-key", sub="owner", sid=auth_session),
             "capability_manifest": manifest, "replay": True}
    if resume:
        hello["resume"] = {"run_id": resume, "last_applied_command_id": None, "cursor": "0-0"}
    socket = Socket(hello)
    gateway = WsSession(socket, runtime)
    assert await gateway.handshake()
    assert socket.frames[0]["type"] == "session.ready"
    return gateway, socket


def message(message_id="message-a", text="change tempo"):
    return {"type": "user.message", "v": 1, "mode": "auto", "text": text,
            "message_id": message_id, "conversation_id": "conversation-a"}


async def test_duplicate_turn_preserves_reservation_and_blocks_other_installations(runtime):
    gateway, socket = await connect(runtime)
    await gateway._on_frame(json.dumps(message()))
    run_id = socket.frames[-1]["run_id"]
    retry, retry_socket = await connect(runtime)
    await retry._on_frame(json.dumps(message()))
    assert retry_socket.frames[-1]["run_id"] == run_id
    async with db.session() as session:
        assert await session.scalar(select(func.count()).select_from(Run)) == 1
        assert await session.scalar(select(func.count()).select_from(UsageEvent)) == 1
    assert await runtime.redis.xlen("jobs:agent") == 1

    for kwargs in ({"project": "project-b"}, {"device": "installation-b"}, {"auth_session": "login-b"}):
        _, other = await connect(runtime, resume=run_id, **kwargs)
        assert other.frames[0]["resumed_run"] is None

    await retry._on_frame(json.dumps(message(text="different text")))
    assert retry_socket.frames[-1]["error"]["code"] == "invalid_args"


async def test_gateway_restart_replays_command_and_recovers_lost_receipt(runtime, monkeypatch):
    first, first_socket = await connect(runtime)
    await first._on_frame(json.dumps(message()))
    run_id = first_socket.frames[-1]["run_id"]
    daw = FakeDaw.demo_project()
    bridge = DawBridge(runtime.redis, first.session_id, run_id, runtime.contracts, command_timeout=2)
    published = asyncio.Event()
    publish = relay.publish_to_client

    async def notify(*args, **kwargs):
        result = await publish(*args, **kwargs)
        published.set()
        return result

    monkeypatch.setattr(relay, "publish_to_client", notify)
    operation = asyncio.create_task(bridge.command(
        "project.set_tempo", {"bpm": 111, "time_stretch_audio": False, "preserve_pitch": True},
        expected_state_digest=daw.project.state_digest(),
    ))
    try:
        await asyncio.wait_for(published.wait(), 1)
        second, second_socket = await connect(runtime, resume=run_id)
        await second._flush_events()
        frame = second_socket.frames[-1]
        assert frame["type"] == "command.exec_batch"
        assert frame["project_id"] == "project-a" and frame["cursor"]
        result = daw.handle_frame(frame)
        assert result and result["ok"]
        result.update(run_id=run_id, project_id="project-a")
        await first._on_frame(json.dumps(result))
        assert not await relay.operation_result(runtime.redis, run_id, frame["batch_id"])
        third, third_socket = await connect(runtime, resume=run_id)
        await third._flush_events()
        replay = third_socket.frames[-1]
        assert replay["batch_id"] == frame["batch_id"]
        duplicate = daw.handle_frame(replay)
        assert duplicate and duplicate["duplicate"]
        await third._on_frame(json.dumps(result))
        await third._on_frame(json.dumps(result))
        assert (await operation).ok
        assert daw.project.tempo_bpm == 111 and len(daw.undo_stack) == 1
    finally:
        if not operation.done():
            operation.cancel()
        await asyncio.gather(operation, return_exceptions=True)


async def test_unknown_ack_does_not_get_replayed_after_timeout(runtime):
    gateway, socket = await connect(runtime)
    await gateway._on_frame(json.dumps(message()))
    run_id = socket.frames[-1]["run_id"]
    bridge = DawBridge(runtime.redis, gateway.session_id, run_id, runtime.contracts, command_timeout=0.03)
    with pytest.raises(BridgeError, match="may have applied") as raised:
        await bridge.command("transport.restart", {})
    assert raised.value.code == "unknown_outcome" and not raised.value.retryable
    pending, = await relay.pending_outbox(runtime.redis, run_id)
    assert not await relay.deliverable(runtime.redis, run_id, pending)
    assert (await relay.read_events(runtime.redis, run_id, "0-0"))[0][1] == pending


async def test_choice_queues_once_and_only_for_known_question(runtime):
    gateway, socket = await connect(runtime)
    await gateway._on_frame(json.dumps(message()))
    run_id = socket.frames[-1]["run_id"]
    bridge = DawBridge(runtime.redis, gateway.session_id, run_id, runtime.contracts)
    await bridge.ask("approval", "confirm_destructive", "Delete row?", [{"option_id": "confirm", "label": "Delete"}])
    choice = {"type": "user.choice", "v": 1, "run_id": run_id, "project_id": "project-a", "question_id": "wrong",
              "answer": {"kind": "option", "option_id": "confirm"}}
    await gateway._on_frame(json.dumps(choice))
    assert await runtime.redis.xlen("jobs:agent") == 1
    choice["question_id"] = "approval"
    await gateway._on_frame(json.dumps(choice))
    await gateway._on_frame(json.dumps(choice))
    assert await runtime.redis.xlen("jobs:agent") == 2
    assert (await relay.operation_result(runtime.redis, run_id, "approval"))["answer"] == choice["answer"]


async def test_postgres_approval_replays_and_recovers_its_lost_job(runtime):
    gateway, socket = await connect(runtime)
    await gateway._on_frame(json.dumps(message()))
    run_id = socket.frames[-1]["run_id"]
    async with db.session() as session:
        run = await session.get(Run, run_id)
        run.status = "running"
    approval = {"type": "ask.user", "v": 1, "run_id": run_id, "question_id": "current", "kind": "confirm_destructive",
                "prompt": "Delete row?", "options": [{"option_id": "confirm", "label": "Delete"}], "allow_free_text": False}
    assert await delivery.issue(run_id, approval, 60, "first-worker")
    async with db.session() as session:
        run = await session.get(Run, run_id)
        run.status = "waiting_user"
    # No Redis question, event, or worker lease survives. The current question
    # is rebuilt from its durable request and may still receive one decision.
    resumed, replay_socket = await connect(runtime, resume=run_id)
    await resumed._flush_events()
    assert any(frame.get("question_id") == "current" for frame in replay_socket.frames)
    choice = {"type": "user.choice", "v": 1, "run_id": run_id, "project_id": "project-a", "question_id": "current",
              "answer": {"kind": "option", "option_id": "confirm"}}
    await gateway._on_frame(json.dumps(choice))
    assert await delivery.receipt(run_id, "current") is None
    await resumed._on_frame(json.dumps({**choice, "answer": {"kind": "option", "option_id": "previous-choice"}}))
    assert await delivery.receipt(run_id, "current") is None
    await resumed._on_frame(json.dumps(choice))
    await resumed._on_frame(json.dumps({**choice, "answer": {"kind": "cancel"}}))
    assert await delivery.receipt(run_id, "current") == choice
    assert await runtime.redis.xlen("jobs:agent") == 2

    await runtime.redis.delete("jobs:agent", relay.event_key(run_id), relay.outbox_key(run_id))
    worker = Worker()
    await worker.redis.aclose()
    worker.redis = runtime.redis
    await worker._recover_approvals()
    await worker._recover_approvals()
    queued, = await runtime.redis.xrange("jobs:agent")
    job = relay.decode_job(queued[1])
    assert job["kind"] == "resume" and job["payload"] == {"question_id": "current", "answer": choice["answer"]}


async def test_durable_receipt_checks_command_identity_and_keeps_first_result(runtime):
    gateway, socket = await connect(runtime)
    await gateway._on_frame(json.dumps(message()))
    run_id = socket.frames[-1]["run_id"]
    async with db.session() as session:
        run = await session.get(Run, run_id)
        run.status = "running"
    operation = {"type": "command.exec_batch", "run_id": run_id, "batch_id": "edit", "commands": [{"command_id": "tempo"}]}
    assert await delivery.issue(run_id, operation, 60, "first-worker")
    assert not await delivery.issue(run_id, {**operation, "commands": []}, 60, "second-worker")
    reply = {"type": "command.result", "v": 1, "run_id": run_id, "project_id": "project-a", "batch_id": "edit", "ok": True,
             "state_digest": "verified", "receipts": [{"command_id": "tempo", "ok": True}]}
    await gateway._on_frame(json.dumps({**reply, "receipts": [{"command_id": "other", "ok": True}]}))
    assert await delivery.receipt(run_id, "edit") is None
    # Redis never received this operation. The verified result still reaches Postgres.
    await gateway._on_frame(json.dumps(reply))
    await gateway._on_frame(json.dumps({**reply, "state_digest": "conflict"}))
    assert await delivery.receipt(run_id, "edit") == reply


async def test_fenced_and_expired_batches_are_not_delivered_or_accepted(runtime):
    gateway, socket = await connect(runtime)
    await gateway._on_frame(json.dumps(message()))
    run_id = socket.frames[-1]["run_id"]
    async with db.session() as session:
        run = await session.get(Run, run_id)
        run.status, run.worker_lease = "running", "original-worker"
    command = {"type": "command.exec_batch", "run_id": run_id, "batch_id": "expired", "commands": [{"command_id": "tempo"}]}
    assert await delivery.issue(run_id, command, -1, "original-worker")
    assert await delivery.issue(run_id, {**command, "batch_id": "stale"}, 30, "original-worker")
    frame_count = len(socket.frames)
    for batch_id in ("expired", "stale"):
        if batch_id == "stale":
            async with db.session() as session:
                run = await session.get(Run, run_id)
                run.worker_lease = "replacement-worker"
        await relay.publish_to_client(runtime.redis, gateway.session_id, {**command, "batch_id": batch_id},
                                      run_id=run_id, track=True, delivery_seconds=30)
        await gateway._send_event(run_id, {**command, "batch_id": batch_id})
        reply = {"type": "command.result", "v": 1, "run_id": run_id, "project_id": "project-a",
                 "batch_id": batch_id, "ok": True, "state_digest": "late",
                 "receipts": [{"command_id": "tempo", "ok": True}]}
        await gateway._on_frame(json.dumps(reply))
        assert await delivery.receipt(run_id, batch_id) is None
    assert len(socket.frames) == frame_count


async def test_retention_preserves_active_run_journals(runtime):
    gateway, socket = await connect(runtime)
    await gateway._on_frame(json.dumps(message()))
    active_id = socket.frames[-1]["run_id"]
    now = datetime.now(UTC)
    old = now - timedelta(days=100)
    async with db.session() as session:
        active = await session.get(Run, active_id)
        active.status, active.created_at = "waiting_user", old
        session.add(Run(run_id="old-terminal", user_id=active.user_id, project_id=active.project_id,
                        mode="agent", status="done", user_text="old", created_at=old, finished_at=old))
    assert await purge_expired(now=now, max_age=timedelta(days=90)) == 1
    async with db.session() as session:
        assert await session.get(Run, active_id) is not None
        assert await session.get(Run, "old-terminal") is None


async def test_lost_worker_fails_closed_and_terminal_reply_can_be_resumed(runtime):
    gateway, socket = await connect(runtime)
    await gateway._on_frame(json.dumps(message()))
    run_id = socket.frames[-1]["run_id"]
    async with db.session() as session:
        run = await session.get(Run, run_id)
        run.status = "running"
    queued = await runtime.redis.xrange("jobs:agent")
    await execute_job(runtime.redis, relay.decode_job(queued[0][1]), quota=runtime.quota, contracts=runtime.contracts)
    # Simulate the Redis event cache being unavailable after SQL commits.
    await runtime.redis.delete(relay.event_key(run_id))
    resumed, resumed_socket = await connect(runtime, resume=run_id)
    await resumed._flush_events()
    assert resumed_socket.frames[-1]["error"]["code"] == "unknown_outcome"
    assert all(frame["type"] != "command.exec_batch" for frame in resumed_socket.frames)


async def test_queue_overload_and_second_writer_do_not_create_another_turn(runtime, monkeypatch):
    gateway, socket = await connect(runtime)
    await gateway._on_frame(json.dumps(message()))
    # Losing a Redis conversation lock cannot authorize a second writer while
    # the original run is still queued or running in Postgres.
    await runtime.redis.delete(relay.turn_key("owner", relay.conversation_scope("project-a", "conversation-a")))
    second, other = await connect(runtime)
    await second._on_frame(json.dumps(message(message_id="different-message")))
    assert other.frames[-1]["error"]["code"] == "busy"

    monkeypatch.setattr(relay, "MAX_QUEUED_JOBS", 1)
    different = {**message(message_id="another-chat"), "conversation_id": "conversation-b"}
    await second._on_frame(json.dumps(different))
    assert other.frames[-1]["error"]["code"] == "busy"
    assert await runtime.redis.xlen("jobs:agent") == 1
    async with db.session() as session:
        assert await session.scalar(select(func.count()).select_from(Run)) == 1


async def test_replaced_approval_produces_a_recoverable_terminal_event(runtime):
    first, first_socket = await connect(runtime)
    await first._on_frame(json.dumps(message()))
    old_run = first_socket.frames[-1]["run_id"]
    async with db.session() as session:
        run = await session.get(Run, old_run)
        run.status = "waiting_user"
    second, second_socket = await connect(runtime)
    await second._on_frame(json.dumps(message("message-b", "Change the plan.")))
    assert second_socket.frames[-1]["state"] == "queued"
    assert second_socket.frames[-1]["run_id"] != old_run
    await first._flush_events()
    assert first_socket.frames[-1]["state"] == "cancelled"
    await runtime.redis.delete(relay.event_key(old_run))
    reconnected, replay_socket = await connect(runtime, resume=old_run)
    await reconnected._flush_events()
    assert replay_socket.frames[-1]["state"] == "cancelled"
    assert replay_socket.frames[-1]["run_id"] == old_run


async def test_rejected_replacement_leaves_the_original_approval_current(runtime, monkeypatch):
    gateway, socket = await connect(runtime)
    await gateway._on_frame(json.dumps(message()))
    old_run = socket.frames[-1]["run_id"]
    async with db.session() as session:
        (await session.get(Run, old_run)).status = "waiting_user"

    async def fail_reservation(*_args):
        raise RuntimeError("fixture reservation failure")

    monkeypatch.setattr(runtime.quota, "reserve", fail_reservation)
    with pytest.raises(RuntimeError, match="fixture reservation failure"):
        await gateway._on_frame(json.dumps(message("message-b")))
    async with db.session() as session:
        finish = await session.get(Run, old_run)
        assert finish.status == "waiting_user" and finish.terminal_frame is None
        assert await session.scalar(select(func.count()).select_from(UsageEvent)) == 1
    assert not await relay.is_cancelled(runtime.redis, old_run)
    key = relay.turn_key("owner", relay.conversation_scope("project-a", "conversation-a"))
    assert (await runtime.redis.get(key)).decode() == old_run


async def test_missing_queue_delivery_does_not_leave_a_running_conversation_stuck(runtime):
    gateway, socket = await connect(runtime)
    await gateway._on_frame(json.dumps(message()))
    interrupted = socket.frames[-1]["run_id"]
    async with db.session() as session:
        run = await session.get(Run, interrupted)
        run.status = "running"
        run.last_heartbeat_at = datetime.now(UTC) - timedelta(minutes=2)
    await runtime.redis.delete("jobs:agent", relay.run_session_key(interrupted),
                               relay.turn_key("owner", relay.conversation_scope("project-a", "conversation-a")))
    worker = Worker()
    await worker.redis.aclose()
    worker.redis = runtime.redis
    await runtime.redis.set(relay.lease_key(interrupted), "still-alive")
    await worker._recover_interrupted()
    async with db.session() as session:
        assert (await session.get(Run, interrupted)).status == "running"
    await runtime.redis.delete(relay.lease_key(interrupted))
    await worker._recover_interrupted()
    async with db.session() as session:
        run = await session.get(Run, interrupted)
        assert run.status == "failed"
        assert run.terminal_frame["error"]["code"] == "unknown_outcome"
    await gateway._on_frame(json.dumps(message("message-b")))
    assert socket.frames[-1]["state"] == "queued"


async def test_cancelled_run_rejects_new_mutations_and_ignores_late_completion(runtime):
    from ai_agent.graphs.dispatch import JobOutcome
    from ai_agent.workers.runner import _complete

    gateway, socket = await connect(runtime)
    await gateway._on_frame(json.dumps(message()))
    run_id = socket.frames[-1]["run_id"]
    bridge = DawBridge(runtime.redis, gateway.session_id, run_id, runtime.contracts)
    async with db.session() as session:
        run = await session.get(Run, run_id)
        run.status = "running"
    await gateway._cancel(run_id)
    await _complete(runtime.quota, run_id, "owner", "agent", bridge, JobOutcome(text="Done"), {}, 10, 0)
    with pytest.raises(BridgeError):
        await bridge.command("transport.restart", {})
    await gateway._cancel(run_id)
    async with db.session() as session:
        run = await session.get(Run, run_id)
        assert run.status == "cancelled" and run.terminal_frame["state"] == "cancelled"
        assert await session.scalar(select(func.count()).select_from(UsageEvent)) == 2


async def test_lease_expiry_fences_issued_but_undelivered_batch(runtime):
    gateway, socket = await connect(runtime)
    await gateway._on_frame(json.dumps(message()))
    run_id = socket.frames[-1]["run_id"]
    await runtime.redis.set(relay.lease_key(run_id), "lease")
    frame = {"type": "command.exec_batch", "run_id": run_id, "batch_id": "batch"}
    assert await relay.publish_to_client(runtime.redis, gateway.session_id, frame, run_id=run_id, lease="lease")
    assert await relay.deliverable(runtime.redis, run_id, frame)
    await runtime.redis.delete(relay.lease_key(run_id))
    assert not await relay.deliverable(runtime.redis, run_id, frame)
