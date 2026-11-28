"""Redis plumbing between gateway replicas and workers (PLAN.md §2, §6).

Channels / keys
  session:{session_id}        pub/sub, worker -> gateway: frames to forward to the client
  operation/result:{run_id}:{id}  request and immutable first receipt
  events:{run_id}             bounded stream of replayable events
  run_session:{run_id}        current session for a run (updated on reconnect so workers follow the client)
  frame_run:{batch|query_id}  which run a pending batch/query belongs to (gateway routes replies by it)
  outbox:{run_id}             list, unacknowledged outbound frames for resume replay (TTL 24h)
  cancel:{run_id}             string flag set by the gateway on run.cancel
  digest:{session_id}         latest state_digest reported by the client
  turn:{user_id}:{conversation_id}  run_id of the turn that owns this chat right now
  queued:{run_id}             stream entry ID for a queued request
  jobs:agent                  stream consumed by workers (consumer group "workers")
"""
from __future__ import annotations

import json
import time
from typing import Any

from redis.asyncio import Redis
from redis.exceptions import WatchError
from redis.typing import EncodableT, FieldT

OUTBOX_TTL_SECONDS = 24 * 3600
SESSION_TTL_SECONDS = 24 * 3600
MAX_QUEUED_JOBS = 2048


class QueueFull(Exception):
    pass


def session_channel(session_id: str) -> str:
    return f"session:{session_id}"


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


def turn_key(user_id: str, conversation_id: str) -> str:
    return f"turn:{user_id}:{conversation_id}"


def conversation_scope(project_id: str, conversation_id: str | None) -> str:
    return json.dumps([project_id, conversation_id], separators=(",", ":"))


async def claim_turn(redis: Redis, user_id: str, conversation_id: str, run_id: str, *, ttl_seconds: int) -> str | None:
    """Take the chat for run_id. Returns the run that already holds it, or None when it was free."""
    key = turn_key(user_id, conversation_id)
    if await redis.set(key, run_id, nx=True, ex=ttl_seconds):
        return None
    value = await redis.get(key)
    return value.decode() if isinstance(value, bytes) else value


async def take_turn(redis: Redis, user_id: str, conversation_id: str, run_id: str, *, holder: str, ttl_seconds: int) -> bool:
    return await _replace_turn(redis, turn_key(user_id, conversation_id), holder, run_id, ttl_seconds)


async def release_turn(redis: Redis, user_id: str, conversation_id: str | None, run_id: str) -> None:
    if not conversation_id:
        return
    await _replace_turn(redis, turn_key(user_id, conversation_id), run_id, None, 0)


def _decode(raw: bytes | str | None) -> str | None:
    return raw.decode() if isinstance(raw, bytes) else raw


async def _replace_turn(redis: Redis, key: str, holder: str, replacement: str | None, ttl: int) -> bool:
    async with redis.pipeline() as pipe:
        try:
            await pipe.watch(key)
            if _decode(await pipe.get(key)) != holder:
                return False
            pipe.multi()
            if replacement is None:
                pipe.delete(key)
            else:
                pipe.set(key, replacement, ex=ttl)
            await pipe.execute()
            return True
        except WatchError:
            return False


def _operation_key(run_id: str, frame_id: str) -> str:
    return f"operation:{run_id}:{frame_id}"


def _result_key(run_id: str, frame_id: str) -> str:
    return f"result:{run_id}:{frame_id}"


async def operation_result(redis: Redis, run_id: str, frame_id: str) -> dict[str, Any] | None:
    value = await redis.get(_result_key(run_id, frame_id))
    return json.loads(value) if value else None


def _receipt_signal(run_id: str, frame_id: str) -> str:
    return f"receipt_ready:{run_id}:{frame_id}"


async def wait_for_receipt(redis: Redis, run_id: str, frame_id: str) -> None:
    await redis.blpop(_receipt_signal(run_id, frame_id), timeout=0.25)


