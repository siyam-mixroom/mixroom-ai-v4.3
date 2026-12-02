"""Evaluate complete, local JUCE song renders and aligned stems."""
from __future__ import annotations

import argparse
import json
import math
import re
import tempfile
import wave
from itertools import combinations
from pathlib import Path
from typing import Annotated, Any, Literal

from pydantic import BaseModel, ConfigDict, Field, StringConstraints, model_validator

from ...composer.technical_audio import artifact_hash, measure_wav

Digest = Annotated[str, StringConstraints(pattern=r"^[0-9a-f]{64}$")]


class SongTake(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)

    artifact: str = Field(pattern=r"^(master|track-[0-9]+|group-[0-9]+)\.wav$")
    kind: Literal["master", "track", "group"]
    track_ids: list[int] = Field(min_length=1, max_length=8)
    group_id: str | None
    start_seconds: Literal[0]
    sha256: Digest

    @model_validator(mode="after")
    def validate_target(self) -> SongTake:
        if len(set(self.track_ids)) != len(self.track_ids) or min(self.track_ids) < 0:
            raise ValueError("A stem requires distinct row identifiers.")
        if self.kind != self.artifact.split(".")[0].split("-")[0]:
            raise ValueError("The artifact name and target disagree.")
        if self.kind == "track" and (len(self.track_ids) != 1 or self.artifact != f"track-{self.track_ids[0]}.wav"):
            raise ValueError("A track stem must identify exactly one row.")
        if (self.kind == "group") != bool(self.group_id):
            raise ValueError("Only grouped stems identify a group.")
        return self


class SongRender(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)

    version: Literal["juce-full-song-v1"]
    project_revision: Digest
    render_source_sha256: Digest
    routing_sha256: Digest
    soloed_track_ids: list[int] | None = None
    soloed_group_ids: list[str] | None = None
    sample_rate: Literal[48000]
    channels: Literal[2]
    bit_depth: Literal[16]
    timeline_seconds: float = Field(gt=0, le=120.001)
    takes: list[SongTake] = Field(min_length=2, max_length=13)

    @model_validator(mode="after")
    def validate_roster(self) -> SongRender:
        masters = [take for take in self.takes if take.kind == "master"]
        if len(masters) != 1 or len({take.artifact for take in self.takes}) != len(self.takes):
            raise ValueError("The capture needs one master and unique stem artifacts.")
        tracks = {take.track_ids[0] for take in self.takes if take.kind == "track"}
        if tracks != set(masters[0].track_ids) or any(set(take.track_ids) - tracks for take in self.takes):
            raise ValueError("The stem roster differs from the master roster.")
        groups = [take.group_id for take in self.takes if take.kind == "group"]
        if len(groups) > 4 or len(set(groups)) != len(groups):
            raise ValueError("Group stems must be distinct and bounded.")
        return self


class SongSection(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)

    name: str = Field(min_length=1, max_length=100)
    start_seconds: float = Field(ge=0)
    end_seconds: float = Field(gt=0)


class SongDiagnostic(BaseModel):
    id: str
    source: Literal["symbolic", "acoustic", "semantic", "arrangement"]
    project_revision: Digest
    track_ids: list[int] = Field(default_factory=list)
    clip_ids: list[str] = Field(default_factory=list)
    section: str | None = None
    range_seconds: tuple[float, float]
    severity: Literal["error", "warning", "info"]
    confidence: Literal["verified", "heuristic", "unavailable"]
    evidence: dict[str, str | int | float | list[float]]
    description: str
    correction: str
    verification: str


def _validate_sections(sections: list[SongSection], timeline_seconds: float) -> None:
    if len(sections) > 12 or len({section.name for section in sections}) != len(sections):
        raise ValueError("Use at most twelve distinct sections.")
    previous_end = 0.
    for section in sections:
        if not previous_end <= section.start_seconds < section.end_seconds <= timeline_seconds:
            raise ValueError("Sections must be ordered, nonoverlapping and inside the captured timeline.")
        if section.end_seconds - section.start_seconds < .4:
            raise ValueError("A rendered section must span at least 400 milliseconds.")
        previous_end = section.end_seconds


