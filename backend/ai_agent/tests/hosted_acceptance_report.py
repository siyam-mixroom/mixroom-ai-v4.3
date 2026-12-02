"""Reproducible reports for the separately authorized native OpenAI fixture."""
from __future__ import annotations

import asyncio
import hashlib
import json
import os
import platform
import re
import signal
import subprocess
import sys
from collections.abc import Awaitable
from contextlib import contextmanager
from datetime import UTC, datetime
from pathlib import Path
from time import monotonic
from typing import Any

import pytest


def _command(*args: str, cwd: Path) -> str | None:
    try:
        return subprocess.run(args, cwd=cwd, check=True, capture_output=True, text=True, timeout=12).stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return None


def artifact(path: Path) -> dict[str, Any] | None:
    if not path.is_file():
        return None
    with path.open("rb") as source:
        return {"path": str(path), "bytes": path.stat().st_size, "sha256": hashlib.file_digest(source, "sha256").hexdigest()}


def run_termination(status: str, phase: str | None, text: str, error_code: str | None) -> str:
    if status != "done":
        return error_code or status
    for prefix, reason in (
        ("The run reached its model token budget.", "token_limit"),
        ("The run reached its monetary model budget.", "estimated_cost_limit"),
        ("The run reached its time limit.", "active_time_limit"),
        ("The run reached its action limit.", "action_limit"),
    ):
        if text.startswith(prefix):
            return reason
    return "step_limit" if phase == "limit" else "completed"


class HostedReport(dict[str, Any]):
    def __init__(self, path: Path, case: str, request: str | None):
        super().__init__(schema="mixroom-hosted-acceptance-3", case=case, request=request,
                         started_at=datetime.now(UTC).isoformat(), technical_completion="not_observed",
                         task_outcome="failed", run_status=None, native_exit_code=None, model_usage=None,
                         effective_limits=[], artifacts={}, cleanup=[])
        self.path = path
        self.started = monotonic()

    def save(self) -> None:
        self["harness_wall_ms"] = round((monotonic() - self.started) * 1000)
        temporary = self.path.with_suffix(".pending")
        temporary.write_text(json.dumps(self, indent=2, allow_nan=False))
        temporary.replace(self.path)

    def record_draft(self, stage: str, draft: dict[str, Any], **identity: Any) -> None:
        # Only the structured model output is retained. Prompts, provider
        # responses, headers and reasoning text are excluded.
        digest = hashlib.sha256(json.dumps(draft, sort_keys=True, allow_nan=False).encode()).hexdigest()
        self.setdefault("structured_drafts", {}).setdefault(stage, []).append({**identity, "sha256": digest, "draft": draft})
        self.save()

    def record_failure(self, error: BaseException) -> None:
        reason = ("skipped" if isinstance(error, pytest.skip.Exception) else type(error).__name__)
        self["harness_error"] = reason
        self.setdefault("termination", {"reason": reason})
        self.save()


async def bounded_step(name: str, step: Awaitable[Any], report: HostedReport | None, *, seconds: float = 8.) -> str:
    task = asyncio.ensure_future(step)
    try:
        done, _ = await asyncio.wait({task}, timeout=seconds)
        if task in done:
            task.result()
            status = "completed"
        else:
            status = "timeout"
    except asyncio.CancelledError:
        if not task.done():
            task.cancel()
            raise
        status = "cancelled"
    except Exception as error:
        status = type(error).__name__
    if not task.done():
        task.cancel()
    if report is not None:
        report["cleanup"].append({"step": name, "status": status})
        report.save()
    return status


async def stop_native_process(app: asyncio.subprocess.Process, report: HostedReport | None, *, grace: float = 5.) -> None:
    if app.returncode is not None:
        return
    try:
        os.killpg(app.pid, signal.SIGTERM)
        if await bounded_step("flutter_term", app.wait(), report, seconds=grace) != "completed":
            os.killpg(app.pid, signal.SIGKILL)
            await bounded_step("flutter_forced_kill", app.wait(), report, seconds=5.)
    except ProcessLookupError:
        await bounded_step("flutter_exit", app.wait(), report, seconds=2.)


def record_run(report: HostedReport, run: Any, calls: list[Any]) -> None:
    fields = ("provider", "model", "role", "latency_ms", "input_tokens", "output_tokens", "cost_usd")
    terminal = run.terminal_frame or {}
    code = (run.error or {}).get("code")
    error_code = code if isinstance(code, str) and re.fullmatch(r"[a-z][a-z_]{0,35}", code) else None
    report.update(run_id=run.run_id, run_status=run.status, run_terminal_type=terminal.get("type"),
                  active_ms=run.active_ms, wall_ms=((run.finished_at - run.started_at).total_seconds() * 1000
                                                 if run.finished_at and run.started_at else None),
                  model_usage={
                      "run_totals": {"input_tokens": run.input_tokens, "output_tokens": run.output_tokens, "cost_usd": run.cost_usd},
                      "recorded_call_totals": {field: sum(getattr(call, field) or 0 for call in calls)
                                               for field in ("input_tokens", "output_tokens", "cost_usd")},
                      "calls": [{field: getattr(call, field) for field in fields} for call in calls],
                  })
    if run.status in {"done", "failed", "cancelled"}:
        reason = run_termination(run.status, run.current_node, terminal.get("text") or "", error_code)
        report["run_termination"] = reason
        report.setdefault("termination", {"reason": reason})
    report.save()


@contextmanager
def hosted_report(root: Path, case: str, requests: dict[str, str]):
    destination = Path(os.environ["AI_AGENT_NATIVE_HOSTED_REPORT"])
    if not destination.is_absolute() or not destination.parent.is_dir():
        raise ValueError("Use an absolute, writable output path for the hosted report.")
    with destination.open("x"):
        pass
    report = HostedReport(destination, case, requests.get(case))
    report.save()
    try:
        dirty = _command("git", "status", "--porcelain", cwd=root)
        report.update({
                "source_sha": _command("git", "rev-parse", "HEAD", cwd=root),
                "source_dirty": bool(dirty) if dirty is not None else None,
                "requested_token_cap": os.environ.get("AGENT_TOKEN_BUDGET"),
                "requested_estimated_cost_cap_usd": os.environ.get("AI_AGENT_NATIVE_HOSTED_MAX_USD"),
                "fixture_seed": 0, "os": platform.platform(), "architecture": platform.machine(), "python": sys.version,
                "flutter": _command("flutter", "--version", cwd=root),
                "ffmpeg": (_command(os.environ["AI_AGENT_WAVEFORM_FFMPEG"], "-version", cwd=root) or "").splitlines()[:1]
                if os.environ.get("AI_AGENT_WAVEFORM_FFMPEG") else None,
        })
        report.save()
        yield report
    except BaseException as error:
        # Tracebacks or arbitrary provider errors may include credentials.
        report.record_failure(error)
        raise
    else:
        report.setdefault("termination", {"reason": "completed"})
    finally:
        report["finished_at"] = datetime.now(UTC).isoformat()
        report.save()
