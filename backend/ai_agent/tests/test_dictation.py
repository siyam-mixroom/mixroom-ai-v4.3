import asyncio
import io
import wave
from unittest.mock import AsyncMock
from uuid import uuid4

import fakeredis.aioredis
import httpx
import pytest
from fastapi import FastAPI, HTTPException
from redis.exceptions import ConnectionError as RedisConnectionError

from ai_agent.api import dictation
from ai_agent.api.deps import Runtime
from ai_agent.auth import Principal
from ai_agent.config import Settings

URL = "/v1/ai/dictation/transcriptions"


def wav(seconds=1, sample=b"\x01\x00", rate=16000, channels=1):
    buf = io.BytesIO()
    with wave.open(buf, "wb") as w:
        w.setparams((channels, 2, rate, 0, "NONE", "not compressed"))
        w.writeframes(sample * (rate * seconds * channels))
    return buf.getvalue()


@pytest.fixture
async def gateway(monkeypatch):
    settings = Settings(_env_file=None, dictation_enabled=True, openai_api_key="unit-test")
    monkeypatch.setattr(dictation, "get_settings", lambda: settings)
    provider = AsyncMock(return_value="피아노를 add at 90 BPM.")
    monkeypatch.setattr(dictation, "transcribe", provider)
    redis = fakeredis.aioredis.FakeRedis()
    app = FastAPI()
    app.include_router(dictation.router)
    verifier = AsyncMock()
    verifier.verify.return_value = Principal("user", "session", None, None, "id", 0, {})
    app.state.runtime = Runtime(redis, verifier, None, None, "test")
    async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test") as client:
        yield client, provider, redis, settings
    await redis.aclose()


def headers():
    return {"Content-Type": "audio/wav", "Authorization": "Bearer local-test", "Idempotency-Key": str(uuid4())}


@pytest.mark.asyncio
async def test_auth_disabled_and_format(gateway):
    client, provider, _, cfg = gateway
    h = headers()
    cfg.dictation_enabled = False
    assert (await client.post(URL, content=wav(), headers=h)).status_code == 404
    cfg.dictation_enabled = True
    assert (
        await client.post(URL, content=wav(), headers={k: v for k, v in h.items() if k != "Authorization"})
    ).status_code == 401
    assert (await client.post(URL, content=wav(), headers={**h, "Content-Type": "audio/mpeg"})).status_code == 415
    assert (await client.post(URL, content=wav(), headers={**h, "Idempotency-Key": "bad"})).status_code == 422
    for data in (wav(sample=b"\x00\x00"), wav(rate=8000), wav(channels=2), wav()[:-2], b"bad"):
        assert (await client.post(URL, content=data, headers=h)).status_code == 422
    assert (await client.post(URL, content=wav(91), headers=h)).status_code == 413

    async def chunks():
        yield bytes(1_500_001)
        yield bytes(1_500_001)

    assert (await client.post(URL, content=chunks(), headers=h)).status_code == 413
    provider.assert_not_awaited()


@pytest.mark.asyncio
async def test_racing_duplicate_dispatches_once_and_stores_no_content(gateway):
    client, provider, redis, _ = gateway
    h = headers()
    responses = await asyncio.gather(*(client.post(URL, headers=h, content=wav()) for _ in range(2)))
    assert sorted(r.status_code for r in responses) == [200, 409]
    ok = next(r for r in responses if r.status_code == 200)
    assert ok.json() == {"text": "피아노를 add at 90 BPM."}
    assert ok.headers["cache-control"] == "no-store"
    provider.assert_awaited_once_with(wav(), "unit-test")
    assert sorted(await redis.mget(await redis.keys("*"))) == [b"1", b"1", b"reserved"]


@pytest.mark.asyncio
@pytest.mark.parametrize(("count", "seconds"), [(12, 1), (10, 90)])
async def test_account_limits(gateway, count, seconds):
    client, provider, _, _ = gateway
    audio = wav(seconds)
    for _ in range(count):
        assert (await client.post(URL, headers=headers(), content=audio)).status_code == 200
    assert (await client.post(URL, headers=headers(), content=audio)).status_code == 429
    assert provider.await_count == count


@pytest.mark.asyncio
async def test_provider_failure_is_not_redispatched(gateway):
    client, provider, _, _ = gateway
    provider.side_effect = HTTPException(503, "transcription_unavailable")
    h = headers()
    assert (await client.post(URL, headers=h, content=wav())).status_code == 503
    assert (await client.post(URL, headers=h, content=wav())).status_code == 409
    provider.assert_awaited_once()


@pytest.mark.asyncio
async def test_unavailable_admission_never_calls_provider(gateway, monkeypatch):
    client, provider, redis, _ = gateway
    monkeypatch.setattr(redis, "eval", AsyncMock(side_effect=RedisConnectionError()))
    assert (await client.post(URL, headers=headers(), content=wav())).status_code == 503
    provider.assert_not_awaited()


@pytest.mark.asyncio
@pytest.mark.parametrize(
    ("status", "payload", "expected"),
    [
        (200, {"text": "  킥 at 90 BPM  "}, "킥 at 90 BPM"),
        (200, {"text": ""}, 422),
        (429, {"error": "provider detail"}, 503),
    ],
)
async def test_upstream_multipart_and_sanitized_response(monkeypatch, status, payload, expected):
    client_class = httpx.AsyncClient
    requests = []

    def handle(request):
        requests.append(request)
        return httpx.Response(status, json=payload)

    monkeypatch.setattr(
        dictation.httpx, "AsyncClient", lambda **kw: client_class(transport=httpx.MockTransport(handle), **kw)
    )
    audio = wav()
    if isinstance(expected, int):
        with pytest.raises(HTTPException) as error:
            await dictation.transcribe(audio, "fixture")
        assert error.value.status_code == expected
        assert "provider detail" not in str(error.value.detail)
    else:
        assert await dictation.transcribe(audio, "fixture") == expected
    assert len(requests) == 1
    sent = requests[0]
    assert sent.url == "https://api.openai.com/v1/audio/transcriptions"
    assert sent.headers["authorization"] == "Bearer fixture"
    assert "multipart/form-data" in sent.headers["content-type"]
    assert audio in sent.content and b"gpt-transcribe" in sent.content
