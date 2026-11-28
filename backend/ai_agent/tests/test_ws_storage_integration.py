"""Run the real WebSocket gateway and worker with a scripted model and disposable storage."""
from __future__ import annotations

import asyncio
import json
import os
import socket
import uuid
from urllib.parse import urlsplit

import pytest
import uvicorn
from langchain_core.messages import AIMessage
from langgraph.checkpoint.memory import MemorySaver
from websockets.asyncio.client import connect

from ai_agent.api.app import create_app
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


class ScriptedTempo:
    async def ainvoke(self, messages):
        if any(message.type == "tool" for message in messages):
            return AIMessage(content="Verified tempo.")
        return AIMessage(content="", tool_calls=[{
            "name": "project_set_tempo",
            "args": {"bpm": _TEMPO, "time_stretch_audio": False, "preserve_pitch": True},
            "id": "tempo",
        }])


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


@pytest.mark.parametrize("replay", [True, False], ids=["cursor", "legacy"])
async def test_redis_postgres_socket_recovers_a_lost_verified_receipt(monkeypatch, replay):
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
                # The DAW changed, but the socket closed before sending the receipt.
            assert await relay.operation_result(worker.redis, run_id, batch_id) is None

            resume = {**hello, "resume": {"run_id": run_id, "last_applied_command_id": None, "cursor": cursor}}
            async with connect(url) as client:
                await _send(client, resume)
                assert (await _receive(client))["resumed_run"]["run_id"] == run_id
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
                assert frame["text"] == "Verified tempo." and len(frame["receipts"]) == 1
                await jobs[0]
            assert daw.project.tempo_bpm == _TEMPO and len(daw.undo_stack) == 1
            async with db.session() as session:
                run = await session.get(Run, run_id)
                assert run is not None and run.status == "done" and run.terminal_frame is not None

            await worker.redis.delete(relay.event_key(run_id))
            async with connect(url) as client:
                await _send(client, resume)
                assert (await _receive(client))["resumed_run"]["state"] == "done"
                final = await _receive(client)
                assert final["type"] == "assistant.done" and final["text"] == "Verified tempo."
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
