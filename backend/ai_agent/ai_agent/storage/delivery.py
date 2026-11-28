"""Durable intent and first-receipt records for edits and approval questions."""
from __future__ import annotations

from datetime import UTC, datetime, timedelta
from typing import Any

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from . import db
from .models import Run, RunOperation


def remaining(operation: RunOperation) -> float:
    expires = operation.expires_at
    return (expires.replace(tzinfo=expires.tzinfo or UTC) - datetime.now(UTC)).total_seconds()


def matches_receipt(request: dict[str, Any], reply: dict[str, Any]) -> bool:
    kind = request.get("type")
    if kind == "ask.user":
        if reply.get("type") != "user.choice" or request["question_id"] != reply.get("question_id"):
            return False
        answer = reply.get("answer") or {}
        match answer.get("kind"):
            case "option":
                return any(option.get("option_id") == answer.get("option_id") for option in request.get("options", []))
            case "text":
                return request.get("allow_free_text", True) is True
            case "approval":
                return request.get("kind") == "approve_plan"
            case "cancel":
                return True
            case _:
                return False
    if kind != "command.exec_batch" or reply.get("type") != "command.result" or request["batch_id"] != reply.get("batch_id"):
        return False
    if not reply.get("ok"):
        return True
    expected = [command["command_id"] for command in request["commands"]]
    received = [receipt["command_id"] for receipt in reply.get("receipts", []) if receipt.get("ok")]
    return expected == received and bool(reply.get("state_digest"))


def same_receipt(left: dict[str, Any], right: dict[str, Any]) -> bool:
    optional = {"duplicate", "run_id", "project_id"}
    return {key: value for key, value in left.items() if key not in optional} == {
        key: value for key, value in right.items() if key not in optional
    }


async def issue(run_id: str, frame: dict[str, Any], deadline_seconds: float, lease: str) -> bool:
    question_id = frame.get("question_id")
    operation_id = question_id or frame["batch_id"]
    async with db.session() as session:
        run = await session.get(Run, run_id, with_for_update=True)
        if run is None or run.status != "running" or (run.worker_lease is not None and run.worker_lease != lease):
            return False
        previous = await session.get(RunOperation, (run_id, operation_id))
        if previous is not None:
            return previous.frame == frame and (previous.receipt is not None or previous.lease == lease)
        session.add(RunOperation(run_id=run_id, operation_id=operation_id, frame=frame, kind=frame["type"],
                                 lease=lease, expires_at=datetime.now(UTC) + timedelta(seconds=deadline_seconds)))
        if question_id:
            run.pending_question_id = question_id
        return True


async def pause_for_approval(session: AsyncSession, run: Run, frame: dict[str, Any], lease: str,
                             deadline_seconds: float) -> RunOperation | None:
    """Record the checkpoint's exact question and the waiting state in one transaction."""
    question_id = frame["question_id"]
    if run.pending_question_id not in (None, question_id):
        return None
    operation = await session.get(RunOperation, (run.run_id, question_id))
    if operation is None:
        operation = RunOperation(run_id=run.run_id, operation_id=question_id, kind="ask.user", frame=frame,
                                 lease=lease, expires_at=datetime.now(UTC) + timedelta(seconds=deadline_seconds))
        session.add(operation)
    elif (operation.frame != frame or remaining(operation) <= 0
          or (operation.receipt is not None and run.pending_question_id != question_id)):
        return None
    run.pending_question_id = question_id
    run.status = "waiting_user"
    run.last_heartbeat_at = datetime.now(UTC)
    return operation


async def receipt(run_id: str, operation_id: str) -> dict[str, Any] | None:
    async with db.session() as session:
        operation = await session.get(RunOperation, (run_id, operation_id))
        return operation.receipt if operation is not None else None


async def save_receipt(run_id: str, session_id: str, frame: dict[str, Any]) -> tuple[bool | None, RunOperation | None]:
    """Return None when a pre-ledger operation still requires the legacy route."""
    operation_id = frame.get("batch_id") or frame["question_id"]
    async with db.session() as session:
        run = await session.get(Run, run_id, with_for_update=True)
        if run is None or run.session_id != session_id or frame.get("project_id", run.project_id) != run.project_id:
            return False, None
        operation = await session.get(RunOperation, (run_id, operation_id))
        if operation is None:
            return None, None
        if not matches_receipt(operation.frame, frame):
            return False, None
        if operation.kind == "ask.user" and (
            run.status not in {"running", "waiting_user"} or run.pending_question_id != operation_id
        ):
            return False, None
        if operation.receipt is not None:
            return same_receipt(operation.receipt, frame), operation
        if remaining(operation) <= 0 or (operation.kind == "command.exec_batch" and (
            run.status != "running" or (run.worker_lease is not None and run.worker_lease != operation.lease)
        )):
            return False, None
        operation.receipt = frame
        return True, operation


async def window(run_id: str, session_id: str, frame: dict[str, Any]) -> tuple[bool, int | None]:
    """Intersect Redis delivery with the durable owner, deadline, and operation state."""
    operation_id = frame.get("batch_id") or frame.get("question_id")
    async with db.session() as session:
        run = await session.get(Run, run_id)
        if run is None or run.session_id != session_id:
            return False, None
        operation = await session.get(RunOperation, (run_id, operation_id))
        if operation is None:
            return run.worker_lease is None and run.status in {"running", "waiting_user", "queued"}, None
        remaining_ms = int(remaining(operation) * 1000)
        if operation.frame != frame or operation.receipt is not None or remaining_ms <= 0:
            return False, None
        if operation.kind == "ask.user":
            return run.status in {"running", "waiting_user"} and run.pending_question_id == operation_id, remaining_ms
        return (run.status == "running" and (run.worker_lease is None or run.worker_lease == operation.lease)), remaining_ms


async def pending(run_id: str, question_id: str | None) -> list[RunOperation]:
    async with db.session() as session:
        rows = (await session.scalars(select(RunOperation).where(RunOperation.run_id == run_id))).all()
        return [row for row in rows if row.kind == "command.exec_batch" or row.operation_id == question_id]


async def verified_edits(run_id: str) -> list[dict[str, Any]] | None:
    operations = await pending(run_id, None)
    verified: list[dict[str, Any]] = []
    for operation in operations:
        if operation.receipt is None or not operation.receipt.get("ok") or not matches_receipt(operation.frame, operation.receipt):
            return None
        verified.append(operation.receipt)
    return verified or None
