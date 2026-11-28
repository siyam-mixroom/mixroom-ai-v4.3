"""Measure a local, revision-bound native PCM artifact without uploading it."""
from __future__ import annotations

import argparse
import hashlib
import json
import math
import re
import shutil
import subprocess
import wave
from importlib import import_module
from pathlib import Path
from typing import Any, Protocol

_VERSION = "native-wave-audio-1"
_BANDS = (("sub", 20, 60), ("bass", 60, 250), ("low_mid", 250, 500),
          ("mid", 500, 2000), ("upper_mid", 2000, 5000), ("high", 5000, 20000))
_MAX_ARTIFACT_BYTES = 45 * 192000 * 4 + 65536


class SemanticEvaluator(Protocol):
    version: str
    fixture_only: bool

    def align(self, wav: Path, labels: dict[str, tuple[str, ...]]) -> dict[str, dict[str, float]]: ...


def semantic_evidence(wav: Path, technical: dict[str, Any], labels: dict[str, tuple[str, ...]],
                      evaluator: SemanticEvaluator | None = None) -> dict[str, Any]:
    """Score declared genre, mood, instrumentation and energy descriptors if available."""
    scopes = {"genre", "mood", "instrumentation", "energy"}
    if not labels or not labels.keys() <= scopes or any(not 0 < len(values) <= 8 for values in labels.values()):
        raise ValueError("Provide bounded descriptors for the supported creative dimensions.")
    if _artifact_hash(wav) != technical["sha256"]:
        raise ValueError("The semantic evaluation requires the verified render.")
    binding = {name: technical[name] for name in ("sha256", "project_revision", "range_beats", "sample_rate", "channels")}
    if evaluator is None:
        return {**binding, "status": "unavailable", "coverage": [], "alignment": {}}
    scores = evaluator.align(wav, labels)
    if _artifact_hash(wav) != technical["sha256"]:
        raise ValueError("The render changed while semantic evidence was measured.")
    for scope, values in scores.items():
        if scope not in labels or not values.keys() <= set(labels[scope]) or any(
            not math.isfinite(score) or not -1 <= score <= 1 for score in values.values()
        ):
            raise ValueError("The evaluator returned scores outside the requested descriptors.")
    return {**binding, "status": "fixture" if evaluator.fixture_only else "measured", "evaluator": evaluator.version,
            "coverage": sorted(scope for scope, values in scores.items() if values), "alignment": scores}


def measure_wav(path: Path, *, revision: str, range_beats: tuple[float, float]) -> dict[str, Any]:
    start, end = range_beats
    if not revision or not (math.isfinite(start) and math.isfinite(end) and 0 <= start < end):
        raise ValueError("A verified project revision and increasing beat range are required.")
    fingerprint = _artifact_hash(path)
    with wave.open(str(path), "rb") as wav:
        rate, channels, frames = wav.getframerate(), wav.getnchannels(), wav.getnframes()
        if not 8000 <= rate <= 192000 or channels not in {1, 2} or not 0 < frames <= 45 * rate or wav.getsampwidth() != 2:
            raise ValueError("Use a local mono or stereo 16-bit PCM export up to 45 seconds.")
        pcm = wav.readframes(frames)
    if len(pcm) != frames * channels * 2 or path.stat().st_size > len(pcm) + 65536:
        raise ValueError("The WAV length disagrees with its PCM header.")
    report: dict[str, Any] = {"version": _VERSION, "project_revision": revision, "range_beats": list(range_beats),
                              "sample_rate": rate, "channels": channels, "frames": frames,
                              "sha256": fingerprint}
    if ffmpeg := shutil.which("ffmpeg"):
        version = subprocess.run([ffmpeg, "-version"], capture_output=True, text=True, check=True, timeout=5)
        meter = subprocess.run([ffmpeg, "-nostdin", "-hide_banner", "-protocol_whitelist", "file,pipe",
                                "-i", str(path.resolve()), "-vn", "-af", "ebur128=peak=sample+true:framelog=verbose", "-f", "null", "-"],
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
    if _artifact_hash(path) != fingerprint:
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
        "positive_rms_change_p95": float(np.quantile(np.maximum(0, np.diff(rms)), .95)) if len(rms) > 1 else None,
    }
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
                            "side_energy_ratio": float(np.sum((left - right) ** 2) / (2 * energy)) if energy else None}
    return report