def _inspect_takes(directory: Path, render: SongRender) -> dict[str, int]:
    frames = {}
    earliest_end = round(render.timeline_seconds * render.sample_rate)
    for take in render.takes:
        source = directory / take.artifact
        if source.is_symlink() or not source.is_file():
            raise ValueError(f"Missing regular WAV artifact {take.artifact}.")
        with wave.open(str(source), "rb") as pcm:
            if (pcm.getframerate(), pcm.getnchannels(), pcm.getsampwidth() * 8) != (
                render.sample_rate, render.channels, render.bit_depth,
            ) or not earliest_end <= pcm.getnframes() <= earliest_end + 20 * render.sample_rate + 1:
                raise ValueError(f"Render format or timeline disagrees with {take.artifact}.")
            frames[take.artifact] = pcm.getnframes()
        if artifact_hash(source) != take.sha256:
            raise ValueError(f"Render fingerprint disagrees with {take.artifact}.")
    return frames


def _measurement(source: Path, render: SongRender, start: float, end: float, tempo: float, *,
                 track_profile: bool = False) -> dict[str, Any]:
    return measure_wav(source, revision=render.project_revision,
                       range_beats=(start * tempo / 60, end * tempo / 60), max_seconds=141,
                       include_rms_profile=track_profile)


def read_song_render(directory: Path, *, expected_revision: str) -> SongRender:
    manifest = directory / "manifest.json"
    if manifest.is_symlink() or not manifest.is_file() or manifest.stat().st_size > 32768:
        raise ValueError("A completed native render manifest is required.")
    render = SongRender.model_validate_json(manifest.read_bytes())
    if render.project_revision != expected_revision:
        raise ValueError("The capture belongs to a different project revision.")
    return render


def evaluate_song(directory: Path, *, expected_revision: str, tempo: float,
                  sections: list[SongSection]) -> dict[str, Any]:
    """Read a completed capture, check evidence and meter actual PCM."""
    render = read_song_render(directory, expected_revision=expected_revision)
    if not math.isfinite(tempo) or not 20 <= tempo <= 400:
        raise ValueError("Provide the verified project tempo between 20 and 400 BPM.")
    _validate_sections(sections, render.timeline_seconds)
    frames = _inspect_takes(directory, render)
    takes = {}
    for take in render.takes:
        result = _measurement(directory / take.artifact, render, 0, render.timeline_seconds, tempo,
                              track_profile=take.kind == "track")
        if result["sha256"] != take.sha256:
            raise ValueError(f"Render changed during evaluation of {take.artifact}.")
        takes[take.artifact] = result
    master = takes["master.wav"]
    section_results = {}
    with tempfile.TemporaryDirectory(prefix="mixroom-song-meter-") as scratch:
        section_wave = Path(scratch) / "section.wav"
        with wave.open(str(directory / "master.wav"), "rb") as source:
            for section in sections:
                start = round(section.start_seconds * render.sample_rate)
                end = round(section.end_seconds * render.sample_rate)
                source.setpos(start)
                with wave.open(str(section_wave), "wb") as output:
                    output.setparams(source.getparams())
                    output.writeframes(source.readframes(end - start))
                section_results[section.name] = _measurement(
                    section_wave, render, section.start_seconds, section.end_seconds, tempo,
                )
    if artifact_hash(directory / "master.wav") != master["sha256"]:
        raise ValueError("The master render changed while sections were measured.")
    diagnostics = acoustic_diagnostics(render, master, section_results, sections)
    solo_ids = render.soloed_track_ids or []
    solo_groups = render.soloed_group_ids or []
    if solo_ids or solo_groups:
        diagnostics.append(SongDiagnostic(
            id="saved_solo_routing", source="acoustic", project_revision=render.project_revision,
            track_ids=solo_ids, range_seconds=(0., render.timeline_seconds), severity="info", confidence="verified",
            evidence={"soloed_track_count": len(solo_ids), "soloed_groups": ", ".join(solo_groups)},
            description="Saved solo routing constrains which parts are audible in the master and stems.",
            correction="For full-arrangement listening, clear solos in a disposable project copy and render again.",
            verification="Check the new capture's solo state and audible stems before comparing arrangements.",
        ))
    overlap_ready = all(
        takes[take.artifact].get("rms_profile") and takes[take.artifact].get("spectral")
        for take in render.takes if take.kind == "track"
    )
    if overlap_ready:
        diagnostics.extend(low_end_overlap(render, takes))
    return {"capture": render.model_dump(mode="json"), "frames": frames, "takes": takes,
            "sections": section_results, "diagnostics": [item.model_dump(mode="json") for item in diagnostics],
            "coverage": {"loudness": "measured" if master.get("loudness") else "unavailable",
                         "spectral": "measured" if master.get("spectral") else "unavailable",
                         "semantic": "unavailable", "symbolic": "separate_section_evaluator",
                         "arrangement": "measured_section_audio_only" if sections else "unavailable",
                         "inter_track_masking": "heuristic_overlap_only" if overlap_ready else "unavailable"}}