def event_key(run_id: str) -> str:
    return f"events:{run_id}"


def replayable(frame: dict[str, Any]) -> bool:
    return frame.get("type") in {"command.exec_batch", "query.exec", "ask.user", "assistant.done"} or (
        frame.get("type") == "error" and bool(frame.get("run_id"))
    ) or (frame.get("type") == "run.status" and frame.get("state") in {"done", "failed", "cancelled"})


async def publish_to_client(redis: Redis, session_id: str, frame: dict[str, Any] | None = None, *,
                            run_id: str | None = None, track: bool = False, delivery_seconds: float | None = None,
                            lease: str | None = None) -> bool:
    """Worker side: send a frame to whichever gateway holds the client's socket. When `run_id` is
    given the current session for that run is looked up first, so a client that reconnected (new
    session id) still receives the frame. `track` keeps it in the run's outbox until the client
    acknowledges (used for command.exec_batch and ask.user); batch/query ids are mapped to the run
    so the gateway can route the reply."""
    assert frame is not None
    data = json.dumps(frame, separators=(",", ":"), allow_nan=False)
    target = session_id
    if run_id:
        frame_id = frame.get("batch_id") or frame.get("query_id") or frame.get("question_id")
        if replayable(frame):
            saved = await _save_event(redis, run_id, frame, data, frame_id, track=track, delivery_seconds=delivery_seconds, lease=lease)
            if saved != "new":
                return saved == "known"
        target = await get_run_session(redis, run_id) or session_id
    await redis.publish(session_channel(target), data)
    return True


async def _save_event(redis: Redis, run_id: str, frame: dict[str, Any], data: str, frame_id: str | None, *,
                      track: bool, delivery_seconds: float | None, lease: str | None) -> str:
    events = event_key(run_id)
    operation = _operation_key(run_id, frame_id) if frame_id else None
    cancel = cancel_key(run_id)
    async with redis.pipeline() as pipe:
        while True:
            try:
                await pipe.watch(cancel, lease_key(run_id), *([operation] if operation else []))
                if lease is not None and _decode(await pipe.get(lease_key(run_id))) != lease:
                    return "lease_lost"
                if frame.get("type") != "run.status" and await pipe.exists(cancel):
                    return "cancelled"
                if operation and (existing := await pipe.get(operation)):
                    return "known" if json.loads(existing)["frame"] == frame else "conflict"
                pipe.multi()
                pipe.xadd(events, {"frame": data}, maxlen=512, approximate=False)
                pipe.expire(events, OUTBOX_TTL_SECONDS)
                if operation and frame_id:
                    expires_at = time.time() + delivery_seconds if delivery_seconds is not None else None
                    pipe.set(operation, json.dumps({"frame": frame, "expires_at": expires_at, "lease": lease}), ex=OUTBOX_TTL_SECONDS)
                    pipe.set(frame_run_key(frame_id), run_id, ex=OUTBOX_TTL_SECONDS)
                if track:
                    pipe.rpush(outbox_key(run_id), data)
                    pipe.expire(outbox_key(run_id), OUTBOX_TTL_SECONDS)
                await pipe.execute()
                return "new"
            except WatchError:
                continue


async def delivery_window(redis: Redis, run_id: str, frame: dict[str, Any]) -> tuple[bool, int | None]:
    frame_id = frame.get("batch_id") or frame.get("query_id") or frame.get("question_id")
    if not frame_id:
        return True, None
    if await is_cancelled(redis, run_id) or await operation_result(redis, run_id, frame_id):
        return False, None
    raw = await redis.get(_operation_key(run_id, frame_id))
    if not raw:
        return False, None
    operation = json.loads(raw)
    lease = operation.get("lease")
    if lease and frame["type"] != "ask.user" and lease != _decode(await redis.get(lease_key(run_id))):
        return False, None
    deadline = operation["expires_at"]
    if deadline is None:
        return True, None
    remaining = int((deadline - time.time()) * 1000)
    return remaining > 0, max(0, remaining)