def compare_peak_safety(original: dict[str, Any], trial: dict[str, Any], *,
                        expected_revisions: tuple[str, str], ceiling_dbtp: float = -1.) -> dict[str, Any]:
    """Compare isolated renders against a stated true-peak ceiling."""
    levels = [take.get("loudness") or {} for take in (original, trial)]
    conditions = ("version", "range_beats", "sample_rate", "channels", "frames")
    if ((original.get("project_revision"), trial.get("project_revision")) != expected_revisions
            or any(key not in original or original[key] != trial.get(key) for key in conditions)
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
    if before_peak > ceiling_dbtp >= after_peak and abs(after_lufs - before_lufs) <= 1.:
        return {"choose": "trial", "reason": "ceiling_met_with_comparable_loudness"}
    return {"choose": "original", "reason": "no_verified_improvement_for_peak_objective"}


def prepare_listening_pair(renders: tuple[Path, Path], reports: tuple[dict[str, Any], dict[str, Any]], directory: Path) -> dict[str, Any]:
    """Make equal-loudness audition copies with linear gain and verified headroom."""
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        raise ValueError("Listening copies require FFmpeg.")
    if any(reports[0][key] != reports[1][key] for key in ("channels", "sample_rate", "frames", "range_beats")):
        raise ValueError("Listening copies require matching render conditions.")
    for render, report in zip(renders, reports, strict=True):
        if _artifact_hash(render) != report["sha256"]:
            raise ValueError("The listening copy requires the verified source render.")
    loudness = [report["loudness"]["integrated_lufs"] for report in reports]
    peaks = [report["loudness"]["true_peak_dbtp"] for report in reports]
    if any(not isinstance(level, (int, float)) or not math.isfinite(level) for level in [*loudness, *peaks]) or max(peaks) > 0:
        raise ValueError("Audition copies need measured, unclipped source material.")
    target = min(-23.0, *(level - peak - 1.5 for level, peak in zip(loudness, peaks, strict=True)))
    directory.mkdir(parents=True, exist_ok=True)
    prepared = []
    for path, source, lufs in zip(renders, reports, loudness, strict=True):
        gain = target - lufs
        output = directory / path.name
        if output.resolve() == path.resolve():
            raise ValueError("Choose a separate directory for listening copies.")
        provisional = output.with_suffix(".pending.wav")
        try:
            subprocess.run([ffmpeg, "-nostdin", "-hide_banner", "-loglevel", "error", "-y", "-i", str(path.resolve()),
                            "-af", f"volume={gain:.3f}dB:precision=double", "-c:a", "pcm_s16le", str(provisional.resolve())],
                           check=True, timeout=20)
            result = measure_wav(provisional, revision=source["project_revision"], range_beats=tuple(source["range_beats"]))
            actual = result["loudness"]
            if (abs(actual["integrated_lufs"] - target) > .25 or actual["true_peak_dbtp"] > -1.
                    or any(result[key] != source[key] for key in ("frames", "sample_rate", "channels"))):
                raise ValueError("The audition copy did not meet its loudness, peak and format targets.")
            provisional.replace(output)
            prepared.append({"artifact": output.name, "gain_db": round(gain, 3), "source_sha256": source["sha256"], "measurements": result})
        finally:
            provisional.unlink(missing_ok=True)
    return {"target_lufs": target, "takes": prepared}


def measure_listening_directory(directory: Path) -> None:
    entries = json.loads((directory / "native-render-input.json").read_text())
    ids = [entry["id"] for entry in entries]
    if not 2 <= len(ids) <= 20 or len(set(ids)) != len(ids) or any(re.fullmatch(r"native-\d{2}-[AB]", item) is None for item in ids):
        raise ValueError("Use the bounded native listening manifest produced by the benchmark.")
    pairs = sorted({item[:-2] for item in ids})
    if set(ids) != {f"{pair}-{side}" for pair in pairs for side in "AB"}:
        raise ValueError("The listening manifest contains an incomplete pair.")
    sources = {}
    for item in ids:
        binding = json.loads((directory / f"{item}.json").read_text())
        report = measure_wav(directory / f"{item}.wav", revision=binding["project_revision"], range_beats=tuple(binding["range_beats"]))
        if (report["frames"] != round(report["sample_rate"] * binding["seconds"])
                or report["sample_rate"] != binding["pcm_sample_rate"] or report["channels"] != binding["pcm_channels"]):
            raise ValueError(f"The render does not match the native fixture metadata for {item}.")
        sources[item] = report
    (directory / "native-technical-evidence.json").write_text(json.dumps(sources, indent=2, allow_nan=False))
    audience = directory / "level-matched"
    auditions = {}
    for pair in pairs:
        left, right = f"{pair}-A", f"{pair}-B"
        auditions[pair] = prepare_listening_pair((directory / f"{left}.wav", directory / f"{right}.wav"),
                                                 (sources[left], sources[right]), audience)
    (audience / "audition-evidence.json").write_text(json.dumps(auditions, indent=2, allow_nan=False))


def _db(amplitude: float) -> float | None:
    return round(20 * math.log10(float(amplitude)), 4) if amplitude > 0 else None


def _artifact_hash(path: Path) -> str:
    with path.open("rb") as artifact:
        content = artifact.read(_MAX_ARTIFACT_BYTES + 1)
    if len(content) > _MAX_ARTIFACT_BYTES:
        raise ValueError("The audio artifact exceeds the local evaluation limit.")
    return hashlib.sha256(content).hexdigest()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("wav", type=Path, nargs="?")
    parser.add_argument("--revision")
    parser.add_argument("--beats", type=float, nargs=2, metavar=("START", "END"))
    parser.add_argument("--listening-dir", type=Path)
    args = parser.parse_args()
    if args.listening_dir and not args.wav and not args.revision and not args.beats:
        measure_listening_directory(args.listening_dir)
        return
    if args.listening_dir or not (args.wav and args.revision and args.beats):
        parser.error("Choose --listening-dir, or provide a WAV with --revision and --beats.")
    print(json.dumps(measure_wav(args.wav, revision=args.revision, range_beats=tuple(args.beats)), indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
