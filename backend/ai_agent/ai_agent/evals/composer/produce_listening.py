"""Prepare scored Produce takes for native rendering and blind local playback."""
from __future__ import annotations

import argparse
import html
import json
import math
import os
import random
import re
import shutil
import subprocess
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Any

from ...composer.technical_audio import artifact_hash


def write_json(path: Path, data: Any) -> None:
    path.write_text(json.dumps(data, indent=2, allow_nan=False) + "\n")


def generation_takes(evidence: Path) -> list[dict[str, Any]]:
    return [json.loads(path.read_text()) for path in sorted(evidence.glob("arm-?/[abc]-*-*.json"))]


def _project_for_take(take: dict[str, Any], instruments: dict[str, str]) -> tuple[dict[str, Any], dict[str, Any]]:
    source = take["project"]
    identity = take["id"]
    tempo = source["tempo_bpm"]
    rows = []
    positions = {}
    used = {clip["row_id"] for clip in source["clips"]}
    for row in source["rows"]:
        if row["row_id"] not in used:
            continue
        row_id = len(rows) + 1
        positions[row["row_id"]] = row_id
        instrument = row["instrument_id"]
        rows.append({"rowId": row_id, "name": row["name"], "kind": "instrument", "iconId": 1,
                     "instrumentId": instrument, "instrumentName": instruments[instrument]})
    tracks = []
    expected = []
    for clip in source["clips"]:
        if clip["kind"] != "midi" or not clip["midi_notes"]:
            raise ValueError(f"{identity} has a clip without recorded MIDI events.")
        index = len(tracks)
        row_id = positions[clip["row_id"]]
        row = rows[row_id - 1]
        instrument = row["instrumentId"]
        if clip["instrument_id"] != instrument:
            raise ValueError(f"{identity} has an instrument mismatch on row {row['name']}.")
        logical_id = f"{identity}-clip-{index}"
        offset = clip["start_beat"] * 60 / tempo
        duration = round(clip["length_beats"] * 60 / tempo * 1000)
        notes = sorted(clip["midi_notes"], key=lambda note: (note["start_beat"], note["pitch"], note["length_beats"], note["velocity"]))
        tracks.append({
            "fileName": f"{logical_id}.wav", "label": row["name"], "clipType": "midi",
            "trimStartMs": 0, "trimEndMs": duration, "offset": offset, "gain": 2.,
            "sourceTempoBpm": tempo, "stretchToProjectTempo": False,
            "rowIndex": row_id - 1, "rowId": row_id, "clipId": logical_id,
            "instrumentId": instrument, "instrumentName": row["instrumentName"],
            "midiNotes": [{"id": f"{logical_id}-{n}", "pitch": note["pitch"], "startBeat": note["start_beat"],
                           "lengthBeats": note["length_beats"], "velocity": note["velocity"]} for n, note in enumerate(notes)],
        })
        expected.append({"row_id": row_id, "start_ms": offset * 1000, "notes": notes})
    # Mixroom serializes clip and master unity as 2.0 on the 0–3 fader scale.
    # All three versions use the same -12 dB row trim and a dry signal path.
    project = {
        "version": 4, "name": "Produce listening fixture", "nameConfirmed": True, "projectId": identity,
        "createdAt": 0, "lastOpenedAt": 0, "tempoBpm": tempo, "projectKey": source.get("key"),
        "timeSignature": source["meter"], "rows": rows, "tracks": tracks, "trackGroups": [],
        "rowStates": [{"row": row["rowId"] - 1, "rowId": row["rowId"], "gain": 1.6, "pan": 0.,
                       "muted": False, "soloed": False} for row in rows],
        "rowEffects": [{"row": row["rowId"] - 1, "rowId": row["rowId"], "effects": []} for row in rows],
        "master": {"gain": 2., "pan": 0., "effects": {"effects": []}},
        "ui": {"sampleRate": 48000, "bufferSize": 512, "loopEnabled": False},
    }
    report = take["result"]["arrangement_verification"]
    trial = {"id": identity, "project": f"{identity}-project", "clips": len(tracks),
             "instruments": sorted({row["instrumentId"] for row in rows}), "seconds": report["duration_seconds"],
             "arrangement_revision": report["project_revision"], "clip_evidence": expected,
             "rows": {str(row["rowId"]): row["name"] for row in rows}}
    return project, trial


