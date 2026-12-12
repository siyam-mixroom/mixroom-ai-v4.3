"""Bounded waveform measurement for local JUCE exports and offline evaluations."""
from __future__ import annotations

import argparse
import hashlib
import json
import math
import re
import shutil
import signal
import struct
import subprocess
import wave
from importlib import import_module
from pathlib import Path
from typing import Any

_VERSION = "native-wave-audio-1"
_BANDS = (("sub", 20, 60), ("bass", 60, 250), ("low_mid", 250, 500),
          ("mid", 500, 2000), ("upper_mid", 2000, 5000), ("high", 5000, 20000))
_MAX_ARTIFACT_BYTES = 45 * 192000 * 4 + 65536


def measure_wav(path: Path, *, revision: str, range_beats: tuple[float, float], ffmpeg_path: str | None = None,
                max_seconds: int = 45, include_rms_profile: bool = False) -> dict[str, Any]:
    start, end = range_beats
    if not revision or not (math.isfinite(start) and math.isfinite(end) and 0 <= start < end):
        raise ValueError("A verified project revision and increasing beat range are required.")
    if not 1 <= max_seconds <= 141:
        raise ValueError("The local render duration limit is out of range.")
    max_rate = 192000 if max_seconds <= 45 else 48000
    fingerprint = artifact_hash(path)
    with wave.open(str(path), "rb") as wav:
        rate, channels, frames = wav.getframerate(), wav.getnchannels(), wav.getnframes()
        if not 8000 <= rate <= max_rate or channels not in {1, 2} or not 0 < frames <= max_seconds * rate or wav.getsampwidth() != 2:
            raise ValueError(f"Use a local mono or stereo 16-bit PCM export up to {max_seconds} seconds.")
        pcm = wav.readframes(frames)
    if len(pcm) != frames * channels * 2 or path.stat().st_size > len(pcm) + 65536:
        raise ValueError("The WAV length disagrees with its PCM header.")
    report: dict[str, Any] = {"version": _VERSION, "project_revision": revision, "range_beats": list(range_beats),
                              "sample_rate": rate, "channels": channels, "frames": frames,
                              "sha256": fingerprint, "pcm_layout": "mono" if channels == 1 else "stereo_lr",
                              "pcm_sha256": hashlib.sha256(struct.pack("<IIQ", rate, channels, frames) + pcm).hexdigest()}
    if ffmpeg := shutil.which(ffmpeg_path or "ffmpeg"):
        version = subprocess.run([ffmpeg, "-version"], capture_output=True, text=True, check=True, timeout=5)
        meter = subprocess.run([ffmpeg, "-nostdin", "-hide_banner", "-protocol_whitelist", "file,pipe",
                                "-f", "wav", "-i", str(path.resolve()), "-vn", "-af",
                                "ebur128=peak=sample+true:framelog=verbose", "-f", "null", "-"],
                               capture_output=True, text=True, check=True, timeout=20)
        summary = meter.stderr.rsplit("Summary:", 1)[-1]
        fields = {}
        for key, pattern in {
            "integrated_lufs": r"\bI:\s+(-?[\d.]+) LUFS",
            "loudness_range_lu": r"\bLRA:\s+(-?[\d.]+) LU",
            "sample_peak_dbfs": r"Sample peak:\s*Peak:\s+(-?[\d.]+) dBFS",
            "true_peak_dbtp": r"True peak:\s*Peak:\s+(-?[\d.]+) dBFS",
        }.items():
            match = re.search(pattern, summary)
            fields[key] = float(match[1]) if match else None
        if frames < .4 * rate or fields["integrated_lufs"] == -70:
            fields["integrated_lufs"] = None
        if frames < 3 * rate or fields["integrated_lufs"] is None:
            fields["loudness_range_lu"] = None
        report["loudness"] = {"evaluator": version.stdout.splitlines()[0], **fields}
    if artifact_hash(path) != fingerprint:
        raise ValueError("The render changed while technical evidence was measured.")
    try:
        np = import_module("numpy")
    except ImportError:
        report["spectral_status"] = "numpy_unavailable"
        return report
    report["spectral_evaluator"] = f"numpy {np.__version__}"
    signal = np.frombuffer(pcm, dtype="<i2").reshape(-1, channels).astype(float) / 32768
    rms_frames = rate // 10
    windows = [signal[index:index + rms_frames] for index in range(0, frames, rms_frames)]
    rms = np.array([np.sqrt(np.mean(window ** 2)) for window in windows])
    active = np.where(rms >= .001)[0]
    inside = range(int(active[0]), int(active[-1]) + 1) if len(active) else ()
    report["dynamics"] = {
        "rms_10th_percentile_dbfs": _db(np.quantile(rms, .1)), "rms_90th_percentile_dbfs": _db(np.quantile(rms, .9)),
        "internal_silence_candidate_seconds": [round(index * rms_frames / rate, 4) for index in inside if rms[index] < .001],
        "full_scale_samples": int(np.count_nonzero((signal >= 32767 / 32768) | (signal <= -1))),
        "active_window_count": int(len(active)),
        "positive_rms_change_p95": float(np.quantile(np.maximum(0, np.diff(rms)), .95)) if len(rms) > 1 else None,
    }
    if include_rms_profile:
        report["rms_profile"] = {"window_seconds": rms_frames / rate,
                                 "rms_dbfs": [_db(amplitude) for amplitude in rms]}
    size = min(4096, frames)
    if size >= 512:
        taper = np.hanning(size)[:, None]
        frequencies = np.fft.rfftfreq(size, 1 / rate)
        energy = np.zeros(len(frequencies))
        for index in range(0, frames - size + 1, size // 2):
            energy += np.mean(np.abs(np.fft.rfft(signal[index:index + size] * taper, axis=0)) ** 2, axis=1)
        total = float(np.sum(energy[frequencies >= 20]))
        report["spectral"] = {
            "centroid_hz": float(np.sum(frequencies * energy) / np.sum(energy)) if total else None,
            "band_energy_ratio": {name: float(np.sum(energy[(frequencies >= low) & (frequencies < high)]) / total)
                                  if total and high <= rate / 2 else None for name, low, high in _BANDS},
        }
    if channels == 2:
        left, right = signal[:, 0], signal[:, 1]
        centered_left, centered_right = left - left.mean(), right - right.mean()
        denominator = float(np.linalg.norm(centered_left) * np.linalg.norm(centered_right))
        energy = float(np.sum(left ** 2 + right ** 2))
        report["stereo"] = {"correlation": float(np.dot(centered_left, centered_right) / denominator) if denominator else None,
                            "side_energy_ratio": float(np.sum((left - right) ** 2) / (2 * energy)) if energy else None,
                            "left_rms_dbfs": _db(np.sqrt(np.mean(left ** 2))),
                            "right_rms_dbfs": _db(np.sqrt(np.mean(right ** 2)))}
    return report


def compare_peak_safety(original: dict[str, Any], trial: dict[str, Any], *,
                        expected_revisions: tuple[str, str], ceiling_dbtp: float = -1., target_lufs: float | None = None) -> dict[str, Any]:
    """Compare isolated renders against a stated true-peak ceiling."""
    levels = [take.get("loudness") or {} for take in (original, trial)]
    conditions = ("version", "range_beats", "sample_rate", "channels", "frames")
    context = ("scope", "run_id", "render_config", "trial_row_id")
    if ((original.get("project_revision"), trial.get("project_revision")) != expected_revisions
            or any(key not in original or original[key] != trial.get(key) for key in conditions)
            or any(original.get(key) != trial.get(key) for key in context)
            or not levels[0].get("evaluator") or levels[0]["evaluator"] != levels[1].get("evaluator")):
        return {"choose": "original", "reason": "incompatible_render_evidence"}
    metrics: list[tuple[float, float]] = []
    for level in levels:
        peak, loudness = level.get("true_peak_dbtp"), level.get("integrated_lufs")
        if not isinstance(peak, (int, float)) or not isinstance(loudness, (int, float)) or not all(
            math.isfinite(metric) for metric in (peak, loudness)
        ):
            return {"choose": "original", "reason": "incomplete_peak_or_loudness_evidence"}
        metrics.append((peak, loudness))
    (before_peak, before_lufs), (after_peak, after_lufs) = metrics
    if target_lufs is not None:
        improvement = abs(target_lufs - before_lufs) - abs(target_lufs - after_lufs)
        if after_peak <= ceiling_dbtp and improvement >= .5:
            return {"choose": "trial", "reason": "closer_to_loudness_target_with_safe_peak"}
    if before_peak > ceiling_dbtp >= after_peak and abs(after_lufs - before_lufs) <= 1.:
        return {"choose": "trial", "reason": "ceiling_met_with_comparable_loudness"}
    return {"choose": "original", "reason": "no_verified_improvement_for_peak_objective"}


def _db(amplitude: float) -> float | None:
    return round(20 * math.log10(float(amplitude)), 4) if amplitude > 0 else None


def artifact_hash(path: Path) -> str:
    with path.open("rb") as artifact:
        content = artifact.read(_MAX_ARTIFACT_BYTES + 1)
    if len(content) > _MAX_ARTIFACT_BYTES:
        raise ValueError("The audio artifact exceeds the local evaluation limit.")
    return hashlib.sha256(content).hexdigest()

def _stop_meter(signum: int, _frame: Any) -> None:
    # Raising unwinds subprocess.run, which terminates and reaps its FFmpeg child.
    raise SystemExit(128 + signum)


def main() -> None:
    signal.signal(signal.SIGTERM, _stop_meter)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("wav", type=Path)
    parser.add_argument("--revision", required=True)
    parser.add_argument("--beats", type=float, nargs=2, required=True)
    parser.add_argument("--ffmpeg")
    parser.add_argument("--max-seconds", type=int, default=45)
    args = parser.parse_args()
    print(json.dumps(measure_wav(args.wav, revision=args.revision, range_beats=tuple(args.beats), ffmpeg_path=args.ffmpeg, max_seconds=args.max_seconds), allow_nan=False))


if __name__ == "__main__":
    main()
