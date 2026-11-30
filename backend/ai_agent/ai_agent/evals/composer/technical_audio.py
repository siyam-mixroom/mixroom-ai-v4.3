"""Measure a local, revision-bound native PCM artifact without uploading it."""
from __future__ import annotations

import argparse
import json
import math
import re
import shutil
import subprocess
from pathlib import Path
from typing import Any, Protocol

from ...composer.technical_audio import artifact_hash, measure_wav
from ...composer.technical_audio import compare_peak_safety as compare_peak_safety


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
    if artifact_hash(wav) != technical["sha256"]:
        raise ValueError("The semantic evaluation requires the verified render.")
    binding = {name: technical[name] for name in ("sha256", "project_revision", "range_beats", "sample_rate", "channels")}
    if evaluator is None:
        return {**binding, "status": "unavailable", "coverage": [], "alignment": {}}
    scores = evaluator.align(wav, labels)
    if artifact_hash(wav) != technical["sha256"]:
        raise ValueError("The render changed while semantic evidence was measured.")
    for scope, values in scores.items():
        if scope not in labels or not values.keys() <= set(labels[scope]) or any(
            not math.isfinite(score) or not -1 <= score <= 1 for score in values.values()
        ):
            raise ValueError("The evaluator returned scores outside the requested descriptors.")
    return {**binding, "status": "fixture" if evaluator.fixture_only else "measured", "evaluator": evaluator.version,
            "coverage": sorted(scope for scope, values in scores.items() if values), "alignment": scores}


def prepare_listening_pair(renders: tuple[Path, Path], reports: tuple[dict[str, Any], dict[str, Any]], directory: Path) -> dict[str, Any]:
    """Make equal-loudness audition copies with linear gain and verified headroom."""
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        raise ValueError("Listening copies require FFmpeg.")
    if any(reports[0][key] != reports[1][key] for key in ("channels", "sample_rate", "frames", "range_beats")):
        raise ValueError("Listening copies require matching render conditions.")
    for render, report in zip(renders, reports, strict=True):
        if artifact_hash(render) != report["sha256"]:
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
