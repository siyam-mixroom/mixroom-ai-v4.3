"""Full-song evidence checks with bounded generated PCM."""
from __future__ import annotations

import array
import json
import math
import shutil
import sys
import wave
from pathlib import Path
from typing import Any

import pytest

from ai_agent.composer.technical_audio import artifact_hash, measure_wav
from ai_agent.evals.composer.peak_audition import audition_peak_trim
from ai_agent.evals.composer.song_audio import SongSection, compare_song_evidence, evaluate_song

RATE = 48000
REVISION = "a" * 64


def write_wav(path: Path, *, seconds: int, amplitude: int, frequency: int = 125) -> None:
    one_second = array.array("h", (round(amplitude * math.sin(frame * math.tau * frequency / RATE))
                                  for frame in range(RATE) for _ in range(2)))
    if sys.byteorder != "little":
        one_second.byteswap()
    with wave.open(str(path), "wb") as wav:
        wav.setparams((2, 2, RATE, 0, "NONE", ""))
        block = one_second.tobytes()
        for _ in range(seconds):
            wav.writeframesraw(block)


def capture(folder: Path, *, seconds: int = 2, tail: int = 1) -> dict[str, Any]:
    render: dict[str, Any] = {
        "version": "juce-full-song-v1", "project_revision": REVISION, "routing_sha256": "b" * 64,
        "render_source_sha256": "c" * 64, "sample_rate": RATE, "channels": 2, "bit_depth": 16,
        "timeline_seconds": seconds, "takes": [], "soloed_track_ids": [], "soloed_group_ids": [],
    }
    for artifact, kind, row_ids, group_id, amplitude in (
        ("master.wav", "master", [10, 20], None, 31000), ("track-10.wav", "track", [10], None, 12000),
        ("track-20.wav", "track", [20], None, 10000), ("group-0.wav", "group", [10, 20], "rhythm", 22000),
    ):
        target = folder / artifact
        write_wav(target, seconds=seconds + (0 if kind == "track" else tail), amplitude=amplitude)
        render["takes"].append({"artifact": artifact, "kind": kind, "track_ids": row_ids, "group_id": group_id,
                                "start_seconds": 0, "sha256": artifact_hash(target)})
    (folder / "manifest.json").write_text(json.dumps(render))
    return render


def test_measures_same_origin_tracks_groups_tail_and_sections(tmp_path):
    pytest.importorskip("numpy")
    if not shutil.which("ffmpeg"):
        pytest.skip("FFmpeg is required for measured loudness")
    capture(tmp_path)
    sections = [SongSection(name="Intro", start_seconds=0, end_seconds=1),
                SongSection(name="Main", start_seconds=1, end_seconds=2)]
    report = evaluate_song(tmp_path, expected_revision=REVISION, tempo=120, sections=sections)
    assert report["frames"] == {"master.wav": 3 * RATE, "group-0.wav": 3 * RATE,
                                "track-10.wav": 2 * RATE, "track-20.wav": 2 * RATE}
    assert report["sections"]["Main"]["range_beats"] == [2., 4.]
    assert report["sections"]["Main"]["frames"] == RATE
    assert report["takes"]["track-10.wav"]["stereo"]["left_rms_dbfs"] == report["takes"]["track-10.wav"]["stereo"]["right_rms_dbfs"]
    assert report["coverage"]["semantic"] == "unavailable"
    assert any(item["id"] == "true_peak_headroom" and item["section"] is None for item in report["diagnostics"])
    overlap = next(item for item in report["diagnostics"] if item["id"] == "low_band_overlap")
    assert overlap["track_ids"] == [10, 20] and overlap["confidence"] == "heuristic"
    assert overlap["project_revision"] == REVISION


def test_refuses_stale_revision_missing_stem_and_substituted_bytes(tmp_path):
    capture(tmp_path)
    with pytest.raises(ValueError, match="different project revision"):
        evaluate_song(tmp_path, expected_revision="d" * 64, tempo=120, sections=[])
    (tmp_path / "track-10.wav").unlink()
    with pytest.raises(ValueError, match="Missing regular WAV"):
        evaluate_song(tmp_path, expected_revision=REVISION, tempo=120, sections=[])
    write_wav(tmp_path / "track-10.wav", seconds=2, amplitude=3500)
    with pytest.raises(ValueError, match="fingerprint disagrees"):
        evaluate_song(tmp_path, expected_revision=REVISION, tempo=120, sections=[])


def test_refuses_unaligned_capture_and_invalid_section_order(tmp_path):
    render = capture(tmp_path)
    sections = [SongSection(name="A", start_seconds=0, end_seconds=1.5),
                SongSection(name="B", start_seconds=1, end_seconds=2.)]
    with pytest.raises(ValueError, match="nonoverlapping"):
        evaluate_song(tmp_path, expected_revision=REVISION, tempo=120, sections=sections)
    render["takes"][1]["start_seconds"] = 1
    (tmp_path / "manifest.json").write_text(json.dumps(render))
    with pytest.raises(ValueError, match="start_seconds"):
        evaluate_song(tmp_path, expected_revision=REVISION, tempo=120, sections=[])