def acoustic_diagnostics(render: SongRender, master: dict[str, Any],
                         section_results: dict[str, dict[str, Any]],
                         sections: list[SongSection]) -> list[SongDiagnostic]:
    results = []
    for section in [None, *sections]:
        if section is None:
            measured, start, end = master, 0., master["frames"] / render.sample_rate
        else:
            measured, start, end = section_results[section.name], section.start_seconds, section.end_seconds
        peak = (measured.get("loudness") or {}).get("true_peak_dbtp")
        dynamics = measured.get("dynamics") or {}
        context = {"source": "acoustic", "project_revision": render.project_revision,
                   "section": section.name if section else None, "range_seconds": (start, end),
                   "verification": "Rerender the same project scope and verify comparable loudness and peak."}
        if peak is not None and peak > -1.:
            results.append(SongDiagnostic.model_validate({**context, "id": "true_peak_headroom", "severity": "warning",
                "confidence": "verified", "evidence": {"true_peak_dbtp": peak, "ceiling_dbtp": -1., "audio_sha256": measured["sha256"]},
                "description": "The rendered signal exceeds the evaluation headroom ceiling.",
                "correction": "Inspect hot sections and test gain staging while preserving the balance."}))
        if dynamics.get("full_scale_samples", 0) > 0:
            results.append(SongDiagnostic.model_validate({**context, "id": "full_scale_samples", "severity": "warning",
                "confidence": "verified", "evidence": {"full_scale_samples": dynamics["full_scale_samples"], "audio_sha256": measured["sha256"]},
                "description": "The PCM contains samples at the export scale limit.",
                "correction": "Check the master gain and transient-heavy tracks for clipped peaks."}))
        if dynamics.get("active_window_count") == 0:
            results.append(SongDiagnostic.model_validate({**context, "id": "silent_range", "severity": "info",
                "confidence": "heuristic", "evidence": {"rms_threshold_dbfs": -60., "window_seconds": .1, "audio_sha256": measured["sha256"]},
                "description": "The measured range has no active RMS windows above −60 dBFS.",
                "correction": "Confirm whether silence is intended and inspect the source routing if unexpected."}))
    return results


def low_end_overlap(render: SongRender, takes: dict[str, dict[str, Any]]) -> list[SongDiagnostic]:
    """Locate coincident low-heavy tracks as listening targets."""
    findings = []
    pairs = combinations((take for take in render.takes if take.kind == "track"), 2)
    for left, right in pairs:
        first, second = takes[left.artifact], takes[right.artifact]
        fractions = [sum((bands.get("sub") or 0., bands.get("bass") or 0.))
                     for bands in (result["spectral"]["band_energy_ratio"] for result in (first, second))]
        if min(fractions) < .45:
            continue
        profile_left, profile_right = first["rms_profile"], second["rms_profile"]
        window = profile_left["window_seconds"]
        if window != profile_right["window_seconds"]:
            continue
        within_timeline = int(render.timeline_seconds / window)
        consecutive: list[int] = []
        for index, (a, b) in enumerate(zip(profile_left["rms_dbfs"], profile_right["rms_dbfs"], strict=False)):
            if index >= within_timeline:
                break
            if a is not None and b is not None and min(a, b) >= -42. and abs(a - b) <= 8.:
                consecutive.append(index)
            else:
                consecutive.clear()
            if len(consecutive) * window >= 1.:
                findings.append(SongDiagnostic(
                    id="low_band_overlap", source="acoustic", project_revision=render.project_revision,
                    track_ids=[*left.track_ids, *right.track_ids], range_seconds=(consecutive[0] * window, (index + 1) * window),
                    severity="info", confidence="heuristic",
                    evidence={"whole_stem_sub_and_bass_ratio": [round(fraction, 4) for fraction in fractions],
                              "relative_window_rms_within_db": 8.,
                              "left_audio_sha256": left.sha256, "right_audio_sha256": right.sha256},
                    description="Two low-heavy track stems have sustained simultaneous activity at comparable levels.",
                    correction="Audition the cited range in the full mix and inspect register, timing or low-end balance.",
                    verification="Compare level-matched master renders and listen for improved clarity without losing the bass role.",
                ))
                break
    return findings


