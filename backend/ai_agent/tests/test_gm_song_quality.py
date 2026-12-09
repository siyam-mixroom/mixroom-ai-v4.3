from copy import deepcopy
from time import monotonic
from unittest.mock import AsyncMock

import pytest

from ai_agent.composer.brief import choose_song_instrument
from ai_agent.composer.direct_midi import phrase_changed
from ai_agent.composer.models import MidiNote
from ai_agent.composer.peak_refinement import choose_whole_song_peak, verify_whole_song_peak
from ai_agent.composer.source import IncompleteSource, reference_window
from ai_agent.graphs.goal.plan import qualify_development
from tests.test_whole_song_peak_refinement import _scope, _waveform


def test_gm_preference_and_named_stock_preset():
    piano, bell = "mixroom.gm.bank.0", "mixroom.gm.bank.9"
    manifest = {"instruments": [{"instrument_id": id_, "name": name, "playable_pitch_ranges": [[21, 108]]}
                                for id_, name in (("stock", "Upright Piano"), (piano, "GM Acoustic Grand Piano"), (bell, "GM Glockenspiel"))]}
    assert choose_song_instrument(manifest, "chords", [], "warm piano", "background") == piano
    assert choose_song_instrument(manifest, "melody", [], "soft glockenspiel", "featured") == bell
    assert choose_song_instrument(manifest, "chords", [], "Upright Piano", "featured") == "stock"
    assert choose_song_instrument(manifest, "chords", [], "Upright Piano", "featured", user_request="a warm piano") == piano
    assert choose_song_instrument(manifest, "chords", [], "Upright Piano", "featured", user_request="use Upright Piano") == "stock"


def test_repeat_and_promised_variation_are_distinct():
    sections = [{"name": "A", "function": "verse", "length_bars": 4, "parts": [{"row_name": "Keys", "role": "chords"}]},
                {"name": "B", "function": "verse", "length_bars": 4, "development": "contrast",
                 "parts": [{"row_name": "Keys", "role": "chords", "reuse_from_section": "A"}]}]
    assert qualify_development({"sections": deepcopy(sections)})
    sections[1]["development"] = "repeat"
    assert qualify_development({"sections": sections}) == []
    source = [MidiNote(pitch=60, start_beat=0., length_beats=.5, velocity=.8)]
    altered = [source[0].model_copy(update={"velocity": .5, "length_beats": .45})]
    events = [n.model_dump() for n in source]
    assert not phrase_changed(events, altered, "phrase")
    assert phrase_changed(events, [source[0].model_copy(update={"start_beat": .5})], "rhythm")
    assert phrase_changed(events, [source[0].model_copy(update={"pitch": 64})], "cadence")


async def test_locked_window_keeps_held_note_and_refuses_incomplete_or_stale_data():
    clip = {"clip_id": "lead", "length_beats": 224.}
    reply = {"clip_id": "lead", "length_beats": 224., "revision": "r1", "window": [8., 12.],
             "truncated": False, "note_count": 1, "notes": [[64, 7., 2., .7]]}
    read = AsyncMock(return_value=reply)
    notes = await reference_window(clip, 8., 12., read, None, "r1")
    assert notes[0].start_beat == 7.
    for change in ({"revision": "r2"}, {"truncated": True}, {"note_count": 2}, {"notes": [[64, 6., 2., .7]]}):
        read.return_value = {**reply, **change}
        with pytest.raises(IncompleteSource):
            await reference_window(clip, 8., 12., read, None, "r1")


@pytest.mark.parametrize("headroom,expected", [(0., "loudness_target_unmet"), (11., "approval_required")])
async def test_quiet_vlog_accepts_only_safe_measured_gain(headroom, expected):
    revision, after = "a" * 64, "b" * 64

    class Bridge:
        async def query(self, name, args, *, timeout_s):
            gain = args["gain_db"]
            changed = gain is not None or args["expected_state_digest"] == after
            wave = _waveform(args["expected_state_digest"], gain, low=changed)
            level = 6. if changed else 0.
            wave["observed_gain_db"] = level if args["expected_state_digest"] == after else 0.
            wave["loudness"].update(integrated_lufs=-31.1 + level, true_peak_dbtp=-1.35 - headroom + level)
            return _scope(wave)

        async def steering(self, _):
            return []

    result = await choose_whole_song_peak(Bridge(), revision, [], deadline=monotonic() + 10., target_lufs=-14.)
    assert result["decision"] == expected
    if headroom:
        assert result["proposal"]["gain_db"] == 6.
        assert result["candidate"]["loudness"]["integrated_lufs"] == pytest.approx(-25.1)
        proof = await verify_whole_song_peak(Bridge(), result, after, deadline=monotonic() + 10.)
        assert proof["decision"] == "verified_applied"


