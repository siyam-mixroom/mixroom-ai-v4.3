"""Run the real WebSocket gateway and worker with a scripted model and disposable storage."""
from __future__ import annotations

import asyncio
import hashlib
import json
import math
import os
import socket
import time
import uuid
from datetime import UTC, datetime, timedelta
from pathlib import Path
from urllib.parse import urlsplit

import pytest
import uvicorn
from langchain_core.messages import AIMessage
from langgraph.checkpoint.memory import MemorySaver
from redis.asyncio import Redis
from sqlalchemy import select
from starlette.websockets import WebSocketDisconnect
from websockets.asyncio.client import connect

from ai_agent.api.app import create_app
from ai_agent.api.ws import WsSession
from ai_agent.auth import mint_token
from ai_agent.bridge import relay
from ai_agent.bridge.daw_bridge import DawBridge
from ai_agent.composer.audio_evidence import WHOLE_SONG_PEAK_QUERY
from ai_agent.config import get_settings
from ai_agent.docs.search import MemoryDocStore
from ai_agent.graphs import dispatch
from ai_agent.graphs.agent.graph import charge_goal_run, resume_agent, run_agent
from ai_agent.storage import db, delivery
from ai_agent.storage.models import LlmCall, Run
from ai_agent.workers import runner
from ai_agent.workers.worker import Worker
from fake_daw import FakeDaw

from .hosted_acceptance_report import artifact, bounded_step, hosted_report, record_run, stop_native_process
from .hosted_house_acceptance import measure_house

pytestmark = pytest.mark.skipif(
    os.environ.get("AI_AGENT_WS_STORAGE_TESTS") != "1",
    reason="requires a disposable migrated PostgreSQL database and local Redis",
)

_TEMPO = 115
_REPO_ROOT = Path(__file__).resolve().parents[3]
_BUILD = "Build the acceptance loop."
_STEER = "Use 94 BPM for this build instead."
_CANCEL = "Set the tempo to 99 BPM."
_REVOKE = "Set the tempo to 103 BPM."
_RESTART = "Confirm the restart marker."
_LOCAL_MIDI = "Compose a short original piano motif using local MIDI-LLM."
_DENSE_MIDI = "Compose sixteen bars of dense piano."
_REFERENCE_REQUEST = "Use the attached imported MIDI as read-only references."
_WAVEFORM = "Measure the native piano mix."
_WHOLE_SONG_FAULT = "Check the master with the candidate deadline shortened."
_TWO_MINUTES = "make a 2minit long bg music for my youtube video"
_VLOG = "make a nice 2m bg music for my youtube vlog video"
_TUBULAR_BELLS = "sfz.vsco_2_ce_1_1_0_tubularbells"
_HARMONIC_CUE = "Create a 30-second cinematic piano cue with a gentle ending and check its harmony."
_SHORT_NATIVE_REQUESTS = {
    "harmonic_production": _HARMONIC_CUE,
    "cinematic_native": "Create a 30-second cinematic piano and soft pad cue with a gentle ending.",
    "whole_song_production_trim": "Create a 30-second cinematic piano and soft pad cue with a gentle ending.",
    "house_native": "Create a 30-second house loop with an audible bassline and drums.",
}
_WHOLE_SONG_PRODUCTIONS = {"whole_song_production", "whole_song_production_trim"}
_NATIVE_PRODUCTIONS = {"two_minutes", "vlog_pitch_range", *_WHOLE_SONG_PRODUCTIONS, *_SHORT_NATIVE_REQUESTS}
_MIX_SCOPE_REQUESTS = {
    "Build the mixed fixture group.": "setup",
    "Adjust the MIDI instrument balance.": "row",
    "Adjust the mixed group balance.": "group",
    "Process the mixed master.": "master",
    "Mute the MIDI fixture instrument.": "mute",
    "Try mixing the muted MIDI instrument.": "muted",
    "Try mixing the silent reference.": "silent",
}


def _native_mix_scopes(tools, operation):
    if "query_project_snapshot" not in tools:
        return _native_call("query_project_snapshot", {"profile": "essential"}, f"{operation}-snapshot")
    snapshot = json.loads(tools["query_project_snapshot"].content)
    rows = {row["name"]: row["row_id"] for row in snapshot["rows"]}
    if operation == "setup":
        if "compose" not in tools:
            return _native_call("compose", {"role": "chords", "brief": "Two bars of native piano", "length_bars": 2,
                                "new_row_name": "Scope Piano", "density": "high", "instrument_id": "sfz.vsco.upright_piano",
                                "harmony": {"harmonic_rhythm_beats": 4, "progression": [{"chord": "C"}]}},
                                "scope-piano")
        composition = json.loads(tools["compose"].content)
        assert composition["ok"], composition
        if tools["query_project_snapshot"].tool_call_id != "scope-group-snapshot":
            return _native_call("query_project_snapshot", {"profile": "essential"}, "scope-group-snapshot")
        if "group_create" not in tools:
            return _native_call("group_create", {"row_ids": [rows["Reference tone"], rows["Scope Piano"]], "name": "Fixture Mix"}, "scope-group")
        assert json.loads(tools["group_create"].content)["ok"]
    elif operation == "mute":
        if "row_set_muted" not in tools:
            return _native_call("row_set_muted", {"row_id": rows["Scope Piano"], "muted": True}, "scope-mute")
        assert json.loads(tools["row_set_muted"].content)["ok"]
    else:
        if "mix_apply_goal" not in tools:
            if operation == "group":
                group = next(item for item in snapshot["groups"] if item["name"] == "Fixture Mix")
                target = {"scope": "group", "group_id": group["group_id"]}
            elif operation == "master":
                target = {"scope": "master"}
            else:
                target = {"scope": "row", "row_id": rows["Silent reference" if operation == "silent" else "Scope Piano"]}
            intent = {"kind": "limiter" if operation == "master" else "balance",
                      "direction": "up" if operation == "master" else "down", "descriptor": None}
            return _native_call("mix_apply_goal", {"target": target, "intents": [intent], "intensity": .4,
                                "execution_profile": "producer_safe", "audibility": "subtle", "style_tags": [],
                                "reset_fx": False, "reference": None}, f"scope-{operation}")
        result = json.loads(tools["mix_apply_goal"].content)
        expected = operation not in {"muted", "silent"}
        assert result["ok"] is expected, result
        if not expected:
            assert result["error"] == "apply_failed" and result["applied"] is False, result
            assert "restored the project" in result["message"], result
    return AIMessage(content=f"Verified mix fixture operation {operation}.")


def _two_minute_plan(request):
    if request.user_text in _SHORT_NATIVE_REQUESTS.values():
        house = request.user_text == _SHORT_NATIVE_REQUESTS["house_native"]
        lengths = [4, 4, 4, 4 if house else 3]
        roles = ("drums", "bass", "chords") if house else ("chords", "pad", "melody")
        sections = []
        for i, (name, function) in enumerate((("Intro", "intro"), ("Main", "verse"), ("Lift", "other"), ("Ending", "outro"))):
            section_roles = roles if i in {1, 2} or house else roles[:2]
            if request.user_text == _HARMONIC_CUE:
                section_roles = ("chords", "melody")
            parts = [{"role": role, "row_name": role.title(), "density": "medium",
                      **({"reuse_from_section": "Main"} if i > 1 else {}),
                      **({"instrument_hint": "Upright Piano"} if request.user_text == _HARMONIC_CUE else {})} for role in section_roles]
            sections.append({"name": name, "function": function, "start_bar": 1 + 4 * i, "length_bars": lengths[i],
                             "energy": (.66 if house else .4) - .08 * (i == 3), "density": "medium",
                             "parts": parts, "harmony": {"harmonic_rhythm_beats": 4, "progression": [{"chord": "Cmaj9"}]}})
        return {"title": "House Cue" if house else "Evening Cue",
                "project": {"key": "C", "scale": "major", "tempo_bpm": 128 if house else 120,
                            "meter": {"numerator": 4, "denominator": 4}}, "sections": sections,
                "style_tags": ["house" if house else "cinematic"],
                # House normally uses compression, outside this narrow profile.
                **({"mix": {"profile": "warm_spacious"}} if house or request.user_text == _HARMONIC_CUE else {})}
    vlog = request.user_text == _VLOG
    shared = ("drums", "bass", "chords", "pad")
    harmony = {"harmonic_rhythm_beats": 4, "progression": [
        {"chord": chord} for chord in (("Fmaj9", "C7") if vlog else ("Cmaj9",))
    ]}
    sections = []
    for name, function, start, length, roles, new, previous in (
        ("Intro", "intro", 1, 12, shared, shared, ""),
        ("Main A", "verse", 13, 16, (*shared, "melody"), ("melody",), "Intro"),
        ("Main B", "other", 29, 16, (*shared, "melody", "arp"), ("arp",), "Main A"),
        ("Outro", "outro", 45, 16, (*shared, "melody"), (), "Main A"),
    ):
        parts = [{"role": role, "row_name": role.title(), "density": "high" if role == "chords" else "low",
                  **({"instrument_hint": "Tubular Bells"} if vlog and role == "arp" else {}),
                  **({"reuse_from_section": previous} if role not in new else {})} for role in roles]
        sections.append({"name": name, "function": function, "start_bar": start, "length_bars": length,
                         "energy": .35, "density": "low", "parts": parts, "harmony": harmony})
    song = {"title": "Quiet Current", "project": {"key": "F" if vlog else "C", "scale": "major", "tempo_bpm": 120,
            "meter": {"numerator": 4, "denominator": 4}}, "sections": sections, "style_tags": ["minimal electronic"]}
    if os.getenv("AI_AGENT_NATIVE_SONG_BLUEPRINT") == "1":
        song["blueprint"] = {"objective": "Warm accompaniment for speech", "intended_use": "background",
                             "theme": "A three-note response with rests", "phrase_bars": 4,
                             "transition": "Introduce two higher notes before the return", "ending": "Reduce density"}
    return song


def _two_minute_spec(brief, _errors):
    role = brief["role"]
    harmony = brief["harmony"]
    vlog = harmony["progression"][0]["chord"] == "Fmaj9"
    if role == "drums":
        notation = {"kind": "drums", "drums": {"steps_per_bar": 16, "lanes": {"kick": "x.......x.......", "snare": "....x.......x..."}}}
    elif role in {"pad", "chords"}:
        notation = {"kind": "chords", "chords": {"harmony": harmony, "voicing": "pad" if role == "pad" else "close",
                     "rhythm": "x---------------" if role == "pad" else "x---x---x---x---", "octave_center": 4}}
    elif role == "arp":
        notation = {"kind": "arp", "arp": {"harmony": harmony, "rate": "1/4" if vlog else "1/8",
                                         "pattern": "up", "octaves": 3 if vlog else 1}}
        if vlog:
            from ai_agent.composer.render import render

            assert brief["constraints"]["instrument_id"] == _TUBULAR_BELLS
            unrestricted = render({"notation": notation}, brief, None)
            assert {81, 82} <= {note["pitch"] for note in unrestricted["notes"]}
    else:
        notation = {"kind": "line", "line": {"tokens": "C2/2 r/2" if role == "bass" else "E4/4 G4/4 r/2"}}
    if direction := brief.get("song_direction"):
        phrases = [{"bars": item["bars"], "notation": notation} for item in direction["phrases"]]
        if role == "melody":
            phrases[1] = {"bars": phrases[1]["bars"], "repeat_of": 0}
            phrases[-1]["notation"] = {"kind": "line", "line": {"tokens": "G4/4 F4/4 r/8"}}
        # Keep legacy long-chord segmentation exact for the paired regression.
        notation = {"kind": "phrases", "phrases": phrases} if role != "chords" else notation
    return {"role": role, "instrument": {"instrument_id": brief["constraints"]["instrument_id"], "reason": "Native fixture"},
            "notation": notation, "performance": {"velocity": "soft"}, "summary": f"Fixture {role}"}


def _harmonic_spec(brief, errors):
    spec = _two_minute_spec(brief, errors)
    if brief["role"] == "melody":
        spec["notation"] = {"kind": "line", "line": {"tokens": "C#4/4 F#4/4 C#4/4 F#4/4"}}
    return spec

def _native_two_minutes(tools, request):
    short = request in _SHORT_NATIVE_REQUESTS.values()
    assert "produce_decide" not in tools, "Approved production should return an evidence-backed final without another model call"
    if "ask_user" in tools:
        assert json.loads(tools["ask_user"].content)["approved"] is True
        return _native_call("produce_decide", {"decision": "build"}, "two-minute-build")
    if "produce" in tools:
        plan = json.loads(tools["produce"].content)["plan"]
        if short:
            assert len(plan["sections"]) == 4 and plan["length_bars"] in {15, 16}, plan
        else:
            assert plan["length_bars"] == 60 and [section["bars"] for section in plan["sections"]] == [15] * 4
        question = "Build the four-section cue?" if short else "Build the two-minute Quiet Current arrangement?"
        return _native_call("ask_user", {"question": question}, "two-minute-approve")
    return _native_call("produce", {"request": request, "kind": "new_song",
                                    **({"length_seconds": 30 if short else 120} if short or request == _VLOG else {})}, "two-minute-plan")
