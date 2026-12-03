"""Deployment probe for a disposable App API account. No model calls."""

import asyncio
import json
import os
import sys
from uuid import uuid4

import httpx
from websockets.asyncio.client import connect

from fake_daw.engine import FakeDaw


async def handshake(domain: str, token: str, expected: str, project: str) -> dict:
    async with connect(
        f"wss://{domain}/v1/ai/ws", host="127.0.0.1", port=443, proxy=None, open_timeout=10
    ) as ws:
        manifest = FakeDaw.demo_project().manifest()
        manifest["device_id"] = "staging-deploy-smoke"
        await ws.send(json.dumps({
            "type": "hello", "v": 1, "access_token": token, "project_id": project, "locale": "en",
            "capability_manifest": manifest, "resume": None,
        }))
        frame = json.loads(await asyncio.wait_for(ws.recv(), 10))
        if frame.get("type") != expected:
            raise ValueError(f"Expected WebSocket frame {expected}")
        if expected == "error" and frame.get("error", {}).get("code") != "unauthorized":
            raise ValueError("WebSocket did not reject an invalid session")
        return frame


async def main() -> None:
    try:
        secret = json.load(sys.stdin)
        base_url = os.environ["APP_API_BASE_URL"].rstrip("/")
        domain = os.environ["STAGING_DOMAIN"]
        project = f"staging-smoke-{uuid4()}"
        async with httpx.AsyncClient(base_url=base_url, timeout=12, trust_env=False) as client:
            login = (await client.post("/v1/auth/sign-in", json={
                "identifier": secret["email"], "password": secret["password"],
            })).raise_for_status().json()
            token = login["tokens"]["accessToken"]
            headers = {"Authorization": f"Bearer {token}"}
            try:
                result = (await client.get("/v1/entitlements/me", headers=headers)).raise_for_status().json()
                tier = result["tier"]
                if tier not in {"free", "starter", "producer", "studio", "education", "enterprise"}:
                    raise ValueError("Unexpected entitlement response")
                ready = await handshake(domain, token, "session.ready", project)
                if not all(character.isascii() and (character.isalnum() or character in "-_.") for character in token):
                    raise ValueError("Unexpected access token encoding")
                quota = await asyncio.create_subprocess_exec(
                    "curl", "-fsS", "--max-time", "10", "--resolve", f"{domain}:443:127.0.0.1",
                    "--config", "-", f"https://{domain}/v1/ai/me/quota",
                    stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE,
                    stderr=asyncio.subprocess.DEVNULL,
                )
                output, _ = await quota.communicate(f'header = "Authorization: Bearer {token}"\n'.encode())
                if quota.returncode or json.loads(output)["tier"] != tier:
                    raise ValueError("Gateway tier differs from App API")
                if ready.get("user_id") != login["user"]["userId"]:
                    raise ValueError("Gateway identity differs from App API")
                await handshake(domain, "invalid-token", "error", project)
            finally:
                (await client.post("/v1/auth/sign-out", headers=headers, json={})).raise_for_status()
            await handshake(domain, token, "error", project)
    except Exception as exc:
        # Auth failures can include request/response data. Emit only the class.
        raise SystemExit(f"Staging App API/WSS smoke failed ({type(exc).__name__})") from None
    print("TLS WebSocket, App API login, entitlement, invalid and revoked session checks passed")


if __name__ == "__main__":
    asyncio.run(main())