async def deliverable(redis: Redis, run_id: str, frame: dict[str, Any]) -> bool:
    return (await delivery_window(redis, run_id, frame))[0]


async def read_events(redis: Redis, run_id: str, cursor: str) -> list[tuple[str, dict[str, Any]]]:
    batches = await redis.xread({event_key(run_id): cursor}, count=32)
    if not isinstance(batches, list):
        return []
    return [(str(_decode(event_id)), json.loads(fields.get(b"frame") or fields["frame"]))
            for _, entries in batches for event_id, fields in entries]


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
            await redis.lrem(key, 1, _decode(raw) or "")


async def pending_outbox(redis: Redis, run_id: str) -> list[dict[str, Any]]:
    return [json.loads(raw) for raw in await redis.lrange(outbox_key(run_id), 0, -1)]


async def publish_reply(redis: Redis, frame: dict[str, Any], *, session_id: str | None = None,
                        expected_run_id: str | None = None, resume_stream: str | None = None) -> bool:
    """Store the first reply only. An accepted answer and its resume job commit together."""
    frame_id = frame.get("batch_id") or frame.get("query_id") or frame.get("question_id")
    if not isinstance(frame_id, str) or not frame_id:
        return False
    run_id = expected_run_id or await run_for_frame(redis, frame_id)
    if not run_id:
        return False
    operation = _operation_key(run_id, frame_id)
    result = _result_key(run_id, frame_id)
    target = run_session_key(run_id)
    data = json.dumps(frame, separators=(",", ":"), allow_nan=False)
    async with redis.pipeline() as pipe:
        while True:
            try:
                await pipe.watch(target, operation, result, cancel_key(run_id), *([resume_stream] if resume_stream else []))
                if session_id is not None and _decode(await pipe.get(target)) != session_id:
                    return False
                raw = await pipe.get(operation)
                if not raw:
                    return False
                request = json.loads(raw)["frame"]
                valid = {
                    "command.exec_batch": {"command.result", "job.status"},
                    "query.exec": {"query.result"},
                    "ask.user": {"user.choice"},
                }
                if frame["type"] not in valid.get(request["type"], set()):
                    return False
                if frame["type"] == "user.choice" and await pipe.exists(cancel_key(run_id)):
                    return False
                if frame["type"] == "command.result" and frame.get("ok"):
                    requested_ids = [command["command_id"] for command in request["commands"]]
                    receipt_ids = [receipt["command_id"] for receipt in frame.get("receipts", []) if receipt.get("ok")]
                    if receipt_ids != requested_ids or not frame.get("state_digest"):
                        return False
                previous = await pipe.get(result)
                if previous:
                    saved = json.loads(previous)
                    return all(saved.get(key) == value for key, value in frame.items() if key != "duplicate")
                if frame["type"] == "job.status":
                    return True
                if resume_stream and await pipe.xlen(resume_stream) >= MAX_QUEUED_JOBS:
                    raise QueueFull
                pipe.multi()
                pipe.set(result, data, ex=OUTBOX_TTL_SECONDS)
                if frame["type"] in ("command.result", "query.result"):
                    signal = _receipt_signal(run_id, frame_id)
                    pipe.rpush(signal, "1")
                    pipe.expire(signal, OUTBOX_TTL_SECONDS)
                if resume_stream and frame["type"] == "user.choice":
                    pipe.xadd(resume_stream, _job_entry({
                        "kind": "resume", "run_id": run_id, "session_id": session_id,
                        "payload": {"question_id": frame_id, "answer": frame["answer"]},
                    }))
                await pipe.execute()
                return True
            except WatchError:
                continue
    return True


async def set_cancel(redis: Redis, run_id: str) -> None:
    await redis.set(cancel_key(run_id), "1", ex=SESSION_TTL_SECONDS)


