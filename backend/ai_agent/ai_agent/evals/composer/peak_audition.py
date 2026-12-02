"""Audition bounded gain trims on a verified, local full-song master export."""
from __future__ import annotations

import argparse
import json
import math
import shutil
import subprocess
import tempfile
import time
import wave
from collections.abc import Callable
from pathlib import Path
from typing import Any

from ...composer.technical_audio import artifact_hash, compare_peak_safety, measure_wav
from .song_audio import read_song_render

# The maximum trim fits the existing peak comparison's one-LU loudness bound.
_TRIMS = (.65, .9)


def audition_peak_trim(directory: Path, *, expected_revision: str, tempo: float,
                       max_candidates: int = 2, max_seconds: float = 45.,
                       cancelled: Callable[[], bool] | None = None) -> dict[str, Any]:
    """Render disposable PCM candidates, leaving the captured master untouched."""
    if not 20 <= tempo <= 400 or not 1 <= max_candidates <= len(_TRIMS) or not 1 <= max_seconds <= 90:
        raise ValueError("Provide valid tempo and bounded audition limits.")
    started = time.monotonic()
    deadline = started + max_seconds
    render = read_song_render(directory, expected_revision=expected_revision)
    master = next(take for take in render.takes if take.kind == "master")
    source = directory / master.artifact
    report: dict[str, Any] = {
        "source_revision": render.project_revision, "source_sha256": master.sha256, "scope": "pcm_gain_audition",
        "resources": {"max_candidates": max_candidates, "seconds": max_seconds, "model_calls": 0, "estimated_cost_usd": 0.},
        "trials": [], "recommendation": None,
    }

    def stop(reason: str) -> dict[str, Any]:
        return {**report, "termination": reason, "elapsed_seconds": round(time.monotonic() - started, 4)}

    def interrupted() -> str | None:
        if cancelled is not None and cancelled():
            return "cancelled"
        return "budget_exhausted" if time.monotonic() >= deadline else None

    if render.soloed_track_ids is None or render.soloed_group_ids is None:
        return stop("routing_unavailable")
    if render.soloed_track_ids or render.soloed_group_ids:
        return stop("solo_routing")
    if reason := interrupted():
        return stop(reason)
    ffmpeg = shutil.which("ffmpeg")
    if ffmpeg is None or source.is_symlink() or not source.is_file():
        return stop("rendering_unavailable")
    bounds = (0., render.timeline_seconds * tempo / 60.)

    def measure(path: Path) -> dict[str, Any]:
        return measure_wav(path, revision=expected_revision, range_beats=bounds, max_seconds=141, ffmpeg_path=ffmpeg)

    try:
        if artifact_hash(source) != master.sha256:
            return stop("source_changed")
        baseline = measure(source)
        first_frame = round(render.timeline_seconds * render.sample_rate)
        if (baseline["sample_rate"], baseline["channels"]) != (render.sample_rate, render.channels) or not (
            first_frame <= baseline["frames"] <= first_frame + 20 * render.sample_rate + 1
        ):
            return stop("incompatible_render")
        if baseline["sha256"] != master.sha256:
            return stop("source_changed")
        report["baseline_loudness"] = levels = baseline.get("loudness") or {}
        peak, loudness = levels.get("true_peak_dbtp"), levels.get("integrated_lufs")
        if not isinstance(peak, (int, float)) or not isinstance(loudness, (int, float)) or not all(
            math.isfinite(value) for value in (peak, loudness)
        ):
            return stop("evaluation_unavailable")
        if reason := interrupted():
            return stop(reason)
        if peak <= -1.:
            return stop("ceiling_already_satisfied")
        with tempfile.TemporaryDirectory(prefix="mixroom-peak-audition-") as scratch:
            for trim in _TRIMS[:max_candidates]:
                if reason := interrupted():
                    return stop(reason)
                output = Path(scratch) / "trial.wav"
                subprocess.run([ffmpeg, "-nostdin", "-v", "error", "-y", "-protocol_whitelist", "file,pipe",
                                "-f", "wav", "-i", str(source.resolve()), "-af", f"volume=-{trim}dB:precision=double",
                                "-c:a", "pcm_s16le", str(output)], check=True, capture_output=True,
                               timeout=max(.01, deadline - time.monotonic()))
                trial = measure(output)
                if reason := interrupted():
                    return stop(reason)
                if artifact_hash(source) != master.sha256:
                    return stop("source_changed")
                decision = compare_peak_safety(baseline, trial, expected_revisions=(expected_revision, expected_revision))
                evidence = {"trim_db": trim, "sha256": trial["sha256"], "loudness": trial.get("loudness"), "comparison": decision}
                report["trials"].append(evidence)
                if decision["choose"] == "trial":
                    report["recommendation"] = evidence
                    return stop("verified_pcm_headroom_improvement")
    except subprocess.TimeoutExpired:
        return stop("budget_exhausted")
    except (OSError, ValueError, subprocess.CalledProcessError, wave.Error):
        return stop("evaluation_failed")
    return stop("no_measurable_improvement")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--expected-revision", required=True)
    parser.add_argument("--tempo", type=float, required=True)
    parser.add_argument("--max-candidates", type=int, default=2)
    parser.add_argument("--seconds", type=float, default=45.)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    report = audition_peak_trim(args.directory, expected_revision=args.expected_revision, tempo=args.tempo,
                                max_candidates=args.max_candidates, max_seconds=args.seconds)
    with args.output.open("x") as output:
        json.dump(report, output, indent=2, allow_nan=False)


if __name__ == "__main__":
    main()