def compare_song_evidence(baseline: dict[str, Any], candidate: dict[str, Any]) -> dict[str, Any]:
    """Compare descriptive measurements under the same capture recipe."""
    original = SongRender.model_validate(baseline["capture"])
    trial = SongRender.model_validate(candidate["capture"])
    fields = ("version", "timeline_seconds", "sample_rate", "channels", "bit_depth")
    if any(getattr(original, field) != getattr(trial, field) for field in fields):
        raise ValueError("The master captures have different render settings or timelines.")
    changes: dict[str, Any] = {}
    for scope in ("takes", "sections"):
        before, after = baseline[scope], candidate[scope]
        if scope == "sections" and before.keys() != after.keys():
            raise ValueError("The section coverage differs between captures.")
        deltas = {}
        for name in sorted(before.keys() & after.keys()):
            left, right = before[name], after[name]
            if scope == "takes" and name != "master.wav":
                source = next(item for item in original.takes if item.artifact == name)
                target = next(item for item in trial.takes if item.artifact == name)
                if (source.kind, source.track_ids, source.group_id) != (target.kind, target.track_ids, target.group_id):
                    continue
            if left["range_beats"] != right["range_beats"] or left["frames"] != right["frames"]:
                continue
            pair = (left.get("loudness") or {}, right.get("loudness") or {})
            metrics = {}
            if pair[0].get("evaluator") and pair[0]["evaluator"] == pair[1].get("evaluator"):
                for metric in ("integrated_lufs", "true_peak_dbtp", "loudness_range_lu"):
                    old, new = pair[0].get(metric), pair[1].get(metric)
                    if isinstance(old, (int, float)) and isinstance(new, (int, float)) and math.isfinite(old) and math.isfinite(new):
                        metrics[metric] = round(new - old, 4)
            deltas[name] = {"range_beats": left["range_beats"], "frames": left["frames"],
                            "source_sha256": [left["sha256"], right["sha256"]], "loudness_delta": metrics}
        changes[scope] = {"compared": deltas, "unavailable": sorted((before.keys() | after.keys()) - deltas.keys())}
    return {"baseline_revision": original.project_revision, "candidate_revision": trial.project_revision,
            "same_routing_fingerprint": original.routing_sha256 == trial.routing_sha256,
            **changes, "selection": "requires_separate_musical_and_transaction_validation"}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--expected-revision", required=True)
    parser.add_argument("--tempo", type=float, required=True)
    parser.add_argument("--sections", type=Path)
    parser.add_argument("--baseline", type=Path)
    parser.add_argument("--baseline-revision")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if not re.fullmatch(r"[0-9a-f]{64}", args.expected_revision):
        parser.error("Provide the expected editor revision fingerprint.")
    if bool(args.baseline) != bool(args.baseline_revision):
        parser.error("Provide both the baseline directory and its expected revision.")
    sections = [SongSection.model_validate(value) for value in json.loads(args.sections.read_text())] if args.sections else []
    report = evaluate_song(args.directory, expected_revision=args.expected_revision, tempo=args.tempo, sections=sections)
    if args.baseline:
        baseline = evaluate_song(args.baseline, expected_revision=args.baseline_revision, tempo=args.tempo, sections=sections)
        report["comparison"] = compare_song_evidence(baseline, report)
    with args.output.open("x") as output:
        json.dump(report, output, indent=2, allow_nan=False)


if __name__ == "__main__":
    main()
