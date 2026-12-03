import asyncio
import json
import time

import pytest
from fastapi import FastAPI, HTTPException

from ai_agent.api import apigw
from ai_agent.auth import StaticSessionStore, TokenVerifier, mint_token
from ai_agent.bridge import apigw_lambda
from ai_agent.bridge.apigw_wire import MAX_ENVELOPE_BYTES, MessageDecoder, encode_message


def test_reorders_deduplicates_and_reassembles_utf8():
    message = "🎹" * 65536
    parts = [part.decode() for part in encode_message(message, 0)]
    assert len(parts) > 1 and all(len(part) <= MAX_ENVELOPE_BYTES for part in parts)
    decoder = MessageDecoder()
    assert decoder.feed(encode_message("next", 1)[0].decode()) == []
    assert decoder.feed(parts[-1]) == []
    assert decoder.feed(parts[-1]) == []
    for part in parts[1:-1]:
        assert decoder.feed(part) == []
    assert decoder.feed(parts[0]) == [message, "next"]
    assert decoder.feed(parts[0]) == []


def test_conflicting_part_and_frame_window_fail_closed():
    original = encode_message("a" * 25000, 0)
    other = encode_message("b" * 25000, 0)
    decoder = MessageDecoder()
    assert decoder.feed(original[0].decode()) == []
    with pytest.raises(ValueError, match="Conflicting"):
        decoder.feed(other[0].decode())
    with pytest.raises(ValueError, match="window"):
        decoder.feed(encode_message("later", 40)[0].decode())


def test_lambda_authorizes_dev_access_token_only(monkeypatch):
    secret = "fixture-secret-" + "0" * 32
    monkeypatch.setattr(apigw_lambda, "read_parameter", lambda _: secret)
    monkeypatch.setattr(apigw_lambda, "session_store", StaticSessionStore)
    monkeypatch.setenv("APP_AUTH_SSM_PARAMETER_NAME", "/mixroom/dev/app-auth")
    monkeypatch.setenv("APP_AUTH_ISSUER", "dev-issuer")
    monkeypatch.setenv("APP_AUTH_AUDIENCE", "dev-app")
    event = {"methodArn": "arn:aws:execute-api:region:123:api/staging/$connect", "headers": {}}
    for issuer, use, expected in [("prod", "access", "Deny"), ("dev-issuer", "id", "Deny"),
                                  ("dev-issuer", "access", "Allow")]:
        token = mint_token(secret, sub="dev-account", sid="dev-session", issuer=issuer,
                           audience="dev-app", token_use=use)
        event["headers"] = {"Authorization": f"Bearer {token}"}
        policy = apigw_lambda.authorizer(event, None)
        assert policy["policyDocument"]["Statement"][0]["Effect"] == expected
        if expected == "Allow":
            assert policy["context"]["sessionId"] == "dev-session"


class FakeConnections:
    def __init__(self):
        self.sent = []
        self.closed = []

    def post_to_connection(self, *, ConnectionId, Data):
        self.sent.append((ConnectionId, Data))

    def delete_connection(self, *, ConnectionId):
        self.closed.append(ConnectionId)


async def test_bridge_reuses_websocket_and_binds_hello_to_connect(monkeypatch):
    secret = "fixture-secret"
    expires = int(time.time()) + 120
    app = FastAPI()
    app.state.runtime = type("Runtime", (), {
        "verifier": TokenVerifier(secret, "mixroom-native-auth", "mixroom-app", StaticSessionStore()),
    })()
    client = FakeConnections()
    done = asyncio.Event()

    async def ws_endpoint(socket):
        await socket.accept()
        assert (await socket.receive_json())["type"] == "hello"
        await socket.send_text("a" * 100000)
        assert await socket.receive_text() == "edit-result"
        done.set()

    monkeypatch.setattr(apigw, "websocket_endpoint", ws_endpoint)
    bridge = apigw.ApiGatewayBridge(app, "", "secret", client=client)
    event = {"user": "one", "session": "session", "expires": expires}
    bridge.connect("fixture-connection", event)

    def hello(user):
        return json.dumps({"type": "hello", "access_token": mint_token(
            secret, sub=user, sid="session", extra={"exp": expires},
        )})

    await bridge.frame("fixture-connection", encode_message(hello("one"), 0)[0].decode())
    await bridge.frame("fixture-connection", encode_message("edit-result", 1)[0].decode())
    await asyncio.wait_for(done.wait(), 1)
    decoder = MessageDecoder()
    reconstructed = []
    for connection, chunk in client.sent:
        assert connection == "fixture-connection"
        reconstructed.extend(decoder.feed(chunk.decode()))
    assert reconstructed == ["a" * 100000]
    bridge.connect("mismatch-connection", event)
    with pytest.raises(HTTPException) as error:
        await bridge.frame("mismatch-connection", encode_message(hello("other"), 0)[0].decode())
    assert error.value.status_code == 400
    assert "mismatch-connection" in client.closed
    await bridge.close()