_PEAK_EFFECT = "Configure the reference tone EQ."
_CALIBRATE = "Calibrate the reference tone."
_PEAK_REJECT = "Try to reduce excessive true peak using the silent row."
_PEAK = "Reduce excessive true peak in the reference tone."
_PEAK_SAFE = "Check the reference tone headroom again."


_PHRASE_EQ = "Configure the melody EQ."
_PHRASE = "Vary the repeated melody while preserving its pitches and the other track."


_HOSTED_REQUESTS = {
    "vlog": "Make a nice 2m background music for my YouTube vlog video.",
    "cinematic": "Create a 30-second emotional cinematic piano and strings piece.",
    "house": "Generate an energetic house loop with a bassline and drums.",
    "lofi": "Create a 30-second lo-fi piano instrumental with a soft drum groove for voiceover.",
    "accompany": "Compose one chord accompaniment clip on a new track under the existing melody. Use the melody as a read-only reference and leave all existing clips, tracks, and project settings unchanged.",
    "preserve": "Improve the repeated melody using accents. Keep the melody's pitches and attacks and leave the unrelated audio intact.",
    "bass_kick": "Move two bass attacks closer to the kick in the Kick only clip. Preserve the bass pitches, durations and velocities, and leave the kick and other tracks intact.",
    "chord_voicing": "Open up the low chords with octave voicing. Keep the lowest voice fixed and preserve note attacks, duration, velocity and all other tracks.",
}
_HOSTED_REFINEMENTS = {"preserve": "phrase_development", "bass_kick": "bass_kick", "chord_voicing": "chord_voicing"}


_V21_REQUESTS = {
    "midi_phrase_v21": "Develop the repeated melody with accents, keeping all pitches and attacks.",
    "midi_bass_v21": "Bring the selected bass attacks closer to the kick without changing the pitches or the kick.",
    "midi_chord_v21": "Open up the crowded low chords with octave voicing while locking the bass voice.",
    "midi_register_v4": "Separate the piano chord register from the sustained pad. Keep the pad and bass voice fixed.",
    "midi_register_late_v4": "Separate the piano chord register from the sustained pad in the later section. Keep the pad and bass voice fixed.",
}
_STALE_V21 = "Prepare a MIDI variation for the "


def _native_v21(tools, request):
    if "refine_midi" in tools:
        result = json.loads(tools["refine_midi"].content)
        if request.startswith(_STALE_V21):
            assert not result.get("applied"), result
            if "fault regression" in request:
                assert result["decision"] == "comparison_unavailable" and result["search"]["usable_comparisons"] == 0, result
            elif "silent_target regression" in request:
                assert result["decision"] == "safe_no_change" and result["search"]["complete"], result
            elif "late regression" in request:
                assert result["decision"] == "unsupported" and result["reason"] == "context_and_tail_exceed_native_budget", result
            return AIMessage(content="Kept the original after the preview changed.")
        assert result.get("decision") == "verified_applied" and result["applied"], result
        assert result["final"]["pcm_sha256"] == result["candidate"]["pcm_sha256"]
        assert result["final"]["render_fingerprint"] == result["candidate"]["render_fingerprint"]
        assert result["baseline"]["pcm_sha256"] != result["final"]["pcm_sha256"]
        assert 2 <= result["search"]["render_attempts"] <= 4, result
        return AIMessage(content="Verified the approved MIDI variation.")
    if "evaluate_midi" not in tools:
        return _native_call("evaluate_midi", {"scope": "clip", "clip_id": "midi_target"}, "evaluate-source")
    material = json.loads(tools["evaluate_midi"].content)
    assert material["ok"] and material["evaluated_parts"] == 1, material
    args: dict = {"clip_id": "midi_target"}
    if request.startswith((_V21_REQUESTS["midi_register_v4"], _V21_REQUESTS["midi_register_late_v4"])):
        args.update(objective="chord_voicing", editable=["octave"], voicing_goal="reference_register",
                    reference_clip_ids=["pad_reference"], preservation={"lock_bass_voice": True})
    elif request.startswith(_V21_REQUESTS["midi_bass_v21"]):
        args.update(objective="bass_kick", editable=["onset"], reference_clip_ids=["kick_reference"])
    elif request.startswith(_V21_REQUESTS["midi_chord_v21"]):
        args.update(objective="chord_voicing", editable=["octave"], preservation={"lock_bass_voice": True})
    else:
        args.update(objective="phrase_development", editable=["onset", "velocity"] if request.endswith("Fixture 0.") else ["velocity"])
        if not request.startswith(_STALE_V21):
            args["phrase_range"] = {"start_beat": 8, "end_beat": 12}
    return _native_call("refine_midi", args, "iso-v21")


def _native_phrase(tools, request, effects):
    clip_id = "repetitive_melody"
    if request == _PHRASE_EQ:
        if "effect_ensure_configured" in tools:
            result = json.loads(tools["effect_ensure_configured"].content)
            assert result["ok"], result
            return AIMessage(content="Configured the melody EQ.")
        if "query_project_snapshot" not in tools:
            return _native_call("query_project_snapshot", {"profile": "essential"}, "phrase-project")
        rows = json.loads(tools["query_project_snapshot"].content)["rows"]
        row = next(row for row in rows if row["name"] == "Repeated melody")
        eq = next(effect for effect in effects if effect["effect_id"] == "EQ 3-Band")
        return _native_call("effect_ensure_configured", {"row_id": row["row_id"], "effect_id": eq["effect_id"],
                            "parameters": [{"parameter_id": eq["parameters"][0]["parameter_id"], "value": .53}]},
                            "phrase-eq")
    if "evaluate_midi" not in tools:
        return _native_call("evaluate_midi", {"scope": "clip", "clip_id": clip_id}, "phrase-evaluate")
    evaluation = json.loads(tools["evaluate_midi"].content)
    finding = next(finding for part in evaluation["parts"] for finding in part["findings"]
                   if finding["code"] == "repeated_phrase_shape")
    assert finding["clip_id"] == clip_id and finding["beats"] == [4.0], finding
    assert finding["coverage"]["scope"] == "full_clip"
    if "refine_midi" not in tools:
        return _native_call("refine_midi", {"clip_id": clip_id, "objective": "phrase_development", "editable": ["velocity"],
                                          "phrase_range": {"start_beat": 4, "end_beat": 8}}, "phrase-compare")
    result = json.loads(tools["refine_midi"].content)
    assert result["ok"] and result["applied"] and result["verified"], result
    assert result["musical_evidence"]["improvement"] >= .06
    assert result["baseline"]["pcm_sha256"] != result["candidate"]["pcm_sha256"]
    assert result["candidate"]["pcm_sha256"] == result["final"]["pcm_sha256"]
    assert result["candidate"]["render_fingerprint"] == result["final"]["render_fingerprint"]
    assert result["baseline"]["project_revision"] == result["candidate"]["project_revision"] != result["final"]["project_revision"]
    assert result["final"]["midi_note_count"] == 8
    return AIMessage(content="Verified the varied phrase ending.")


def _native_peak(tools, *, request, effects):
    if "query_project_snapshot" not in tools:
        return _native_call("query_project_snapshot", {"profile": "essential"}, "peak-project")
    snapshot = json.loads(tools["query_project_snapshot"].content)
    row_name = "Silent reference" if request == _PEAK_REJECT else "Reference tone"
    row = next(row for row in snapshot["rows"] if row["name"] == row_name)
    if request == _PEAK_EFFECT:
        if "effect_ensure_configured" in tools:
            result = json.loads(tools["effect_ensure_configured"].content)
            assert result["ok"], result
            return AIMessage(content="Configured the reference tone EQ.")
        eq = next(effect for effect in effects if effect.get("effect_id") == "EQ 3-Band")
        parameter = eq["parameters"][0]["parameter_id"]
        return _native_call("effect_ensure_configured", {"row_id": row["row_id"], "effect_id": eq["effect_id"],
                            "parameters": [{"parameter_id": parameter, "value": .53}]}, "native-peak-eq")
    if request == _CALIBRATE:
        if "row_set_gain_db" in tools:
            assert json.loads(tools["row_set_gain_db"].content)["ok"]
            return AIMessage(content="Calibrated the reference tone.")
        if "query_analysis_master" not in tools:
            return _native_call("query_analysis_master", {"range": {"start_beat": 0, "end_beat": 8}, "upload_preview": False}, "measure-tone")
        report = json.loads(tools["query_analysis_master"].content)
        assert "analysis" in report, report
        assert "waveform" in report["analysis"], report
        peak = report["analysis"]["waveform"]["loudness"]["true_peak_dbtp"]
        gain = round(row["gain_db"] - .40 - peak, 3)
        assert -60 <= gain <= 6, (gain, peak)
        return _native_call("row_set_gain_db", {"row_id": row["row_id"], "gain_db": gain}, "calibrate-tone")
    if "refine_true_peak" not in tools:
        return _native_call("refine_true_peak", {"row_id": row["row_id"], "start_beat": 0, "end_beat": 8}, "native-refine")
    result = json.loads(tools["refine_true_peak"].content)
    if request == _PEAK_REJECT:
        assert result["ok"] and result["applied"] is False and result["decision"] == "no_observed_audio_change", result
        return AIMessage(content="Kept the original mix because the silent fader made no audible change.")
    if request == _PEAK_SAFE:
        assert result["ok"] and result["applied"] is False and result["decision"] == "already_meets_ceiling", result
        return AIMessage(content="The measured headroom already meets the ceiling.")
    assert result["ok"] and result["applied"] and result["verified"], result
    assert result["baseline"]["true_peak_dbtp"] > -1 >= result["final"]["true_peak_dbtp"], result
    assert abs(result["baseline"]["integrated_lufs"] - result["final"]["integrated_lufs"]) <= 1, result
    assert result["revision_before"] != result["revision_after"], result
    assert len(result["artifact_hashes"]) == 3 and all(len(digest) == 64 for digest in result["artifact_hashes"])
    return AIMessage(content="Verified the isolated true-peak trim.")


def _native_waveform(tools):
    if "compose" not in tools:
        return _native_call("compose", {"role": "chords", "brief": _WAVEFORM, "start_beat": 0, "length_bars": 2,
            "density": "high", "instrument_id": "sfz.vsco.upright_piano",
            "harmony": {"harmonic_rhythm_beats": 4, "progression": [{"chord": "C"}]}}, "waveform-piano")
    assert json.loads(tools["compose"].content)["ok"]
    if "query_project_snapshot" not in tools:
        return _native_call("query_project_snapshot", {"profile": "essential"}, "waveform-project")
    snapshot = json.loads(tools["query_project_snapshot"].content)
    clip, = snapshot["clips"]
    rows = [
        ("query_analysis_master", {"range": {"start_beat": 0, "end_beat": 8}, "upload_preview": False}),
        ("query_analysis_clip", {"clip_id": clip["clip_id"]}),
        ("query_analysis_rows", {"row_ids": [clip["row_id"]]}),
    ]
    for name, args in rows:
        if name not in tools:
            return _native_call(name, args, name)
        result = json.loads(tools[name].content)
        assert "preview_path" not in result and "preview_upload_id" not in result, result
        if name == "query_analysis_rows":
            result = next(row for row in result["rows"] if row["row_id"] == clip["row_id"])
        analysis = result.get("analysis", result)
        report = analysis.get("waveform")
        assert report, analysis
        assert report["project_revision"] == snapshot["state_digest"]
        assert report["sample_rate"] == analysis["pcm_sample_rate"] and report["channels"] in (1, 2)
        assert report["range_beats"] == [0, 8]
        assert len(report["sha256"]) == len(report["scope"]) == 64
        assert report["run_id"] and report["query_id"]
        assert -70 < report["loudness"]["integrated_lufs"] < 10
        assert -70 < report["loudness"]["true_peak_dbtp"] < 10
    return AIMessage(content="Verified master, clip and row waveform measurements.")


def _dense_spec(brief, _errors):
    return {"role": "chords", "instrument": {"instrument_id": brief["constraints"]["instrument_id"], "reason": "fixture piano"},
            "notation": {"kind": "chords", "chords": {"harmony": brief["harmony"], "voicing": "close",
                                                     "rhythm": "x---x---x---x---", "octave_center": 4}},
            "performance": {}, "summary": "Dense piano fixture."}


def _native_plan(_request):
    return {"title": "Acceptance loop", "project": {"key": "A", "scale": "minor",
            "meter": {"numerator": 4, "denominator": 4}, "tempo_bpm": 86},
            "style_tags": ["lofi"], "summary": "A four-bar acceptance loop.",
            "sections": [{"name": "Loop", "function": "loop", "start_bar": 1, "length_bars": 4,
                          "energy": 0.4, "density": "low", "parts": [{"role": "bass", "row_name": "Bass"}]}]}


def _unexpected_composition(_brief, _errors):
    raise AssertionError("Steering must pause this fixture before composition.")


def _native_call(name, args, call_id):
    return AIMessage(content="", tool_calls=[{"name": name, "args": args, "id": call_id}])