def lease_key(run_id: str) -> str:
    return f"worker_lease:{run_id}"


async def renew_lease(redis: Redis, run_id: str, lease: str, ttl: int) -> bool:
    return await _replace_turn(redis, lease_key(run_id), lease, lease, ttl)


async def release_lease(redis: Redis, run_id: str, lease: str) -> None:
    await _replace_turn(redis, lease_key(run_id), lease, None, 0)


async def is_cancelled(redis: Redis, run_id: str) -> bool:
    return bool(await redis.exists(cancel_key(run_id)))


async def set_digest(redis: Redis, session_id: str, digest: str) -> None:
    await redis.set(digest_key(session_id), digest, ex=SESSION_TTL_SECONDS)


async def get_digest(redis: Redis, session_id: str) -> str | None:
    value = await redis.get(digest_key(session_id))
    return value.decode() if isinstance(value, bytes) else value


async def enqueue_job(redis: Redis, stream: str, job: dict[str, Any]) -> str:
    """Append a job to a stream. Jobs are flat string maps; nested data is JSON-encoded under 'payload'."""
    msg_id = await redis.xadd(stream, _job_entry(job))
    return msg_id.decode() if isinstance(msg_id, bytes) else msg_id


_ENQUEUE_TURN = """
local stream, marker = KEYS[1], KEYS[2]
local ttl, limit, run_id, job_kind = tonumber(ARGV[1]), tonumber(ARGV[2]), ARGV[3], ARGV[4]
local function belongs_to_turn(entry)
    local fields = entry[2]
    local kind, owner
    for i = 1, #fields, 2 do
        if fields[i] == 'kind' then kind = fields[i + 1] end
        if fields[i] == 'run_id' then owner = fields[i + 1] end
    end
    return kind == job_kind and owner == run_id
end
local known_id = redis.call('GET', marker)
if known_id then
    local first, last = known_id, known_id
    if not string.match(known_id, '^%d+%-%d+$') then
        -- A previous gateway stored only a marker, without the entry ID.
        first, last = '-', '+'
    end
    for _, entry in ipairs(redis.call('XRANGE', stream, first, last)) do
        if belongs_to_turn(entry) then
            if known_id ~= entry[1] then
                redis.call('SET', marker, entry[1], 'EX', ttl)
            end
            return
        end
    end
end
if redis.call('XLEN', stream) >= limit then return end
local entry_id = redis.call('XADD', stream, '*', unpack(ARGV, 5))
redis.call('SET', marker, entry_id, 'EX', ttl)
"""


async def enqueue_turn(redis: Redis, stream: str, run_id: str, session_id: str, payload: dict[str, Any]) -> None:
    await _enqueue_once(redis, stream, f"queued:{run_id}", {
        "kind": "user_message", "run_id": run_id, "session_id": session_id, "payload": payload,
    })


async def enqueue_approval(redis: Redis, stream: str, run_id: str, session_id: str, question_id: str, answer: dict) -> None:
    await _enqueue_once(redis, stream, f"queued_approval:{run_id}:{question_id}", {
        "kind": "resume", "run_id": run_id, "session_id": session_id, "payload": {"question_id": question_id, "answer": answer},
    })


async def _enqueue_once(redis: Redis, stream: str, marker: str, job: dict[str, Any]) -> None:
    entry = _job_entry(job)
    fields = [value for pair in entry.items() for value in pair]
    await redis.register_script(_ENQUEUE_TURN)(
        keys=[stream, marker], args=[OUTBOX_TTL_SECONDS, MAX_QUEUED_JOBS, job["run_id"], job["kind"], *fields],
    )


def _job_entry(job: dict[str, Any]) -> dict[FieldT, EncodableT]:
    return {
        "kind": job["kind"], "run_id": job["run_id"], "session_id": job["session_id"],
        "payload": json.dumps(job.get("payload", {})), "enqueued_at": f"{time.time():.3f}",
    }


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
