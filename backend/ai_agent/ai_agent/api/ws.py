"""WebSocket session: one connection per open project (PLAN.md §3.1).

The gateway authenticates, validates the manifest, enqueues agent jobs, and
relays frames. A user message uses mode auto, which runs the agent.
"""
from __future__ import annotations

import asyncio
import json
import time
import uuid
from collections.abc import Iterator
from contextlib import contextmanager
from datetime import UTC, datetime
from pathlib import Path
from typing import Any

from fastapi import WebSocket, WebSocketDisconnect
from sqlalchemy import select
from sqlalchemy.dialects.postgresql import insert

from ..auth import AuthError, Principal
from ..bridge import relay
from ..observability.logging import bind, get_logger, unbind
from ..quota.entitlements import resolve_tier
from ..quota.service import QuotaExceeded
from ..storage import db as database
from ..storage import delivery
from ..storage.models import CapabilityManifest, Device, Run, Session, User
from .deps import Runtime

log = get_logger("ws")
TERMINAL = {"cancelled", "done", "failed", "abandoned"}
MAX_FRAME_BYTES = 1024 * 1024
MAX_STEERING_MESSAGES = 12


def _invalid_number(_value: str) -> None:
    raise ValueError("Expected a finite JSON number.")


def _err(code: str, message: str, *, run_id: str | None = None, retryable: bool = False) -> dict[str, Any]:
    return {"type": "error", "v": 1, "run_id": run_id, "error": {"code": code, "message": message, "retryable": retryable}}


@contextmanager
def turn_admission(lock_path: str) -> Iterator[bool]:
    if not lock_path:
        yield True
        return

    import fcntl  # The deploy fence is enabled only on the Linux staging host.

    try:
        lock = Path(lock_path).open("rb")
    except OSError:
        yield False
        return
    with lock:
        try:
            fcntl.flock(lock.fileno(), fcntl.LOCK_SH | fcntl.LOCK_NB)
        except OSError:
            yield False
            return
        yield not Path(lock_path).with_name("draining").exists()