def _native_tempo(bpm, call_id):
    return _native_call("project_set_tempo",
                        {"bpm": bpm, "time_stretch_audio": False, "preserve_pitch": True}, call_id)


class ScriptedTempo:
    @staticmethod
    def complete_plan(refs):
        return AIMessage(content="", tool_calls=[{
            "name": "plan_update", "id": "verified-plan",
            "args": {"expected_revision": 1, "objective": "Verify the tempo edit",
                     "acceptance_criteria": ["The project reports the requested tempo."], "steps": [{
                         "id": "tempo", "description": "Set tempo and verify the DAW receipt.",
                         "status": "completed", "evidence": "The DAW confirmed the edit.",
                         "evidence_refs": refs, "criteria": [1],
                     }]},
        }])

    async def ainvoke(self, messages):
        tools = [message.name for message in messages if message.type == "tool"]
        ids = {getattr(message, "tool_call_id", None) for message in messages}
        if any(message.type == "human" and message.content == "Use 117 BPM instead." for message in messages):
            if "adjusted" in ids:
                if "verified-plan" not in ids:
                    return self.complete_plan(["adjusted"])
                return AIMessage(content="Verified adjusted tempo.")
            return AIMessage(content="", tool_calls=[{
                "name": "project_set_tempo",
                "args": {"bpm": 117, "time_stretch_audio": False, "preserve_pitch": True},
                "id": "adjusted",
            }])
        if "project_set_tempo" in tools:
            if "verified-plan" not in ids:
                return self.complete_plan(["tempo"])
            return AIMessage(content="Verified tempo.")
        if "plan_update" not in tools:
            return AIMessage(content="", tool_calls=[{
                "name": "plan_update", "args": {"expected_revision": 0, "objective": "Verify the tempo edit",
                "acceptance_criteria": ["The project reports the requested tempo."], "steps": [
                    {"id": "tempo", "description": "Set the tempo and verify the DAW receipt.", "status": "in_progress"},
                ]}, "id": "plan",
            }])
        return AIMessage(content="", tool_calls=[{
            "name": "project_set_tempo",
            "args": {"bpm": _TEMPO, "time_stretch_audio": False, "preserve_pitch": True},
            "id": "tempo",
        }])


class ScriptedNative(ScriptedTempo):
    def __init__(self, manifest, before_midi):
        self.instruments = manifest.get("instruments") or []
        self.effects = manifest.get("effects") or []
        self.before_midi = before_midi

    async def ainvoke(self, messages):
        if messages[-1].type == "human" and messages[-1].content == _STEER:
            result = next(item for item in reversed(messages) if getattr(item, "tool_call_id", None) == "native-build")
            assert json.loads(result.content)["status"] == "partial"
            return _native_tempo(94, "native-steered")
        for index, message in reversed(list(enumerate(messages))):
            if message.type == "human":
                if message.content == "What does tempo mean?":
                    return AIMessage(content="Tempo is the speed of the beat.")
                tools = {item.name: item for item in messages[index:] if item.type == "tool"}
                if isinstance(message.content, str) and (message.content in {_TWO_MINUTES, _VLOG}
                        or message.content in _SHORT_NATIVE_REQUESTS.values()):
                    return _native_two_minutes(tools, message.content)
                if isinstance(message.content, str) and message.content.startswith(_REFERENCE_REQUEST):
                    if "compose" in tools:
                        result = json.loads(tools["compose"].content)
                        assert result["ok"] and result["applied"], result
                        return AIMessage(content="Placed one accompaniment while preserving the imported MIDI.")
                    return _native_call("compose", {"role": "chords", "length_bars": 1,
                        "brief": "Gentle harmony for the attached melody",
                        "new_row_name": "Accompaniment", "instrument_id": "sfz.vsco.upright_piano"}, "reference-accompaniment")
                if message.content in _MIX_SCOPE_REQUESTS:
                    return _native_mix_scopes(tools, _MIX_SCOPE_REQUESTS[message.content])
                if message.content == _WAVEFORM:
                    return _native_waveform(tools)
                if message.content == _WHOLE_SONG_FAULT and "refine_whole_song_peak" in tools:
                    result = json.loads(tools["refine_whole_song_peak"].content)
                    assert result["applied"] is False and "proposal" not in result, result
                    return AIMessage(content="Kept the original after the native candidate deadline.")
                if message.content in {"Refine the whole-song true peak.", "Refine the same whole-song true peak after Undo.", _WHOLE_SONG_FAULT}:
                    return _native_call("refine_whole_song_peak", {}, "native-whole-song-peak")
                if message.content in {_PEAK_EFFECT, _CALIBRATE, _PEAK_REJECT, _PEAK, _PEAK_SAFE}:
                    return _native_peak(tools, request=message.content, effects=self.effects)
                if message.content in {_PHRASE_EQ, _PHRASE}:
                    return _native_phrase(tools, message.content, self.effects)
                if isinstance(message.content, str) and message.content.startswith((*_V21_REQUESTS.values(), _STALE_V21)):
                    return _native_v21(tools, message.content)
                if message.content == _DENSE_MIDI:
                    if "compose" in tools:
                        result = json.loads(tools["compose"].content)
                        assert result["ok"], result
                        return AIMessage(content="Verified both piano segments.")
                    return _native_call("compose", {"role": "chords", "brief": _DENSE_MIDI, "new_row_name": "Dense Piano",
                        "length_bars": 16, "density": "high", "instrument_id": "sfz.vsco.upright_piano",
                        "harmony": {"harmonic_rhythm_beats": 4, "progression": [{"chord": "Cmaj9"}]}}, "dense-midi")
                if message.content == _LOCAL_MIDI:
                    if "compose" in tools:
                        result = json.loads(tools["compose"].content)
                        assert result["ok"], result
                        assert result["composition"][0]["provider"] == "midi_llm"
                        if "query_analysis_master" not in tools:
                            return _native_call("query_analysis_master", {"range": {"start_beat": 0, "end_beat": 8},
                                                                         "upload_preview": False}, "measured-local-midi")
                        rendered = json.loads(tools["query_analysis_master"].content)
                        analysis = rendered["analysis"]
                        assert analysis["source"] == "export"
                        assert analysis["peak_coverage"] == "rendered_pcm_channels"
                        assert -100 < analysis["sample_peak_dbfs"] <= 0
                        assert "true_peak_dbfs" not in analysis and "preview_upload_id" not in rendered
                        return AIMessage(content="Verified local MIDI.")
                    return _native_call("compose", {"role": "melody", "provider": "midi_llm", "seed": 47,
                        "length_bars": 2, "density": "high", "instrument_id": "sfz.vsco.upright_piano", "brief": _LOCAL_MIDI}, "local-midi")
                if message.content == _STEER:
                    assert json.loads(tools["project_set_tempo"].content)["ok"] is True
                    return AIMessage(content="Applied the steering. The rest of the build is pending.")
                if message.content == _BUILD:
                    if "ask_user" in tools:
                        assert json.loads(tools["ask_user"].content)["approved"] is True
                        return _native_call("produce_decide", {"decision": "build"}, "native-build")
                    if "produce" in tools:
                        assert json.loads(tools["produce"].content)["status"] == "plan_ready"
                        return _native_call("ask_user", {"question": "Build the acceptance loop?"}, "native-approval")
                    return _native_call("produce", {"request": _BUILD, "kind": "new_song"}, "native-proposal")
                if message.content == _CANCEL:
                    return _native_tempo(99, "native-cancelled")
                if message.content == _REVOKE:
                    if "project_set_tempo" in tools:
                        assert json.loads(tools["project_set_tempo"].content)["ok"] is False
                        return AIMessage(content="The editor denied the edit.")
                    return _native_tempo(103, "native-revoked")
                if message.content == _RESTART:
                    return AIMessage(content="Recovered restart marker.")
                if "midi_create_clip" in tools:
                    result = json.loads(tools["midi_create_clip"].content)
                    if result["ok"] and getattr(tools.get("plan_update"), "tool_call_id", None) != "verified-plan":
                        return self.complete_plan(["tempo", "native-clip"])
                    return AIMessage(content="Verified tempo and MIDI." if result["ok"] else f"MIDI was not created: {result}")
                if "project_set_tempo" in tools:
                    await self.before_midi()
                    instrument = next((
                        item["instrument_id"] for item in self.instruments
                        if all(any(
                            span["low"] <= pitch <= span["high"]
                            for span in item.get("playable_pitch_ranges") or [{"low": 0, "high": 127}]
                        ) for pitch in (60, 64))
                    ), None)
                    if instrument is None:
                        return AIMessage(content="No instrument on this device can play the fixture notes.")
                    return AIMessage(content="", tool_calls=[{
                        "name": "midi_create_clip", "id": "native-clip", "args": {
                            "destination": {"new_row": {"name": "Fixture Keys", "instrument_id": instrument}},
                            "start_beat": 0, "length_beats": 4, "notes": [
                                {"pitch": 60, "start_beat": 0, "length_beats": 1, "velocity": 0.75},
                                {"pitch": 64, "start_beat": 2, "length_beats": 1, "velocity": 0.7},
                            ],
                        },
                    }])
                return await super().ainvoke(messages[index:])
        raise AssertionError("The native fixture expected a user request.")


async def _scripted_agent(ctx):
    ctx.meta.update(chat_model=ScriptedTempo(), checkpointer=MemorySaver(), doc_store=MemoryDocStore([]),
                    disable_tracing=True, preferences={}, persist_usage=False, summarizer=None)
    return await run_agent(ctx)


class TestGateway(uvicorn.Server):
    __test__ = False

    def __init__(self):
        super().__init__(uvicorn.Config(create_app(), log_level="warning", lifespan="on"))
        self.listening = asyncio.Event()

    async def startup(self, sockets=None):
        await super().startup(sockets=sockets)
        self.listening.set()


async def _receive(client):
    return json.loads(await client.recv())


async def _send(client, frame):
    await client.send(json.dumps(frame))


async def _daw_reply(client, daw, frame, run_id, *, replay):
    reply = daw.handle_frame(frame)
    if reply is not None:
        if replay:
            reply.update(run_id=run_id, project_id=daw.project.project_id)
        await _send(client, reply)