async def test_windowed_vlog_measurements_do_not_certify_the_master(monkeypatch):
    from types import SimpleNamespace

    from ai_agent.graphs.goal import graph
    from ai_agent.graphs.goal.mix import MAX_MASTER_PASSES

    class Bridge:
        async def snapshot(self, _):
            return {"state_digest": "archived", "clips": []}

        async def query(self, _, args):
            bounds = args["range"]
            waveform = {"project_revision": "archived", "scope": "bounded", "range_beats": list(bounds.values()),
                        "loudness": {"integrated_lufs": -31.1, "true_peak_dbtp": -12.9},
                        "sha256": "a" * 64, "frames": 1_440_000, "sample_rate": 48000, "channels": 2}
            return {"analysis": {"waveform": waveform}}

    monkeypatch.setattr(graph, "_cancelled", AsyncMock(return_value=False))
    result = await graph._master_measured(
        {"master_next_pass": MAX_MASTER_PASSES + 1, "arrangement_verification": {"complete": True}},
        SimpleNamespace(bridge=Bridge(), manifest={}), {"project": {"tempo_bpm": 64}, "composer_workflow": "direct_song_v2"},
        {"true_peak_dbtp": -1., "integrated_lufs": -14.}, 128.,
    )
    report = result["audio_verification"]
    assert result["hold_cleanup"] and "error" in result and result["receipts"] == []
    assert report["loudness_status"] == "unmet_in_measured_windows"
    assert report["peak_status"] == "met" and report["arrangement_complete"]
    assert sum(w["duration_seconds"] for w in report["windows"]) == 120.


async def test_locked_reference_is_protected_from_other_commands_in_the_batch(monkeypatch):
    from ai_agent.composer import direct_midi
    from tests.test_direct_midi_composer import _clip, _compose, _draft, _note

    monkeypatch.setattr(direct_midi, "_write", AsyncMock(return_value=_draft(_note())))
    commands, error = await _compose(
        clips=[_clip(_note())], args={"reference_clip_ids": ["original"], "destination": {"new_row": {"name": "Answer"}}},
        extra=[{"name": "row.set_muted", "args": {"row_id": 1, "muted": True}}],
        creative_provider="direct_midi",
    )
    assert commands == [] and "locked reference" in error


async def test_joint_score_requires_the_exact_roster_and_counts_usage_once(monkeypatch):
    from ai_agent.composer import direct_midi
    from ai_agent.composer.providers import ProviderError

    request = {"parts": [{"row_name": "Piano"}, {"row_name": "Bass"}]}
    notes = [MidiNote(pitch=60, start_beat=0., length_beats=.5, velocity=.8)]
    def part(name):
        return direct_midi.EnsemblePart(row_name=name, instrument_id=name, musical_plan="Play the answer.",
                                        length_beats=4., notes=notes)

    writer = AsyncMock(return_value=(direct_midi.EnsembleDraft(parts=[part("Bass"), part("Piano")]), "composer", {"output_tokens": 80}))
    monkeypatch.setattr(direct_midi, "_structured", writer)
    result = await direct_midi.write_ensemble(request, None)
    assert set(result) == {"Piano", "Bass"}
    assert sum(usage.get("output_tokens", 0) for _, _, usage in result.values()) == 80
    writer.return_value = direct_midi.EnsembleDraft(parts=[part("Bass"), part("Bass")]), "composer", {}
    with pytest.raises(ProviderError, match="exactly"):
        await direct_midi.write_ensemble(request, None)


@pytest.mark.parametrize(("arranged", "loudness", "expected"), [(True, "met", "completed"), (True, "unmet", "partial"), (False, "met", "partial")])
async def test_approved_master_requires_both_arrangement_and_loudness(monkeypatch, arranged, loudness, expected):
    import time

    from ai_agent.graphs.agent import graph

    monkeypatch.setattr(graph, "interrupt", lambda _: {"kind": "approval", "approved": True})
    monkeypatch.setattr(graph, "_cfg", lambda: {"ctx": object(), "started": monotonic()})
    monkeypatch.setattr(graph, "_commit_whole_song_peak", AsyncMock(return_value={
        "messages": [], "receipts": [], "revision_after": "verified",
        "whole_song_verification": {"verified": True, "peak_status": "met", "loudness_status": loudness},
    }))
    result = await graph.confirm({"pending": {"whole_song_trial": {"target_lufs": -14.}, "production_peak": True,
                                               "expires_ms": (time.time() + 10) * 1000},
                                  "production_outcome": {"arrangement_verification": {"complete": arranged}}})
    assert result["production_outcome"]["status"] == expected
    assert result["production_outcome"]["verified_revision"] == "verified"


@pytest.mark.parametrize("remaining,should_render", [(350., True), (20., False)])
async def test_master_budget_begins_at_mastering_and_reserves_final_readback(monkeypatch, remaining, should_render):
    from types import SimpleNamespace

    from ai_agent.composer import peak_refinement
    from ai_agent.config import get_settings
    from ai_agent.graphs.goal import graph

    settings = get_settings()
    monkeypatch.setattr(settings, "composer_whole_song_refinement_seconds", 155.)
    monkeypatch.setattr(settings, "composer_whole_song_render_seconds", 45.)
    choose = AsyncMock(return_value={"decision": "render_unavailable"})
    monkeypatch.setattr(peak_refinement, "supports_whole_song_peak", lambda _: True)
    monkeypatch.setattr(peak_refinement, "choose_whole_song_peak", choose)
    now = monotonic()
    ctx = SimpleNamespace(bridge=AsyncMock(), manifest={}, payload={"ask_via_agent": True},
                          meta={"production_deadline": now + remaining})
    ctx.bridge.snapshot.return_value = {"state_digest": "arranged"}
    result = await graph._master_batch({"plan": {"mix": {"targets": {"true_peak_dbtp": -1., "integrated_lufs": -14.}}},
                                        "arrangement_verification": {"end_beat": 128}}, ctx)
    if should_render:
        assert choose.await_count == 1 and now + 109 < choose.await_args.kwargs["deadline"] < now + 111
    else:
        assert choose.await_count == 0 and "budget" in result["error"]