def stage(evidence: Path, manifest: Path, directory: Path, arms: set[str], cases: set[str]) -> None:
    names = {item["instrument_id"]: item["name"] for item in json.loads(manifest.read_text())["instruments"]}
    directory.mkdir(parents=True, exist_ok=False)
    trials = []
    cases_first = {"vlog": 0, "lofi": 1, "reference": 2, "cinematic": 3, "piano": 4, "ambient": 5, "electronic": 6, "jingle": 7}
    takes = sorted(generation_takes(evidence), key=lambda take: (cases_first[take["case"]], take["take"], take["arm"]))
    for take in takes:
        if (arms and take["arm"] not in arms) or (cases and take["case"] not in cases):
            continue
        if not (take["result"].get("arrangement_verification") or {}).get("complete") or not take["reference_preserved"]:
            continue
        project, trial = _project_for_take(take, names)
        folder = directory / trial["project"]
        folder.mkdir()
        write_json(folder / "project.json", project)
        trials.append(trial)
    if not trials:
        raise ValueError("No completed arrangements matched the render request.")
    write_json(directory / "native-render-projects.json", trials)


def _meter(ffmpeg: str, artifact: Path) -> dict[str, float]:
    result = subprocess.run(
        [ffmpeg, "-nostdin", "-hide_banner", "-i", str(artifact), "-vn", "-af",
         "ebur128=peak=true:framelog=verbose", "-f", "null", "-"],
        capture_output=True, text=True, check=True, timeout=45,
    )
    summary = result.stderr.rsplit("Summary:", 1)[-1]
    fields = {}
    for key, pattern in {"lufs": r"\bI:\s*(-?[\d.]+) LUFS", "true_peak_dbtp": r"True peak:\s*Peak:\s*(-?[\d.]+) dBFS"}.items():
        match = re.search(pattern, summary)
        if match is None:
            raise ValueError(f"Missing {key} for {artifact.name}.")
        fields[key] = float(match[1])
    return fields


def _native_audio(render_dirs: list[Path]) -> dict[str, dict[str, Path]]:
    result = {}
    for root in render_dirs:
        for trial in json.loads((root / "native-render-projects.json").read_text()):
            folder = root / f"{trial['id']}-evidence"
            binding = folder / "manifest.json"
            if not binding.exists():
                continue
            evidence = json.loads(binding.read_text())
            if (evidence["version"] != "juce-full-song-v1" or evidence["sample_rate"] != 48000
                    or evidence["channels"] != 2 or evidence["bit_depth"] != 16
                    or abs(evidence["timeline_seconds"] - trial["seconds"]) > .004):
                raise ValueError(f"Incorrect native render settings for {trial['id']}.")
            media = {}
            for take in evidence["takes"]:
                path = folder / take["artifact"]
                if artifact_hash(path) != take["sha256"]:
                    raise ValueError(f"Render hash mismatch for {trial['id']} {path.name}.")
                if take["kind"] == "master":
                    media["Full song"] = path
                elif take["kind"] == "track":
                    media[trial["rows"][str(take["track_ids"][0])]] = path
            result[trial["id"]] = media
    return result


def render(directory: Path, executable: Path, parallel: int) -> None:
    """Run each take in its own native editor process and retain every exit status."""
    trials = json.loads((directory / "native-render-projects.json").read_text())
    logs = directory / "native-logs"
    logs.mkdir(exist_ok=True)

    def one(trial: dict[str, Any]) -> dict[str, Any]:
        identity = trial["id"]
        manifest = directory / f"{identity}-evidence" / "manifest.json"
        if manifest.exists():
            return {"take": identity, "status": "existing_native_capture"}
        env = {**os.environ, "COMPOSER_SONG_ARTIFACTS": str(directory.resolve()), "COMPOSER_SONG_TAKE": identity}
        with (logs / f"{identity}.log").open("w") as log:
            try:
                result = subprocess.run([str(executable.resolve())], env=env, stdout=log, stderr=subprocess.STDOUT,
                                        timeout=230, check=False)
            except subprocess.TimeoutExpired:
                return {"take": identity, "status": "native_process_timeout", "capture": manifest.exists()}
        status = "passed" if result.returncode == 0 and manifest.exists() else "failed"
        return {"take": identity, "status": status, "exit_code": result.returncode, "capture": manifest.exists()}

    with ThreadPoolExecutor(max_workers=parallel) as executor:
        results = []
        for result in executor.map(one, trials):
            results.append(result)
            print(result["take"], result["status"], flush=True)
    write_json(directory / "render-report.json", results)
    if any(item["status"] not in {"passed", "existing_native_capture"} for item in results):
        raise SystemExit("Some native renders need review. See render-report.json and native-logs.")