@pytest.mark.skipif(not os.environ.get("AI_AGENT_TEST_REDIS_REPLICA_URL"), reason="requires a disposable Redis replica")
async def test_promoted_replica_recovers_a_durable_approval_and_fences_stale_owners(monkeypatch):
    settings = get_settings()
    replica_url = os.environ["AI_AGENT_TEST_REDIS_REPLICA_URL"]
    assert all(urlsplit(url).hostname in {"127.0.0.1", "localhost"} for url in (settings.redis_url, replica_url, settings.database_url))
    assert urlsplit(settings.database_url).path.endswith("_test") and replica_url != settings.redis_url
    primary, replica = Redis.from_url(settings.redis_url), Redis.from_url(replica_url)
    stream = f"jobs:promotion-test:{uuid.uuid4()}"
    for field, value in {"env": "local", "session_store": "static", "entitlements_base_url": "",
                         "job_streams": {"agent": stream}}.items():
        monkeypatch.setattr(settings, field, value)
    saved_choice = asyncio.Event()
    checkpoint_created = asyncio.Event()
    promoted = False
    enqueue = relay.enqueue_approval
    complete = runner._complete

    async def interrupt_before_waiting_commit(quota, run_id, user_id, mode, bridge, outcome, payload, duration_ms, queue_ms):
        if outcome.waiting_user and not checkpoint_created.is_set():
            checkpoint_created.set()
            raise RuntimeError("fixture stops after the checkpoint, before the SQL waiting commit")
        await complete(quota, run_id, user_id, mode, bridge, outcome, payload, duration_ms, queue_ms)

    async def fail_first_enqueue(*args, **kwargs):
        if not promoted:
            saved_choice.set()
            raise relay.QueueFull
        await enqueue(*args, **kwargs)

    class ApproveDelete:
        async def ainvoke(self, messages):
            if any(getattr(message, "tool_call_id", None) == "delete" for message in messages):
                return AIMessage(content="Deletion verified.")
            return AIMessage(content="", tool_calls=[{"name": "row_delete", "args": {"row_id": 3}, "id": "delete"}])

    async def scripted(ctx):
        ctx.meta.update(chat_model=ApproveDelete(), doc_store=MemoryDocStore([]), disable_tracing=True, preferences={},
                        persist_usage=False, summarizer=None)
        return await run_agent(ctx)

    async def scripted_resume(ctx):
        ctx.meta.update(chat_model=ApproveDelete(), doc_store=MemoryDocStore([]), disable_tracing=True, preferences={},
                        persist_usage=False, summarizer=None)
        return await resume_agent(ctx)

    monkeypatch.setattr(runner, "register_agent", lambda: None)
    monkeypatch.setitem(dispatch._HANDLERS, "agent", scripted)
    monkeypatch.setitem(dispatch._RESUME, "agent", scripted_resume)
    monkeypatch.setattr(relay, "enqueue_approval", fail_first_enqueue)
    monkeypatch.setattr(runner, "_complete", interrupt_before_waiting_commit)
    servers = []
    workers = []

    async def launch():
        listener = socket.socket()
        listener.bind(("127.0.0.1", 0))
        listener.listen()
        port = listener.getsockname()[1]
        gateway = TestGateway()
        task = asyncio.create_task(gateway.serve(sockets=[listener]))
        servers.append((gateway, task, listener))
        await asyncio.wait_for(gateway.listening.wait(), timeout=8)
        worker = Worker()
        workers.append(worker)
        await relay.ensure_group(worker.redis, stream)
        return f"ws://127.0.0.1:{port}/v1/ai/ws", worker

    async def wait_for_type(client, kind, run_id):
        while (frame := await _receive(client))["type"] != kind:
            assert frame["type"] not in {"assistant.done", "error"}, frame
            await _daw_reply(client, daw, frame, run_id, replay=True)
        return frame

    try:
        async with asyncio.timeout(35):
            assert (await primary.info("replication"))["role"] == "master"
            async with asyncio.timeout(8):
                while True:
                    replica_info = await replica.info("replication")
                    assert replica_info["role"] == "slave"
                    if replica_info["master_link_status"] == "up":
                        break
                    await asyncio.sleep(0.05)
            url, worker = await launch()
            daw = FakeDaw.demo_project()
            user_id = f"redis-promotion-{uuid.uuid4()}"
            token = mint_token(settings.app_auth_secret, sub=user_id, sid="promotion-test",
                               issuer=settings.app_auth_issuer, audience=settings.app_auth_audience)
            hello = {"type": "hello", "v": 1, "access_token": token, "project_id": daw.project.project_id, "locale": "en",
                     "capability_manifest": {**daw.manifest(), "device_id": str(uuid.uuid4())}, "replay": True}
            async with connect(url) as old:
                await _send(old, hello)
                old_session = (await _receive(old))["session_id"]
                await _send(old, {"type": "user.message", "v": 1, "message_id": str(uuid.uuid4()), "mode": "auto",
                                  "text": "Delete the vocal track."})
                run_id = (await _receive(old))["run_id"]
                await worker._poll_once()
                # Answer the snapshot query while the worker reaches its
                # checkpoint, then let the in-flight job lose its ownership.
                while not checkpoint_created.is_set():
                    receive = asyncio.create_task(_receive(old))
                    checkpoint = asyncio.create_task(checkpoint_created.wait())
                    done, pending = await asyncio.wait((receive, checkpoint), return_when=asyncio.FIRST_COMPLETED)
                    for task in pending:
                        task.cancel()
                    await asyncio.gather(*pending, return_exceptions=True)
                    if receive in done:
                        await _daw_reply(old, daw, receive.result(), run_id, replay=True)
                await asyncio.gather(*worker._inflight)
                async with db.session() as session:
                    interrupted = await session.get(Run, run_id)
                    assert interrupted and interrupted.status == "running" and interrupted.pending_question_id is None
                    interrupted.last_heartbeat_at = datetime.now(UTC) - timedelta(seconds=runner.LEASE_SECONDS + 1)
                await worker._recover_interrupted()
                question = await wait_for_type(old, "ask.user", run_id)
                await asyncio.gather(*worker._inflight)
                async with db.session() as session:
                    waiting = await session.get(Run, run_id)
                    assert waiting and waiting.status == "waiting_user" and waiting.pending_question_id == question["question_id"]
                    old_lease = waiting.worker_lease
                choice = {"type": "user.choice", "v": 1, "run_id": run_id, "project_id": daw.project.project_id,
                          "question_id": question["question_id"], "answer": {"kind": "option", "option_id": "confirm"}}
                await _send(old, {**choice, "question_id": "stale"})
                await _send(old, choice)
                await saved_choice.wait()
                assert await delivery.receipt(run_id, choice["question_id"]) == choice
                async with primary.pipeline(transaction=False) as pipe:
                    pipe.set(f"fixture:{run_id}", "replication-barrier", ex=90)
                    pipe.execute_command("WAIT", 1, 5000)
                    assert (await pipe.execute())[-1] >= 1
                assert await replica.get(f"fixture:{run_id}") == b"replication-barrier"
                await replica.replicaof("NO", "ONE")
                assert (await replica.info("replication"))["role"] == "master"
                promoted = True
                monkeypatch.setattr(settings, "redis_url", replica_url)
                new_url, promoted_worker = await launch()
                await promoted_worker._recover_approvals()
                await promoted_worker._recover_approvals()
                queued = [relay.decode_job(fields) for _, fields in await replica.xrange(stream)]
                assert sum(job["run_id"] == run_id and job["kind"] == "resume" for job in queued) == 1
                async with connect(new_url) as current:
                    await _send(current, {**hello, "resume": {"run_id": run_id, "cursor": "0-0", "last_applied_command_id": None}})
                    ready = await _receive(current)
                    assert ready["type"] == "session.ready", ready
                    assert ready["resumed_run"]["state"] == "waiting_user"
                    await _send(current, {**choice, "answer": {"kind": "cancel"}})
                    await _send(current, choice)
                    await promoted_worker._poll_once()
                    batch = await wait_for_type(current, "command.exec_batch", run_id)
                    durable_batch = (await delivery.pending(run_id, None))[0]
                    assert old_lease and durable_batch.lease != old_lease
                    assert not await delivery.issue(run_id, {**durable_batch.frame, "batch_id": "old-worker"}, 60, old_lease)
                    receipt = daw.handle_frame(batch)
                    assert receipt and receipt["ok"]
                    receipt.update(run_id=run_id, project_id=daw.project.project_id)
                    assert await delivery.save_receipt(run_id, old_session, receipt) == (False, None)
                    await _send(current, receipt)
                    await _send(current, receipt)
                    done = await wait_for_type(current, "assistant.done", run_id)
                    assert len(done["receipts"]) == 1 and len(daw.undo_stack) == 1 and 3 not in daw.project.rows
                    assert await delivery.receipt(run_id, choice["question_id"]) == choice
                    assert await delivery.receipt(run_id, batch["batch_id"]) == receipt
    finally:
        for worker in workers:
            tasks = list(worker._inflight)
            for task in tasks:
                task.cancel()
            await asyncio.gather(*tasks, return_exceptions=True)
            await worker.redis.delete(stream)
            await worker.redis.aclose()
        for gateway, task, listener in servers:
            gateway.should_exit = True
            await task
            listener.close()
        await primary.aclose()
        await replica.aclose()


@pytest.mark.parametrize(("replay", "queue_loss", "steer", "recover"), [
    pytest.param(True, None, False, False, id="cursor"),
    pytest.param(False, None, False, False, id="legacy"),
    pytest.param(True, "entry", False, False, id="lost-queue-entry"),
    pytest.param(True, "stream", False, False, id="lost-queue-stream"),
    pytest.param(True, None, True, False, id="steering-during-edit"),
    pytest.param(True, None, False, True, id="recover-real-postgres-checkpoint"),
])
async def test_redis_postgres_socket_recovers_a_lost_verified_receipt(monkeypatch, replay, queue_loss, steer, recover):
    settings = get_settings()
    hosts = {"localhost", "127.0.0.1", "::1"}
    postgres = urlsplit(settings.database_url)
    assert postgres.hostname in hosts and postgres.path.endswith("_test"), "use a disposable loopback *_test database"
    assert urlsplit(settings.redis_url).hostname in hosts, "use disposable loopback Redis"
    monkeypatch.setattr(settings, "env", "local")
    monkeypatch.setattr(settings, "session_store", "static")
    monkeypatch.setattr(settings, "entitlements_base_url", "")
    monkeypatch.setattr(settings, "command_timeout_seconds", 12)
    stream = f"jobs:ws-test:{uuid.uuid4()}"
    monkeypatch.setattr(settings, "job_streams", {"agent": stream})
    monkeypatch.setattr(runner, "register_agent", lambda: None)
    monkeypatch.setitem(dispatch._HANDLERS, "agent", _scripted_agent)
    interrupted = asyncio.Event()
    recovery_task = None
    if recover:
        original_recover = runner.recover_agent

        class InterruptAfterReceipt(ScriptedTempo):
            async def ainvoke(self, messages):
                if not interrupted.is_set() and any(item.type == "tool" and item.name == "project_set_tempo" for item in messages):
                    interrupted.set()
                    await asyncio.Event().wait()
                return await super().ainvoke(messages)

        def configure_model(ctx):
            ctx.meta.update(chat_model=InterruptAfterReceipt(), doc_store=MemoryDocStore([]), disable_tracing=True,
                            preferences={}, persist_usage=False, summarizer=None)

        async def scripted_persistent(ctx):
            configure_model(ctx)
            return await run_agent(ctx)

        async def recover_persistent(ctx, receipts):
            configure_model(ctx)
            return await original_recover(ctx, receipts)

        monkeypatch.setitem(dispatch._HANDLERS, "agent", scripted_persistent)
        monkeypatch.setattr(runner, "recover_agent", recover_persistent)
    enqueued = asyncio.Event()
    enqueue = relay.enqueue_turn

    async def observe_enqueue(*args, **kwargs):
        await enqueue(*args, **kwargs)
        enqueued.set()

    monkeypatch.setattr(relay, "enqueue_turn", observe_enqueue)

    listener = socket.socket()
    listener.bind(("127.0.0.1", 0))
    listener.listen()
    url = f"ws://127.0.0.1:{listener.getsockname()[1]}/v1/ai/ws"
    gateway = TestGateway()
    gateway_task = asyncio.create_task(gateway.serve(sockets=[listener]))
    worker = Worker()
    try:
        async with asyncio.timeout(25):
            await gateway.listening.wait()
            assert gateway.started
            daw = FakeDaw.demo_project()
            token = mint_token(settings.app_auth_secret, sub=f"ws-test-{uuid.uuid4()}", sid="ws-fixture",
                               issuer=settings.app_auth_issuer, audience=settings.app_auth_audience)
            hello = {
                "type": "hello", "v": 1, "access_token": token, "project_id": daw.project.project_id, "locale": "en",
                "capability_manifest": {**daw.manifest(), "device_id": str(uuid.uuid4())},
                **({"replay": True} if replay else {}),
            }
            message_id = str(uuid.uuid4())
            async with connect(url) as client:
                await _send(client, hello)
                assert (await _receive(client))["replay"] is replay
                await _send(client, {"type": "user.message", "v": 1, "message_id": message_id, "mode": "auto",
                                     "text": f"Set the tempo to {_TEMPO} BPM."})
                queued = await _receive(client)
                assert queued["request_id"] == message_id
                run_id = queued["run_id"]
                await relay.ensure_group(worker.redis, stream)
                if queue_loss:
                    marker = f"queued:{run_id}"
                    await asyncio.wait_for(enqueued.wait(), timeout=3)
                    entry_id = await worker.redis.get(marker)
                    assert entry_id
                    if queue_loss == "entry":
                        assert await worker.redis.xdel(stream, entry_id) == 1
                        await asyncio.gather(worker._recover_queued(), worker._recover_queued())
                    else:
                        assert await worker.redis.delete(stream) == 1
                        await worker._poll_once()  # NOGROUP recreates the consumer group.
                    replacement = await worker.redis.get(marker)
                    assert replacement and replacement != entry_id
                    assert await worker.redis.xlen(stream) == 1
                await worker._poll_once()
                jobs = list(worker._inflight)
                assert len(jobs) == 1
                while (frame := await _receive(client))["type"] != "command.exec_batch":
                    assert frame["type"] not in {"error", "assistant.done"}, frame
                    await _daw_reply(client, daw, frame, run_id, replay=replay)
                receipt = daw.handle_frame(frame)
                assert receipt and receipt["ok"]
                batch_id = frame["batch_id"]
                cursor = frame.get("cursor", "0-0")
                if steer:
                    steering = {"type": "user.steer", "v": 1, "run_id": run_id, "project_id": daw.project.project_id,
                                "steering_id": "update-tempo", "text": "Use 117 BPM instead."}
                    await _send(client, {**steering, "project_id": "another-project"})
                    assert (await _receive(client))["accepted"] is False
                    for _ in range(2):
                        await _send(client, steering)
                        assert (await _receive(client))["accepted"] is True
                    assert await relay.operation_result(worker.redis, run_id, batch_id) is None
                    assert len(daw.undo_stack) == 1
                # The DAW changed, but the socket closed before sending the receipt.
            assert await relay.operation_result(worker.redis, run_id, batch_id) is None

            resume = {**hello, "resume": {"run_id": run_id, "last_applied_command_id": None, "cursor": cursor}}
            async with connect(url) as client:
                await _send(client, resume)
                resumed = (await _receive(client))["resumed_run"]
                assert resumed["run_id"] == run_id
                assert resumed["task_plan"]["revision"] == 1
                replayed = await _receive(client)
                assert replayed["type"] == "command.exec_batch" and replayed["batch_id"] == batch_id
                cached = daw.handle_frame(replayed)
                assert cached and cached["duplicate"]
                if replay:
                    cached.update(run_id=run_id, project_id=daw.project.project_id)
                await _send(client, cached)
                if recover:
                    while not interrupted.is_set():
                        incoming = asyncio.create_task(_receive(client))
                        interrupt = asyncio.create_task(interrupted.wait())
                        done, pending = await asyncio.wait((incoming, interrupt), return_when=asyncio.FIRST_COMPLETED)
                        for task in pending:
                            task.cancel()
                        await asyncio.gather(*pending, return_exceptions=True)
                        if incoming in done:
                            await _daw_reply(client, daw, incoming.result(), run_id, replay=True)
                    for job in jobs:
                        job.cancel()
                    await asyncio.gather(*jobs, return_exceptions=True)
                    async with db.session() as session:
                        stopped = await session.get(Run, run_id)
                        assert stopped and stopped.status == "running"
                        stopped.last_heartbeat_at = datetime.now(UTC) - timedelta(seconds=runner.LEASE_SECONDS + 1)
                    recovery_task = asyncio.create_task(worker._recover_interrupted())
                while (frame := await _receive(client))["type"] != "assistant.done":
                    assert frame["type"] != "error", frame
                    await _daw_reply(client, daw, frame, run_id, replay=replay)
                expected_text = "Verified adjusted tempo." if steer else "Verified tempo."
                expected_edits = 2 if steer else 1
                assert frame["text"] == expected_text and len(frame["receipts"]) == expected_edits
                if recovery_task is not None:
                    await recovery_task
                else:
                    await jobs[0]
            assert daw.project.tempo_bpm == (117 if steer else _TEMPO) and len(daw.undo_stack) == expected_edits
            async with db.session() as session:
                run = await session.get(Run, run_id)
                assert run is not None and run.status == "done" and run.terminal_frame is not None

            await worker.redis.delete(relay.event_key(run_id))
            async with connect(url) as client:
                await _send(client, resume)
                assert (await _receive(client))["resumed_run"]["state"] == "done"
                final = await _receive(client)
                assert final["type"] == "assistant.done" and final["text"] == expected_text
    finally:
        jobs = list(worker._inflight)
        if recovery_task is not None:
            jobs.append(recovery_task)
        for task in jobs:
            task.cancel()
        await asyncio.gather(*jobs, return_exceptions=True)
        await worker.redis.delete(stream)
        await worker.redis.aclose()
        gateway.should_exit = True
        await gateway_task
        listener.close()


