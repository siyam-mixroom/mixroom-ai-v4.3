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


@pytest.mark.parametrize("headroom,remaining,expected", [
    (0., 20., "loudness_target_unmet"),
    (11., 20., "approval_required"),
    (11., 10., "budget_exhausted"),
])
async def test_quiet_vlog_accepts_only_safe_measured_gain(headroom, remaining, expected):
    revision, after = "a" * 64, "b" * 64
    sent = []

    class Bridge:
        async def query(self, name, args, *, timeout_s):
            gain = args["gain_db"]
            sent.append(gain)
            changed = gain is not None or args["expected_state_digest"] == after
            wave = _waveform(args["expected_state_digest"], gain, low=changed)
            level = 6. if changed else 0.
            wave["observed_gain_db"] = level if args["expected_state_digest"] == after else 0.
            wave["loudness"].update(integrated_lufs=-31.1 + level, true_peak_dbtp=-1.35 - headroom + level)
            return _scope(wave)

        async def steering(self, _):
            return []

    result = await choose_whole_song_peak(Bridge(), revision, [], deadline=monotonic() + remaining, target_lufs=-14.)
    assert result["decision"] == expected
    if expected == "approval_required":
        assert result["proposal"]["gain_db"] == 6.
        assert result["verification_seconds"] >= 3.
        assert result["candidate"]["loudness"]["integrated_lufs"] == pytest.approx(-25.1)
        proof = await verify_whole_song_peak(Bridge(), result, after, deadline=monotonic() + 10.)
        assert proof["decision"] == "verified_applied"
    elif expected == "budget_exhausted":
        assert result["reason"] == "verification_reserve"
        assert sent == [None]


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


@pytest.mark.parametrize("remaining,should_render", [(350., True), (20., True), (.5, False)])
async def test_master_budget_begins_at_mastering_and_stays_within_turn(monkeypatch, remaining, should_render):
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
                          meta={"production_turn_deadline": now + remaining})
    ctx.bridge.snapshot.return_value = {"state_digest": "arranged"}
    result = await graph._master_batch({"plan": {"mix": {"targets": {"true_peak_dbtp": -1., "integrated_lufs": -14.}}},
                                        "arrangement_verification": {"end_beat": 128}}, ctx)
    if should_render:
        assert choose.await_count == 1
        deadline = choose.await_args.kwargs["deadline"]
        assert now + min(remaining, 155.) <= deadline < now + min(remaining, 155.) + 1.
        assert deadline <= ctx.meta["production_turn_deadline"]
    else:
        assert choose.await_count == 0 and "budget" in result["error"]


def test_authored_section_follows_only_earlier_exact_copies_on_the_same_row():
    from ai_agent.graphs.goal.plan import authored_section

    part = {"role": "chords", "row_name": "Piano"}
    first = {"name": "A", "length_bars": 8, "parts": [part]}
    variation = {**first, "name": "B", "parts": [{**part, "reuse_from_section": "A", "reuse_variation": "phrase"}]}
    copy = {**first, "name": "C", "parts": [{**part, "reuse_from_section": "B"}]}
    last = {**first, "name": "D", "parts": [{**part, "reuse_from_section": "C"}]}
    plan = {"sections": [first, variation, copy, last]}
    assert authored_section(plan, "D", part) is variation
    assert authored_section(plan, "D", {**part, "row_name": "Other keys"}) is None
    copy["length_bars"] = 4
    assert authored_section(plan, "D", part) is None
    copy["length_bars"] = 8
    copy["parts"][0]["reuse_from_section"] = "D"
    assert authored_section(plan, "D", part) is None


def test_joint_core_can_establish_an_original_main_groove_after_a_sparse_intro():
    from ai_agent.graphs.goal.plan import main_section

    parts = [{"role": "chords", "row_name": "Piano"}, {"role": "bass", "row_name": "Bass"}]
    opening = {"name": "Opening", "length_bars": 8, "function": "intro", "energy": .3, "parts": deepcopy(parts)}
    main = {**opening, "name": "Main", "function": "verse", "energy": .5, "parts": deepcopy(parts)}
    plan = {"composer_workflow": "direct_song_v2", "sections": [opening, main]}
    assert qualify_development(plan) == []
    assert main_section(plan) is main
    assert not any(p.get("development_source") for p in main["parts"])


