"""Stage controlled writer and palette comparisons, then publish the verified native renders."""
from __future__ import annotations

import argparse
import copy
import html
import json
import random
import shutil
import subprocess
from pathlib import Path

from .produce_listening import _level_match, _native_audio, _project_for_take, write_json


def piano(report):
    if not report["valid"] or report["beats"] != 32 or len(report["parts"]) != 1:
        raise ValueError("A verified eight-bar Compose take is required.")
    part = report["parts"][0]
    instrument = part["preset"]
    return {"project": {"tempo_bpm": report["tempo_bpm"], "key": report["key"], "meter": {"numerator": 4, "denominator": 4},
        "rows": [{"row_id": 1, "name": "Theme", "instrument_id": instrument}],
        "clips": [{"row_id": 1, "clip_id": "phrase", "kind": "midi", "start_beat": 0, "length_beats": report["beats"],
                   "instrument_id": instrument, "midi_notes": part["notes"]}]},
        "result": {"arrangement_verification": {"complete": True, "duration_seconds": report["beats"] * 60 / report["tempo_bpm"],
                                                "project_revision": report["generated"][0]["evidence"][0]["project_revision"]}}}


def stage(args):
    root = args.output
    root.mkdir(parents=True, exist_ok=False)
    names = {item["instrument_id"]: item["name"] for item in json.loads(args.manifest.read_text())["instruments"]}
    trials = []
    for case in ("piano", "reference", "vlog"):
        for version in ("previous", "candidate", "gm"):
            new = version != "previous"
            if case == "piano":
                take = piano(json.loads((args.piano_new if new else args.piano_old).read_text()))
            else:
                take = json.loads(((args.new if new else args.old) / f"c-{case}-1.json").read_text())
                if not take["result"]["arrangement_verification"]["complete"] or not take["reference_preserved"]:
                    raise ValueError(f"Incomplete source or arrangement for {case}")
            take = copy.deepcopy(take)
            take["id"] = f"{case}-{version}"
            if version == "gm":
                palette = {"Keys": (4, "GM Electric Piano"), "Theme": (0 if case == "piano" else 11, "GM Acoustic Grand Piano" if case == "piano" else "GM Vibraphone"),
                           "Bass": (32, "GM Acoustic Bass"), "Drums": ("kit", "GM Standard Drum Kit")}
                for row in take["project"]["rows"]:
                    if row["name"] not in palette:
                        continue  # An existing reference keeps its original instrument.
                    program, name = palette[row["name"]]
                    instrument = f"mixroom.gm.{args.bank_digest}.{program}"
                    row["instrument_id"] = instrument
                    names[instrument] = name
                    for clip in take["project"]["clips"]:
                        if clip["row_id"] == row["row_id"]:
                            clip["instrument_id"] = instrument
            project, trial = _project_for_take(take, names)
            folder = root / trial["project"]
            folder.mkdir()
            write_json(folder / "project.json", project)
            trials.append(trial)
    write_json(root / "native-render-projects.json", trials)


def verify_controls(native: Path) -> None:
    trials = {entry["id"]: entry for entry in json.loads((native / "native-render-projects.json").read_text())}
    for case in ("piano", "reference", "vlog"):
        variants = [trials[f"{case}-{version}"] for version in ("previous", "candidate", "gm")]
        projects = [json.loads((native / item["project"] / "project.json").read_text()) for item in variants]
        for field in ("tempoBpm", "projectKey", "timeSignature", "master", "rowStates", "rowEffects"):
            if not projects[0][field] == projects[1][field] == projects[2][field]:
                raise ValueError(f"{case}: the {field} settings differ")
        palettes = [[(r["rowId"], r["instrumentId"]) for r in p["rows"]] for p in projects]
        if palettes[0] != palettes[1] or palettes[1] == palettes[2]:
            raise ValueError(f"{case}: the writing and instrument comparisons need controlled palettes")
        if len({v["seconds"] for v in variants}) != 1 or variants[1]["clip_evidence"] != variants[2]["clip_evidence"]:
            raise ValueError(f"{case}: the duration or palette comparison note events differ")


def publish(args):
    verify_controls(args.native)
    waves = _native_audio([args.native])
    args.output.mkdir(parents=True, exist_ok=False)
    truth = {}
    groups = []
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        raise ValueError("FFmpeg is required.")
    for case in ("piano", "reference", "vlog"):
        for label, pair in (("Writing", ["previous", "candidate"]), ("Instruments", ["candidate", "gm"])):
            random.SystemRandom().shuffle(pair)
            paths = [waves[f"{case}-{version}"]["Full song"] for version in pair]
            key = f"{case}-{label.lower()}"
            media, measurements = _level_match(ffmpeg, paths, args.output, key)
            truth[key] = {"order": pair, "levels": measurements}
            players = []
            for i, entry in enumerate(media, 1):
                voice = ""
                if case == "vlog" and args.voice:
                    output = args.output / f"{key}-{i}-narration.flac"
                    subprocess.run([ffmpeg, "-v", "error", "-nostdin", "-i", str(args.output / entry["matched"]),
                                    "-i", str(args.voice), "-filter_complex",
                                    "[0:a]volume=-8dB[m];[1:a]loudnorm=I=-18:TP=-2:LRA=7[v];[m][v]amix=duration=first:normalize=0",
                                    "-ar", "48000", str(output)], check=True)
                    voice = f'<label>With narration <audio controls preload="none" src="{output.name}"></audio></label>'
                players.append(f'<div><b>Take {i}</b><audio controls preload="none" src="{entry["matched"]}"></audio>'
                               f'{voice}<a href="{entry["raw"]}">Original-level WAV</a></div>')
            groups.append(f'<section><h2>{html.escape(case.title())} · {label}</h2>{"".join(players)}</section>')
    write_json(args.output / "answer-key.json", truth)
    page = ('<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'
            '<title>Mixroom listening comparison</title><style>body{font:18px system-ui;max-width:850px;margin:auto;padding:2rem;'
            'color:#172122;background:#f6f5ef}section{border-top:1px solid #999;padding:1rem 0}audio{vertical-align:middle;'
            'margin:.6rem}label,a{display:inline-block;font-size:.85em}div{padding:.3rem}a{color:#215c57}</style>'
            '<h1>Mixroom listening comparison</h1><p>Writing holds the sounds fixed. Instruments holds the notes fixed. '
            'Listen for a related answer, space around the melody, and an ending that lands.</p>'
            + "".join(groups) + '<p><a href="answer-key.json">Reveal versions and measured levels</a></p>')
    (args.output / "index.html").write_text(page)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    setup = sub.add_parser("stage")
    for flag in ("old", "new", "piano-old", "piano-new", "manifest", "output"):
        setup.add_argument(f"--{flag}", type=Path, required=True)
    setup.add_argument("--bank-digest", required=True)
    page = sub.add_parser("publish")
    for flag in ("native", "output", "voice"):
        page.add_argument(f"--{flag}", type=Path, required=flag != "voice")
    args = parser.parse_args()
    (stage if args.command == "stage" else publish)(args)


if __name__ == "__main__":
    main()
