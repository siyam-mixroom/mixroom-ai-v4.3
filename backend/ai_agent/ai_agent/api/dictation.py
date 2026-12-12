"""Transcribe one bounded microphone take independently of chat runs."""

from __future__ import annotations

import asyncio
import math
import struct
import time
from hashlib import sha256
from typing import Annotated
from uuid import UUID

import httpx
from fastapi import APIRouter, Depends, Header, HTTPException, Request, Response
from redis.exceptions import RedisError

from ..auth import Principal
from ..config import get_settings
from ..observability.logging import get_logger
from .deps import Runtime, current_principal, runtime

router = APIRouter(prefix="/v1/ai/dictation")
log = get_logger("dictation")
MAX_BYTES = 3_000_000
BYTES_PER_SECOND = 32_000
# Only counters and opaque request IDs go to Redis. Admission precedes provider dispatch.
_RESERVE = """
if redis.call('EXISTS', KEYS[1]) == 1 then return 409 end
if tonumber(redis.call('GET', KEYS[2]) or 0) >= 12 or
   tonumber(redis.call('GET', KEYS[3]) or 0) + tonumber(ARGV[1]) > 900 then return 429 end
redis.call('SET', KEYS[1], 'reserved', 'EX', 86400)
if redis.call('INCR', KEYS[2]) == 1 then redis.call('EXPIRE', KEYS[2], 60) end
if redis.call('INCRBY', KEYS[3], ARGV[1]) == tonumber(ARGV[1]) then redis.call('EXPIRE', KEYS[3], 86400) end
return 200
"""


def recorded_seconds(audio: bytes | bytearray) -> int:
    # The native clients send canonical PCM WAV. Verify lengths independently
    # of client metadata so a short header cannot hide extra billable audio.
    if len(audio) < 46:
        raise HTTPException(422, "invalid_audio")
    riff, size, wave, fmt, width, codec, channels, rate, speed, align, bits, data, length = struct.unpack_from(
        "<4sI4s4sIHHIIHH4sI", audio
    )
    if (riff, wave, fmt, data) != (b"RIFF", b"WAVE", b"fmt ", b"data") or (
        width,
        codec,
        channels,
        rate,
        speed,
        align,
        bits,
    ) != (16, 1, 1, 16000, BYTES_PER_SECOND, 2, 16):
        raise HTTPException(422, "invalid_audio")
    if size != len(audio) - 8 or length != len(audio) - 44 or length % 2:
        raise HTTPException(422, "invalid_audio")
    if length > 90 * BYTES_PER_SECOND:
        raise HTTPException(413, "audio_too_long")
    if not any(memoryview(audio)[44:]):
        raise HTTPException(422, "no_speech")
    return math.ceil(length / BYTES_PER_SECOND)


async def transcribe(audio: bytes, key: str) -> str:
    try:
        async with asyncio.timeout(40), httpx.AsyncClient(timeout=35.0) as client:
            result = await client.post(
                "https://api.openai.com/v1/audio/transcriptions",
                headers={"Authorization": f"Bearer {key}"},
                files={"file": ("dictation.wav", audio, "audio/wav")},
                data={
                    "model": "gpt-transcribe",
                    "prompt": "Mixroom music production. Vocabulary: LUFS, dBTP, MIDI, BPM, lo-fi, arpeggio.",
                },
            )
            result.raise_for_status()
            value = result.json()
    except (httpx.HTTPError, TimeoutError, ValueError):
        raise HTTPException(503, "transcription_unavailable") from None
    transcript = value.get("text") if isinstance(value, dict) else None
    if not isinstance(transcript, str) or not transcript.strip():
        raise HTTPException(422, "no_speech")
    return transcript.strip()


@router.post("/transcriptions")
async def create_transcription(
    request: Request,
    response: Response,
    idempotency_key: Annotated[UUID, Header()],
    principal: Principal = Depends(current_principal),
    rt: Runtime = Depends(runtime),
):
    settings = get_settings()
    if not settings.dictation_enabled:
        raise HTTPException(404, "dictation_disabled")
    if not settings.openai_api_key:
        raise HTTPException(503, "transcription_unavailable")
    if request.headers.get("content-type", "").split(";")[0].strip().lower() != "audio/wav":
        raise HTTPException(415, "expected_wav")
    if (length := request.headers.get("content-length")) and (
        not length.isdecimal() or len(length) > 8 or int(length) > MAX_BYTES
    ):
        raise HTTPException(413, "audio_too_large")
    audio = bytearray()
    try:
        async with asyncio.timeout(20):
            async for chunk in request.stream():
                if len(audio) + len(chunk) > MAX_BYTES:
                    raise HTTPException(413, "audio_too_large")
                audio.extend(chunk)
    except TimeoutError:
        raise HTTPException(408, "upload_timeout") from None
    seconds = recorded_seconds(audio)
    user = sha256(principal.user_id.encode()).hexdigest()
    prefix = f"dictation:{{{user}}}"
    try:
        status = await rt.redis.eval(
            _RESERVE, 3, f"{prefix}:{idempotency_key}", f"{prefix}:rate", f"{prefix}:seconds", seconds
        )
    except RedisError:
        raise HTTPException(503, "admission_unavailable") from None
    if status != 200:
        log.info("dictation.rejected", status=status)
        raise HTTPException(status, "duplicate_recording" if status == 409 else "dictation_limit")
    start = time.monotonic()
    try:
        transcript = await transcribe(bytes(audio), settings.openai_api_key)
    except HTTPException as exc:
        log.info("dictation.failed", status=exc.status_code, seconds=seconds)
        raise
    log.info("dictation.completed", seconds=seconds, latency_ms=round(1000 * (time.monotonic() - start)))
    response.headers["Cache-Control"] = "no-store"
    return {"text": transcript}
