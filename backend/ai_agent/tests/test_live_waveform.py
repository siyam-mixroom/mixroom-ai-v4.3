from __future__ import annotations

import pytest

from ai_agent.bridge.daw_bridge import BridgeError
from ai_agent.composer.audio_evidence import MIDI_TRIAL_QUERY, PEAK_TRIAL_QUERY, scope_waveforms
from ai_agent.composer.peak_refinement import choose_peak_trim


@pytest.mark.parametrize("invalid", [None, "project_revision", "sha256", "sample_rate", "range_beats", "trial_gain_db"])
def test_waveform_identity_enforces_current_scope_and_exact_trial(invalid):
    report = {"project_revision": "r", "sha256": "d" * 64, "sample_rate": 48000, "channels": 2,
              "frames": 192000, "range_beats": [0, 8], "version": "native-wave-audio-1",
              "render_config": "juce_isolated_row_trim_pcm16_v1", "trial_gain_db": -.7, "trial_row_id": 2,
              "loudness": {"evaluator": "ffmpeg version test", "true_peak_dbtp": -1.2}}
    if invalid:
        report[invalid] = "invalid"
    payload = {"analysis": {"source": "export", "window_beats": [0, 8], "pcm_sample_rate": 48000,
                            "pcm_channels": 2, "pcm_duration_seconds": 4, "waveform": report}, "preview_path": "unused"}
    result = scope_waveforms(PEAK_TRIAL_QUERY, payload, revision="r", scope="s", run_id="run", query_id="query",
                             args={"expected_state_digest": "r", "row_id": 2, "gain_db": -.7, "start_beat": 0, "end_beat": 8})
    assert "preview_path" not in result
    if invalid:
        assert "waveform" not in result["analysis"]
    else:
        assert result["analysis"]["waveform"] == {**report, "scope": "s", "run_id": "run", "query_id": "query"}


@pytest.mark.parametrize(("changes", "valid"), [
    ({"trial_candidate": True}, True),
    ({"trial_candidate": False}, False),
    ({"trial_candidate": True, "trial_clip_id": "other"}, False),
    ({"trial_candidate": True, "project_revision": "stale"}, False),
    ({"trial_candidate": True, "range_beats": [1, 9]}, False),
    ({"trial_candidate": True, "render_config": "juce_master_pcm16_v1"}, False),
    ({"trial_candidate": True, "pcm_sha256": "bad"}, False),
    ({"trial_candidate": True, "source_fingerprint": "d" * 64}, False),
])
def test_midi_waveform_binds_candidate_to_exact_clip_revision_and_window(changes, valid):
    report = {"project_revision": "r", "sha256": "d" * 64, "sample_rate": 48000, "channels": 2,
              "frames": 192000, "range_beats": [0, 8], "version": "native-wave-audio-1",
              "render_config": "juce_isolated_midi_pcm16_v2", "trial_clip_id": "melody",
              "source_fingerprint": "a" * 64, "render_fingerprint": "b" * 64,
              "pcm_sha256": "c" * 64, "pcm_layout": "stereo_lr",
              "loudness": {"evaluator": "ffmpeg version test", "true_peak_dbtp": -1.2}, **changes}
    payload = {"analysis": {"source": "export", "window_beats": [0, 8], "pcm_sample_rate": 48000,
                            "pcm_channels": 2, "pcm_duration_seconds": 4, "waveform": report}}
    result = scope_waveforms(MIDI_TRIAL_QUERY, payload, revision="r", scope="s", run_id="run", query_id="query",
                             args={"expected_state_digest": "r", "clip_id": "melody", "end_beat": 8,
                                   "source_fingerprint": "a" * 64, "notes": [{}]})
    assert ("waveform" in result["analysis"]) is valid


@pytest.mark.parametrize(("row_id", "window", "valid"), [(2, (4, 12), True), (3, (4, 12), False), (2, (0, 8), False)])
def test_scoped_row_waveform_cannot_claim_another_row_or_window(row_id, window, valid):
    report = {"project_revision": "r", "sha256": "d" * 64, "sample_rate": 48000, "channels": 2,
              "frames": 192000, "range_beats": list(window), "version": "native-wave-audio-1",
              "render_config": "juce_solo_pre_master_pcm16_v1", "loudness": {"evaluator": "ffmpeg version test"}}
    analysis = {"source": "render", "window_beats": list(window), "pcm_sample_rate": 48000,
                "pcm_channels": 2, "pcm_duration_seconds": 4, "waveform": report}
    payload = {"rows": [{"row_id": row_id, "analysis": analysis}]}
    scope_waveforms("analysis.rows", payload, revision="r", scope="s", run_id="run", query_id="query",
                    args={"row_ids": [2], "range": {"start_beat": 4, "end_beat": 12}})
    assert ("waveform" in analysis) is valid


@pytest.mark.parametrize(("condition", "outcome", "queries"), [
    ("valid", "proposal", 2), ("steered", "steered", 1), ("stale", "stale_state", 2),
    ("unsafe", "no_verified_improvement_for_peak_objective", 2), ("silent", "baseline_unmeasured", 1),
])
async def test_peak_refinement_selection_requires_evidence_and_current_run(condition, outcome, queries):
    class Reader:
        renders = 0

        async def snapshot(self, _profile):
            return {"state_digest": "stale" if condition == "stale" and self.renders else "r",
                    "project": {"tempo_bpm": 120}, "rows": [{"row_id": 2, "gain_db": 0}], "clips": [{"row_id": 2}]}

        async def steering(self, _seen):
            return ["change"] if condition == "steered" else []

        async def query(self, target, args, *, timeout_s):
            self.renders += 1
            assert target == PEAK_TRIAL_QUERY and args["expected_state_digest"] == "r" and timeout_s <= 45
            peak = -.4 if self.renders == 1 or condition == "unsafe" else -1.1
            return {"analysis": {"waveform": {"sha256": str(self.renders), "version": "v", "range_beats": [0, 8],
                    "sample_rate": 48000, "channels": 2, "frames": 192000, "project_revision": "r",
                    "loudness": {"integrated_lufs": None if condition == "silent" else -16 + peak,
                                 "true_peak_dbtp": peak, "evaluator": "meter"}}}}

    reader = Reader()
    result = await choose_peak_trim(reader, {"row_id": 2, "start_beat": 0, "end_beat": 8}, [])
    assert reader.renders == queries
    if outcome == "proposal":
        assert result["proposal"] == {"row_id": 2, "gain_db": -.7}
    else:
        assert "proposal" not in result and (result.get("error") or result.get("decision")) == outcome


async def test_cancelled_render_never_proposes_a_mutation():
    class Reader:
        async def snapshot(self, _profile):
            return {"state_digest": "r", "project": {"tempo_bpm": 120},
                    "rows": [{"row_id": 2, "gain_db": 0}], "clips": [{"row_id": 2}]}

        async def query(self, target, _args, *, timeout_s):
            assert target == PEAK_TRIAL_QUERY and timeout_s > 0
            raise BridgeError("cancelled", "Run cancelled.")

    with pytest.raises(BridgeError, match="Run cancelled"):
        await choose_peak_trim(Reader(), {"row_id": 2, "start_beat": 0, "end_beat": 8}, [])
