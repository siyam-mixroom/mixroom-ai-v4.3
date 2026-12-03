"""Adapt authenticated API Gateway events to the existing V4 WebSocket session."""

from __future__ import annotations

import asyncio
import contextlib
import hmac
import json
import re
import time
from dataclasses import dataclass, field
from typing import Any

import boto3
from botocore.config import Config
from fastapi import APIRouter, FastAPI, HTTPException, Request, Response, WebSocket, WebSocketDisconnect
from starlette.types import Message

from ..auth import AuthError
from ..bridge.apigw_lambda import signature
from ..bridge.apigw_wire import MessageDecoder, encode_message
from ..observability.logging import get_logger
from .ws import websocket_endpoint

router = APIRouter()
log = get_logger("staging.apigw")
MAX_CONNECTIONS = 32


@dataclass
class Connection:
    user: str
    session: str
    expires: int
    decoder: MessageDecoder = field(default_factory=MessageDecoder)
    events: asyncio.Queue[Message] = field(default_factory=lambda: asyncio.Queue(32))
    task: asyncio.Task[None] | None = None
    gap: asyncio.TimerHandle | None = None


class ApiGatewayBridge:
    def __init__(self, app: FastAPI, endpoint: str, secret: str, *, client: Any | None = None):
        self.app = app
        self.secret = secret
        self.client = client or boto3.client(
            "apigatewaymanagementapi", endpoint_url=endpoint,
            config=Config(connect_timeout=3, read_timeout=3, retries={"total_max_attempts": 1}),
        )
        self.connections: dict[str, Connection] = {}

    def connect(self, connection_id: str, event: dict[str, Any]) -> None:
        if connection_id in self.connections:
            raise HTTPException(409)
        if isinstance(event.get("expires"), int) and event["expires"] > time.time():
            if all(isinstance(event.get(key), str) and 0 < len(event[key]) <= 128 for key in ("user", "session")):
                if len(self.connections) >= MAX_CONNECTIONS:
                    for key, connection in list(self.connections.items()):
                        if connection.expires <= time.time():
                            self.disconnect(key)
                if len(self.connections) >= MAX_CONNECTIONS:
                    raise HTTPException(503)
                connection = Connection(event["user"], event["session"], event["expires"])
                connection.gap = asyncio.get_running_loop().call_later(
                    20, lambda: asyncio.create_task(self.drop(connection_id)),
                )
                self.connections[connection_id] = connection
                return
        raise HTTPException(403)

    async def frame(self, connection_id: str, frame: str) -> None:
        connection = self.connections.get(connection_id)
        if connection is None or connection.expires <= time.time():
            await self.drop(connection_id)
            raise HTTPException(410)
        try:
            messages = connection.decoder.feed(frame)
            if connection.decoder.pending:
                if connection.gap is None:
                    connection.gap = asyncio.get_running_loop().call_later(
                        8, lambda: asyncio.create_task(self.drop(connection_id)),
                    )
            elif messages and connection.gap:
                connection.gap.cancel()
                connection.gap = None

            for raw in messages:
                if connection.task is None:
                    hello = json.loads(raw)
                    if not isinstance(hello, dict) or hello.get("type") != "hello":
                        raise ValueError("Expected transport hello")
                    verifier = self.app.state.runtime.verifier
                    token = hello.get("access_token")
                    if not isinstance(token, str):
                        raise ValueError("Expected access token")
                    # The ordinary V4 handshake revalidates the session. Bind it
                    # to the identity authenticated by API Gateway at connect.
                    claims = verifier.decode_unverified(token)
                    verifier.check_claims(claims)
                    if (claims.get("sub"), claims.get("sid"), claims.get("exp")) != (
                        connection.user, connection.session, connection.expires,
                    ):
                        raise ValueError("Transport identity differs from authorizer")
                    connection.events.put_nowait({"type": "websocket.connect"})
                    connection.task = asyncio.create_task(self.run(connection_id, connection))
                connection.events.put_nowait({"type": "websocket.receive", "text": raw})
        except (ValueError, AuthError, asyncio.QueueFull, RecursionError):
            await self.drop(connection_id)
            raise HTTPException(400) from None

    async def run(self, connection_id: str, connection: Connection) -> None:
        outbound = 0
        started = time.monotonic()
        send_lock = asyncio.Lock()

        async def send(event: Message) -> None:
            nonlocal outbound
            if event["type"] != "websocket.send":
                return
            if "text" not in event:
                raise WebSocketDisconnect()
            frames = encode_message(event["text"], outbound, sent_ms=int((time.monotonic() - started) * 1000))
            outbound += 1
            async with send_lock:
                for part in frames:
                    await asyncio.to_thread(self.client.post_to_connection, ConnectionId=connection_id, Data=part)

        ws = WebSocket({"type": "websocket", "app": self.app}, connection.events.get, send)
        try:
            await websocket_endpoint(ws)
        except WebSocketDisconnect:
            pass
        except Exception as exc:
            log.warning("apigw.connection_ended", failure=type(exc).__name__)
        finally:
            self.disconnect(connection_id)
            await self.delete_connection(connection_id)

    def disconnect(self, connection_id: str) -> None:
        connection = self.connections.pop(connection_id, None)
        if connection:
            if connection.gap:
                connection.gap.cancel()
            if connection.task and connection.task is not asyncio.current_task():
                connection.task.cancel()

    async def delete_connection(self, connection_id: str) -> None:
        with contextlib.suppress(Exception):
            await asyncio.to_thread(self.client.delete_connection, ConnectionId=connection_id)

    async def drop(self, connection_id: str) -> None:
        self.disconnect(connection_id)
        await self.delete_connection(connection_id)

    async def close(self) -> None:
        tasks = [conn.task for conn in self.connections.values() if conn.task]
        for connection_id in list(self.connections):
            self.disconnect(connection_id)
        await asyncio.gather(*tasks, return_exceptions=True)


@router.post("/internal/staging/apigw", include_in_schema=False)
async def event(request: Request) -> Response:
    bridge: ApiGatewayBridge | None = getattr(request.app.state, "apigw", None)
    if bridge is None:
        raise HTTPException(404)
    timestamp = request.headers.get("X-Bridge-Timestamp", "")
    raw_sig = request.headers.get("X-Bridge-Signature", "")
    if not re.fullmatch("[0-9]{10}", timestamp) or abs(time.time() - int(timestamp)) > 15:
        raise HTTPException(403)
    length = request.headers.get("content-length", "")
    if not length.isascii() or not length.isdecimal() or int(length) > 32 * 1024:
        raise HTTPException(413)
    body = await request.body()
    if not re.fullmatch(r"[a-f0-9]{64}", raw_sig) or not hmac.compare_digest(
        raw_sig, signature(bridge.secret, timestamp, body),
    ):
        raise HTTPException(403)
    try:
        data = json.loads(body)
    except (ValueError, RecursionError):
        raise HTTPException(400) from None
    if not isinstance(data, dict):
        raise HTTPException(400)
    connection_id = data.get("connection", "")
    if not isinstance(connection_id, str) or not re.fullmatch(r"[A-Za-z0-9_+=/-]{8,128}", connection_id):
        raise HTTPException(400)
    match data.get("event"):
        case "CONNECT":
            bridge.connect(connection_id, data)
        case "DISCONNECT":
            bridge.disconnect(connection_id)
        case "MESSAGE" if isinstance(data.get("frame"), str):
            await bridge.frame(connection_id, data["frame"])
        case _:
            raise HTTPException(400)
    return Response(status_code=200)