class WsSession:
    def __init__(self, ws: WebSocket, rt: Runtime):
        self.ws, self.rt = ws, rt
        self.session_id = str(uuid.uuid4())
        self.principal: Principal | None = None
        self.project_id = ""
        self.locale = "en"
        self.manifest_hash = ""
        self.token_expires_at = 0
        self.device_id: str | None = None
        self.replay = False
        self.active_run: str | None = None
        self.cursor = "0-0"
        self._terminal: dict[str, Any] | None = None
        self._replay_pending = False
        self._events_ready = False
        self._send_lock = asyncio.Lock()

    async def send(self, frame: dict[str, Any]) -> None:
        async with self._send_lock:
            async with asyncio.timeout(10):
                await self.ws.send_text(json.dumps(frame, separators=(",", ":")))

    # ---- handshake -------------------------------------------------------------
    async def handshake(self) -> bool:
        raw = await asyncio.wait_for(self.ws.receive_text(), timeout=15)
        if len(raw.encode()) > MAX_FRAME_BYTES:
            return False
        try:
            hello = json.loads(raw, parse_constant=_invalid_number)
        except (ValueError, RecursionError):
            await self.send(_err("manifest_invalid", "hello is not JSON"))
            return False
        if not isinstance(hello, dict) or hello.get("type") != "hello":
            await self.send(_err("manifest_invalid", "first frame must be hello"))
            return False
        errors = self.rt.contracts.validate_frame(hello)
        if errors:
            await self.send(_err("manifest_invalid", "The hello frame does not match the protocol."))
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
        self.device_id = manifest.get("device_id")
        self.replay = hello.get("replay") is True and bool(self.device_id)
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
                                .on_conflict_do_update(index_elements=["device_id"], set_={"last_seen_at": datetime.now(UTC), "app_version": manifest["app_version"]},
                                                       where=Device.user_id == self.principal.user_id))
            s.add(Session(session_id=self.session_id, user_id=self.principal.user_id, device_id=manifest.get("device_id"), project_id=self.project_id,
                          manifest_hash=self.manifest_hash, locale=self.locale, gateway_instance=self.rt.instance_id))
            quota = await self.rt.quota.status(s, self.principal.user_id)

        resumed = None
        if hello.get("resume"):
            resumed = await self._resume(hello["resume"]["run_id"], hello["resume"].get("cursor", "0-0"))
        await self.send({
            "type": "session.ready", "v": 1, "session_id": self.session_id, "user_id": self.principal.user_id,
            "limits": quota.compact(), "token_expires_at": datetime.fromtimestamp(self.token_expires_at, tz=UTC).isoformat(),
            "resumed_run": resumed, "replay": self.replay, "steering": self.replay,
        })
        self._events_ready = True
        log.info("session.ready", platform=manifest["platform"], commands=len(manifest["commands"]), tier=tier)
        if resumed and not self.replay:
            await self._legacy_replay(resumed["run_id"])
        return True

    def _matches(self, run: Run) -> bool:
        return bool(
            self.principal and run.user_id == self.principal.user_id and run.project_id == self.project_id
            and (run.auth_session_id == self.principal.session_id if run.auth_session_id else run.session_id == self.session_id)
            and run.device_id == self.device_id
        )

    async def _owned_run(self, run_id: str) -> Run | None:
        async with database.session() as s:
            run = await s.get(Run, run_id)
            return run if run is not None and self._matches(run) else None

    async def _resume(self, run_id: str, cursor: str) -> dict[str, Any] | None:
        async with database.session() as s:
            run = await s.get(Run, run_id, with_for_update=True)
            if run is None or not self._matches(run):
                return None
            original = await s.get(Session, run.session_id) if run.session_id else None
            if original and original.manifest_hash != self.manifest_hash:
                return None
            run.session_id = self.session_id
            await relay.set_run_session(self.rt.redis, run_id, self.session_id)
        self._events_ready = False
        self.cursor, self._terminal, self.active_run = cursor, run.terminal_frame, run_id
        if run.status == "abandoned" and not self._terminal:
            self._terminal = {"type": "run.status", "v": 1, "run_id": run_id, "mode": run.mode,
                              "state": run.status, "progress": 1.0, "message": "The approval expired."}
        self._replay_pending = self.replay and run.status not in TERMINAL
        if run.status in ("running", "waiting_user"):
            await self._restore_deliveries(run)
        return {"type": "run.status", "v": 1, "run_id": run_id, "mode": run.mode, "state": run.status,
                "phase": run.current_node, "progress": 0.0, "message": "resumed", "request_id": run.message_id or run_id,
                **({"task_plan": run.task_plan} if run.task_plan else {})}

    async def _restore_deliveries(self, run: Run) -> None:
        for operation in await delivery.pending(run.run_id, run.pending_question_id):
            remaining = delivery.remaining(operation)
            if remaining <= 0:
                continue
            if operation.kind == "ask.user":
                if operation.receipt is not None:
                    if run.status == "waiting_user":
                        await relay.enqueue_approval(self.rt.redis, self.rt_settings().job_streams["agent"], run.run_id,
                                                     self.session_id, operation.operation_id, operation.receipt["answer"])
                    continue
                lease = None
            else:
                if operation.receipt is not None or run.status != "running" or operation.lease is None:
                    continue
                lease = operation.lease
            await relay.publish_to_client(self.rt.redis, self.session_id, operation.frame, run_id=run.run_id,
                                          track=True, delivery_seconds=remaining, lease=lease)

    async def _legacy_replay(self, run_id: str) -> None:
        if self._terminal:
            terminal, self._terminal = self._terminal, None
            await self.send(terminal)
            return
        for frame in await relay.pending_outbox(self.rt.redis, run_id):
            await self._send_event(run_id, frame)

    async def _receive(self) -> None:
        while True:
            raw = await self.ws.receive_text()
            if len(raw.encode()) > MAX_FRAME_BYTES:
                await self.ws.close(code=1009)
                return
            await self._on_frame(raw)

    async def run(self) -> None:
        tasks = (asyncio.create_task(self._receive()), asyncio.create_task(self._forward_outbound()))
        try:
            done, _ = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
            for task in done:
                task.result()
        except (TimeoutError, WebSocketDisconnect):
            pass
        finally:
            for task in tasks:
                task.cancel()
            await asyncio.gather(*tasks, return_exceptions=True)
            async with database.session() as s:
                sess = await s.get(Session, self.session_id)
                if sess:
                    sess.ended_at = datetime.now(UTC)
            unbind("user_id", "session_id", "project_id")

    async def _flush_events(self) -> None:
        run_id, cursor = self.active_run, self.cursor
        if not self._events_ready or not run_id or await relay.get_run_session(self.rt.redis, run_id) != self.session_id:
            return
        if self._terminal:
            terminal, self._terminal = self._terminal, None
            self._events_ready = False
            await self.send({**terminal, "project_id": self.project_id})
            return
        if self._replay_pending:
            self._replay_pending = False
            for frame in await relay.pending_outbox(self.rt.redis, run_id):
                if self.active_run == run_id:
                    await self._send_event(run_id, frame)
        events = await relay.read_events(self.rt.redis, run_id, cursor)
        for cursor, frame in events:
            if self.active_run != run_id:
                return
            await self._send_event(run_id, frame, cursor)
            if self.active_run == run_id:
                self.cursor = cursor

    async def _send_event(self, run_id: str, frame: dict[str, Any], cursor: str | None = None) -> None:
        allowed, remaining = await relay.delivery_window(self.rt.redis, run_id, frame)
        if not allowed or self.active_run != run_id:
            return
        if frame["type"] in {"command.exec_batch", "ask.user"}:
            allowed, durable_ms = await delivery.window(run_id, self.session_id, frame)
            if not allowed:
                return
            if durable_ms is not None:
                remaining = min(remaining, durable_ms) if remaining is not None else durable_ms
        if not self.replay:
            await self.send(frame)
            return
        outbound = {**frame, "project_id": self.project_id}
        if cursor is not None:
            outbound["cursor"] = cursor
        if remaining is not None and frame["type"] == "command.exec_batch":
            outbound["delivery_ttl_ms"] = remaining
        await self.send(outbound)

    async def _forward_outbound(self) -> None:
        async with self.rt.redis.pubsub() as pubsub:
            await pubsub.subscribe(relay.session_channel(self.session_id))
            recheck = max(1, self.rt_settings().ws_token_recheck_seconds)
            next_check = time.monotonic() + recheck
            while True:
                expired = time.time() >= self.token_expires_at
                if not expired and self.principal and time.monotonic() >= next_check:
                    expired = not await self.rt.verifier.store.session_is_valid(self.principal.user_id, self.principal.session_id)
                    next_check = time.monotonic() + recheck
                if expired:
                    await self.send(_err("reauth_required", "Access token expired. Reconnect with a fresh token."))
                    await self.ws.close(code=4401)
                    return
                if self.replay:
                    await self._flush_events()
                message = await pubsub.get_message(ignore_subscribe_messages=True, timeout=0.15 if self.replay else 0.5)
                if not message or message.get("type") != "message":
                    continue
                frame = json.loads(message["data"])
                run_id = frame.get("run_id")
                if not self._events_ready or not run_id or run_id != self.active_run or await relay.get_run_session(self.rt.redis, run_id) != self.session_id:
                    continue
                if self.replay and relay.replayable(frame):
                    continue
                if relay.replayable(frame):
                    await self._send_event(run_id, frame)
                else:
                    await self.send(frame)

    def rt_settings(self):
        from ..config import get_settings
        return get_settings()

    async def _on_frame(self, raw: str) -> None:
        try:
            frame = json.loads(raw, parse_constant=_invalid_number)
        except (ValueError, RecursionError):
            await self.send(_err("invalid_args", "frame is not JSON"))
            return
        if not isinstance(frame, dict):
            await self.send(_err("invalid_args", "Frame must be an object."))
            return
        t = frame.get("type")
        errors = self.rt.contracts.validate_frame(frame)
        if errors:
            await self.send(_err("invalid_args", "The frame does not match the protocol.", run_id=frame.get("run_id")))
            return
        if time.time() >= self.token_expires_at:
            await self.send(_err("reauth_required", "Access token expired."))
            await self.ws.close(code=4401)
            return
        if t == "ping":
            await self.send({"type": "pong", "v": 1, "t": frame.get("t", 0)})
        elif t == "user.message":
            with turn_admission(self.rt_settings().staging_admission_lock) as admitted:
                if admitted:
                    await self._on_user_message(frame)
                else:
                    await self.send(_err("busy", "Staging is draining for maintenance. Try again shortly.", retryable=True))
        elif t == "user.steer":
            await self._on_steering(frame)
        elif t in ("command.result", "query.result", "job.status", "user.choice"):
            run_id = frame.get("run_id") or self.active_run
            if not run_id or (self.replay and (frame.get("project_id") != self.project_id or frame.get("run_id") != run_id)):
                return
            if run_id != self.active_run:
                if t not in ("command.result", "query.result") or await self._owned_run(run_id) is None:
                    return
            stream = self.rt_settings().job_streams["agent"] if t == "user.choice" else None
            durable = None
            if t in ("command.result", "user.choice"):
                durable, operation = await delivery.save_receipt(run_id, self.session_id, frame)
                if durable is False:
                    return
                if durable and stream and operation is not None and operation.receipt is not None:
                    try:
                        await relay.publish_reply(self.rt.redis, operation.receipt, session_id=self.session_id, expected_run_id=run_id)
                        await relay.enqueue_approval(self.rt.redis, stream, run_id, self.session_id, operation.operation_id, operation.receipt["answer"])
                    except relay.QueueFull:
                        log.info("ws.approval_waiting_for_queue", run_id=run_id)
                    await relay.acknowledge(self.rt.redis, run_id, "question_id", operation.operation_id)
                    return
            try:
                accepted = await relay.publish_reply(self.rt.redis, frame, session_id=self.session_id, expected_run_id=run_id, resume_stream=stream)
            except relay.QueueFull:
                await self.send(_err("busy", "The assistant queue is full. Retrying the approval.", run_id=run_id, retryable=True))
                return
            if not accepted and not durable:
                log.warning("ws.reply_unroutable", frame_type=t)
                return
            if t == "command.result" and run_id == self.active_run and frame.get("state_digest"):
                await relay.set_digest(self.rt.redis, self.session_id, frame["state_digest"])
            if t == "user.choice":
                await relay.acknowledge(self.rt.redis, run_id, "question_id", frame["question_id"])
        elif t == "run.cancel":
            await self._cancel(frame["run_id"])
        elif t == "run.resume":
            resumed = await self._resume(frame["run_id"], frame.get("cursor", "0-0"))
            if resumed is None:
                await self.send(_err("run_not_found", "No such run.", run_id=frame["run_id"]))
                return
            await self.send(resumed)
            self._events_ready = True
            if not self.replay:
                await self._legacy_replay(frame["run_id"])
        elif t == "project.changed":
            await relay.set_digest(self.rt.redis, self.session_id, frame["state_digest"])
        else:
            await self.send(_err("invalid_args", f"unexpected frame type {t}"))

    async def _on_steering(self, frame: dict[str, Any]) -> None:
        run_id, steering_id, text = frame["run_id"], frame["steering_id"], frame["text"].strip()
        accepted = False
        reason = "unavailable"
        if self.replay and run_id == self.active_run and frame["project_id"] == self.project_id and text:
            async with database.session() as db:
                run = await db.get(Run, run_id, with_for_update=True)
                if run is not None and self._matches(run) and run.session_id == self.session_id:
                    steering = run.steering or {}
                    entries = steering.get("entries", [])
                    duplicate = next((entry for entry in entries if entry["id"] == steering_id), None)
                    if duplicate is not None:
                        accepted = duplicate["text"] == text
                        reason = "conflict"
                    elif run.status != "running" or steering.get("closed"):
                        reason = "inactive"
                    elif len(entries) >= MAX_STEERING_MESSAGES:
                        reason = "limit"
                    else:
                        run.steering = {**steering, "entries": [*entries, {"id": steering_id, "text": text}]}
                        accepted = True
        await self.send({"type": "steering.ack", "v": 1, "run_id": run_id, "project_id": self.project_id,
                         "steering_id": steering_id, "accepted": accepted, **({} if accepted else {"reason": reason})})

    async def _cancel(self, run_id: str) -> None:
        async with database.session() as s:
            run = await s.get(Run, run_id, with_for_update=True)
            if run is None or not self._matches(run) or run.session_id != self.session_id:
                return
            if run.status in TERMINAL:
                return
            await relay.set_cancel(self.rt.redis, run_id)
            frame = {"type": "run.status", "v": 1, "run_id": run_id, "mode": run.mode, "state": "cancelled",
                     "progress": 1.0, "message": "Stopped. Check the project for any changes already applied."}
            if run.task_plan:
                run.task_plan = {**run.task_plan, "revision": run.task_plan["revision"] + 1, "outcome": "cancelled"}
                frame["task_plan"] = run.task_plan
            run.status, run.finished_at, run.terminal_frame = "cancelled", datetime.now(UTC), frame
            await self.rt.quota.release(s, run.user_id, run.mode, run.run_id)
        await relay.release_turn(self.rt.redis, run.user_id, relay.conversation_scope(run.project_id, run.conversation_id), run_id)
        await relay.publish_to_client(self.rt.redis, self.session_id, frame, run_id=run_id)

    async def _on_user_message(self, frame: dict[str, Any]) -> None:
        assert self.principal is not None
        user_id, message_id = self.principal.user_id, frame["message_id"]
        run_id = str(uuid.uuid4())
        conversation_id = frame.get("conversation_id") or str(uuid.uuid4())
        scope = relay.conversation_scope(self.project_id, conversation_id)
        payload = {
            "mode": "agent", "text": frame["text"], "message_id": message_id, "conversation_id": conversation_id,
            "selection": frame.get("selection"), "attachments": frame.get("attachments", []), "locale": self.locale,
        }
        held = False
        replaced: Run | None = None
        previous_waiter: str | None = None
        try:
            async with database.session() as s:
                await s.get(User, user_id, with_for_update=True)
                existing = (await s.execute(select(Run).where(
                    Run.user_id == user_id, Run.project_id == self.project_id, Run.message_id == message_id,
                ))).scalar_one_or_none()
                if existing is None:
                    stream = self.rt_settings().job_streams["agent"]
                    if await self.rt.redis.xlen(stream) >= relay.MAX_QUEUED_JOBS:
                        await self.send(_err("busy", "The assistant queue is full. Try again shortly.", retryable=True))
                        return
                    held, replaced = await self._take_turn(s, conversation_id, scope, run_id)
                    if not held:
                        await self.send(_err("busy", "The assistant is still working on this chat.", retryable=True))
                        return
                    if replaced is not None:
                        previous_waiter = replaced.run_id
                        await self.rt.quota.release(s, replaced.user_id, replaced.mode, replaced.run_id)
                    await self.rt.quota.reserve(s, user_id, "agent", run_id, self.project_id)
                    s.add(Run(run_id=run_id, user_id=user_id, session_id=self.session_id, project_id=self.project_id,
                              conversation_id=conversation_id, mode="agent", status="queued", user_text=frame["text"],
                              message_id=message_id, request_payload=payload, device_id=self.device_id,
                              auth_session_id=self.principal.session_id))
        except QuotaExceeded as exc:
            await self._release_uncommitted_turn(user_id, scope, run_id, previous_waiter)
            await self.send(_err("quota_exceeded", f"Limit reached: {exc.blocked_by}"))
            return
        except Exception:
            if held:
                await self._release_uncommitted_turn(user_id, scope, run_id, previous_waiter)
            raise

        if existing is not None:
            prior = existing.request_payload or {}
            keys = ["text", "selection", "attachments"] + (["conversation_id"] if frame.get("conversation_id") else [])
            if not self._matches(existing) or any(prior.get(key) != payload[key] for key in keys):
                await self.send(_err("invalid_args", "Message ID already belongs to a different request."))
                return
            status = await self._resume(existing.run_id, "0-0")
            if status is None:
                await self.send(_err("run_not_found", "No such run."))
                return
            await self.send(status)
            self._events_ready = True
            if existing.status == "queued":
                await self._enqueue_turn(existing.run_id, prior)
            if not self.replay:
                await self._legacy_replay(existing.run_id)
            return

        if replaced is not None and replaced.terminal_frame is not None:
            await relay.set_cancel(self.rt.redis, replaced.run_id)
            await relay.publish_to_client(
                self.rt.redis, replaced.session_id or self.session_id, replaced.terminal_frame, run_id=replaced.run_id,
            )
        await relay.set_run_session(self.rt.redis, run_id, self.session_id)
        self._events_ready = False
        self.cursor, self._terminal, self.active_run = "0-0", None, run_id
        await self.send({"type": "run.status", "v": 1, "run_id": run_id, "mode": "agent", "state": "queued",
                         "phase": None, "progress": 0.0, "message": "queued", "request_id": message_id})
        self._events_ready = True
        await self._enqueue_turn(run_id, payload)

    async def _take_turn(self, s: Any, conversation_id: str, scope: str, run_id: str) -> tuple[bool, Run | None]:
        assert self.principal is not None
        user_id = self.principal.user_id
        # The already-locked user row serializes admission. The durable run
        # state still protects the conversation if Redis has lost its lock.
        active = (await s.scalars(select(Run).where(
            Run.user_id == user_id, Run.project_id == self.project_id, Run.conversation_id == conversation_id,
            Run.status.in_(("queued", "running", "waiting_user")),
        ).order_by(Run.created_at.desc(), Run.run_id).with_for_update())).all()
        if any(run.status in ("queued", "running") for run in active):
            return False, None
        waiting = active[0] if active else None
        settings = self.rt_settings()
        ttl = int(max(settings.agent_production_timeout_seconds, settings.job_timeout_seconds)) + 120
        holder = await relay.claim_turn(self.rt.redis, user_id, scope, run_id, ttl_seconds=ttl)
        if holder is not None and not await relay.take_turn(self.rt.redis, user_id, scope, run_id, holder=holder, ttl_seconds=ttl):
            return False, None
        if waiting is not None:
            waiting.status, waiting.finished_at = "cancelled", datetime.now(UTC)
            waiting.summary = "Replaced by a new message."
            waiting.terminal_frame = {
                "type": "run.status", "v": 1, "run_id": waiting.run_id, "mode": waiting.mode,
                "state": "cancelled", "progress": 1.0, "message": waiting.summary,
            }
        return True, waiting

    async def _release_uncommitted_turn(self, user_id: str, scope: str, run_id: str, previous_waiter: str | None) -> None:
        if previous_waiter is None:
            await relay.release_turn(self.rt.redis, user_id, scope, run_id)
        else:
            await relay.take_turn(
                self.rt.redis, user_id, scope, previous_waiter, holder=run_id, ttl_seconds=relay.OUTBOX_TTL_SECONDS,
            )

    async def _enqueue_turn(self, run_id: str, payload: dict[str, Any]) -> None:
        await relay.enqueue_turn(self.rt.redis, self.rt_settings().job_streams["agent"], run_id, self.session_id, payload)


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
