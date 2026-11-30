"""Local fixture checks for technical meters and the optional semantic interface."""
from __future__ import annotations

import json
import math
import shutil
import struct
import subprocess
import wave

import pytest

from ai_agent.evals.composer.technical_audio import compare_peak_safety, measure_wav, semantic_evidence


def _test_wave(path, *, stereo=False):
    rate = 48000
    with wave.open(str(path), "wb") as wav:
        wav.setparams((2 if stereo else 1, 2, rate, 0, "NONE", "not compressed"))
        for second in range(4):
            data = bytearray()
            for frame in range(rate):
                position = second * rate + frame
                fade = min(1., position / 480., ((4 * rate) - position) / 480.)
                amplitude = 0 if stereo and second == 1 else .5
                sample = round(fade * amplitude * 32767 * math.sin(position * math.pi / 2 + math.pi / 4))
                data.extend(struct.pack("<hh", sample, -sample) if stereo else struct.pack("<h", sample))
            wav.writeframes(data)


def test_true_peak_loudness_and_render_binding(tmp_path):
    ffmpeg = shutil.which("ffmpeg")
    if ffmpeg is None:
        pytest.skip("requires the local FFmpeg ebur128 and loudnorm filters")
    wav = tmp_path / "mono.wav"
    _test_wave(wav)
    report = measure_wav(wav, revision="fixture-a", range_beats=(0, 8))
    metrics = report["loudness"]
    reference = subprocess.run([ffmpeg, "-nostdin", "-hide_banner", "-i", str(wav), "-af", "loudnorm=print_format=json",
                                "-f", "null", "-"], capture_output=True, text=True, check=True, timeout=15)
    expected, _ = json.JSONDecoder().raw_decode(reference.stderr[reference.stderr.rfind("{"):])
    assert metrics["true_peak_dbtp"] == pytest.approx(float(expected["input_tp"]), abs=.2)
    assert metrics["integrated_lufs"] == pytest.approx(float(expected["input_i"]), abs=.2)
    assert metrics["sample_peak_dbfs"] == pytest.approx(-9.03, abs=.2)
    assert metrics["true_peak_dbtp"] == pytest.approx(-6.02, abs=.2)
    assert metrics["true_peak_dbtp"] > metrics["sample_peak_dbfs"] + 2.5
    assert report["project_revision"] == "fixture-a" and report["range_beats"] == [0, 8]
    assert report["channels"] == 1 and "stereo" not in report


def test_pcm_meter_uses_wav_demuxer_for_periodic_juce_pcm(tmp_path):
    if shutil.which("ffmpeg") is None:
        pytest.skip("requires FFmpeg")
    wav = tmp_path / "periodic.wav"
    period = b"".join(struct.pack("<hh", *[round(29000 * math.sin(i * math.pi / 24))] * 2) for i in range(48))
    data = period * 4000
    # JUCE reserves a JUNK chunk for a potential RF64 header. FFmpeg can mistake
    # this particular repeating PCM sequence for MPEG-TS during automatic probing.
    chunks = (b"WAVEJUNK" + struct.pack("<I", 52) + bytes(52) + b"fmt "
              + struct.pack("<IHHIIHH", 16, 1, 2, 48000, 192000, 4, 16)
              + b"data" + struct.pack("<I", len(data)) + data)
    wav.write_bytes(b"RIFF" + struct.pack("<I", len(chunks)) + chunks)
    report = measure_wav(wav, revision="periodic", range_beats=(0, 8))
    assert report["frames"] == 192000 and report["sha256"]
    assert report["loudness"]["true_peak_dbtp"] == pytest.approx(-1.06, abs=.1)


def test_spectral_stereo_and_semantic_fixture(tmp_path):
    pytest.importorskip("numpy")
    wav = tmp_path / "stereo.wav"
    _test_wave(wav, stereo=True)
    report = measure_wav(wav, revision="stereo-fixture", range_beats=(4, 12))
    assert report["spectral"]["centroid_hz"] == pytest.approx(12000, abs=5)
    assert report["spectral"]["band_energy_ratio"]["high"] > .99
    assert report["stereo"]["correlation"] == pytest.approx(-1.)
    assert report["stereo"]["side_energy_ratio"] == pytest.approx(1.)
    assert report["dynamics"]["internal_silence_candidate_seconds"] == [1 + frame / 10 for frame in range(10)]

    class Fixture:
        version = "fake-1"
        fixture_only = True

        def align(self, path, labels):
            assert path == wav and labels == {"mood": ("tense",)}
            return {"mood": {"tense": .2}}

    assert semantic_evidence(wav, report, {"mood": ("tense",)})["status"] == "unavailable"
    result = semantic_evidence(wav, report, {"mood": ("tense",)}, Fixture())
    assert result["status"] == "fixture" and result["coverage"] == ["mood"]
    with pytest.raises(ValueError, match="verified render"):
        semantic_evidence(wav, {**report, "sha256": "different"}, {"mood": ("tense",)}, Fixture())


def test_technical_peak_comparison_keeps_original_for_incompatible_or_silent_output():
    common = {"version": "v1", "range_beats": [0, 4], "sample_rate": 48000, "channels": 2, "frames": 96000}
    before = {**common, "project_revision": "before", "loudness": {"evaluator": "same", "true_peak_dbtp": -.7, "integrated_lufs": -12}}
    after = {**common, "project_revision": "after", "loudness": {"evaluator": "same", "true_peak_dbtp": -1.2, "integrated_lufs": -12.5}}
    revisions = ("before", "after")
    assert compare_peak_safety(before, after, expected_revisions=revisions)["choose"] == "trial"
    assert compare_peak_safety(before, {**after, "channels": 1}, expected_revisions=revisions)["choose"] == "original"
    assert compare_peak_safety(before, {**after, "loudness": {"evaluator": "same"}}, expected_revisions=revisions)["choose"] == "original"


def test_pcm_identity_ignores_wav_metadata_but_detects_a_changed_signal(tmp_path):
    original, container_edit, signal_edit = (tmp_path / name for name in ("original.wav", "tagged.wav", "changed.wav"))
    with wave.open(str(original), "wb") as output:
        output.setparams((2, 2, 48000, 24, "NONE", "not compressed"))
        output.writeframes(struct.pack("<hh", 100, -100) * 24)
    data = original.read_bytes()
    tagged = bytearray(data[:36] + b"JUNK" + struct.pack("<I", 4) + b"tags" + data[36:])
    struct.pack_into("<I", tagged, 4, len(tagged) - 8)
    container_edit.write_bytes(tagged)
    signal_edit.write_bytes(data[:-2] + struct.pack("<h", 100))
    first, metadata, changed = (
        measure_wav(path, revision="example", range_beats=(0., 1.), ffmpeg_path="/unavailable-meter")
        for path in (original, container_edit, signal_edit)
    )
    assert first["sha256"] != metadata["sha256"]
    assert first["pcm_sha256"] == metadata["pcm_sha256"] != changed["pcm_sha256"]
