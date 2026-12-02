"""Recheck the documented Soft Focus failure using MIDI and independent exports."""
from __future__ import annotations

import json
import shutil
import subprocess
from pathlib import Path
from typing import Any

from ...composer.context import default_harmony
from ...composer.models import MidiNote
from ...composer.section_evaluation import section_review
from ...composer.technical_audio import artifact_hash
from ...composer.theory import beats_per_bar
from .song_benchmark import _measure


def soft_focus_findings(review: dict[str, Any], *, used_presets: dict[str, str],
                        intended_presets: dict[str, str]) -> list[dict[str, Any]]:
    """Check only the failure mechanisms observed in this specific brief."""
    findings = []
    for section in review["sections"]:
        for track, part in section["roles"].items():
            rhythm = part.get("duration_harmony") or {}
            fit = rhythm.get("chord_tone_duration_ratio")
            if part["role"] in {"bass", "melody"} and fit is not None and fit < .25 and rhythm["compared_note_beats"] >= 4:
                findings.append({"code": "incompatible_harmony", "section": section["section"], "track": track,
                                 "role": part["role"], "ratio": fit, "evidence_origin": "sounding_midi_duration"})
        for finding in section["findings"]:
            if finding["code"] in {"possible_redundant_doubling", "continuous_shared_pitches"}:
                findings.append({**finding, "section": section["section"]})
    for track, required in intended_presets.items():
        if actual := used_presets.get(track):
            if actual != required:
                findings.append({"code": "instrument_mapping", "track": track, "intended": required, "actual": actual})
    for track in {name for section in review["sections"] for name in section["roles"]}:
        phrases = [part["contour"] for section in review["sections"] if (roles := section.get("roles"))
                   and track in roles and roles[track]["role"] == "melody"
                   for part in roles[track]["phrases"] if len(part["contour"]) >= 2]
        if len(phrases) >= 3 and len({tuple(contour) for contour in phrases}) == 1:
            findings.append({"code": "limited_motif_contour_variation", "track": track,
                             "compared_phrases": len(phrases), "confidence": "symbolic_heuristic"})
    return findings


def saved_solo_state(project: dict[str, Any]) -> dict[str, list[int] | list[str]]:
    """Identify solo routing persisted in a disposable native project."""
    return {
        "row_ids": sorted(row["rowId"] for row in project.get("rowStates", []) if row.get("soloed") is True),
        "group_ids": sorted(group["id"] for group in project.get("trackGroups", []) if group.get("soloed") is True),
    }


def analyze(project_file: Path, plan_file: Path, *, export: Path | None = None,
            binding: Path | None = None, original: bool = True) -> dict[str, Any]:
    """Read a disposable project copy. Emit facts without copying source MIDI or project identity."""
    project = json.loads(project_file.read_text())
    approved = json.loads(plan_file.read_text())
    musical = approved["project"]
    bar = beats_per_bar(musical["meter"])
    row_names = {row["rowId"]: row["name"] for row in project["rows"]}
    palette = {row["name"]: row["instrumentId"] for row in project["rows"] if row.get("instrumentId")}
    clips = project["tracks"]
    sections = []
    for section in approved["sections"]:
        left = (section["start_bar"] - 1) * bar
        tracks = {}
        expected = {part["row_name"]: part["role"] for part in section["parts"]}
        for clip in clips:
            at = clip["offset"] * project["tempoBpm"] / 60
            name = row_names[clip["rowId"]]
            if left - .002 <= at < left + section["length_bars"] * bar and name in expected:
                notes = tracks.setdefault(name, (expected[name], []))[1]
                notes.extend(MidiNote(pitch=note["pitch"], start_beat=note["startBeat"] + at - left,
                                      length_beats=note["lengthBeats"], velocity=note["velocity"]) for note in clip["midiNotes"])
        sections.append({**section, "start_beat": left, "expected_tracks": list(expected), "tracks": tracks,
                         "harmony": section.get("harmony") or default_harmony(musical)})
    review = section_review(sections, musical, 4)
    original_keyboards = {"Soft Keys": "mixroom.fm_keys"} if original else {}
    result: dict[str, Any] = {"source": "reconstructed_original" if original else "frozen_structured_counterexample",
                              "project_sha256": artifact_hash(project_file), "plan_sha256": artifact_hash(plan_file),
                              "findings": soft_focus_findings(review, used_presets=palette, intended_presets=original_keyboards),
                              "symbolic": review, "acoustic": {"status": "unavailable"}}
    if export and binding:
        runner = shutil.which("ffmpeg")
        if runner is None:
            raise ValueError("FFmpeg is required to measure the full supported export.")
        native = json.loads(binding.read_text())
        if native["clips"] != len(clips) or not native.get("revision") or not (1 <= native["timeline_seconds"] <= 125):
            raise ValueError("The render does not match the bounded native fixture.")
        if not export.is_file() or export.stat().st_size > 80 * 1024 * 1024:
            raise ValueError("Use a bounded local Soft Focus export.")
        digest = artifact_hash(export)
        measured = _measure(runner, export)
        if abs(measured["duration_seconds"] - native["timeline_seconds"]) > .04 or artifact_hash(export) != digest:
            raise ValueError("The export duration or fingerprint differs from its verified render.")
        version = subprocess.check_output([runner, "-version"], text=True, timeout=4).splitlines()[0]
        solo = saved_solo_state(project)
        result["acoustic"] = {"status": "measured",
                              "scope": "native_saved_solo_routing" if any(solo.values()) else "independent_continuous_native_export",
                              "solo": solo, "sha256": digest, "project_revision": native["revision"],
                              "analyzer": version, "measurement": measured}
    if original:
        result["historical_preview"] = {"scope": "four_production_windows", "true_peak_dbtp": -.5, "loudest_window_lufs": -15.9,
                                        "relation_to_current_export": "different_render_path_and_state; no equivalence inferred"}
    return result


def compare_fixture(directory: Path) -> dict[str, Any]:
    plan = directory / "approved-soft-focus.json"
    native = json.loads((directory / "native-render-projects.json").read_text())
    if len(native) != 2 or sum(item["project"] == "baseline-soft-focus" for item in native) != 1:
        raise ValueError("Select the original Soft Focus reconstruction and one controlled comparison.")
    by_arm = {}
    for entry in native:
        original = entry["project"] == "baseline-soft-focus"
        # Fixture names come from the existing native test allowlist. Resolve
        # them locally before reading any project or audio.
        for name in (entry["project"], entry["id"]):
            if not name or not name.isascii() or not all(ch.islower() or ch.isdigit() or ch == "-" for ch in name):
                raise ValueError("Invalid Soft Focus fixture name.")
        wav = directory / f"{entry['id']}.wav"
        binding = directory / f"{entry['id']}.native.json"
        both = wav.is_file() and binding.is_file()
        by_arm["original" if original else "controlled"] = analyze(
            directory / entry["project"] / "project.json", plan,
            export=wav if both else None, binding=binding if both else None, original=original,
        )
    required = {"incompatible_harmony", "instrument_mapping"}
    baseline = by_arm["original"]["findings"]
    corrected = by_arm["controlled"]["findings"]
    return {
        **by_arm,
        "expected_failures_reproduced": required <= {item["code"] for item in baseline}
        and {"bass", "melody"} <= {item.get("role") for item in baseline}
        and bool({"continuous_shared_pitches", "possible_redundant_doubling"} & {item["code"] for item in baseline}),
        "controlled_harmony_and_register_checks_passed": not (
            required | {"continuous_shared_pitches", "possible_redundant_doubling"}
        ).intersection(item["code"] for item in corrected),
        "listener_preference": "pending",
    }
