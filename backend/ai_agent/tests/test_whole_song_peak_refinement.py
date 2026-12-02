"""Whole-song comparison criteria. The native fixture verifies PCM and commits."""
from __future__ import annotations

from copy import deepcopy
from time import monotonic
from typing import cast

import pytest

from ai_agent.bridge.daw_bridge import DawBridge
from ai_agent.composer.audio_evidence import MASTER_GAIN_COMMAND, WHOLE_SONG_PEAK_QUERY, scope_waveforms
from ai_agent.composer.peak_refinement import choose_whole_song_peak, supports_whole_song_peak, verify_whole_song_peak
from ai_agent.config import get_settings


def _waveform(revision, gain, *, low=False):
    return {"version": "native-wave-audio-1", "render_config": "juce_whole_song_master_pcm16_v1",
            "project_revision": revision, "range_beats": [0., 240.], "sample_rate": 48000, "channels": 2,
            "frames": 5760000, "pcm_layout": "stereo_lr", "sha256": ("b" if low else "a") * 64,
            "pcm_sha256": ("d" if low else "c") * 64, "protected_fingerprint": "e" * 64,
            "render_fingerprint": ("f" if low else "0") * 64, "observed_gain_db": 0., "trial_gain_db": gain,
            "loudness": {"true_peak_dbtp": -1.2 if low else -.5, "integrated_lufs": -18.2 if low else -17.5,
                         "evaluator": "ffmpeg version fixture"}}


def _scope(waveform, **overrides):
    analysis = {"source": "export", "window_beats": [0., 240.], "pcm_sample_rate": 48000, "pcm_channels": 2,
                "pcm_duration_seconds": 120., "waveform": waveform}
    payload = {"analysis": analysis}
    response = scope_waveforms(WHOLE_SONG_PEAK_QUERY, payload, **{
        "revision": waveform["project_revision"], "scope": "project", "run_id": "run", "query_id": "query",
        "args": {"expected_state_digest": waveform["project_revision"], "gain_db": waveform["trial_gain_db"]}, **overrides,
    })
    return response


def test_whole_song_report_is_explicitly_scoped_and_default_off(monkeypatch):
    manifest = {"commands": [MASTER_GAIN_COMMAND], "queries": [WHOLE_SONG_PEAK_QUERY, "project.snapshot"],
                "access": {"can_mutate": True}}
    monkeypatch.setattr(get_settings(), "composer_whole_song_peak_enabled", False)
    assert not supports_whole_song_peak(manifest)
    monkeypatch.setattr(get_settings(), "composer_whole_song_peak_enabled", True)
    assert supports_whole_song_peak(manifest)
    assert not supports_whole_song_peak({**manifest, "access": {"can_mutate": False}})
    assert _scope(_waveform("a" * 64, None))["analysis"]["waveform"]["scope"] == "project"
    assert "waveform" not in _scope(_waveform("a" * 64, None), revision="b" * 64)["analysis"]
    assert "waveform" not in _scope({**_waveform("a" * 64, None), "protected_fingerprint": "invalid"})["analysis"]


@pytest.mark.parametrize("changed", [None, "protected_fingerprint", "pcm_sha256", "observed_gain_db"])
async def test_verified_commit_requires_exact_native_candidate_readback(changed):
    class Bridge:
        async def query(self, name, args, *, timeout_s):
            assert name == WHOLE_SONG_PEAK_QUERY and 0 < args["budget_ms"] <= 90000
            revision, gain = args["expected_state_digest"], args["gain_db"]
            report = _waveform(revision, gain, low=gain is not None or revision == "b" * 64)
            if revision == "b" * 64:
                report["observed_gain_db"] = -.6
                if changed is not None:
                    report[changed] = 0. if changed == "observed_gain_db" else "1" * 64
            return _scope(report)

        async def steering(self, _seen):
            return []

    bridge = cast(DawBridge, Bridge())
    result = await choose_whole_song_peak(bridge, "a" * 64, [], deadline=monotonic() + 20)
    assert result["decision"] == "approval_required"
    assert result["proposal"] == {"gain_db": -.6, "candidate_fingerprint": "f" * 64}
    before = deepcopy(result)
    proof = await verify_whole_song_peak(bridge, result, "b" * 64, deadline=monotonic() + 10)
    assert proof["decision"] == ("verified_applied" if changed is None else "applied_verification_mismatch")
    assert result == before


async def test_baseline_cost_fences_candidates_and_verification(monkeypatch):
    from ai_agent.composer import peak_refinement

    now = 100.
    sent = []

    class Bridge:
        async def query(self, _, args, *, timeout_s):
            nonlocal now
            sent.append(args["gain_db"])
            now += 6.
            return _scope(_waveform(args["expected_state_digest"], args["gain_db"]))

        async def steering(self, _seen):
            return []

    monkeypatch.setattr(peak_refinement, "monotonic", lambda: now)
    bridge = cast(DawBridge, Bridge())
    assert peak_refinement.whole_song_phase_deadline(130.) == 130.
    result = await choose_whole_song_peak(bridge, "a" * 64, [], deadline=130.)
    assert result["decision"] == "budget_exhausted"
    assert result["reason"] == "verification_reserve"
    assert result["baseline"]["round_trip_ms"] == 6000
    assert sent == [None]
