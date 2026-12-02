"""The quality runner uses existing arrangement/bridge behavior and explicit evidence boundaries."""
from __future__ import annotations

import hashlib
import json
import math
import shutil
import struct
import wave
from collections import Counter

import pytest

from ai_agent.composer.models import MidiNote
from ai_agent.composer.section_evaluation import section_review
from ai_agent.evals.composer.flutter_regression import failures
from ai_agent.evals.composer.quality_benchmark import compare, run_case
from ai_agent.evals.composer.quality_corpus import load_corpus
from ai_agent.evals.composer.quality_listening import WEIGHTS, prepare, prepare_hosted, summarize
from ai_agent.evals.composer.soft_focus import soft_focus_findings


def test_corpus_has_a_version_exact_scope_budget_and_held_out_sampling():
    version, config, cases = load_corpus()
    assert version == "composer-quality-v1"
    assert Counter(case.category for case in cases) == dict.fromkeys(
        ("background", "cinematic", "electronic", "chill", "existing"), 10)
    assert Counter(case.category for case in cases if case.split == "held_out") == dict.fromkeys(
        ("background", "cinematic", "electronic", "chill", "existing"), 2)
    assert config["max_model_calls"] == config["max_tokens"] == config["max_cost_usd"] == 0


@pytest.mark.parametrize("identifier", ["background-01", "existing-01", "existing-05"])
async def test_offline_workflow_has_receipts_undo_and_distinct_evidence(identifier):
    _, config, cases = load_corpus()
    result = await run_case(next(case for case in cases if case.id == identifier), config)
    assert result["status"] == "passed", result["hard_failures"]
    assert result["undo_restored"] and result["receipts"] and all(item["ok"] for item in result["receipts"])
    assert result["usage"]["cost_usd"] == 0 and result["model_calls"] == 0
    assert result["acoustic"]["status"] == "unavailable" and result["human"]["status"] == "pending"
    if identifier.startswith("existing"):
        assert result["symbolic"]["source"]["preserved_clips"] == ["reference"]
    if identifier == "existing-05":
        assert result["symbolic"]["source"]["target_changed"] is True


def test_soft_focus_detects_bad_sustained_parts_and_redundant_role_register():
    project = {"key": "D", "scale": "major", "meter": {"numerator": 4, "denominator": 4}, "tempo_bpm": 120}
    harmonies = [(50, 54, 57), (47, 50, 54), (43, 47, 50), (45, 49, 52)]
    chord_names = ["D", "Bm", "G", "A"]

    def sustained(phrase):
        return [MidiNote(pitch=pitch, start_beat=bar * 4, length_beats=4, velocity=.7)
                for bar, pitches in enumerate(phrase) for pitch in pitches]

    section = {"name": "Main", "length_bars": 4, "start_beat": 0, "expected_tracks": ["Keys", "Pad", "Bass", "Pluck"],
               "harmony": {"harmonic_rhythm_beats": 4, "progression": [{"chord": chord} for chord in chord_names]},
               "tracks": {"Keys": ("chords", sustained(harmonies)), "Pad": ("pad", sustained(harmonies)),
                          "Bass": ("bass", sustained([(43,), (36,), (45,), (41,)])),
                          "Pluck": ("melody", sustained([(60,), (69,), (65,), (67,)]))}}
    outcome = section_review([section], project, 4)
    findings = soft_focus_findings(outcome, used_presets={"Keys": "electric_guitar"}, intended_presets={"Keys": "piano"})
    assert {item["role"] for item in findings if item["code"] == "incompatible_harmony"} == {"bass", "melody"}
    assert any(item["code"] == "possible_redundant_doubling" for item in findings)
    assert any(item["code"] == "instrument_mapping" for item in findings)

    section["tracks"]["Bass"] = ("bass", sustained([(38,), (35,), (43,), (45,)]))
    section["tracks"]["Pluck"] = ("melody", sustained([(66,), (66,), (67,), (69,)]))
    section["tracks"]["Pad"] = ("pad", sustained([tuple(pitch + 24 for pitch in chord) for chord in harmonies]))
    assert soft_focus_findings(section_review([section], project, 4), used_presets={"Keys": "piano"},
                               intended_presets={"Keys": "piano"}) == []


