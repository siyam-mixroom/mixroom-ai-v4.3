"""Durable intent and first-receipt records for edits and approval questions."""
from __future__ import annotations

from datetime import UTC, datetime, timedelta
from typing import Any

from sqlalchemy import select

from . import db
from .models import Run, RunOperation


def remaining(operation: RunOperation) -> float:
    expires = operation.expires_at
    return (expires.replace(tzinfo=expires.tzinfo or UTC) - datetime.now(UTC)).total_seconds()


def matches_receipt(request: dict[str, Any], reply: dict[str, Any]) -> bool:
    kind = request.get("type")
    if kind == "ask.user":
        return reply.get("type") == "user.choice" and request["question_id"] == reply.get("question_id")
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
        if run is None or run.status != "running":
            return False
        previous = await session.get(RunOperation, (run_id, operation_id))
        if previous is not None:
            return previous.frame == frame and (previous.receipt is not None or previous.lease == lease)
        session.add(RunOperation(run_id=run_id, operation_id=operation_id, frame=frame, kind=frame["type"],
                                 lease=lease, expires_at=datetime.now(UTC) + timedelta(seconds=deadline_seconds)))
        if question_id:
            run.pending_question_id = question_id
        return True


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
            run.status not in {"running", "waiting_user"} or run.pending_question_id != operation_id or remaining(operation) <= 0
        ):
            return False, None
        if operation.receipt is not None:
            return same_receipt(operation.receipt, frame), operation
        operation.receipt = frame
        return True, operation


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