def _level_match(
    ffmpeg: str, paths: list[Path], directory: Path, label: str,
) -> tuple[list[dict[str, str]], dict[str, Any]]:
    metrics = [_meter(ffmpeg, path) for path in paths]
    if any(level["lufs"] <= -70 or level["true_peak_dbtp"] >= 0 for level in metrics):
        raise ValueError("Silent or clipped original audio requires separate review.")
    target = min(-23., *(level["lufs"] - level["true_peak_dbtp"] - 2.5 for level in metrics))
    media = []
    comparisons = []
    for index, (path, level) in enumerate(zip(paths, metrics, strict=True)):
        gain = target - level["lufs"]
        blind = f"{label}-{index + 1}"
        output = directory / f"{blind}.flac"
        for _ in range(3):
            subprocess.run([ffmpeg, "-nostdin", "-hide_banner", "-loglevel", "error", "-y", "-i", str(path),
                            "-af", f"volume={gain:.4f}dB:precision=double", "-c:a", "flac", str(output)],
                           check=True, timeout=45)
            actual = _meter(ffmpeg, output)
            if math.isclose(actual["lufs"], target, abs_tol=.3) and actual["true_peak_dbtp"] <= -1.:
                break
            # Changing level can move quiet passages across the absolute LUFS gate.
            gain += min(target - actual["lufs"], -1.1 - actual["true_peak_dbtp"])
        else:
            raise ValueError(f"Audition audio for {blind} did not meet its loudness or peak target.")
        raw = _raw_copy(path, directory, blind)
        media.append({"matched": output.name, "raw": raw.name})
        comparisons.append({"raw": level, "matched": actual, "gain_db": round(gain, 4)})
    return media, {"target_lufs": target, "versions": comparisons}


def _raw_copy(path: Path, directory: Path, label: str) -> Path:
    output = directory / f"{label}-raw.wav"
    if not output.exists():
        try:
            os.link(path, output)
        except OSError:
            shutil.copyfile(path, output)
    return output


def _players(title: str, versions: list[dict[str, str]]) -> str:
    tracks = "".join(
        f'<div><strong>{chr(65 + index)}</strong><audio controls preload="none" src="audio/{item["matched"]}"></audio>'
        f'<a href="audio/{item["raw"]}" download>Original-level WAV</a></div>'
        for index, item in enumerate(versions)
    )
    return f"<section><h3>{html.escape(title)}</h3>{tracks}</section>"


_STYLE = """
:root { color-scheme: dark; font: 16px/1.5 system-ui; background: #181b21; color: #ecedf1; }
body { margin: 2rem auto; padding: 0 1.25rem; max-width: 66rem; }
header, article, details { margin-block: 1rem; }
article { background: #222630; padding: 1.1rem 1.3rem; border: 1px solid #353b4a; border-radius: .65rem; }
h1 { margin: 0; font-size: 2rem; } h2, h3 { margin: .2rem 0 .55rem; }
h3 { font-size: 1rem; } p { margin: .45rem 0; color: #ccd0db; }
section div { display: flex; flex-wrap: wrap; align-items: center; gap: .65rem; margin-bottom: .5rem; }
audio { width: min(25rem, 85%); height: 2.25rem; } a { color: #a6d5ff; } summary { cursor: pointer; }
"""


