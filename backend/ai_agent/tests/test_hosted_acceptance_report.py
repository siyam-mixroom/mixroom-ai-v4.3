"""Report failure metadata without starting a hosted run."""
import asyncio
import json
import subprocess

import pytest

from . import hosted_acceptance_report


@pytest.mark.parametrize("error", [RuntimeError("private provider payload"),
                                    subprocess.TimeoutExpired("private provider payload", 1),
                                    asyncio.CancelledError("private provider payload")])
def test_early_hosted_failure_still_writes_a_sanitized_report(monkeypatch, tmp_path, error):
    destination = tmp_path / "failure.json"
    monkeypatch.setenv("AI_AGENT_NATIVE_HOSTED_REPORT", str(destination))
    monkeypatch.setattr(hosted_acceptance_report, "_command", lambda *args, **kwargs: "fixture-version")
    with pytest.raises(type(error)), hosted_acceptance_report.hosted_report(tmp_path, "preserve", {"preserve": "local fixture"}):
        raise error
    raw = destination.read_text()
    assert "private provider payload" not in raw
    report = json.loads(raw)
    assert report["schema"] == "mixroom-hosted-acceptance-2"
    assert report["termination"] == {"reason": type(error).__name__}
    assert report["harness_wall_ms"] >= 0
    assert report["technical_completion"] == "not_observed" and report["task_outcome"] == "failed"


@pytest.mark.parametrize(("text", "reason"), [
    ("The run reached its model token budget. Confirmed changes are still in the project.", "token_limit"),
    ("The run reached its monetary model budget.", "estimated_cost_limit"),
    ("The run reached its time limit.", "active_time_limit"),
])
def test_hosted_outcome_assertion_preserves_actual_run_termination(monkeypatch, tmp_path, text, reason):
    destination = tmp_path / "limit.json"
    monkeypatch.setenv("AI_AGENT_NATIVE_HOSTED_REPORT", str(destination))
    monkeypatch.setattr(hosted_acceptance_report, "_command", lambda *args, **kwargs: "fixture-version")
    with pytest.raises(AssertionError), hosted_acceptance_report.hosted_report(tmp_path, "house", {}) as report:
        report["termination"] = {"reason": hosted_acceptance_report.run_termination("done", "limit", text, None)}
        raise AssertionError
    saved = json.loads(destination.read_text())
    assert saved["termination"] == {"reason": reason}
    assert saved["harness_error"] == "AssertionError" and saved["task_outcome"] == "failed"
