"""Reproducible reports for the separately authorized native OpenAI fixture."""
from __future__ import annotations

import hashlib
import json
import os
import platform
import subprocess
import sys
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


@contextmanager
def hosted_report(root: Path, case: str, requests: dict[str, str]):
    destination = Path(os.environ["AI_AGENT_NATIVE_HOSTED_REPORT"])
    if not destination.is_absolute() or not destination.parent.is_dir():
        raise ValueError("Use an absolute, writable output path for the hosted report.")
    with destination.open("x") as output:
        started = monotonic()
        report: dict[str, Any] = {"schema": "mixroom-hosted-acceptance-2", "case": case, "request": requests.get(case),
                                  "started_at": datetime.now(UTC).isoformat(), "technical_completion": "not_observed",
                                  "task_outcome": "failed", "artifacts": {}}
        try:
            dirty = _command("git", "status", "--porcelain", cwd=root)
            report.update({
                "source_sha": _command("git", "rev-parse", "HEAD", cwd=root),
                "source_dirty": bool(dirty) if dirty is not None else None,
                "requested_token_cap": os.environ.get("AI_AGENT_TOKEN_BUDGET", "100000"),
                "requested_estimated_cost_cap_usd": os.environ.get("AI_AGENT_NATIVE_HOSTED_MAX_USD"),
                "fixture_seed": 0, "os": platform.platform(), "architecture": platform.machine(), "python": sys.version,
                "flutter": _command("flutter", "--version", cwd=root),
                "ffmpeg": (_command(os.environ["AI_AGENT_WAVEFORM_FFMPEG"], "-version", cwd=root) or "").splitlines()[:1]
                if os.environ.get("AI_AGENT_WAVEFORM_FFMPEG") else None,
            })
            yield report
        except BaseException as error:
            reason = ("skipped" if isinstance(error, pytest.skip.Exception) else type(error).__name__)
            # Tracebacks or arbitrary provider errors may include credentials.
            report["harness_error"] = reason
            report.setdefault("termination", {"reason": reason})
            raise
        else:
            report.setdefault("termination", {"reason": "completed"})
        finally:
            report["harness_wall_ms"] = round((monotonic() - started) * 1000)
            report["finished_at"] = datetime.now(UTC).isoformat()
            output.seek(0)
            json.dump(report, output, indent=2, allow_nan=False)
            output.flush()