@pytest.mark.skipif(os.environ.get("AI_AGENT_NATIVE_E2E") != "1", reason="requires a native Flutter build target")
@pytest.mark.parametrize("scenario", ["standard", "restart", "uncertain", "midi_llm", "segmented", "waveform", "peak",
                                     *sorted(_NATIVE_PRODUCTIONS), "mix_scopes", "phrase_refinement", "whole_song_peak", "whole_song_fault", "hosted_acceptance",
                                     *_V21_REQUESTS, "midi_stale_v21", "midi_reference_compose"])
async def test_real_native_editor_gateway_worker_and_storage(monkeypatch, tmp_path, scenario):
    if scenario == "hosted_acceptance":
        if os.environ.get("AI_AGENT_NATIVE_HOSTED_OPENAI") != "1":
            pytest.skip("requires separately authorized hosted OpenAI usage")
        with hosted_report(_REPO_ROOT, os.environ.get("AI_AGENT_NATIVE_HOSTED_CASE", ""), _HOSTED_REQUESTS) as report:
            await _run_native_fixture(monkeypatch, tmp_path, scenario, report)
    else:
        await _run_native_fixture(monkeypatch, tmp_path, scenario, None)


async def _run_native_fixture(monkeypatch, tmp_path, scenario, hosted_details):
    device = os.environ.get("AI_AGENT_NATIVE_DEVICE", "macos")
    if scenario in {"restart", "midi_reference_compose"} and device != "macos":
        pytest.skip("the OS-process restart fixture shares a disposable host directory on macOS")
    settings = get_settings()
    hosted = scenario == "hosted_acceptance"
    hosted_case = os.environ.get("AI_AGENT_NATIVE_HOSTED_CASE", "")
    hosted_arm = os.environ.get("AI_AGENT_NATIVE_HOSTED_ARM", "") if hosted else ""
    hosted_cap = 0.0
    hosted_assets = None
    pilot = scenario in _V21_REQUESTS and os.environ.get("AI_AGENT_NATIVE_MIDI_PILOT") == "1"
    midi_capture = os.environ.get("AI_AGENT_NATIVE_MIDI_CAPTURE") if scenario in {*_V21_REQUESTS, "midi_stale_v21", "phrase_refinement"} else None
    if midi_capture:
        path = Path(midi_capture)
        assert path.is_absolute()
        if scenario != "phrase_refinement" or os.environ.get("AI_AGENT_NATIVE_MIDI_PILOT") == "1":
            path = path / scenario
            await asyncio.to_thread(path.mkdir)
            midi_capture = str(path)
        assert await asyncio.to_thread(lambda: path.is_dir() and not any(path.iterdir()))
    if hosted:
        from ai_agent.composer import graph as composer_graph
        from ai_agent.graphs.goal import graph as goal_graph
        from ai_agent.llm.registry import get_registry

        assert hosted_case in _HOSTED_REQUESTS
        assert hosted_arm in {"", "v3", "v4_whole_song"}
        if hosted_arm:
            assert hosted_case in {"vlog", "cinematic", "house"}
            assert settings.composer_provider in {"llm", "hybrid"}
            hosted_details["comparison_arm"] = hosted_arm
            planner = goal_graph.model_planner
            writer = composer_graph._model_writer

            async def capture_plan(request):
                draft = await planner(request)
                hosted_details.record_draft("plans", draft.model_dump(mode="json"))
                return draft

            async def capture_spec(brief, errors, manifest, *, usage=None):
                draft = await writer(brief, errors, manifest, usage=usage)
                hosted_details.record_draft("composition_specs", draft.model_dump(mode="json"),
                                            brief_id=brief["brief_id"], role=brief["role"], repair=bool(errors))
                return draft

            monkeypatch.setattr(goal_graph, "model_planner", capture_plan)
            monkeypatch.setattr(composer_graph, "_model_writer", capture_spec)
        hosted_cap = float(os.environ["AI_AGENT_NATIVE_HOSTED_MAX_USD"])
        assert math.isfinite(hosted_cap) and 0 < hosted_cap <= 1.0
        requested_budget = int(os.environ["AGENT_TOKEN_BUDGET"])
        assert settings.agent_token_budget == requested_budget and requested_budget in {100_000, 300_000}
        registry = get_registry()
        routing = {}
        for role in ("agent", "goal_planner", "composer", "summarizer"):
            choices = registry.candidates_for(role, tier="advanced")
            assert all(choice.startswith("openai:") and choice in registry.pricing for choice in choices), (role, choices)
            routing[role] = [(choice, registry.pricing[choice]) for choice in choices], registry.params_for(role)
        hosted_details["registry_sha256"] = hashlib.sha256(json.dumps(routing, sort_keys=True).encode()).hexdigest()
        config = {key: getattr(settings, key) for key in ("agent_turn_timeout_seconds", "agent_production_timeout_seconds",
                  "agent_tool_operations", "query_timeout_seconds", "agent_token_budget", "composer_provider")}
        hosted_details["fixture_config"] = config
        hosted_details["fixture_config_sha256"] = hashlib.sha256(json.dumps(config, sort_keys=True).encode()).hexdigest()
        report_path = Path(os.environ["AI_AGENT_NATIVE_HOSTED_REPORT"])
        hosted_assets = report_path.with_name(report_path.stem + "-artifacts")
        await asyncio.to_thread(hosted_assets.mkdir)
        hosted_details.save()
    if scenario == "midi_llm" and (os.environ.get("AI_AGENT_NATIVE_MIDI_LLM") != "1" or device != "macos"):
        pytest.skip("requires opt-in local MIDI-LLM and macOS")
    waveform_tools = {name: os.environ.get(name) for name in ("AI_AGENT_WAVEFORM_PYTHON", "AI_AGENT_WAVEFORM_FFMPEG")}
    needs_waveform = hosted or scenario in _NATIVE_PRODUCTIONS | {"waveform", "peak", "phrase_refinement", "whole_song_peak", "whole_song_fault", "midi_stale_v21", *_V21_REQUESTS}
    if needs_waveform and (device != "macos" or not all(waveform_tools.values())):
        pytest.skip("requires macOS and explicit paths to the local waveform tools")
    native_master_enabled = scenario in {"whole_song_peak", "whole_song_fault", *_WHOLE_SONG_PRODUCTIONS, *_SHORT_NATIVE_REQUESTS} or hosted_arm == "v4_whole_song"
    if native_master_enabled or hosted_arm:
        monkeypatch.setattr(settings, "composer_whole_song_peak_enabled", native_master_enabled)
    whole_song_fixture = os.environ.get("AI_AGENT_WHOLE_SONG_FIXTURE", "") if scenario in {"whole_song_peak", "whole_song_fault"} else ""
    if scenario == "harmonic_production":
        monkeypatch.setattr(settings, "composer_harmonic_refinement_enabled", True)
    failed_peak_query = False
    if scenario == "whole_song_fault":
        assert whole_song_fixture, "Use a disposable full-mix project that needs a small trim."
        query = DawBridge.query

        async def short_candidate_budget(self, name, args=None, *, timeout_s=None):
            nonlocal failed_peak_query
            if name == WHOLE_SONG_PEAK_QUERY and args is not None and args.get("gain_db") is not None:
                failed_peak_query = True
                args = {**args, "budget_ms": 2000}
            return await query(self, name, args, timeout_s=timeout_s)

        monkeypatch.setattr(DawBridge, "query", short_candidate_budget)
    hosts = {"localhost", "127.0.0.1", "::1"}
    postgres = urlsplit(settings.database_url)
    assert postgres.hostname in hosts and postgres.path.endswith("_test")
    assert urlsplit(settings.redis_url).hostname in hosts
    stream = f"jobs:native-test:{uuid.uuid4()}"
    for field, value in {
        "env": "local", "session_store": "static", "entitlements_base_url": "", "job_streams": {"agent": stream},
    }.items():
        monkeypatch.setattr(settings, field, value)
    interrupted = asyncio.Event()
    interrupted_run = None
    recovered = False
    original_recovery = runner.recover_agent
    native_requests = {}
    production_outcomes = {}
    active_turn_ms = {}
    refinement_outcomes = {}
    repeat_controls = {}
    scoped_house = {}
    hosted_projects = set()
    hosted_contexts = {}

    def capture_limits(ctx, phase):
        usage = ctx.meta.get("usage")
        if usage is not None:
            limits = {"phase": phase, "token_limit": usage.token_limit, "estimated_cost_limit_usd": usage.budget_usd}
            if limits not in hosted_details["effective_limits"]:
                hosted_details["effective_limits"].append(limits)
                hosted_details.save()

    async def before_midi():
        if scenario == "standard" and not interrupted.is_set():
            interrupted.set()
            await asyncio.Event().wait()

    async def capped_goal(ctx):
        allowance = await charge_goal_run(ctx)
        capture_limits(ctx, "agent")
        limits = [cap for cap in (hosted_cap, allowance, ctx.budget_usd) if cap is not None]
        effective = min(limits)
        async with db.session() as session:
            run = await session.get(Run, ctx.run_id)
            if run is not None:
                run.budget_usd = effective
        hosted_details["effective_limits"].append({"phase": "goal", "token_limit": settings.agent_token_budget,
                                                    "estimated_cost_limit_usd": effective})
        hosted_details.save()
        return effective

    async def configure(ctx, handler):
        if hosted:
            hosted_contexts[ctx.run_id] = ctx
            ctx.budget_usd = min(ctx.budget_usd, hosted_cap) if ctx.budget_usd is not None else hosted_cap
            ctx.meta.update(doc_store=MemoryDocStore([]), disable_tracing=True, preferences={}, charge_goal=capped_goal)
            async with db.session() as session:
                admitted = await session.get(Run, ctx.run_id)
                if admitted is not None:
                    admitted.budget_usd = ctx.budget_usd
            try:
                outcome = await handler(ctx)
            finally:
                capture_limits(ctx, "agent_or_resumed")
            if production := (outcome.details or {}).get("production"):
                production_outcomes[ctx.run_id] = production
                if hosted_case == "house" and production.get("status") == "completed":
                    scoped_house[ctx.run_id] = await measure_house(ctx.bridge, production["arrangement_verification"])
            if refinement := (outcome.details or {}).get("midi_refinement"):
                refinement_outcomes[ctx.run_id] = refinement
            return outcome
        writer = _dense_spec if scenario in {"segmented", "waveform", "mix_scopes"} else _unexpected_composition
        if scenario == "midi_reference_compose":
            def writer(brief, errors):
                reference, = ctx.payload["selection"]["references"]
                parts = brief["musical_context"]["parts"]
                assert any(part["clip_id"] == reference["clip_id"] and part["note_count"] == 1 for part in parts)
                assert reference["read_only"] and reference["project_id"] == ctx.project_id
                assert not errors
                return {
                    "role": "chords",
                    "instrument": {"instrument_id": brief["constraints"]["instrument_id"], "reason": "Native reference fixture"},
                    "notation": {"kind": "chords", "chords": {
                        "harmony": {"harmonic_rhythm_beats": 4., "progression": [{"chord": "Cmaj7"}]},
                        "voicing": "close", "rhythm": "x---------------", "octave_center": 3,
                    }},
                    "performance": {"velocity": "soft"}, "summary": "C major accompaniment for the imported C melody",
                }
        if scenario == "vlog_pitch_range":
            bells = next(item for item in ctx.manifest["instruments"] if item["instrument_id"] == _TUBULAR_BELLS)
            assert bells.get("playable_pitch_ranges") == [[60, 79]], bells
        ctx.meta.update(chat_model=ScriptedNative(ctx.manifest, before_midi), doc_store=MemoryDocStore([]),
                        disable_tracing=True, preferences={}, persist_usage=False, summarizer=None,
                        planner=_two_minute_plan if scenario in _NATIVE_PRODUCTIONS else _native_plan,
                        spec_writer=_harmonic_spec if scenario == "harmonic_production" else
                        _two_minute_spec if scenario in _NATIVE_PRODUCTIONS else writer)
        started = time.monotonic()
        outcome = await handler(ctx)
        active_turn_ms[ctx.run_id] = active_turn_ms.get(ctx.run_id, 0) + round((time.monotonic() - started) * 1000)
        if production := (outcome.details or {}).get("production"):
            production_outcomes[ctx.run_id] = production
            if scenario == "harmonic_production":
                print("Harmonic production review:", json.dumps((production.get("audio_verification") or {}).get("harmonic_review")))
            if scenario == "house_native" and production.get("status") == "completed":
                scoped_house[ctx.run_id] = await measure_house(ctx.bridge, production["arrangement_verification"])
        if refinement := (outcome.details or {}).get("midi_refinement"):
            refinement_outcomes[ctx.run_id] = refinement
        return outcome

    async def scripted(ctx):
        nonlocal interrupted_run
        text = ctx.payload.get("text", "")
        native_requests[ctx.run_id] = text
        if "four-beat MIDI clip" in text:
            interrupted_run = ctx.run_id
        if scenario in _V21_REQUESTS:
            from ai_agent.composer.midi_refinement import render_midi_trial

            snapshot = await ctx.bridge.snapshot()
            target = next(item for item in snapshot["clips"] if item["clip_id"] == "midi_target")
            start = 7.0 if scenario == "midi_phrase_v21" else target["start_beat"] - 1
            end = round(target["start_beat"] + target["length_beats"] + 1.5, 6)
            reports = [await render_midi_trial(ctx.bridge, "midi_target", snapshot["state_digest"], end, start=start)
                       for _ in range(2)]
            repeat_controls[ctx.run_id] = reports
            assert reports[0]["pcm_sha256"] == reports[1]["pcm_sha256"]
            assert reports[0]["render_fingerprint"] == reports[1]["render_fingerprint"]
        return await configure(ctx, run_agent)

    async def scripted_resume(ctx):
        return await configure(ctx, resume_agent)

    async def scripted_recovery(ctx, receipts):
        return await configure(ctx, lambda job: original_recovery(job, receipts))

    monkeypatch.setattr(runner, "register_agent", lambda: None)
    monkeypatch.setattr(runner, "recover_agent", scripted_recovery)
    monkeypatch.setitem(dispatch._HANDLERS, "agent", scripted)
    monkeypatch.setitem(dispatch._RESUME, "agent", scripted_resume)
    command_receipts = []
    peak_query_reports = []
    held = {}
    peak_replay = scenario == "whole_song_peak" and whole_song_fixture and os.environ.get("AI_AGENT_WHOLE_SONG_REPLAY") == "1"
    dropped_peak_receipt = False
    released = set()
    received_batch = set()
    approval = []
    original = WsSession._on_frame

    async def drop_first_receipt(session, raw):
        nonlocal dropped_peak_receipt
        frame = json.loads(raw)
        if hosted and frame.get("type") == "user.message" and frame.get("text") == _HOSTED_REQUESTS[hosted_case]:
            hosted_projects.add(session.project_id)
        if (hosted or scenario in {"peak", "phrase_refinement", "whole_song_peak", "whole_song_fault", "midi_stale_v21", *_V21_REQUESTS}) and frame.get("type") == "query.result":
            result = frame.get("result") or {}
            if isinstance(result, dict) and ("analysis" in result or "state_digest" in result):
                peak_query_reports.append({"snapshot": result.get("state_digest"),
                                           "waveform": result.get("analysis", {}).get("waveform")})
        if frame.get("type") == "command.result":
            command_receipts.append(frame)
            if peak_replay and frame.get("ok") and not dropped_peak_receipt:
                dropped_peak_receipt = True
                await session.ws.close(code=1012)
                raise WebSocketDisconnect(code=1012)
            if len(command_receipts) == 1 and scenario in {"standard", "restart", "uncertain"}:
                if scenario == "uncertain":
                    for task in list(worker._inflight):
                        task.cancel()
                    interrupted.set()
                    return
                await session.ws.close(code=1012)
                raise WebSocketDisconnect(code=1012)
            run_id = frame["run_id"]
            first_for_run = run_id not in received_batch
            received_batch.add(run_id)
            if (scenario == "standard" and first_for_run and run_id not in released
                    and native_requests.get(run_id) in {_BUILD, _CANCEL}):
                held[run_id] = raw
                return
        if frame.get("type") == "user.choice":
            await original(session, json.dumps({**frame, "question_id": "previous-question"}))
            assert await delivery.receipt(frame["run_id"], frame["question_id"]) is None
            await original(session, raw)
            await original(session, json.dumps({**frame, "answer": {"kind": "cancel"}}))
            await original(session, raw)
            approval.append(frame)
            return
        await original(session, raw)
        if frame.get("type") in {"user.steer", "run.cancel"}:
            released.add(frame["run_id"])
            if pending := held.pop(frame["run_id"], None):
                await original(session, pending)

    monkeypatch.setattr(WsSession, "_on_frame", drop_first_receipt)
    listener = socket.socket()
    listener.bind(("127.0.0.1", int(os.environ.get("AI_AGENT_NATIVE_PORT", "0"))))
    listener.listen()
    endpoint = f"ws://127.0.0.1:{listener.getsockname()[1]}/v1/ai/ws"
    gateway = TestGateway()
    gateway_task = asyncio.create_task(gateway.serve(sockets=[listener]))
    worker = Worker()

    async def poll_worker():
        nonlocal recovered
        await relay.ensure_group(worker.redis, stream)
        while True:
            await worker._poll_once()
            if interrupted.is_set() and not recovered:
                jobs = list(worker._inflight)
                for job in jobs:
                    job.cancel()
                await asyncio.gather(*jobs, return_exceptions=True)
                assert interrupted_run
                async with db.session() as session:
                    run = await session.get(Run, interrupted_run)
                    assert run and run.status == "running"
                    run.last_heartbeat_at = datetime.now(UTC) - timedelta(seconds=runner.LEASE_SECONDS + 1)
                await worker._recover_interrupted()
                recovered = True

    poll = asyncio.create_task(poll_worker())
    app = None
    capture = (hosted_assets / "native.log" if hosted_assets is not None else
               Path(os.environ.get("AI_AGENT_NATIVE_LOG", str(tmp_path / "flutter.log")).replace("{scenario}", scenario)))

    async def collect_hosted_run():
        ids = [run_id for run_id, text in native_requests.items() if text == _HOSTED_REQUESTS[hosted_case]]
        for ctx in hosted_contexts.values():
            capture_limits(ctx, "agent_or_resumed")
        async with db.session() as session:
            run = await session.get(Run, ids[0]) if ids else None
            if run is None and hosted_projects:
                run = await session.scalar(select(Run).where(
                    Run.project_id.in_(hosted_projects), Run.user_text == _HOSTED_REQUESTS[hosted_case],
                    Run.created_at >= datetime.fromisoformat(hosted_details["started_at"]),
                ).order_by(Run.created_at.desc()).limit(1))
            if run is not None:
                calls = (await session.scalars(select(LlmCall).where(LlmCall.run_id == run.run_id).order_by(LlmCall.id))).all()
                record_run(hosted_details, run, list(calls))
        hosted_details["command_receipts"] = command_receipts
        hosted_details["approval_receipts"] = approval
        hosted_details.save()

    try:
        await asyncio.wait_for(gateway.listening.wait(), timeout=10)
        assert gateway.started
        with await asyncio.to_thread(capture.open, "wb") as output:
            app = await asyncio.create_subprocess_exec(
                "flutter", "test", "--no-pub", "-d", device, "--timeout",
                "8m" if hosted or pilot else "4m" if scenario in _NATIVE_PRODUCTIONS | {"mix_scopes", "midi_stale_v21", "whole_song_peak", "whole_song_fault"} else "2m",
                "--dart-define=AI_AGENT_NATIVE_E2E=true", f"--dart-define=AI_AGENT_BASE_URL={endpoint}",
                f"--dart-define=AI_AGENT_NATIVE_SCENARIO={scenario}",
                *([f"--dart-define=AI_AGENT_HOSTED_CASE={hosted_case}",
                   f"--dart-define=AI_AGENT_HOSTED_REQUEST={_HOSTED_REQUESTS[hosted_case]}",
                   f"--dart-define=AI_AGENT_NATIVE_HOSTED_ARTIFACTS={hosted_assets}",
                   f"--dart-define=AI_AGENT_NATIVE_HOSTED_ARM={hosted_arm}"] if hosted else []),
                *([f"--dart-define={key}={value}" for key, value in waveform_tools.items()] if needs_waveform else []),
                *([f"--dart-define=AI_AGENT_NATIVE_MIDI_CAPTURE={midi_capture}"] if midi_capture else []),
                *(["--dart-define=AI_AGENT_WHOLE_SONG_PEAK=true", f"--dart-define=AI_AGENT_WHOLE_SONG_FIXTURE={whole_song_fixture}"]
                  if native_master_enabled else []),
                *(["--dart-define=AI_AGENT_NATIVE_MIDI_PILOT=true"] if pilot else []),
                *([f"--dart-define=AI_AGENT_RESTART_ROOT={tmp_path}", "--dart-define=AI_AGENT_RESTART_STAGE=terminate"]
                  if scenario == "restart" else []),
                *(["--dart-define=AI_AGENT_MIDI_REFERENCE_QA=true", "--dart-define=AI_AGENT_MIDI_REFERENCE_FULL_STACK=true",
                   "integration_test/midi_file_interchange_macos_test.dart"] if scenario == "midi_reference_compose" else
                  ["integration_test/ai_agent_full_stack_test.dart"]), cwd=_REPO_ROOT, stdout=output, stderr=asyncio.subprocess.STDOUT,
                start_new_session=True,
            )
            result = await asyncio.wait_for(app.wait(), timeout=650 if hosted or pilot else 480)
            log = (await asyncio.to_thread(capture.read_text))[-7000:]
            if scenario == "restart":
                assert result != 0 and (tmp_path / "terminated-before-chat-save").exists(), log
                app = await asyncio.create_subprocess_exec(
                    "flutter", "test", "--no-pub", "-d", device, "--timeout", "2m",
                    "--dart-define=AI_AGENT_NATIVE_E2E=true", f"--dart-define=AI_AGENT_BASE_URL={endpoint}",
                    f"--dart-define=AI_AGENT_RESTART_ROOT={tmp_path}", "--dart-define=AI_AGENT_RESTART_STAGE=reopen",
                    "integration_test/ai_agent_full_stack_test.dart", cwd=_REPO_ROOT, stdout=output, stderr=asyncio.subprocess.STDOUT,
                    start_new_session=True,
                )
                assert await asyncio.wait_for(app.wait(), timeout=480) == 0, (await asyncio.to_thread(capture.read_text))[-7000:]
            elif not hosted:
                assert result == 0, (log, peak_query_reports)
        if hosted:
            hosted_details["native_exit_code"] = result
            runs = [run_id for run_id, text in native_requests.items() if text == _HOSTED_REQUESTS[hosted_case]]
            assert len(runs) == 1, "The hosted fixture never reached one model-backed run. See native.log."
            run_id, = runs
            production = production_outcomes.get(run_id, {})
            placement = production.get("arrangement_verification") or {}
            await collect_hosted_run()
            hosted_details.update(
                production_status=production.get("status"), duration_seconds=placement.get("duration_seconds"),
                required_parts=placement.get("required_parts"), verified_parts=placement.get("verified_parts"),
                audio_coverage=production.get("audio_verification"),
                native_waveform_reports=[item["waveform"] for item in peak_query_reports if item["waveform"]],
            )
            refinement = refinement_outcomes.get(run_id, {})
            if hosted_case in _HOSTED_REFINEMENTS:
                hosted_details["refinement"] = refinement
                if refinement.get("decision") in {"safe_no_change", "unsupported", "comparison_unavailable"}:
                    hosted_details["task_outcome"] = refinement["decision"]
            hosted_details["technical_completion"] = "passed" if result == 0 else "failed"
            hosted_details.save()
            assert result == 0, "Native preservation or lifecycle assertions failed; see native.log."
            calls = (hosted_details.get("model_usage") or {}).get("calls", [])
            assert calls and all(call["provider"] == "openai" for call in calls)
            assert hosted_details["run_status"] == "done"
            report = hosted_details
            if hosted_arm:
                report["production_provenance"] = production.get("music_evaluation")
                if harmonic := production.get("musical_refinement"):
                    report["harmonic_refinement"] = harmonic
                report.save()
                draft_keys = ("composition_specs",) if hosted_case == "accompany" else ("plans", "composition_specs")
                assert all(report.get("structured_drafts", {}).get(key) for key in draft_keys)
                assert hosted_assets and (hosted_assets / "listening-evidence" / "master.wav").is_file()
            if hosted_case in {"vlog", "cinematic", "lofi"}:
                target = 120 if hosted_case == "vlog" else 30
                assert production.get("status") == "completed" and placement.get("complete"), report
                tolerance = max(2.0, target * .04)
                assert abs(placement["duration_seconds"] - target) <= tolerance, report
                assert placement["verified_parts"] == placement["required_parts"] > 0, report
                coverage = report["audio_coverage"] or {}
                if hosted_arm == "v4_whole_song":
                    assert coverage.get("scope") == "whole_song" and coverage.get("decision") in {
                        "already_meets_ceiling", "verified_applied",
                    }, report
                    native = coverage.get("final") or coverage["baseline"]
                    assert abs(native["frames"] / native["sample_rate"] - target) <= tolerance, report
                    assert native["loudness"]["true_peak_dbtp"] <= -1., report
                else:
                    assert coverage.get("scope") == "contiguous_windows", report
                    assert len(coverage["windows"]) == coverage["audible_windows"] == coverage["expected_windows"] > 0, report
                    assert abs(coverage["rendered_seconds"] - target) <= tolerance, report
            elif hosted_case == "house":
                assert production.get("status") == "completed" and placement.get("complete"), report
                outcome = scoped_house.get(run_id, {"status": "unavailable", "reason": "scoped_capture_missing"})
                hosted_details["scoped_audibility"] = outcome
                hosted_details["task_outcome"] = outcome["status"]
                assert outcome["status"] == "verified", "Required scoped bass or drum audibility is unverified."
            elif hosted_case == "accompany":
                edits = [frame for frame in command_receipts if frame["run_id"] == run_id and frame["ok"]]
                assert edits
                for frame in edits:
                    assert await delivery.receipt(run_id, frame["batch_id"]) is not None
            else:
                decision = refinement.get("decision")
                assert decision == "verified_applied", "The requested refinement did not verify."
                expected_objective = _HOSTED_REFINEMENTS[hosted_case]
                assert refinement["objective"] == expected_objective
                changes = refinement["musical_evidence"]["changed_notes"]
                dimension = {"preserve": "velocity", "bass_kick": "start_beat", "chord_voicing": "pitch"}[hosted_case]
                assert changes and all(
                    change["before"] != change["candidate"]
                    and {**change["candidate"], dimension: change["before"][dimension]} == change["before"]
                    for change in changes
                ), "The candidate did not preserve all unrequested MIDI dimensions."
                if hosted_case == "bass_kick":
                    assert any(item["clip_id"] == "kick_reference" and item["coverage"] == "complete_clip"
                               for item in refinement["observed"]["reference_coverage"])
                if hosted_case == "chord_voicing":
                    assert refinement["constraints"]["lock_bass_voice"]
                    assert all(abs(change["before"]["pitch"] - change["candidate"]["pitch"]) == 12 for change in changes)
                edit, = [item for item in command_receipts if item["run_id"] == run_id and item["ok"]]
                choice, = [item for item in approval if item["run_id"] == run_id]
                assert await delivery.receipt(run_id, edit["batch_id"]) is not None
                assert await delivery.receipt(run_id, choice["question_id"]) == choice
                assert refinement["candidate"]["pcm_sha256"] == refinement["final"]["pcm_sha256"]
            hosted_details["task_outcome"] = "success"
            return
        if scenario in _V21_REQUESTS:
            count = 4 if pilot else 1
            assert len(command_receipts) == len(approval) == len(refinement_outcomes) == count
            records = []
            for variant, (edit, choice) in enumerate(zip(command_receipts, approval, strict=True)):
                run_id = edit["run_id"]
                evidence = refinement_outcomes[run_id]
                assert edit["ok"] and choice["run_id"] == run_id
                assert await delivery.receipt(run_id, edit["batch_id"]) is not None
                assert await delivery.receipt(run_id, choice["question_id"]) == choice
                assert evidence["decision"] == "verified_applied" and evidence["observed"]["render_range"][0] > 0
                assert native_requests[run_id] == f"{_V21_REQUESTS[scenario]} Fixture {variant}."
                assert evidence["search"]["render_attempts"] <= 4
                if scenario in {"midi_register_v4", "midi_register_late_v4"}:
                    if scenario == "midi_register_late_v4":
                        assert evidence["observed"]["render_range"][0] > 52
                    music = evidence["musical_evidence"]
                    assert music["criterion"] == "simultaneous_register_overlap_semitone_beats"
                    assert (music["baseline"], music["candidate"]) == (6., 0.)
                    assert evidence["observed"]["reference_coverage"] == [
                        {"clip_id": "pad_reference", "observed_notes": 2, "coverage": "complete_clip"},
                    ]
                    print("Native register separation:", json.dumps({"music": music, "receipt": edit["receipts"][0]}))
                records.append({"variant": variant, "request": native_requests[run_id], "evidence": evidence,
                                "repeat_controls": repeat_controls[run_id], "receipt": edit, "approval": choice})
            if midi_capture:
                def write_evidence():
                    Path(midi_capture, "verification.json").write_text(json.dumps(records, indent=2, allow_nan=False))

                await asyncio.to_thread(write_evidence)
            print("Verified V2.1 comparison evidence:", json.dumps(records))
            return
        if scenario == "midi_stale_v21":
            refused = {native_requests[item["run_id"]]: item for item in command_receipts}
            for action in ("normalize", "crossfade", "asset", "expire", "race"):
                receipt = refused[f"{_STALE_V21}{action} regression."]
                assert not receipt["ok"] and receipt["error"]["code"] == "stale_state", receipt
                assert not receipt.get("receipts")
            assert f"{_STALE_V21}decline regression." not in refused
            assert len(approval) == 6 and len(command_receipts) == 5
            for receipt in command_receipts:
                assert await delivery.receipt(receipt["run_id"], receipt["batch_id"]) is not None
            for action, decision in (("fault", "comparison_unavailable"), ("silent_target", "safe_no_change"), ("late", "unsupported")):
                run_id, = [run_id for run_id, request in native_requests.items() if request == f"{_STALE_V21}{action} regression."]
                assert refinement_outcomes[run_id]["decision"] == decision
            if midi_capture:
                evidence = {"refusals": refused, "approvals": approval,
                            "comparison_outcomes": {native_requests[run_id]: value for run_id, value in refinement_outcomes.items()}}
                await asyncio.to_thread(Path(midi_capture, "verification.json").write_text, json.dumps(evidence, indent=2, allow_nan=False))
            return
        if scenario == "phrase_refinement":
            effect, edit = command_receipts
            assert effect["ok"] and edit["ok"]
            assert len(edit["receipts"]) == 1 and edit["receipts"][0]["ok"]
            assert await delivery.receipt(edit["run_id"], edit["batch_id"]) is not None
            choice, = approval
            assert choice["run_id"] == edit["run_id"]
            assert await delivery.receipt(edit["run_id"], choice["question_id"]) == choice
            async with db.session() as session:
                finished = await session.get(Run, edit["run_id"])
                assert finished and finished.terminal_frame and finished.terminal_frame["text"] == "Verified the varied phrase ending."
            proof = refinement_outcomes[edit["run_id"]]
            baseline, candidate, final = (proof[key] for key in ("baseline", "candidate", "final"))
            assert baseline["project_revision"] == candidate["project_revision"] != final["project_revision"]
            assert baseline["pcm_sha256"] != candidate["pcm_sha256"] == final["pcm_sha256"]
            assert [report["frames"] / report["sample_rate"] for report in (baseline, candidate, final)] == [3.25] * 3
            print("MIDI phrase fixture (baseline, candidate, final):",
                  [{key: report[key] for key in ("sha256", "pcm_sha256", "loudness")} for report in (baseline, candidate, final)])
            return
        if scenario == "midi_reference_compose":
            batch, = command_receipts
            assert batch["ok"] and await delivery.receipt(batch["run_id"], batch["batch_id"]) is not None
            return
        if scenario == "whole_song_fault":
            assert failed_peak_query and not approval and not command_receipts
            native = [item["waveform"] for item in peak_query_reports
                      if (item["waveform"] or {}).get("render_config") == "juce_whole_song_master_pcm16_v1"]
            original, = native
            assert original["frames"] == 5_760_000 and original["loudness"]["true_peak_dbtp"] > -1.
            async with db.session() as session:
                run_id, = native_requests
                finished = await session.get(Run, run_id)
                assert finished and finished.terminal_frame and not finished.terminal_frame["receipts"]
                assert finished.terminal_frame["text"] == "Kept the original after the native candidate deadline."
            return
        if scenario == "whole_song_peak":
            choice, stale_choice = approval
            trim_wires = [item for item in command_receipts if item["run_id"] == choice["run_id"]]
            assert len(trim_wires) == (2 if peak_replay else 1), trim_wires
            trim = trim_wires[-1]
            assert all(item["batch_id"] == trim["batch_id"] and item["state_digest"] == trim["state_digest"] for item in trim_wires)
            assert trim["ok"] and len(trim["receipts"]) == 1 and trim["receipts"][0]["ok"]
            durable = await delivery.receipt(trim["run_id"], trim["batch_id"])
            assert durable and durable["state_digest"] == trim["state_digest"]
            assert await delivery.receipt(trim["run_id"], choice["question_id"]) == choice
            assert not any(item["ok"] and item["run_id"] == stale_choice["run_id"] for item in command_receipts)
            assert await delivery.receipt(stale_choice["run_id"], stale_choice["question_id"]) == stale_choice
            async with db.session() as session:
                finished = await session.get(Run, trim["run_id"])
                assert finished and finished.terminal_frame and finished.terminal_frame["text"].startswith("I applied and verified the master gain"), finished
                stale = await session.get(Run, stale_choice["run_id"])
                assert stale and stale.terminal_frame and "not applied" in stale.terminal_frame["text"], stale
            reports = [item["waveform"] for item in peak_query_reports if (item["waveform"] or {}).get("render_config") == "juce_whole_song_master_pcm16_v1"]
            reports = [item for item in reports if item["project_revision"] in {trim["state_digest"], reports[0]["project_revision"]}]
            final_index = next(index for index, item in enumerate(reports) if item["project_revision"] == trim["state_digest"])
            reports = reports[:final_index + 1]
            baseline, candidate, final = reports[0], reports[-2], reports[-1]
            assert durable["receipts"][0]["readback"]["gain_db"] == pytest.approx(candidate["trial_gain_db"], abs=.001)
            assert baseline["project_revision"] == candidate["project_revision"] != final["project_revision"]
            assert baseline["protected_fingerprint"] == candidate["protected_fingerprint"] == final["protected_fingerprint"]
            assert baseline["pcm_sha256"] != candidate["pcm_sha256"] == final["pcm_sha256"]
            assert baseline["loudness"]["true_peak_dbtp"] > -1 >= final["loudness"]["true_peak_dbtp"]
            print("Verified whole-song master, approval and durable receipt:", json.dumps({
                "reports": reports, "receipt": trim["receipts"][0], "undo_verified_in_editor": True,
                "stale_approval_rejected": True, "receipt_replay_verified": bool(peak_replay),
            }))
            return
        if scenario == "peak":
            effect, calibration, trim = command_receipts
            assert effect["ok"] and calibration["ok"] and trim["ok"]
            assert len(trim["receipts"]) == 1 and trim["receipts"][0]["ok"]
            assert await delivery.receipt(trim["run_id"], trim["batch_id"]) is not None
            async with db.session() as session:
                finished = await session.get(Run, trim["run_id"])
                assert finished and finished.terminal_frame and finished.terminal_frame["text"] == "Verified the isolated true-peak trim."
            reports = [report["waveform"] for report in peak_query_reports
                       if (report["waveform"] or {}).get("render_config") == "juce_isolated_row_trim_pcm16_v1"]
            rejected_baseline, rejected_candidate, baseline, candidate, final, safe = reports
            assert rejected_baseline["sha256"] == rejected_candidate["sha256"] == baseline["sha256"]
            assert rejected_baseline["trial_row_id"] == rejected_candidate["trial_row_id"] != baseline["trial_row_id"]
            assert rejected_baseline["project_revision"] == rejected_candidate["project_revision"] == baseline["project_revision"]
            assert baseline["project_revision"] == candidate["project_revision"] != final["project_revision"]
            assert final["project_revision"] == safe["project_revision"]
            assert baseline["sha256"] != candidate["sha256"] == final["sha256"] == safe["sha256"]
            print("Peak fixture (baseline, candidate, final):", [report["loudness"] for report in (baseline, candidate, final)])
            return
        if scenario == "harmonic_production":
            edit = command_receipts[-1]
            run_id = edit["run_id"]
            assert len(approval) == 2
            assert edit["ok"] and await delivery.receipt(run_id, edit["batch_id"]) is not None
            assert await delivery.receipt(run_id, approval[-1]["question_id"]) == approval[-1]
            result = refinement_outcomes[run_id]
            assert result["objective"] == "harmonic_repair" and result["decision"] == "verified_applied"
            assert result["musical_evidence"]["improvement"] > 0
            assert result["candidate"]["pcm_sha256"] == result["final"]["pcm_sha256"] != result["baseline"]["pcm_sha256"]
            print("Native harmonic production:", json.dumps(result))
            return
        if scenario in _NATIVE_PRODUCTIONS:
            with_trim = scenario == "whole_song_production_trim"
            assert len(approval) == (2 if with_trim else 1)
            assert len(command_receipts) >= 4 and all(batch["ok"] for batch in command_receipts)
            assert len({batch["batch_id"] for batch in command_receipts}) == len(command_receipts)
            for batch in command_receipts:
                assert await delivery.receipt(batch["run_id"], batch["batch_id"]) is not None
            run_id = command_receipts[-1]["run_id"]
            result = production_outcomes[run_id]
            assert result["status"] == "completed", result
            placement = result["arrangement_verification"]
            if scenario in _SHORT_NATIVE_REQUESTS and not with_trim:
                assert placement["complete"] and placement["required_parts"] == placement["verified_parts"]
                assert placement["duration_seconds"] == 30.
                roles = {part["role"] for part in placement["parts"]}
                assert roles == ({"drums", "bass", "chords"} if scenario == "house_native" else {"chords", "pad", "melody"})
                audio = result["audio_verification"]
                if audio["scope"] == "whole_song":
                    baseline = audio["baseline"]
                    assert baseline["frames"] == 1_440_000 and baseline["loudness"]["true_peak_dbtp"] <= -1.
                else:
                    assert audio["scope"] == "contiguous_windows" and audio["rendered_seconds"] == 30.
                if scenario == "house_native":
                    assert scoped_house[run_id]["status"] == "verified", scoped_house[run_id]
                print("Short native production evidence:", json.dumps({"scenario": scenario, "placement": placement, "audio": audio,
                                                                       "scoped_audibility": scoped_house.get(run_id)}))
                return
            assert placement["complete"] and placement["required_parts"] == placement["verified_parts"] == (10 if with_trim else 20), placement
            assert placement["duration_seconds"] == (30 if with_trim else 120), placement
            assert placement["end_beat"] == (60 if with_trim else 240), placement
            if not with_trim:
                assert sum(part["role"] == "chords" and len(part["clip_ids"]) == 2 for part in placement["parts"]) == 4
                arp_provider = "llm" if scenario == "vlog_pitch_range" else "rules"
                assert any(part["role"] == "arp" and part["provider"] == arp_provider
                           for part in result["music_evaluation"]["parts"]), result["music_evaluation"]
            if not with_trim and os.getenv("AI_AGENT_NATIVE_SONG_BLUEPRINT") == "1":
                music = result["music_evaluation"]
                assert music["sections"]["basis"] == "symbolic_midi"
                assert len(music["sections"]["sections"]) == 4
                assert any(len(part["attempts"]) > 1 for part in music["parts"] if part["role"] == "melody"), music
                assert any("chords" in part["metrics"].get("part_relationships", {})
                           for part in music["parts"] if part["role"] == "melody"), music
                sections = music["sections"]["sections"]
                assert all(section["coverage"] == "complete" for section in sections), sections
                assert all(any(pair.get("observed_kick_attacks", 0) > 0 for pair in section["comparisons"]) for section in sections)
                print("Song blueprint selection:", [(part["section"], part["role"], part["provider"], part["attempts"])
                                                     for part in music["parts"]])
            audio = result["audio_verification"]
            if scenario in _WHOLE_SONG_PRODUCTIONS:
                assert audio["scope"] == "whole_song", audio
                baseline = audio["baseline"]
                assert baseline["range_beats"] == [0., placement["end_beat"]]
                assert baseline["frames"] == placement["duration_seconds"] * 48_000
                assert baseline["render_config"] == "juce_whole_song_master_pcm16_v1"
                reports = [baseline, audio["candidate"], audio["final"]] if with_trim else [baseline]
                assert all(0 < item["timings_ms"]["native_export"] <= item["round_trip_ms"] for item in reports)
                print("Whole-song timing:", json.dumps({"case": scenario, "frames": baseline["frames"],
                      "renders": [{"round_trip_ms": item["round_trip_ms"], **item["timings_ms"]} for item in reports],
                      "active_turn_ms": active_turn_ms[run_id]}))
                if with_trim:
                    assert audio["decision"] == "verified_applied" and audio["verified"]
                    candidate, final = audio["candidate"], audio["final"]
                    assert baseline["pcm_sha256"] != candidate["pcm_sha256"] == final["pcm_sha256"]
                    assert baseline["loudness"]["true_peak_dbtp"] > -1. >= final["loudness"]["true_peak_dbtp"]
                    for choice in approval:
                        assert await delivery.receipt(run_id, choice["question_id"]) == choice
                    trim, = command_receipts[-1]["receipts"]
                    assert trim["readback"]["gain_db"] == pytest.approx(candidate["trial_gain_db"], abs=.001)
                    expected = "I built the arrangement and verified the master gain"
                else:
                    assert audio["decision"] == "already_meets_ceiling" and baseline["loudness"]["true_peak_dbtp"] <= -1.
                    expected = "The whole master measured"
                async with db.session() as session:
                    finished = await session.get(Run, run_id)
                    assert finished and finished.terminal_frame and expected in finished.terminal_frame["text"]
                print("Verified production native master:", json.dumps({"placement": placement, "audio": audio}))
                return
            assert audio["scope"] == "contiguous_windows" and audio["rendered_seconds"] == 120 and audio["audible_windows"] == 4, audio
            assert all(window["loudness"]["true_peak_dbtp"] <= -1.0 for window in audio["windows"]), audio
            assert audio["highest_true_peak_dbtp"] == max(window["loudness"]["true_peak_dbtp"] for window in audio["windows"])
            assert "mix" in result["applied"], result
            print("Two-minute production evidence:", json.dumps({"placement": placement, "audio": audio}))
            async with db.session() as session:
                finished = await session.get(Run, run_id)
                assert finished and finished.terminal_frame
                assert "Verified 4 rendered windows covering 120 seconds." in finished.terminal_frame["text"]
            return
        if scenario == "mix_scopes":
            by_request = {native_requests[item["run_id"]]: item for item in command_receipts}
            assert all(by_request[request]["ok"] == (action not in {"muted", "silent"})
                       for request, action in _MIX_SCOPE_REQUESTS.items())
            refused = [by_request[request] for request, action in _MIX_SCOPE_REQUESTS.items() if action in {"muted", "silent"}]
            assert all(item.get("rolled_back") is True and item["error"]["code"] == "apply_failed" for item in refused)
            native_log = await asyncio.to_thread(capture.read_text)
            assert native_log.count("AiV3PreparationException(v3_mix_audio_missing)") == len(refused)
            for item in command_receipts:
                assert await delivery.receipt(item["run_id"], item["batch_id"]) is not None
            async with db.session() as session:
                for run_id, request in native_requests.items():
                    finished = await session.get(Run, run_id)
                    assert finished and finished.terminal_frame
                    assert finished.terminal_frame["text"] == f"Verified mix fixture operation {_MIX_SCOPE_REQUESTS[request]}."
            return
        if scenario in {"midi_llm", "segmented", "waveform"}:
            receipt, = command_receipts
            assert receipt["ok"]
            if scenario == "segmented":
                assert len(receipt["receipts"]) == 3 and all(item["ok"] for item in receipt["receipts"])
            expected_text = {"midi_llm": "Verified local MIDI.", "segmented": "Verified both piano segments.",
                             "waveform": "Verified master, clip and row waveform measurements."}[scenario]
            async with db.session() as session:
                finished = await session.get(Run, receipt["run_id"])
                assert finished and finished.terminal_frame and finished.terminal_frame["text"] == expected_text
            return
        if scenario == "uncertain":
            assert len(command_receipts) == 1 and command_receipts[0]["ok"]
            async with db.session() as session:
                stopped = await session.get(Run, command_receipts[0]["run_id"])
                assert stopped and stopped.status == "failed" and stopped.error and stopped.error["code"] == "unknown_outcome"
                assert await delivery.receipt(stopped.run_id, command_receipts[0]["batch_id"]) is None
            return
        first, replayed, midi = command_receipts[:3]
        assert first["ok"] and replayed["ok"]
        assert (first["batch_id"], first["state_digest"]) == (replayed["batch_id"], replayed["state_digest"])
        assert midi["ok"] and midi["batch_id"] != first["batch_id"]
        assert sum(frame["run_id"] == first["run_id"] for frame in command_receipts) == 3
        async with db.session() as session:
            modified = await session.get(Run, first["run_id"])
            assert modified and modified.terminal_frame and len(modified.terminal_frame["receipts"]) == 2
            answer = await session.scalar(select(Run).where(
                Run.project_id == modified.project_id, Run.user_text == "What does tempo mean?",
            ))
            assert answer and answer.terminal_frame and not answer.terminal_frame["receipts"]
            if scenario == "standard":
                assert recovered
                assert len(approval) == 1
                built = await session.get(Run, approval[0]["run_id"])
                cancelled_id, = [run_id for run_id, text in native_requests.items() if text == _CANCEL]
                readonly_id, = [run_id for run_id, text in native_requests.items() if text == _REVOKE]
                cancelled = await session.get(Run, cancelled_id)
                readonly = await session.get(Run, readonly_id)
                assert built and built.terminal_frame and len(built.terminal_frame["receipts"]) >= 2
                assert sum(frame["run_id"] == built.run_id for frame in command_receipts) == 2
                assert await delivery.receipt(built.run_id, approval[0]["question_id"]) == approval[0]
                assert cancelled and cancelled.status == "cancelled"
                cancelled_ops = await delivery.pending(cancelled.run_id, None)
                assert len(cancelled_ops) == 1 and cancelled_ops[0].receipt is None
                assert readonly and readonly.terminal_frame and not readonly.terminal_frame["receipts"]
                refused, = [frame for frame in command_receipts if frame["run_id"] == readonly_id]
                assert refused["ok"] is False and refused["rolled_back"]
                assert await session.scalar(select(Run).where(Run.project_id == readonly.project_id,
                    Run.user_text == "This write must be blocked.")) is None
    except BaseException as error:
        if hosted:
            if hosted_details["technical_completion"] != "passed":
                hosted_details["technical_completion"] = "failed"
            hosted_details.record_failure(error)
        raise
    finally:
        if hosted:
            await bounded_step("collect_durable_run", collect_hosted_run(), hosted_details)
        if app is not None:
            await stop_native_process(app, hosted_details)
        if hosted:
            def record_artifacts():
                if hosted_assets is None:
                    return {"native_log": artifact(capture)}
                receipt_path = hosted_assets / "delivery-receipts.json"
                receipt_path.write_text(json.dumps({"commands": command_receipts, "approvals": approval}, indent=2))
                return {"native_log": artifact(capture),
                        "captures": [artifact(path) for path in sorted(hosted_assets.rglob("*")) if path.is_file()]}

            async def retain_artifacts():
                hosted_details["artifacts"] = await asyncio.to_thread(record_artifacts)

            await bounded_step("inventory_native_artifacts", retain_artifacts(), hosted_details)
        poll.cancel()
        jobs = list(worker._inflight)
        for job in jobs:
            job.cancel()
        # Each resource closes independently even if another service hangs.
        worker_state = await bounded_step("worker_stop", asyncio.gather(poll, *jobs, return_exceptions=True), hosted_details)
        if hosted:
            await bounded_step("collect_final_usage", collect_hosted_run(), hosted_details)
        await bounded_step("redis_stream_cleanup", worker.redis.delete(stream), hosted_details)
        await bounded_step("redis_close", worker.redis.aclose(), hosted_details)
        gateway.should_exit = True
        # Shield the server so a timeout can still escalate to Uvicorn's forced exit.
        gateway_state = await bounded_step("gateway_stop", asyncio.shield(gateway_task), hosted_details)
        if gateway_state != "completed":
            gateway.force_exit = True
            await bounded_step("gateway_forced_exit", gateway_task, hosted_details, seconds=3.)
        listener.close()
        if hosted and any(item["status"] != "completed" for item in hosted_details["cleanup"]):
            hosted_details["teardown_status"] = "failed"
            hosted_details.save()
            if "harness_error" not in hosted_details:
                pytest.fail("A bounded hosted teardown step did not complete. Inspect the report.")
        elif hosted:
            hosted_details["teardown_status"] = "passed"
        elif not hosted:
            assert worker_state == gateway_state == "completed", (worker_state, gateway_state)
