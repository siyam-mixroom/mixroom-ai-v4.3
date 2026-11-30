"""Report failure metadata without starting a hosted run."""
import asyncio
import json
import subprocess
from types import SimpleNamespace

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
    assert report["schema"] == "mixroom-hosted-acceptance-3"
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


@pytest.mark.parametrize("succeeds", [True, False])
async def test_durable_usage_is_visible_before_a_bounded_cleanup(monkeypatch, tmp_path, succeeds):
    destination = tmp_path / "partial.json"
    monkeypatch.setenv("AI_AGENT_NATIVE_HOSTED_REPORT", str(destination))
    monkeypatch.setattr(hosted_acceptance_report, "_command", lambda *args, **kwargs: "fixture-version")
    event = asyncio.Event()
    with hosted_acceptance_report.hosted_report(tmp_path, "house", {}) as report:
        run = SimpleNamespace(run_id="mock-run", status="done" if succeeds else "running",
                              terminal_frame={"type": "assistant.done", "text": "arbitrary provider payload"} if succeeds else None,
                              error=None, current_node="finalize", active_ms=40, started_at=None, finished_at=None,
                              input_tokens=0, output_tokens=0, cost_usd=0.)
        call = SimpleNamespace(provider="openai", model="mock", role="agent", latency_ms=10,
                               input_tokens=3, output_tokens=2, cost_usd=.01)
        hosted_acceptance_report.record_run(report, run, [call])
        if succeeds:
            event.set()
            report["technical_completion"] = "passed"
            report["task_outcome"] = "success"
        else:
            report.record_failure(TimeoutError())
        interim = json.loads(destination.read_text())
        assert interim["model_usage"]["recorded_call_totals"] == {"input_tokens": 3, "output_tokens": 2, "cost_usd": .01}
        assert interim["model_usage"]["run_totals"]["input_tokens"] == 0
        result = await hosted_acceptance_report.bounded_step("gateway_stop", event.wait(), report, seconds=.02)
        assert result == ("completed" if succeeds else "timeout")
    raw = destination.read_text()
    assert "arbitrary provider payload" not in raw
    saved = json.loads(raw)
    assert saved["cleanup"] == [{"step": "gateway_stop", "status": result}]
    assert saved["termination"]["reason"] == ("completed" if succeeds else "TimeoutError")


async def test_child_with_stalled_shutdown_is_forced_to_exit(tmp_path):
    import signal
    import sys

    app = await asyncio.create_subprocess_exec(sys.executable, "-c",
        "import signal, time\nsignal.signal(signal.SIGTERM, signal.SIG_IGN)\nprint('ready', flush=True)\ntime.sleep(40)",
        start_new_session=True, stdout=asyncio.subprocess.PIPE)
    assert await asyncio.wait_for(app.stdout.readline(), 5) == b"ready\n"
    report = hosted_acceptance_report.HostedReport(tmp_path / "forced.json", "house", "mock")
    await hosted_acceptance_report.stop_native_process(app, report, grace=.02)
    assert app.returncode == -signal.SIGKILL
    assert report["cleanup"] == [{"step": "flutter_term", "status": "timeout"},
                                  {"step": "flutter_forced_kill", "status": "completed"}]
