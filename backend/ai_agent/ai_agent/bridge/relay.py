"""Redis plumbing between gateway replicas and workers (PLAN.md §2, §6).

Channels / keys
  session:{session_id}        pub/sub, worker -> gateway: frames to forward to the client
  reply:{session_id}          pub/sub, gateway -> worker: client replies (command.result, query.result, job.status)
  outbox:{run_id}             list, unacknowledged outbound frames for resume replay (TTL 24h)
  cancel:{run_id}             string flag set by the gateway on run.cancel
  digest:{session_id}         latest state_digest reported by the client
  session_meta:{session_id}   hash: user_id, project_id, manifest_hash, locale
  jobs:chat | jobs:quick | jobs:goal   streams consumed by workers (consumer group "workers")
"""
from __future__ import annotations

import json
from typing import Any

from redis.asyncio import Redis

OUTBOX_TTL_SECONDS = 24 * 3600
SESSION_TTL_SECONDS = 24 * 3600


def session_channel(session_id: str) -> str:
    return f"session:{session_id}"


def reply_channel(session_id: str) -> str:
    return f"reply:{session_id}"


def outbox_key(run_id: str) -> str:
    return f"outbox:{run_id}"


def cancel_key(run_id: str) -> str:
    return f"cancel:{run_id}"


def digest_key(session_id: str) -> str:
    return f"digest:{session_id}"


def session_meta_key(session_id: str) -> str:
    return f"session_meta:{session_id}"


async def publish_to_client(redis: Redis, session_id: str, frame: dict[str, Any], *, run_id: str | None = None, track: bool = False) -> None:
    """Worker side: send a frame to whichever gateway holds the socket. `track` keeps it in the
    run's outbox until the client acknowledges (used for command.exec_batch and ask.user)."""
    data = json.dumps(frame, separators=(",", ":"))
    if track and run_id:
        pipe = redis.pipeline()
        pipe.rpush(outbox_key(run_id), data)
        pipe.expire(outbox_key(run_id), OUTBOX_TTL_SECONDS)
        await pipe.execute()
    await redis.publish(session_channel(session_id), data)


async def acknowledge(redis: Redis, run_id: str, frame_id_field: str, frame_id: str) -> None:
    """Remove the outbox entry whose `frame_id_field` equals `frame_id` (e.g. batch_id, question_id)."""
    key = outbox_key(run_id)
    items = await redis.lrange(key, 0, -1)
    for raw in items:
        try:
            frame = json.loads(raw)
        except json.JSONDecodeError:
            continue
        if frame.get(frame_id_field) == frame_id:
            await redis.lrem(key, 1, raw)


async def pending_outbox(redis: Redis, run_id: str) -> list[dict[str, Any]]:
    return [json.loads(raw) for raw in await redis.lrange(outbox_key(run_id), 0, -1)]


async def publish_reply(redis: Redis, session_id: str, frame: dict[str, Any]) -> None:
    """Gateway side: forward a client reply to the worker waiting on it."""
    await redis.publish(reply_channel(session_id), json.dumps(frame, separators=(",", ":")))


async def set_cancel(redis: Redis, run_id: str) -> None:
    await redis.set(cancel_key(run_id), "1", ex=SESSION_TTL_SECONDS)


async def is_cancelled(redis: Redis, run_id: str) -> bool:
    return bool(await redis.exists(cancel_key(run_id)))


async def set_digest(redis: Redis, session_id: str, digest: str) -> None:
    await redis.set(digest_key(session_id), digest, ex=SESSION_TTL_SECONDS)


async def get_digest(redis: Redis, session_id: str) -> str | None:
    value = await redis.get(digest_key(session_id))
    return value.decode() if isinstance(value, bytes) else value


async def set_session_meta(redis: Redis, session_id: str, meta: dict[str, str]) -> None:
    pipe = redis.pipeline()
    pipe.hset(session_meta_key(session_id), mapping=meta)
    pipe.expire(session_meta_key(session_id), SESSION_TTL_SECONDS)
    await pipe.execute()


async def get_session_meta(redis: Redis, session_id: str) -> dict[str, str]:
    raw = await redis.hgetall(session_meta_key(session_id))
    return {(k.decode() if isinstance(k, bytes) else k): (v.decode() if isinstance(v, bytes) else v) for k, v in raw.items()}


async def enqueue_job(redis: Redis, stream: str, job: dict[str, Any]) -> str:
    """Append a job to a stream. Jobs are flat string maps; nested data is JSON-encoded under 'payload'."""
    entry = {"kind": job["kind"], "run_id": job["run_id"], "session_id": job["session_id"], "payload": json.dumps(job.get("payload", {}))}
    msg_id = await redis.xadd(stream, entry, maxlen=100_000, approximate=True)
    return msg_id.decode() if isinstance(msg_id, bytes) else msg_id


async def ensure_group(redis: Redis, stream: str, group: str = "workers") -> None:
    try:
        await redis.xgroup_create(stream, group, id="0", mkstream=True)
    except Exception as e:  # BUSYGROUP = already exists
        if "BUSYGROUP" not in str(e):
            raise


def decode_job(fields: dict[Any, Any]) -> dict[str, Any]:
    out = {(k.decode() if isinstance(k, bytes) else k): (v.decode() if isinstance(v, bytes) else v) for k, v in fields.items()}
    out["payload"] = json.loads(out.get("payload") or "{}")
    return out
