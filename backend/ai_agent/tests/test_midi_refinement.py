from copy import deepcopy
from unittest.mock import AsyncMock

import pytest

from ai_agent.composer import midi_refinement
from ai_agent.composer.models import MidiNote
from ai_agent.composer.refine import repeated_phrase_pairs, vary_repeated_ending

_BASELINE = {
    "scope": "clip", "project_revision": "before", "trial_clip_id": "clip",
    "range_beats": [0, 8], "sample_rate": 48000, "channels": 2, "frames": 192000,
    "render_config": "juce_isolated_midi_pcm16_v2", "sha256": "baseline",
    "source_fingerprint": "original-state", "render_fingerprint": "original-state", "pcm_layout": "stereo_lr",
    "pcm_sha256": "baseline",
    "loudness": {"integrated_lufs": -20.0, "true_peak_dbtp": -3.0},
}


def _notes():
    return [MidiNote(pitch=(60, 64, 67, 64)[i % 4], start_beat=i, length_beats=.5, velocity=.55) for i in range(8)]


def test_repetition_requires_exact_non_crossing_bars_and_variation_preserves_attacks():
    original = _notes()
    assert repeated_phrase_pairs(original, 4, 8) == [4]
    revised, evidence = vary_repeated_ending(original, 4, 8)
    assert revised[:-1] == original[:-1]
    assert revised[-1] == original[-1].model_copy(update={"length_beats": 1.0})
    assert evidence["before"] == 1 and evidence["after"] == 0
    assert repeated_phrase_pairs([*original, MidiNote(pitch=62, start_beat=3.5, length_beats=1, velocity=.5)], 4, 8) == []
    assert vary_repeated_ending(revised, 4, 8) is None


@pytest.mark.parametrize(("change", "reason"), [
    ({}, None),
    ({"project_revision": "stale"}, "unverified_matching_renders"),
    ({"pcm_sha256": "baseline"}, "candidate_did_not_change_audio"),
    ({"loudness": {"integrated_lufs": None, "true_peak_dbtp": -3}}, "unmeasured_or_silent"),
    ({"loudness": {"integrated_lufs": -22, "true_peak_dbtp": -3}}, "loudness_changed_more_than_one_lu"),
    ({"loudness": {"integrated_lufs": -20, "true_peak_dbtp": -.5}}, "candidate_exceeds_true_peak_ceiling"),
])
def test_audio_comparison_checks_identity_audibility_loudness_and_peak(change, reason):
    assert midi_refinement.compare_midi_audio(_BASELINE, {**_BASELINE, "sha256": "candidate", "pcm_sha256": "candidate", "render_fingerprint": "candidate-state", **change}) == reason


@pytest.mark.parametrize("changed", ["revision", "steering", "audio"])
async def test_comparison_drops_proposal_when_evidence_or_request_changes(monkeypatch, changed):
    snapshot = {
        "state_digest": "before", "project": {"tempo_bpm": 120, "meter": {"numerator": 4, "denominator": 4}},
        "clips": [{"clip_id": "clip", "kind": "midi", "start_beat": 0, "length_beats": 8, "row_id": 1,
                   "note_count": 8, "midi_notes": [note.model_dump() for note in _notes()]}],
        "rows": [{"row_id": 1, "instrument_id": "piano"}],
    }
    final = deepcopy(snapshot)
    if changed == "revision":
        final["state_digest"] = "other edit"
    bridge = AsyncMock()
    bridge.snapshot.side_effect = [snapshot, snapshot, final]
    bridge.steering.side_effect = [[], [], ["change direction"] if changed == "steering" else []]
    trial = {} if changed == "audio" else {**_BASELINE, "sha256": "candidate", "pcm_sha256": "candidate", "render_fingerprint": "candidate-state"}
    render = AsyncMock(side_effect=[_BASELINE, trial])
    monkeypatch.setattr(midi_refinement, "render_midi_trial", render)
    result = await midi_refinement.choose_phrase_ending(
        bridge, {"instruments": [{"instrument_id": "piano", "kind": "builtin"}]}, "clip", [],
    )
    assert "proposal" not in result
    assert "applied" not in result or not result["applied"]
    assert render.await_count == 2
    bridge.batch.assert_not_awaited()


