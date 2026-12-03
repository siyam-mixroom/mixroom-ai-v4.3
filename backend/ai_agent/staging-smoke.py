"""Authenticated staging WSS probe using a disposable dev App API account."""

import asyncio
import json
import sys
from uuid import uuid4

import httpx
from websockets.asyncio.client import connect

from ai_agent.bridge.apigw_wire import MessageDecoder, encode_message
from fake_daw.engine import FakeDaw


async def main() -> None:
    try:
        secret = json.load(sys.stdin)
        app_api, socket_url = sys.argv[1:]
        async with httpx.AsyncClient(base_url=app_api, timeout=12, trust_env=False) as client:
            result = (await client.post("/v1/auth/sign-in", json={
                "identifier": secret["email"], "password": secret["password"],
            })).raise_for_status().json()
            token = result["tokens"]["accessToken"]
            auth = {"Authorization": f"Bearer {token}"}
            try:
                entitlement = (await client.get("/v1/entitlements/me", headers=auth)).raise_for_status().json()
                if entitlement.get("tier") not in {"free", "starter", "producer", "studio", "education", "enterprise"}:
                    raise ValueError("Unexpected dev entitlement")
                hello = {
                    "type": "hello", "v": 1, "access_token": token, "project_id": f"staging-smoke-{uuid4()}",
                    "locale": "en", "capability_manifest": FakeDaw.demo_project().manifest(), "replay": True,
                }
                decoder = MessageDecoder()
                async with connect(socket_url, additional_headers=auth, proxy=None, open_timeout=10) as ws:
                    for part in encode_message(json.dumps(hello), 0):
                        await ws.send(part.decode())
                    async with asyncio.timeout(12):
                        while not (frames := decoder.feed(await ws.recv(decode=True))):
                            pass
                    ready = json.loads(frames[0])
                    if (ready.get("type"), ready.get("user_id"), ready.get("replay")) != (
                        "session.ready", result["user"]["userId"], True,
                    ):
                        raise ValueError("Unexpected WebSocket session")
            finally:
                (await client.post("/v1/auth/sign-out", headers=auth, json={})).raise_for_status()
    except Exception as exc:
        raise SystemExit(f"Staging authenticated WSS probe failed ({type(exc).__name__})") from None
    print("Dev App API login, entitlements, and authenticated V4 WSS passed")


if __name__ == "__main__":
    asyncio.run(main())
