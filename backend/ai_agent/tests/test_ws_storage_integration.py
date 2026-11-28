"""Run the real WebSocket gateway and worker with a scripted model and disposable storage."""
from __future__ import annotations

import asyncio
import json
import os
import socket
import uuid
from pathlib import Path
from urllib.parse import urlsplit

import pytest
import uvicorn
from langchain_core.messages import AIMessage
from langgraph.checkpoint.memory import MemorySaver
from sqlalchemy import select
from starlette.websockets import WebSocketDisconnect
from websockets.asyncio.client import connect

from ai_agent.api.app import create_app
from ai_agent.api.ws import WsSession
from ai_agent.auth import mint_token
from ai_agent.bridge import relay
from ai_agent.config import get_settings
from ai_agent.docs.search import MemoryDocStore
from ai_agent.graphs import dispatch
from ai_agent.graphs.agent.graph import run_agent
from ai_agent.storage import db
from ai_agent.storage.models import Run
from ai_agent.workers import runner
from ai_agent.workers.worker import Worker
from fake_daw import FakeDaw

pytestmark = pytest.mark.skipif(
    os.environ.get("AI_AGENT_WS_STORAGE_TESTS") != "1",
    reason="requires a disposable migrated PostgreSQL database and local Redis",
)

_TEMPO = 115
_REPO_ROOT = Path(__file__).resolve().parents[3]


class ScriptedTempo:
    async def ainvoke(self, messages):
        tools = [message.name for message in messages if message.type == "tool"]
        if any(message.type == "human" and message.content == "Use 117 BPM instead." for message in messages):
            if any(getattr(message, "tool_call_id", None) == "adjusted" for message in messages):
                return AIMessage(content="Verified adjusted tempo.")
            return AIMessage(content="", tool_calls=[{
                "name": "project_set_tempo",
                "args": {"bpm": 117, "time_stretch_audio": False, "preserve_pitch": True},
                "id": "adjusted",
            }])
        if "project_set_tempo" in tools:
            return AIMessage(content="Verified tempo.")
        if "plan_update" not in tools:
            return AIMessage(content="", tool_calls=[{
                "name": "plan_update", "args": {"expected_revision": 0, "objective": "Verify the tempo edit",
                "acceptance_criteria": ["The project reports the requested tempo."], "steps": [
                    {"id": "tempo", "description": "Set the tempo and verify the DAW receipt.", "status": "in_progress"},
                ]}, "id": "plan",
            }])
        return AIMessage(content="", tool_calls=[{
            "name": "project_set_tempo",
            "args": {"bpm": _TEMPO, "time_stretch_audio": False, "preserve_pitch": True},
            "id": "tempo",
        }])


class ScriptedNative(ScriptedTempo):
    def __init__(self, manifest):
        self.instruments = manifest.get("instruments") or []

    async def ainvoke(self, messages):
        for index, message in reversed(list(enumerate(messages))):
            if message.type == "human":
                if message.content == "What does tempo mean?":
                    return AIMessage(content="Tempo is the speed of the beat.")
                tools = {item.name: item for item in messages[index:] if item.type == "tool"}
                if "midi_create_clip" in tools:
                    result = json.loads(tools["midi_create_clip"].content)
                    return AIMessage(content="Verified tempo and MIDI." if result["ok"] else f"MIDI was not created: {result}")
                if "project_set_tempo" in tools:
                    instrument = next((
                        item["instrument_id"] for item in self.instruments
                        if all(any(
                            span["low"] <= pitch <= span["high"]
                            for span in item.get("playable_pitch_ranges") or [{"low": 0, "high": 127}]
                        ) for pitch in (60, 64))
                    ), None)
                    if instrument is None:
                        return AIMessage(content="No instrument on this device can play the fixture notes.")
                    return AIMessage(content="", tool_calls=[{
                        "name": "midi_create_clip", "id": "native-clip", "args": {
                            "destination": {"new_row": {"name": "Fixture Keys", "instrument_id": instrument}},
                            "start_beat": 0, "length_beats": 4, "notes": [
                                {"pitch": 60, "start_beat": 0, "length_beats": 1, "velocity": 0.75},
                                {"pitch": 64, "start_beat": 2, "length_beats": 1, "velocity": 0.7},
                            ],
                        },
                    }])
                return await super().ainvoke(messages[index:])
        raise AssertionError("The native fixture expected a user request.")


