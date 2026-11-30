"""Report failure metadata without starting a hosted run."""
import json

import pytest

from . import hosted_acceptance_report


def test_early_hosted_failure_still_writes_a_sanitized_report(monkeypatch, tmp_path):
    destination = tmp_path / "failure.json"
    monkeypatch.setenv("AI_AGENT_NATIVE_HOSTED_REPORT", str(destination))
    monkeypatch.setattr(hosted_acceptance_report, "_command", lambda *args, **kwargs: "fixture-version")
    with pytest.raises(RuntimeError), hosted_acceptance_report.hosted_report(tmp_path, "preserve", {"preserve": "local fixture"}):
        raise RuntimeError("private provider payload")
    raw = destination.read_text()
    assert "private provider payload" not in raw
    report = json.loads(raw)
    assert report["schema"] == "mixroom-hosted-acceptance-2"
    assert report["termination"] == {"reason": "RuntimeError"}
    assert report["technical_completion"] == "not_observed" and report["task_outcome"] == "failed"