def test_two_minute_pcm_uses_opt_in_long_limit(tmp_path):
    path = tmp_path / "song.wav"
    write_wav(path, seconds=120, amplitude=4000)
    with pytest.raises(ValueError, match="45 seconds"):
        measure_wav(path, revision=REVISION, range_beats=(0, 240))
    report = measure_wav(path, revision=REVISION, range_beats=(0, 240), max_seconds=141)
    assert report["frames"] == 120 * RATE
    assert report["sha256"] == artifact_hash(path)


def test_compares_measured_renders_with_same_timing_and_reports_missing_data(tmp_path):
    original, candidate = tmp_path / "original", tmp_path / "candidate"
    original.mkdir()
    candidate.mkdir()
    capture(original)
    trial = capture(candidate)
    other_revision = "f" * 64
    trial["project_revision"] = other_revision
    trial["routing_sha256"] = "e" * 64
    trial["takes"][-1]["group_id"] = "different-group"
    write_wav(candidate / "master.wav", seconds=3, amplitude=25000)
    trial["takes"][0]["sha256"] = artifact_hash(candidate / "master.wav")
    (candidate / "manifest.json").write_text(json.dumps(trial))
    first = evaluate_song(original, expected_revision=REVISION, tempo=120, sections=[])
    second = evaluate_song(candidate, expected_revision=other_revision, tempo=120, sections=[])
    verdict = compare_song_evidence(first, second)
    assert verdict["baseline_revision"] == REVISION and verdict["candidate_revision"] == other_revision
    assert verdict["same_routing_fingerprint"] is False
    assert verdict["takes"]["unavailable"] == ["group-0.wav"]
    assert verdict["selection"] == "requires_separate_musical_and_transaction_validation"
    delta = verdict["takes"]["compared"]["master.wav"]["loudness_delta"]
    if shutil.which("ffmpeg"):
        assert delta["true_peak_dbtp"] < 0
    else:
        assert delta == {}
    second["capture"]["timeline_seconds"] += 1
    with pytest.raises(ValueError, match="different render settings or timelines"):
        compare_song_evidence(first, second)


def test_peak_audition_lowers_actual_pcm_peak_and_keeps_source(tmp_path):
    if not shutil.which("ffmpeg"):
        pytest.skip("FFmpeg is required for the native export audition")
    capture(tmp_path)
    originals = {path.name: artifact_hash(path) for path in tmp_path.iterdir()}
    verdict = audition_peak_trim(tmp_path, expected_revision=REVISION, tempo=120, max_candidates=1)
    assert verdict["termination"] == "verified_pcm_headroom_improvement"
    assert verdict["resources"]["model_calls"] == 0
    assert len(verdict["trials"]) == 1
    trial = verdict["recommendation"]
    assert trial["loudness"]["true_peak_dbtp"] <= -1.
    assert abs(trial["loudness"]["integrated_lufs"] - verdict["baseline_loudness"]["integrated_lufs"]) <= 1.
    assert {path.name: artifact_hash(path) for path in tmp_path.iterdir()} == originals


def test_peak_audition_refuses_cancelled_soloed_and_stale_sources(tmp_path):
    render = capture(tmp_path)
    verdict = audition_peak_trim(tmp_path, expected_revision=REVISION, tempo=120, cancelled=lambda: True)
    assert verdict["termination"] == "cancelled" and verdict["trials"] == []
    render["soloed_track_ids"] = [20]
    (tmp_path / "manifest.json").write_text(json.dumps(render))
    verdict = audition_peak_trim(tmp_path, expected_revision=REVISION, tempo=120)
    assert verdict["termination"] == "solo_routing" and verdict["recommendation"] is None
    with pytest.raises(ValueError, match="different project revision"):
        audition_peak_trim(tmp_path, expected_revision="f" * 64, tempo=120)


def test_peak_audition_exhausts_two_trials_without_selecting_an_unsafe_trim(tmp_path):
    if not shutil.which("ffmpeg"):
        pytest.skip("FFmpeg is required for the native export audition")
    render = capture(tmp_path)
    master = tmp_path / "master.wav"
    write_wav(master, seconds=3, amplitude=32767)
    source = artifact_hash(master)
    render["takes"][0]["sha256"] = source
    (tmp_path / "manifest.json").write_text(json.dumps(render))
    verdict = audition_peak_trim(tmp_path, expected_revision=REVISION, tempo=120)
    assert verdict["termination"] == "no_measurable_improvement"
    assert len(verdict["trials"]) == 2 and verdict["recommendation"] is None
    assert artifact_hash(master) == source
