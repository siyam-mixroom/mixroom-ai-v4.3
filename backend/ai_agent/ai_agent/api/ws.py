"""WebSocket session: one connection per open project (PLAN.md §3.1).

The gateway authenticates, validates the manifest, enqueues agent jobs, and
relays frames. A user message uses mode auto, which runs the agent.
"""
from __future__ import annotations

import asyncio
import json
import time
import uuid
from datetime import UTC, datetime
from typing import Any

from fastapi import WebSocket, WebSocketDisconnect
from sqlalchemy.dialects.postgresql import insert

from ..auth import AuthError, Principal
from ..bridge import relay
from ..observability.logging import bind, get_logger, unbind
from ..quota.entitlements import resolve_tier
from ..quota.service import QuotaExceeded
from ..storage import db as database
from ..storage.models import CapabilityManifest, Device, Run, Session
from .deps import Runtime

log = get_logger("ws")


def _err(code: str, message: str, *, run_id: str | None = None, retryable: bool = False) -> dict[str, Any]:
    return {"type": "error", "v": 1, "run_id": run_id, "error": {"code": code, "message": message, "retryable": retryable}}


class WsSession:
    def __init__(self, ws: WebSocket, rt: Runtime):
        self.ws, self.rt = ws, rt
        self.session_id = str(uuid.uuid4())
        self.principal: Principal | None = None
        self.project_id = ""
        self.locale = "en"
        self.manifest_hash = ""
        self.token_expires_at = 0
        self._forwarder: asyncio.Task | None = None
        self._send_lock = asyncio.Lock()

    async def send(self, frame: dict[str, Any]) -> None:
        async with self._send_lock:
            await self.ws.send_text(json.dumps(frame, separators=(",", ":")))

    # ---- handshake -------------------------------------------------------------
    async def handshake(self) -> bool:
        raw = await asyncio.wait_for(self.ws.receive_text(), timeout=15)
        try:
            hello = json.loads(raw)
        except json.JSONDecodeError:
            await self.send(_err("manifest_invalid", "hello is not JSON"))
            return False
        if hello.get("type") != "hello":
            await self.send(_err("manifest_invalid", "first frame must be hello"))
            return False
        errors = self.rt.contracts.validate_frame(hello)
        if errors:
            await self.send(_err("manifest_invalid", f"hello invalid: {errors[0]}"))
            return False
        try:
            self.principal = await self.rt.verifier.verify(hello["access_token"])
        except AuthError as e:
            await self.send(_err(e.code, e.message))
            return False
        manifest = hello["capability_manifest"]
        m_errors = self.rt.contracts.validate_manifest(manifest)
        if m_errors:
            await self.send(_err("manifest_invalid", m_errors[0]))
            return False

        self.project_id = hello["project_id"]
        self.locale = hello.get("locale", "en")
        self.token_expires_at = self.principal.expires_at
        self.manifest_hash = self.rt.contracts.manifest_hash(manifest)
        bind(user_id=self.principal.user_id, session_id=self.session_id, project_id=self.project_id)

        async with database.session() as s:
            tier = await resolve_tier(s, self.principal.user_id, hello["access_token"])
            await s.execute(insert(CapabilityManifest).values(
                manifest_hash=self.manifest_hash, platform=manifest["platform"], app_version=manifest["app_version"],
                manifest=manifest, command_count=len(manifest["commands"])).on_conflict_do_nothing())
            if manifest.get("device_id"):
                await s.execute(insert(Device).values(device_id=manifest["device_id"], user_id=self.principal.user_id, platform=manifest["platform"],
                                                      app_version=manifest["app_version"], last_seen_at=datetime.now(UTC))
                                .on_conflict_do_update(index_elements=["device_id"], set_={"last_seen_at": datetime.now(UTC), "app_version": manifest["app_version"]}))
            s.add(Session(session_id=self.session_id, user_id=self.principal.user_id, device_id=manifest.get("device_id"), project_id=self.project_id,
                          manifest_hash=self.manifest_hash, locale=self.locale, gateway_instance=self.rt.instance_id))
            quota = await self.rt.quota.status(s, self.principal.user_id)

        await relay.set_session_meta(self.rt.redis, self.session_id, {
            "user_id": self.principal.user_id, "project_id": self.project_id, "manifest_hash": self.manifest_hash,
            "locale": self.locale, "tier": tier, "gateway": self.rt.instance_id,
        })
        resumed = None
        if hello.get("resume"):
            resumed = await self._resume(hello["resume"]["run_id"], hello["resume"].get("last_applied_command_id"))
        await self.send({
            "type": "session.ready", "v": 1, "session_id": self.session_id, "user_id": self.principal.user_id,
            "limits": quota.compact(), "token_expires_at": datetime.fromtimestamp(self.token_expires_at, tz=UTC).isoformat(),
            "resumed_run": resumed,
        })
        log.info("session.ready", platform=manifest["platform"], commands=len(manifest["commands"]), tier=tier)
        return True

    async def _owned_run(self, run_id: str) -> Run | None:
        """Load a run only if it belongs to this session's user (never trust a client-supplied run_id)."""
        async with database.session() as s:
            run = await s.get(Run, run_id)
            if run is None or self.principal is None or run.user_id != self.principal.user_id:
                return None
            return run

    async def _resume(self, run_id: str, last_applied: str | None) -> dict[str, Any] | None:
        run = await self._owned_run(run_id)
        if run is None:
            return None
        async with database.session() as s:
            r = await s.get(Run, run_id)
            if r:
                r.session_id = self.session_id
        await relay.set_run_session(self.rt.redis, run_id, self.session_id)
        status = {"type": "run.status", "v": 1, "run_id": run_id, "mode": run.mode, "state": run.status, "phase": run.current_node, "progress": 0.0, "message": "resumed"}
        for frame in await relay.pending_outbox(self.rt.redis, run_id):
            await self.send(frame)  # re-deliver unacknowledged batches / questions
        return status

    # ---- main loop -------------------------------------------------------------
    async def run(self) -> None:
        self._forwarder = asyncio.create_task(self._forward_outbound())
        try:
            while True:
                raw = await self.ws.receive_text()
                await self._on_frame(raw)
        except WebSocketDisconnect:
            pass
        finally:
            if self._forwarder:
                self._forwarder.cancel()
            async with database.session() as s:
                sess = await s.get(Session, self.session_id)
                if sess:
                    sess.ended_at = datetime.now(UTC)
            unbind("user_id", "session_id", "project_id")

    async def _forward_outbound(self) -> None:
        pubsub = self.rt.redis.pubsub()
        await pubsub.subscribe(relay.session_channel(self.session_id))
        try:
            recheck = self.rt_settings().ws_token_recheck_seconds
            next_check = time.time() + recheck
            while True:
                message = await pubsub.get_message(ignore_subscribe_messages=True, timeout=1.0)
                if message and message.get("type") == "message":
                    data = message["data"]
                    async with self._send_lock:
                        await self.ws.send_text(data.decode() if isinstance(data, bytes) else data)
                if time.time() >= next_check:
                    next_check = time.time() + recheck
                    if time.time() >= self.token_expires_at:
                        await self.send(_err("reauth_required", "access token expired; reconnect with a fresh token"))
                        await self.ws.close(code=4401)
                        return
        finally:
            await pubsub.unsubscribe(relay.session_channel(self.session_id))
            await pubsub.aclose()

    def rt_settings(self):
        from ..config import get_settings
        return get_settings()

    async def _on_frame(self, raw: str) -> None:
        try:
            frame = json.loads(raw)
        except json.JSONDecodeError:
            await self.send(_err("invalid_args", "frame is not JSON"))
            return
        t = frame.get("type")
        if t == "ping":
            await self.send({"type": "pong", "v": 1, "t": frame.get("t", 0)})
            return
        errors = self.rt.contracts.validate_frame(frame)
        if errors:
            await self.send(_err("invalid_args", f"invalid {t} frame: {errors[0]}", run_id=frame.get("run_id")))
            return
        if time.time() >= self.token_expires_at:
            await self.send(_err("token_expired", "access token expired", run_id=frame.get("run_id")))
            return

        if t == "user.message":
            await self._on_user_message(frame)
        elif t in ("command.result", "query.result", "job.status"):
            if t == "command.result" and frame.get("state_digest"):
                await relay.set_digest(self.rt.redis, self.session_id, frame["state_digest"])
            if not await relay.publish_reply(self.rt.redis, frame):
                log.warning("ws.reply_unroutable", frame_type=t)
        elif t == "user.choice":
            run = await self._owned_run(frame["run_id"])
            if run is None:
                await self.send(_err("run_not_found", "no such run", run_id=frame["run_id"]))
                return
            await relay.acknowledge(self.rt.redis, frame["run_id"], "question_id", frame["question_id"])
            payload = {"question_id": frame["question_id"], "answer": frame["answer"]}
            await self._enqueue("resume", frame["run_id"], payload)
        elif t == "run.cancel":
            run = await self._owned_run(frame["run_id"])
            if run is None:
                await self.send(_err("run_not_found", "no such run", run_id=frame["run_id"]))
                return
            await relay.set_cancel(self.rt.redis, frame["run_id"])
            async with database.session() as s:
                r = await s.get(Run, frame["run_id"])
                if r and r.status in ("queued", "running", "waiting_user"):
                    r.status, r.finished_at = "cancelled", datetime.now(UTC)
            await relay.release_turn(self.rt.redis, run.user_id, run.conversation_id, run.run_id)
        elif t == "run.resume":
            if await self._owned_run(frame["run_id"]) is None:
                await self.send(_err("run_not_found", "no such run", run_id=frame["run_id"]))
                return
            await relay.set_run_session(self.rt.redis, frame["run_id"], self.session_id)
            for pending in await relay.pending_outbox(self.rt.redis, frame["run_id"]):
                await self.send(pending)
        elif t == "project.changed":
            await relay.set_digest(self.rt.redis, self.session_id, frame["state_digest"])
        else:
            await self.send(_err("invalid_args", f"unexpected frame type {t}"))

    async def _on_user_message(self, frame: dict[str, Any]) -> None:
        assert self.principal is not None
        if frame["mode"] != "auto":
            await self.send(_err("invalid_args", "Send mode auto. The assistant decides what the message needs."))
            return
        mode = "agent"
        run_id = str(uuid.uuid4())
        conversation_id = frame.get("conversation_id") or str(uuid.uuid4())
        if not await self._take_turn(conversation_id, run_id):
            return
        try:
            async with database.session() as s:
                await self.rt.quota.reserve(s, self.principal.user_id, mode, run_id, self.project_id)
                budget = None
                s.add(Run(run_id=run_id, user_id=self.principal.user_id, session_id=self.session_id, project_id=self.project_id,
                          conversation_id=conversation_id, mode=mode, status="queued", user_text=frame["text"], budget_usd=budget))
        except QuotaExceeded as e:
            await relay.release_turn(self.rt.redis, self.principal.user_id, conversation_id, run_id)
            await self.send(_err("quota_exceeded", f"limit reached: {e.blocked_by}"))
            return
        await relay.set_run_session(self.rt.redis, run_id, self.session_id)
        payload = {
            "mode": mode, "text": frame["text"], "message_id": frame["message_id"], "conversation_id": conversation_id,
            "selection": frame.get("selection"), "attachments": frame.get("attachments", []), "locale": self.locale,
        }
        await self._enqueue("user_message", run_id, payload, stream_mode=mode)
        await self.send({"type": "run.status", "v": 1, "run_id": run_id, "mode": mode, "state": "queued", "phase": None, "progress": 0.0, "message": "queued"})

    async def _take_turn(self, conversation_id: str, run_id: str) -> bool:
        """One running turn per user and chat. A turn that only waits on a question gives way."""
        assert self.principal is not None
        user_id = self.principal.user_id
        ttl = int(self.rt_settings().job_timeout_seconds) + 120
        holder = await relay.claim_turn(self.rt.redis, user_id, conversation_id, run_id, ttl_seconds=ttl)
        if holder is None:
            return True
        async with database.session() as s:
            run = await s.get(Run, holder)
            if run is not None and run.status in ("queued", "running"):
                await self.send(_err("busy", "The assistant is still working on this chat.", run_id=holder, retryable=True))
                return False
            if run is not None and run.status == "waiting_user":
                run.status, run.finished_at = "cancelled", datetime.now(UTC)
                run.summary = "Replaced by a new message."
                await self.rt.quota.release(s, run.user_id, run.mode, run.run_id)
        if run is not None and run.status == "cancelled":
            await relay.set_cancel(self.rt.redis, holder)
        await relay.take_turn(self.rt.redis, user_id, conversation_id, run_id, ttl_seconds=ttl)
        return True

    async def _enqueue(self, kind: str, run_id: str, payload: dict[str, Any], *, stream_mode: str | None = None) -> None:
        settings = self.rt_settings()
        if stream_mode is None:
            async with database.session() as s:
                run = await s.get(Run, run_id)
                stream_mode = run.mode if run and run.mode in settings.job_streams else "agent"
        stream = settings.job_streams[stream_mode]
        await relay.enqueue_job(self.rt.redis, stream, {"kind": kind, "run_id": run_id, "session_id": self.session_id, "payload": payload})


async def websocket_endpoint(ws: WebSocket) -> None:
    rt: Runtime = ws.app.state.runtime
    await ws.accept()
    session = WsSession(ws, rt)
    try:
        if not await session.handshake():
            await ws.close(code=4400)
            return
    except (TimeoutError, WebSocketDisconnect):
        return
    await session.run()