def test_final_verification_requires_exact_signal_and_virtual_state():
    trial = {**_BASELINE, "render_fingerprint": "selected", "pcm_sha256": "selected-pcm"}
    final = {**trial, "project_revision": "new", "sha256": "different file metadata", "source_fingerprint": "selected"}
    assert midi_refinement.verify_pcm_match(trial, final)["status"] == "verified_applied"
    same_loudness = {**final, "pcm_sha256": "different signal"}
    result = midi_refinement.verify_pcm_match(trial, same_loudness)
    assert result["status"] == "applied_verification_mismatch" and result["differing_fields"] == ["pcm_sha256"]
    assert midi_refinement.verify_pcm_match(trial, {**final, "render_fingerprint": "another state"})["status"] == "applied_verification_mismatch"
    assert midi_refinement.verify_pcm_match(trial, {})["status"] == "applied_verification_unavailable"


@pytest.mark.parametrize(("render_failure", "deadline_seconds", "decision", "attempts"), [
    (False, 60., "candidate_selected", 4),
    (True, 60., "safe_no_change", 2),
    (False, 1., "budget_exhausted", 0),
])
async def test_candidate_search_counts_failed_attempts_reserves_final_and_keeps_baseline(
    monkeypatch, render_failure, deadline_seconds, decision, attempts,
):
    from time import monotonic

    from ai_agent.bridge.daw_bridge import BridgeError
    from ai_agent.composer.refinement_operators import RefinementRequest

    source = [note.model_dump() for note in _notes()]
    bridge = AsyncMock()
    bridge.snapshot.return_value = {
        "state_digest": "before", "project": {"tempo_bpm": 120, "meter": {"numerator": 4, "denominator": 4}},
        "clips": [{"clip_id": "clip", "kind": "midi", "start_beat": 4, "length_beats": 8, "row_id": 1,
                   "note_count": len(source), "midi_notes": source}],
        "rows": [{"row_id": 1, "instrument_id": "piano"}],
    }
    bridge.steering.return_value = []
    calls = []

    async def render(_bridge, _clip, revision, end, notes=None, *, source=None, start, retain, seconds):
        calls.append((revision, start, end, notes, source, retain, seconds))
        assert revision == "before" and start == 3 and end == 13.5 and retain and seconds <= 35
        baseline = {**_BASELINE, "range_beats": [start, end], "preview_ref": "ref", "preview_expires_at_ms": 999_999,
                    "render_fingerprint": "after" if notes else "original-state"}
        if not notes:
            return baseline
        if render_failure:
            raise BridgeError("query_failed", "Fixture render failed")
        return {**baseline, "sha256": f"wav{len(calls)}", "pcm_sha256": f"pcm{len(calls)}"}

    bridge.query.return_value = {"render_fingerprint": "after"}
    monkeypatch.setattr(midi_refinement, "render_midi_trial", render)
    request = RefinementRequest(clip_id="clip", objective="phrase_development", editable=["onset"])
    result = await midi_refinement.choose_refinement(
        bridge, {"instruments": [{"instrument_id": "piano", "kind": "builtin"}]}, request, [],
        deadline=monotonic() + deadline_seconds,
    )
    assert result["decision"] == decision and len(calls) == attempts
    assert ("proposal" in result) is (decision == "candidate_selected")
    bridge.batch.assert_not_awaited()


def test_true_peak_policy_caps_but_can_spend_existing_headroom():
    safer_source = {**_BASELINE, "loudness": {"integrated_lufs": -20., "true_peak_dbtp": -4.}}
    audible_candidate = {**safer_source, "pcm_sha256": "different", "render_fingerprint": "different",
                         "loudness": {"integrated_lufs": -20., "true_peak_dbtp": -1.1}}
    assert midi_refinement.compare_midi_audio(safer_source, audible_candidate) is None
    loud_source = {**safer_source, "loudness": {"integrated_lufs": -20., "true_peak_dbtp": -.3}}
    assert midi_refinement.compare_midi_audio(
        loud_source, {**audible_candidate, "loudness": {"integrated_lufs": -20., "true_peak_dbtp": -.4}},
    ) is None
    assert midi_refinement.compare_midi_audio(
        loud_source, {**audible_candidate, "loudness": {"integrated_lufs": -20., "true_peak_dbtp": -.2}},
    ) == "candidate_exceeds_true_peak_ceiling"