async def test_vlog_mix_stages_only_owned_rows_from_a_current_whole_song_render(monkeypatch):
    from types import SimpleNamespace

    from ai_agent.composer import peak_refinement
    from ai_agent.graphs.goal import graph

    settings = graph.get_settings()
    monkeypatch.setattr(settings, "composer_whole_song_peak_enabled", True)
    snapshot = {"state_digest": "r", "rows": [{"row_id": 1, "name": "Piano", "gain_db": 0.},
                                               {"row_id": 2, "name": "Bass", "gain_db": -2.}],
                "clips": [{"clip_id": "a", "row_id": 1}, {"clip_id": "b", "row_id": 2}]}
    verification = {"complete": True, "end_beat": 240., "parts": [{"clip_ids": ["a"]}, {"clip_ids": ["b"]}]}
    plan = {"composer_workflow": "direct_song_v2", "blueprint": {"intended_use": "background"},
            "project": {"tempo_bpm": 120, "meter": {"numerator": 4, "denominator": 4}},
            "rows": [{"row_name": "Piano", "role": "chords"}, {"row_name": "Bass", "role": "bass"}],
            "sections": [{"name": "Main", "function": "verse", "length_bars": 8, "start_bar": 1, "energy": .5,
                          "parts": [{"row_name": "Piano", "role": "chords"}, {"row_name": "Bass", "role": "bass"}]}],
            "mix": {"targets": {"integrated_lufs": -14., "true_peak_dbtp": -1.}}}
    state = {"plan": plan, "created_rows": [1, 2], "mix_next_pass": 1, "arrangement_verification": verification}
    manifest = {"commands": ["mix.apply_goal", "row.adjust_gain_db", "project.set_master_gain_db"],
                "queries": ["analysis.rows", "analysis.whole_song_peak", "project.snapshot"], "access": {"can_mutate": True}}
    ctx = SimpleNamespace(run_id="song", payload={"ask_via_agent": True}, manifest=manifest,
                          meta={"production_turn_deadline": monotonic() + 600., "goal_verified_revision": "r"},
                          bridge=SimpleNamespace(snapshot=AsyncMock(return_value=snapshot), query=AsyncMock(return_value={})))
    wave = {"scope": "project", "project_revision": "r", "render_config": "juce_whole_song_master_pcm16_v1",
            "range_beats": [0, 240], "pcm_sha256": "a" * 64, "trial_gain_db": None,
            "loudness": {"integrated_lufs": -38., "true_peak_dbtp": -26.1}}
    render = AsyncMock(return_value=wave)
    monkeypatch.setattr(peak_refinement, "render_whole_song_peak", render)
    monkeypatch.setattr(graph, "_cancelled", AsyncMock(return_value=False))

    async def apply(_, commands, _label, revision, phase):
        assert revision == "r" and phase == "mix:2"
        return [{"ok": True, "command_id": c["command_id"]} for c in commands], None

    batch = AsyncMock(side_effect=apply)
    monkeypatch.setattr(graph, "_apply", batch)
    result = await graph._mix_batch(state, ctx)
    assert result["background_trims_db"] == {"1": 6., "2": 6.}
    batch.assert_awaited_once()
    await graph._mix_batch({**state, **result}, ctx)
    batch.assert_awaited_once()

    ctx.meta["production_turn_deadline"] = monotonic() + 20.
    assert not (await graph._mix_batch(state, ctx))["receipts"]
    render.assert_awaited_once()
    batch.assert_awaited_once()
    ctx.meta["production_turn_deadline"] = monotonic() + 600.

    for override in ({"project_revision": "old"}, {"range_beats": [0, 32]}, {"scope": None}, {"trial_gain_db": 6.},
                     {"loudness": {"integrated_lufs": -38., "true_peak_dbtp": -1.4}},
                     {"loudness": {"integrated_lufs": None, "true_peak_dbtp": -80.}}):
        render.return_value = {**wave, **override}
        assert not (await graph._mix_batch(state, ctx))["receipts"]
    render.return_value = wave
    for change in ({"created_rows": [1]}, {"arrangement_verification": {**verification, "complete": False}},
                   {"plan": {**plan, "reference_clip_ids": ["source"]}}):
        assert not (await graph._mix_batch({**state, **change}, ctx))["receipts"]
    snapshot["rows"][0]["gain_db"] = 5.7
    assert not (await graph._mix_batch(state, ctx))["receipts"]
    snapshot["rows"][0]["gain_db"] = 0.
    snapshot["clips"].append({"clip_id": "original vocal", "row_id": 1})
    assert not (await graph._mix_batch(state, ctx))["receipts"]
    batch.assert_awaited_once()
