"""Redis plumbing between gateway replicas and workers (PLAN.md §2, §6).

Channels / keys
  session:{session_id}        pub/sub, worker -> gateway: frames to forward to the client
  reply:run:{run_id}          pub/sub, gateway -> worker: client replies (command.result, query.result) for a run
  run_session:{run_id}        current session for a run (updated on reconnect so workers follow the client)
  frame_run:{batch|query_id}  which run a pending batch/query belongs to (gateway routes replies by it)
  outbox:{run_id}             list, unacknowledged outbound frames for resume replay (TTL 24h)
  cancel:{run_id}             string flag set by the gateway on run.cancel
  digest:{session_id}         latest state_digest reported by the client
  session_meta:{session_id}   hash: user_id, project_id, manifest_hash, locale
  turn:{user_id}:{conversation_id}  run_id of the turn that owns this chat right now
  jobs:agent                  stream consumed by workers (consumer group "workers")
"""
from __future__ import annotations

import json
import time
from typing import Any

from redis.asyncio import Redis

OUTBOX_TTL_SECONDS = 24 * 3600
SESSION_TTL_SECONDS = 24 * 3600


def session_channel(session_id: str) -> str:
    return f"session:{session_id}"


def reply_channel(run_id: str) -> str:
    return f"reply:run:{run_id}"


def run_session_key(run_id: str) -> str:
    return f"run_session:{run_id}"


def frame_run_key(frame_id: str) -> str:
    return f"frame_run:{frame_id}"


def outbox_key(run_id: str) -> str:
    return f"outbox:{run_id}"


def cancel_key(run_id: str) -> str:
    return f"cancel:{run_id}"


def digest_key(session_id: str) -> str:
    return f"digest:{session_id}"


def session_meta_key(session_id: str) -> str:
    return f"session_meta:{session_id}"


def turn_key(user_id: str, conversation_id: str) -> str:
    return f"turn:{user_id}:{conversation_id}"


async def claim_turn(redis: Redis, user_id: str, conversation_id: str, run_id: str, *, ttl_seconds: int) -> str | None:
    """Take the chat for run_id. Returns the run that already holds it, or None when it was free."""
    key = turn_key(user_id, conversation_id)
    if await redis.set(key, run_id, nx=True, ex=ttl_seconds):
        return None
    value = await redis.get(key)
    return value.decode() if isinstance(value, bytes) else value


async def take_turn(redis: Redis, user_id: str, conversation_id: str, run_id: str, *, ttl_seconds: int) -> None:
    await redis.set(turn_key(user_id, conversation_id), run_id, ex=ttl_seconds)


async def release_turn(redis: Redis, user_id: str, conversation_id: str | None, run_id: str) -> None:
    if not conversation_id:
        return
    key = turn_key(user_id, conversation_id)
    value = await redis.get(key)
    held = value.decode() if isinstance(value, bytes) else value
    if held == run_id:
        await redis.delete(key)


async def publish_to_client(redis: Redis, session_id: str, frame: dict[str, Any] | None = None, *, run_id: str | None = None, track: bool = False) -> None:
    """Worker side: send a frame to whichever gateway holds the client's socket. When `run_id` is
    given the current session for that run is looked up first, so a client that reconnected (new
    session id) still receives the frame. `track` keeps it in the run's outbox until the client
    acknowledges (used for command.exec_batch and ask.user); batch/query ids are mapped to the run
    so the gateway can route the reply."""
    assert frame is not None
    data = json.dumps(frame, separators=(",", ":"))
    target = session_id
    if run_id:
        current = await get_run_session(redis, run_id)
        if current:
            target = current
        frame_id = frame.get("batch_id") or frame.get("query_id")
        if frame_id:
            await redis.set(frame_run_key(frame_id), run_id, ex=OUTBOX_TTL_SECONDS)
    if track and run_id:
        pipe = redis.pipeline()
        pipe.rpush(outbox_key(run_id), data)
        pipe.expire(outbox_key(run_id), OUTBOX_TTL_SECONDS)
        await pipe.execute()
    await redis.publish(session_channel(target), data)


async def set_run_session(redis: Redis, run_id: str, session_id: str) -> None:
    await redis.set(run_session_key(run_id), session_id, ex=SESSION_TTL_SECONDS)


async def get_run_session(redis: Redis, run_id: str) -> str | None:
    value = await redis.get(run_session_key(run_id))
    return value.decode() if isinstance(value, bytes) else value


async def run_for_frame(redis: Redis, frame_id: str) -> str | None:
    value = await redis.get(frame_run_key(frame_id))
    return value.decode() if isinstance(value, bytes) else value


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


async def publish_reply(redis: Redis, frame: dict[str, Any]) -> bool:
    """Gateway side: forward a client reply to the worker waiting on it. Returns False when the
    batch/query is unknown (expired or never issued)."""
    frame_id = frame.get("batch_id") or frame.get("query_id")
    run_id = await run_for_frame(redis, frame_id) if frame_id else None
    if not run_id:
        return False
    await redis.publish(reply_channel(run_id), json.dumps(frame, separators=(",", ":")))
    return True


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
    entry = {
        "kind": job["kind"], "run_id": job["run_id"], "session_id": job["session_id"],
        "payload": json.dumps(job.get("payload", {})), "enqueued_at": f"{time.time():.3f}",
    }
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