def publish(evidence: Path, render_dirs: list[Path], output: Path, pilot: tuple[Path, Path] | None = None) -> None:
    ffmpeg = shutil.which("ffmpeg")
    if ffmpeg is None:
        raise ValueError("FFmpeg is required to measure and level match native audio.")
    media = _native_audio(render_dirs)
    cohort: dict[tuple[str, int], list[dict[str, Any]]] = defaultdict(list)
    for take in generation_takes(evidence):
        cohort[(take["case"], take["take"])].append(take)
    if pilot is not None:
        stems = {"Full song": "master.wav", "Drums": "row-4.wav", "Bass": "row-5.wav", "Keys": "row-6.wav", "Melody": "row-7.wav"}
        for arm, folder in zip(("a", "b"), pilot, strict=True):
            identity = f"warm-window-{arm}"
            media[identity] = {name: folder / item for name, item in stems.items()}
            cohort[("warm-window", 1)].append({"id": identity, "arm": arm,
                                               "purpose": "The same 180-second arrangement, instruments, and mixer settings."})
    audio = output / "audio"
    audio.mkdir(parents=True, exist_ok=False)

    def group(item: tuple[tuple[str, int], list[dict[str, Any]]]) -> tuple[str, dict[str, str], dict[str, Any]]:
        (case, take_number), takes = item
        available = [take for take in takes if take["id"] in media]
        random.SystemRandom().shuffle(available)
        title = f"{case.replace('-', ' ').title()} · Take {take_number}"
        purpose = html.escape(takes[0]["purpose"])
        label = f"{case}-{take_number}"
        section = [f"<article><h2>{title}</h2><p>{purpose}</p>"]
        meters = {}
        if len(available) < (2 if case == "warm-window" else 3):
            section.append(f"<p>{len(available)} versions have native audio.</p>")
        player_count = len(available)
        if player_count >= 2:
            names = set.intersection(*(set(media[take["id"]]) for take in available))
            for index, name in enumerate(sorted(names, key=lambda value: (value != "Full song", value))):
                paths = [media[take["id"]][name] for take in available]
                track = f"{label}-{index}"
                try:
                    files, report = _level_match(ffmpeg, paths, audio, track)
                except (ValueError, subprocess.SubprocessError) as exc:
                    meters[name] = {"status": "unavailable", "reason": str(exc)}
                    links = " · ".join(
                        f'<a download href="audio/{_raw_copy(path, audio, f"{track}-{n + 1}").name}">{chr(65 + n)}</a>'
                        for n, path in enumerate(paths)
                    )
                    section.append(f"<p>{html.escape(name)} could not be level matched. Original WAVs {links}</p>")
                    continue
                players = _players(name, files)
                section.append(players if name == "Full song" else f"<details><summary>{html.escape(name)}</summary>{players}</details>")
                meters[name] = report
        section.append("</article>")
        key = {chr(65 + index): take["id"] for index, take in enumerate(available)}
        return "".join(section), key, meters

    prioritized = sorted(cohort.items(), key=lambda item: (item[0][0] not in {"warm-window", "vlog"}, item[0]))
    with ThreadPoolExecutor(max_workers=3) as executor:
        groups = list(executor.map(group, prioritized))
    write_json(output / "answer-key.json", {f"{case}-{take}": key for ((case, take), _), (_, key, _) in zip(prioritized, groups, strict=True)})
    write_json(output / "audio-measurements.json", {f"{case}-{take}": meters for ((case, take), _), (_, _, meters) in zip(prioritized, groups, strict=True)})
    failures = [take for takes in cohort.values() for take in takes if "result" in take and (
        take["id"] not in media or not take["reference_preserved"] or not (take["result"].get("arrangement_verification") or {}).get("complete"))]
    write_json(output / "generation-and-render-gaps.json", [
        {"id": take["id"], "result": take["result"].get("status"), "message": take["message"],
         "missing_parts": (take["result"].get("arrangement_verification") or {}).get("missing_parts"),
         "native_audio": take["id"] in media} for take in failures
    ])
    header = (
        "<h1>Mixroom Produce listening test</h1><p>Compare complete mixes and individual instruments. "
        "Versions are shuffled within each take and matched in loudness. Original-level files show how the parts sit together.</p>"
        '<p><a href="answer-key.json">Reveal version names</a> · '
        '<a href="audio-measurements.json">Audio measurements</a> · '
        '<a href="generation-and-render-gaps.json">Generation and render gaps</a></p>'
    )
    blocks = "".join(markup for markup, _, _ in groups)
    (output / "index.html").write_text(
        '<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'
        f"<title>Mixroom Produce listening</title><style>{_STYLE}</style><header>{header}</header><main>{blocks}</main></html>",
        encoding="utf-8",
    )


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    prepare = commands.add_parser("stage")
    prepare.add_argument("evidence", type=Path)
    prepare.add_argument("manifest", type=Path)
    prepare.add_argument("directory", type=Path)
    prepare.add_argument("--arm", choices=("a", "b", "c"), action="append", default=[])
    prepare.add_argument("--case", action="append", default=[])
    native = commands.add_parser("render")
    native.add_argument("directory", type=Path)
    native.add_argument("executable", type=Path)
    native.add_argument("--parallel", type=int, choices=range(1, 5), default=3)
    finish = commands.add_parser("publish")
    finish.add_argument("evidence", type=Path)
    finish.add_argument("output", type=Path)
    finish.add_argument("--native", type=Path, action="append", default=[])
    finish.add_argument("--pilot", type=Path, nargs=2)
    args = parser.parse_args()
    if args.command == "stage":
        stage(args.evidence, args.manifest, args.directory, set(args.arm), set(args.case))
    elif args.command == "render":
        render(args.directory, args.executable, args.parallel)
    else:
        publish(args.evidence, args.native, args.output, tuple(args.pilot) if args.pilot else None)


if __name__ == "__main__":
    main()