async def _scripted_agent(ctx):
    ctx.meta.update(chat_model=ScriptedTempo(), checkpointer=MemorySaver(), doc_store=MemoryDocStore([]),
                    disable_tracing=True, preferences={}, persist_usage=False, summarizer=None)
    return await run_agent(ctx)


class TestGateway(uvicorn.Server):
    __test__ = False

    def __init__(self):
        super().__init__(uvicorn.Config(create_app(), log_level="warning", lifespan="on"))
        self.listening = asyncio.Event()

    async def startup(self, sockets=None):
        await super().startup(sockets=sockets)
        self.listening.set()


async def _receive(client):
    return json.loads(await client.recv())


async def _send(client, frame):
    await client.send(json.dumps(frame))


async def _daw_reply(client, daw, frame, run_id, *, replay):
    reply = daw.handle_frame(frame)
    if reply is not None:
        if replay:
            reply.update(run_id=run_id, project_id=daw.project.project_id)
        await _send(client, reply)


@pytest.mark.parametrize(("replay", "queue_loss", "steer"), [
    pytest.param(True, None, False, id="cursor"),
    pytest.param(False, None, False, id="legacy"),
    pytest.param(True, "entry", False, id="lost-queue-entry"),
    pytest.param(True, "stream", False, id="lost-queue-stream"),
    pytest.param(True, None, True, id="steering-during-edit"),
])
async def test_redis_postgres_socket_recovers_a_lost_verified_receipt(monkeypatch, replay, queue_loss, steer):
    settings = get_settings()
    hosts = {"localhost", "127.0.0.1", "::1"}
    postgres = urlsplit(settings.database_url)
    assert postgres.hostname in hosts and postgres.path.endswith("_test"), "use a disposable loopback *_test database"
    assert urlsplit(settings.redis_url).hostname in hosts, "use disposable loopback Redis"
    monkeypatch.setattr(settings, "env", "local")
    monkeypatch.setattr(settings, "session_store", "static")
    monkeypatch.setattr(settings, "entitlements_base_url", "")
    monkeypatch.setattr(settings, "command_timeout_seconds", 12)
    stream = f"jobs:ws-test:{uuid.uuid4()}"
    monkeypatch.setattr(settings, "job_streams", {"agent": stream})
    monkeypatch.setattr(runner, "register_agent", lambda: None)
    monkeypatch.setitem(dispatch._HANDLERS, "agent", _scripted_agent)
    enqueued = asyncio.Event()
    enqueue = relay.enqueue_turn

    async def observe_enqueue(*args, **kwargs):
        await enqueue(*args, **kwargs)
        enqueued.set()

    monkeypatch.setattr(relay, "enqueue_turn", observe_enqueue)

    listener = socket.socket()
    listener.bind(("127.0.0.1", 0))
    listener.listen()
    url = f"ws://127.0.0.1:{listener.getsockname()[1]}/v1/ai/ws"
    gateway = TestGateway()
    gateway_task = asyncio.create_task(gateway.serve(sockets=[listener]))
    worker = Worker()
    try:
        async with asyncio.timeout(25):
            await gateway.listening.wait()
            assert gateway.started
            daw = FakeDaw.demo_project()
            token = mint_token(settings.app_auth_secret, sub=f"ws-test-{uuid.uuid4()}", sid="ws-fixture",
                               issuer=settings.app_auth_issuer, audience=settings.app_auth_audience)
            hello = {
                "type": "hello", "v": 1, "access_token": token, "project_id": daw.project.project_id, "locale": "en",
                "capability_manifest": {**daw.manifest(), "device_id": str(uuid.uuid4())},
                **({"replay": True} if replay else {}),
            }
            message_id = str(uuid.uuid4())
            async with connect(url) as client:
                await _send(client, hello)
                assert (await _receive(client))["replay"] is replay
                await _send(client, {"type": "user.message", "v": 1, "message_id": message_id, "mode": "auto",
                                     "text": f"Set the tempo to {_TEMPO} BPM."})
                queued = await _receive(client)
                assert queued["request_id"] == message_id
                run_id = queued["run_id"]
                await relay.ensure_group(worker.redis, stream)
                if queue_loss:
                    marker = f"queued:{run_id}"
                    await asyncio.wait_for(enqueued.wait(), timeout=3)
                    entry_id = await worker.redis.get(marker)
                    assert entry_id
                    if queue_loss == "entry":
                        assert await worker.redis.xdel(stream, entry_id) == 1
                        await asyncio.gather(worker._recover_queued(), worker._recover_queued())
                    else:
                        assert await worker.redis.delete(stream) == 1
                        await worker._poll_once()  # NOGROUP recreates the consumer group.
                    replacement = await worker.redis.get(marker)
                    assert replacement and replacement != entry_id
                    assert await worker.redis.xlen(stream) == 1
                await worker._poll_once()
                jobs = list(worker._inflight)
                assert len(jobs) == 1
                while (frame := await _receive(client))["type"] != "command.exec_batch":
                    assert frame["type"] not in {"error", "assistant.done"}, frame
                    await _daw_reply(client, daw, frame, run_id, replay=replay)
                receipt = daw.handle_frame(frame)
                assert receipt and receipt["ok"]
                batch_id = frame["batch_id"]
                cursor = frame.get("cursor", "0-0")
                if steer:
                    steering = {"type": "user.steer", "v": 1, "run_id": run_id, "project_id": daw.project.project_id,
                                "steering_id": "update-tempo", "text": "Use 117 BPM instead."}
                    await _send(client, {**steering, "project_id": "another-project"})
                    assert (await _receive(client))["accepted"] is False
                    for _ in range(2):
                        await _send(client, steering)
                        assert (await _receive(client))["accepted"] is True
                    assert await relay.operation_result(worker.redis, run_id, batch_id) is None
                    assert len(daw.undo_stack) == 1
                # The DAW changed, but the socket closed before sending the receipt.
            assert await relay.operation_result(worker.redis, run_id, batch_id) is None

            resume = {**hello, "resume": {"run_id": run_id, "last_applied_command_id": None, "cursor": cursor}}
            async with connect(url) as client:
                await _send(client, resume)
                resumed = (await _receive(client))["resumed_run"]
                assert resumed["run_id"] == run_id
                assert resumed["task_plan"]["revision"] == 1
                replayed = await _receive(client)
                assert replayed["type"] == "command.exec_batch" and replayed["batch_id"] == batch_id
                cached = daw.handle_frame(replayed)
                assert cached and cached["duplicate"]
                if replay:
                    cached.update(run_id=run_id, project_id=daw.project.project_id)
                await _send(client, cached)
                while (frame := await _receive(client))["type"] != "assistant.done":
                    assert frame["type"] != "error", frame
                    await _daw_reply(client, daw, frame, run_id, replay=replay)
                expected_text = "Verified adjusted tempo." if steer else "Verified tempo."
                expected_edits = 2 if steer else 1
                assert frame["text"] == expected_text and len(frame["receipts"]) == expected_edits
                await jobs[0]
            assert daw.project.tempo_bpm == (117 if steer else _TEMPO) and len(daw.undo_stack) == expected_edits
            async with db.session() as session:
                run = await session.get(Run, run_id)
                assert run is not None and run.status == "done" and run.terminal_frame is not None

            await worker.redis.delete(relay.event_key(run_id))
            async with connect(url) as client:
                await _send(client, resume)
                assert (await _receive(client))["resumed_run"]["state"] == "done"
                final = await _receive(client)
                assert final["type"] == "assistant.done" and final["text"] == expected_text
    finally:
        jobs = list(worker._inflight)
        for task in jobs:
            task.cancel()
        await asyncio.gather(*jobs, return_exceptions=True)
        await worker.redis.delete(stream)
        await worker.redis.aclose()
        gateway.should_exit = True
        await gateway_task
        listener.close()