def test_listening_accepts_equal_preference_keeps_raters_and_requires_coverage():
    manifest = {"corpus": "fixture", "pairs": [{"id": "one"}], "listeners_required_per_pair": 3}
    assert summarize(manifest, [])["status"] == "pending"
    scores = {side: dict.fromkeys(WEIGHTS, 4) for side in "AB"}
    session = {"corpus": "fixture", "listener": "listener-1",
               "ratings": [{"pair": "one", "preference": "tie", "scores": scores, "comments": "Equal"}]}
    other = {**session, "listener": "listener-2", "ratings": [{**session["ratings"][0], "preference": "B"}]}
    result = summarize(manifest, [session, other])
    assert result["status"] == "pending" and result["pairs"]["one"]["disagreement"]
    assert result["pairs"]["one"]["ratings"][0]["weighted_percent"] == {"A": 80, "B": 80}
    with pytest.raises(ValueError, match="one valid"):
        summarize(manifest, [session, session])


def test_baseline_identity_and_complete_flutter_logs_are_enforced(tmp_path):
    run = {"benchmark_version": "1", "corpus_sha256": "old", "execution_config": {}, "cases": []}
    with pytest.raises(ValueError, match="corpus_sha256"):
        compare(run, {**run, "corpus_sha256": "edited"})
    log = tmp_path / "flutter.log"
    log.write_text("00:01 +3 -1: /base/test/share_test.dart: Invite Invitation Destination 987 [E]\n")
    with pytest.raises(ValueError, match="did not finish"):
        failures(log)
    log.write_text(log.read_text() + "00:01 +3 -1: Some tests failed.\n")
    assert failures(log)[0] == {("test/share_test.dart", "Invite Invitation Destination (fixture)")}


def test_listening_rejects_a_native_song_pair_with_saved_solo_routing(tmp_path):
    source, output = tmp_path / "source", tmp_path / "packet"
    source.mkdir()
    (source / "answer-key.json").write_text(json.dumps([{"id": "pair-01"}]))
    (source / "render-measurements.json").write_text("{}")
    (source / "native-render-projects.json").write_text(json.dumps([
        {"id": "pair-01-a", "project": "first"}, {"id": "pair-01-b", "project": "second"},
    ]))
    first = source / "first"
    first.mkdir()
    (first / "project.json").write_text(json.dumps({"rowStates": [{"rowId": 3, "soloed": True}]}))
    with pytest.raises(ValueError, match="saved solo routing"):
        prepare(source, output, seed=1)
    assert not output.exists()


def test_hosted_listening_rechecks_native_sources_and_blinds_matched_audio(tmp_path):
    ffmpeg = shutil.which("ffmpeg")
    if ffmpeg is None:
        pytest.skip("requires FFmpeg to normalize and remeasure the disposable listening pair")
    reports = []
    for arm, amplitude in (("v3", 4000), ("v4_whole_song", 2500)):
        report = tmp_path / f"{arm}.json"
        reports.append(report)
        report.write_text(json.dumps({"comparison_arm": arm, "request": "Compose a short cue.",
                                     "technical_completion": "passed", "task_outcome": "success",
                                     "registry_sha256": "fixture", "fixture_config_sha256": "fixed", "source_sha": "fixed"}))
        capture = tmp_path / f"{arm}-artifacts" / "listening-evidence"
        capture.mkdir(parents=True)
        master = capture / "master.wav"
        with wave.open(str(master), "wb") as out:
            out.setparams((2, 2, 48000, 0, "NONE", "not compressed"))
            out.writeframes(b"".join(struct.pack("<hh", sample, sample) for sample in (
                round(amplitude * math.sin(index * 2 * math.pi * 440 / 48000)) for index in range(48000)
            )))
        digest = hashlib.sha256(master.read_bytes()).hexdigest()
        (capture / "manifest.json").write_text(json.dumps({
            "version": "juce-full-song-v1", "project_revision": digest, "render_source_sha256": digest,
            "routing_sha256": digest, "sample_rate": 48000, "channels": 2, "bit_depth": 16, "timeline_seconds": 1.,
            "takes": [{"kind": kind, "artifact": name, "track_ids": [1], "group_id": None, "start_seconds": 0, "sha256": digest}
                      for kind, name in (("master", "master.wav"), ("track", "track-1.wav"))],
        }))
    packet = tmp_path / "packet"
    assert prepare_hosted(*reports, packet, seed=199, ffmpeg=ffmpeg).is_file()
    audience = packet / "audience"
    manifest = json.loads((audience / "manifest.json").read_text())
    assert summarize(manifest, [])["status"] == "pending"
    assert "Composer V4" not in (audience / "manifest.json").read_text()
    assert all((audience / item["file"]).is_file() for item in manifest["pairs"][0]["audio"].values())
    master.write_bytes(b"stale")
    with pytest.raises(ValueError, match="native manifest"):
        prepare_hosted(*reports, tmp_path / "stale", seed=199, ffmpeg=ffmpeg)
