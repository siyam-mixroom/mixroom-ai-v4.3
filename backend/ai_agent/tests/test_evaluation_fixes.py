from unittest.mock import AsyncMock

import pytest

from ai_agent.composer.drum_edit import hat_interval
from ai_agent.composer.graph import realize_commands
from ai_agent.graphs.agent.tools import provider_schema
from ai_agent.graphs.goal.mix import background_limiter_stage

REQUEST = "Keep the kick and snare groove. Vary the hi-hats every eight bars and add a short fill before the ending."


@pytest.mark.parametrize("structured", [False, True])
async def test_scoped_drum_variation_never_touches_other_notes(structured):
    notes = [dict(pitch=[36, 42, 38, 42][i % 4], start_beat=i / 4, length_beats=.03125, velocity=.75)
             for i in range(905)]
    clip = dict(clip_id="dense", row_id=2, kind="midi", start_beat=7, length_beats=228, note_count=905)
    source = AsyncMock(return_value={"clip_id": "dense", "length_beats": 228, "notes": notes, "note_count": 905})
    args = {"role": "drums", "clip_id": "dense", "operation": "variation", "variation_kind": "rhythmic"}
    if structured:
        args["hat_phrasing"] = {"interval_bars": 8, "ending_fill": True}
    evidence = []
    commands, error = await realize_commands([{"name": "compose", "args": args}],
        snapshot={"project": {}, "rows": [{"row_id": 2, "instrument_id": "drumkit"}], "clips": [clip]},
        manifest={"instruments": [{"instrument_id": "drumkit", "name": "GM Drum Kit", "note_names": {
            "36": "Kick", "38": "Snare", "42": "Closed Hi-Hat", "46": "Open Hi-Hat", "49": "Crash", "45": "Tom"}}],
                  "limits": {"max_notes_per_replacement": 2048}},
        user_text="Varia los acentos." if structured else REQUEST, digest="r", run_id="drums",
        read_notes=source, evidence=evidence)
    assert error is None
    [cmd] = commands
    assert cmd["name"] == "midi.replace_notes" and cmd["args"]["clip_id"] == "dense"
    out = cmd["args"]["notes"]
    assert [n for n in out if n["pitch"] in (36, 38)] == [n for n in notes if n["pitch"] in (36, 38)]
    assert {int(n["start_beat"] // 32) for n in out if n["pitch"] == 42 and n["velocity"] != .75} == set(range(8))
    assert len(out) == 908 and evidence[0]["ending_fill_attacks_added"] == 3
    source.assert_awaited_once()


def test_reversed_drum_intent_is_not_hat_phrasing():
    assert hat_interval("Keep the hi-hats intact. Vary the kick and snare every eight bars.") is None


def test_provider_schema_leaves_full_device_validation_intact():
    ids = [f"instrument-{i}" for i in range(128)]
    schema = {"properties": {"new_row": {"properties": {"instrument_id": {"type": "string", "enum": ids}}}}}
    assert "enum" not in provider_schema(schema)["properties"]["new_row"]["properties"]["instrument_id"]
    assert schema["properties"]["new_row"]["properties"]["instrument_id"]["enum"] == ids


def test_gain_stage_requires_matching_render_and_device_controls():
    wave = dict(project_revision="r", scope="scope", pcm_sha256="hash", range_beats=[0, 128], observed_gain_db=0,
                render_config="juce_whole_song_master_pcm16_v1", loudness=dict(integrated_lufs=-38, true_peak_dbtp=-20))
    device = {"commands": ["effect.ensure_configured"], "effects": [
        {"effect_id": "Limiter", "parameters": [{"parameter_id": "Threshold"}, {"parameter_id": "Ceiling"}]}]}
    def stage(w, m):
        return background_limiter_stage(w, {1: -4., 2: -6.}, revision="r", end=128,
            targets={"integrated_lufs": -14., "true_peak_dbtp": -1.}, manifest=m)
    cmds = stage(wave, device)
    assert len(cmds) == 2
    for c in cmds:
        threshold, ceiling = [param["value"] for param in c["args"]["parameters"]]
        assert 0 <= threshold < ceiling <= 1 and (ceiling-threshold)*40 == pytest.approx(24)
    assert stage({**wave, "project_revision": "stale"}, device) == []
    assert stage(wave, {}) == []


def test_protected_automation_uses_actual_points_and_fails_closed_for_older_clients():
    from ai_agent.graphs.goal.mix import song_faders
    row = {"row_id": 7, "gain_db": 0., "automation_targets": [{"target_id": "volume"}]}
    snapshot = {"rows": [row], "clips": [{"row_id": 7, "clip_id": "a"}]}
    verified = {"complete": True, "parts": [{"clip_ids": ["a"]}]}
    assert song_faders(snapshot, verified, {7}) == {}
    row["has_user_automation"] = False
    assert song_faders(snapshot, verified, {7}) == {7: 0.}
    row["has_user_automation"] = True
    assert song_faders(snapshot, verified, {7}) == {}


def test_explicit_request_to_omit_fill_wins_over_tool_arguments():
    from ai_agent.composer.drum_edit import requested_ending_fill
    assert not requested_ending_fill("Vary the hats. Don't add a final fill.", True)


async def test_device_catalog_search_keeps_every_sound_selectable():
    import json

    from ai_agent.contracts import get_contracts
    from ai_agent.graphs.agent.readers import conversation_tools
    from ai_agent.graphs.agent.snapshot import instrument_catalog_text

    instruments = [{"name": f"GM Piano {i}", "instrument_id": f"gm-bank-{i}"} for i in range(128)]
    manifest = {"instruments": instruments}
    assert "gm-bank-127" not in instrument_catalog_text(manifest)
    tools = conversation_tools(manifest, get_contracts(), AsyncMock(), None, language="en", app_version=None)
    search = next(tool for tool in tools if tool.name == "find_instrument")
    found = json.loads(await search.ainvoke({"query": "piano 127"}))
    assert found["matches"] == [{"name": "GM Piano 127", "instrument_id": "gm-bank-127"}]
    broad = json.loads(await search.ainvoke({"query": "piano"}))
    assert broad["total"] == 128 and len(broad["matches"]) == 16