@pytest.mark.skipif(os.environ.get("AI_AGENT_NATIVE_E2E") != "1", reason="requires a native Flutter build target")
async def test_real_native_editor_gateway_worker_and_storage(monkeypatch, tmp_path):
    settings = get_settings()
    hosts = {"localhost", "127.0.0.1", "::1"}
    postgres = urlsplit(settings.database_url)
    assert postgres.hostname in hosts and postgres.path.endswith("_test")
    assert urlsplit(settings.redis_url).hostname in hosts
    stream = f"jobs:native-test:{uuid.uuid4()}"
    for field, value in {
        "env": "local", "session_store": "static", "entitlements_base_url": "", "job_streams": {"agent": stream},
    }.items():
        monkeypatch.setattr(settings, field, value)
    saver = MemorySaver()

    async def scripted(ctx):
        ctx.meta.update(chat_model=ScriptedNative(ctx.manifest), checkpointer=saver, doc_store=MemoryDocStore([]),
                        disable_tracing=True, preferences={}, persist_usage=False, summarizer=None)
        return await run_agent(ctx)

    monkeypatch.setattr(runner, "register_agent", lambda: None)
    monkeypatch.setitem(dispatch._HANDLERS, "agent", scripted)
    command_receipts = []
    original = WsSession._on_frame

    async def drop_first_receipt(session, raw):
        frame = json.loads(raw)
        if frame.get("type") == "command.result":
            command_receipts.append(frame)
            if len(command_receipts) == 1:
                await session.ws.close(code=1012)
                raise WebSocketDisconnect(code=1012)
        await original(session, raw)

    monkeypatch.setattr(WsSession, "_on_frame", drop_first_receipt)
    listener = socket.socket()
    listener.bind(("127.0.0.1", int(os.environ.get("AI_AGENT_NATIVE_PORT", "0"))))
    listener.listen()
    endpoint = f"ws://127.0.0.1:{listener.getsockname()[1]}/v1/ai/ws"
    gateway = TestGateway()
    gateway_task = asyncio.create_task(gateway.serve(sockets=[listener]))
    worker = Worker()

    async def poll_worker():
        await relay.ensure_group(worker.redis, stream)
        while True:
            await worker._poll_once()

    poll = asyncio.create_task(poll_worker())
    app = None
    device = os.environ.get("AI_AGENT_NATIVE_DEVICE", "macos")
    capture = Path(os.environ.get("AI_AGENT_NATIVE_LOG", str(tmp_path / "flutter.log")))
    try:
        await asyncio.wait_for(gateway.listening.wait(), timeout=10)
        assert gateway.started
        with await asyncio.to_thread(capture.open, "wb") as output:
            app = await asyncio.create_subprocess_exec(
                "flutter", "test", "--no-pub", "-d", device, "--timeout", "2m",
                "--dart-define=AI_AGENT_NATIVE_E2E=true", f"--dart-define=AI_AGENT_BASE_URL={endpoint}",
                "integration_test/ai_agent_full_stack_test.dart", cwd=_REPO_ROOT, stdout=output, stderr=asyncio.subprocess.STDOUT,
            )
            assert await asyncio.wait_for(app.wait(), timeout=480) == 0, (await asyncio.to_thread(capture.read_text))[-7000:]
        assert len(command_receipts) == 3
        first, replayed, midi = command_receipts
        assert first["ok"] and replayed["ok"]
        assert (first["batch_id"], first["state_digest"]) == (replayed["batch_id"], replayed["state_digest"])
        assert midi["ok"] and midi["batch_id"] != first["batch_id"]
        async with db.session() as session:
            modified = await session.get(Run, first["run_id"])
            assert modified and modified.terminal_frame and len(modified.terminal_frame["receipts"]) == 2
            answer = await session.scalar(select(Run).where(
                Run.project_id == modified.project_id, Run.user_text == "What does tempo mean?",
            ))
            assert answer and answer.terminal_frame and not answer.terminal_frame["receipts"]
    finally:
        if app is not None and app.returncode is None:
            app.terminate()
            await app.wait()
        poll.cancel()
        jobs = list(worker._inflight)
        for job in jobs:
            job.cancel()
        await asyncio.gather(poll, *jobs, return_exceptions=True)
        await worker.redis.delete(stream)
        await worker.redis.aclose()
        gateway.should_exit = True
        await gateway_task
        listener.close()
