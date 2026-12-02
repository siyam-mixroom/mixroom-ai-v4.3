"""Collect independent weighted ratings for existing blinded song exports."""
from __future__ import annotations

import argparse
import hashlib
import html
import json
import random
import re
import shutil
from collections import Counter, defaultdict
from pathlib import Path
from tempfile import TemporaryDirectory
from typing import Any

from ...composer.technical_audio import artifact_hash
from .listening import SCALE
from .soft_focus import saved_solo_state
from .song_audio import SongRender
from .song_benchmark import finish

WEIGHTS = {"musicality": 25, "intent_alignment": 20, "arrangement": 15, "harmony": 15,
           "groove": 10, "instrument_selection": 10, "mixing": 5}
PREFERENCES = ("A", "B", "tie")
LABELS = {"musicality": "Musicality and listener preference", "intent_alignment": "User intent alignment",
          "arrangement": "Arrangement and structure", "harmony": "Harmony", "groove": "Groove and rhythm",
          "instrument_selection": "Instrument selection", "mixing": "Mixing quality"}


def _write(path: Path, data: Any) -> None:
    path.write_text(json.dumps(data, indent=2, allow_nan=False) + "\n")


def prepare(source: Path, directory: Path, *, seed: int) -> Path:
    """Reuse independently measured copies. Distribute only the audience directory."""
    takes = json.loads((source / "answer-key.json").read_text())
    if not 1 <= len(takes) <= 50:
        raise ValueError("Supply between one and 50 listening pairs.")
    measurements = json.loads((source / "render-measurements.json").read_text())
    projects = json.loads((source / "native-render-projects.json").read_text())
    by_take = {entry["id"]: entry["project"] for entry in projects}
    for take in takes:
        for letter in "ab":
            take_id = f"{take['id']}-{letter}"
            folder = by_take.get(take_id, "")
            if re.fullmatch(r"[a-z0-9-]+", folder) is None:
                raise ValueError("Use a native project fixture for every listening take.")
            project = json.loads((source / folder / "project.json").read_text())
            if any(saved_solo_state(project).values()):
                raise ValueError(f"{take_id} has saved solo routing. Render a disposable full-mix copy.")
    return _publish(source, directory, takes, measurements, seed=seed)


def _publish(source: Path, directory: Path, takes: list[dict[str, Any]], measurements: dict[str, Any], *, seed: int) -> Path:
    directory.mkdir(parents=True, exist_ok=True)
    audience = directory / "audience"
    audience.mkdir(exist_ok=True)
    rng = random.Random(seed)
    key, pairs = {}, []
    for index, take in enumerate(takes, 1):
        source_id = take["id"]
        if re.fullmatch(r"pair-[0-9]{2}", source_id) is None:
            raise ValueError("Supply bounded listening pairs from the song benchmark.")
        pair = f"music-{index:02d}"
        letters = ["a", "b"]
        rng.shuffle(letters)
        levels = [measurements[f"{source_id}-{letter}"]["matched"]["lufs"] for letter in letters]
        if abs(levels[0] - levels[1]) > .25:
            raise ValueError(f"{source_id} is not loudness matched.")
        audio = {}
        key[pair] = {}
        for side, letter in zip("AB", letters, strict=True):
            before = source / f"{source_id}-{letter}-full.wav"
            after = audience / f"{pair}-{side}.wav"
            shutil.copyfile(before, after)
            audio[side] = {"file": after.name, "sha256": artifact_hash(after)}
            key[pair][side] = take[letter]
        pairs.append({"id": pair, "brief": take["brief"], "audio": audio})
    identity = hashlib.sha256(json.dumps(pairs, sort_keys=True).encode()).hexdigest()
    manifest = {"corpus": identity, "weights": WEIGHTS, "pairs": pairs, "listeners_required_per_pair": 3}
    _write(audience / "manifest.json", manifest)
    _write(directory / "private-answer-key.json", {"corpus": identity, "answer_key": key, "offline_cost_usd_per_arm": 0, "seed": seed})
    (audience / "listening.html").write_text(_page(manifest))
    return audience / "listening.html"


def prepare_hosted(baseline: Path, candidate: Path, directory: Path, *, seed: int, ffmpeg: str) -> Path:
    """Make one blind pair from comparable, completed native production reports."""
    reports = [json.loads(path.read_text()) for path in (baseline, candidate)]
    if [report.get("comparison_arm") for report in reports] != ["v3", "v4_whole_song"]:
        raise ValueError("Supply the V3 and V4 whole-song reports in that order.")
    for key in ("request", "registry_sha256", "fixture_config_sha256", "source_sha"):
        if not reports[0].get(key) or reports[0][key] != reports[1].get(key):
            raise ValueError(f"Keep {key} fixed across both hosted arms.")
    if any(report.get("technical_completion") != "passed" or report.get("task_outcome") != "success" for report in reports):
        raise ValueError("Both native production arms must complete successfully.")

    with TemporaryDirectory(prefix="mixroom-hosted-listening-") as temp:
        source = Path(temp)
        durations = []
        for letter, path in zip("ab", (baseline, candidate), strict=True):
            capture = path.with_name(path.stem + "-artifacts") / "listening-evidence"
            render = SongRender.model_validate_json((capture / "manifest.json").read_text())
            if render.soloed_track_ids or render.soloed_group_ids:
                raise ValueError("Both native captures must render the full mix.")
            master = next(take for take in render.takes if take.kind == "master")
            wav = capture / master.artifact
            if wav.is_symlink() or wav.stat().st_size > 32 * 1024 * 1024 or artifact_hash(wav) != master.sha256:
                raise ValueError("The captured master does not match its native manifest.")
            take = source / f"pair-01-{letter}"
            shutil.copyfile(wav, take.with_suffix(".wav"))
            _write(take.with_suffix(".native.json"), render.model_dump(mode="json"))
            durations.append(render.timeline_seconds)
        if abs(durations[0] - durations[1]) >= .04:
            raise ValueError("Use aligned native timelines for this listening pair.")
        pairs = [{"id": "pair-01", "brief": reports[0]["request"], "seconds": durations[0],
                  "a": "Composer V3 production", "b": "Composer V4 whole-song production"}]
        _write(source / "answer-key.json", pairs)
        finish(source, ffmpeg)
        measurements = json.loads((source / "render-measurements.json").read_text())
        return _publish(source, directory, pairs, measurements, seed=seed)


def summarize(manifest: dict[str, Any], sessions: list[dict[str, Any]]) -> dict[str, Any]:
    validated: dict[str, list[dict[str, Any]]] = defaultdict(list)
    unique = set()
    pairs = {item["id"] for item in manifest["pairs"]}
    for session in sessions:
        listener = session["listener"].strip()
        if not listener or len(listener) > 80 or session["corpus"] != manifest["corpus"]:
            raise ValueError("Use a listener code and the matching benchmark.")
        for item in session["ratings"]:
            pair, choice, scores = item["pair"], item["preference"], item["scores"]
            if pair not in pairs or (listener, pair) in unique or choice not in PREFERENCES or set(scores) != {"A", "B"}:
                raise ValueError("Use one valid preference and set of scores per listener and pair.")
            if any(set(side) != set(WEIGHTS) or any(type(value) is not int or value not in SCALE for value in side.values())
                   for side in scores.values()):
                raise ValueError("Score all criteria on the declared one-to-five scale.")
            if not isinstance(item.get("comments", ""), str) or len(item.get("comments", "")) > 2000:
                raise ValueError("Comments must be at most 2,000 characters.")
            unique.add((listener, pair))
            validated[pair].append({**item, "listener": listener, "weighted_percent": {
                side: sum(values[name] * weight for name, weight in WEIGHTS.items()) / 5
                for side, values in scores.items()}})
    minimum = manifest["listeners_required_per_pair"]
    reports = {}
    for pair in sorted(pairs):
        items = validated[pair]
        choices = Counter(item["preference"] for item in items)
        reports[pair] = {"ratings": items, "disagreement": len(choices) > 1,
                         "preferences": {choice: choices[choice] for choice in PREFERENCES},
                         "complete": len(items) >= minimum}
    return {"corpus": manifest["corpus"], "status": "complete" if reports and all(row["complete"] for row in reports.values()) else "pending",
            "listener_count": len({listener for listener, _pair in unique}), "pairs": reports}


def _page(manifest: dict[str, Any]) -> str:
    areas = []
    for pair in manifest["pairs"]:
        panels = []
        for side in "AB":
            controls = "".join(f'<label>{html.escape(LABELS[key])} ({WEIGHTS[key]}%) '
                               f'<input type="number" min="1" max="5" data-side="{side}" data-key="{key}"></label>'
                               for key in WEIGHTS)
            panels.append(f'<div><strong>{side}</strong><audio controls preload="none" src="{pair["audio"][side]["file"]}"></audio>{controls}</div>')
        areas.append(f'<section data-pair="{pair["id"]}"><h2>{html.escape(pair["brief"])}</h2>'
                     f'<div class="takes">{"".join(panels)}</div><label>Preference <select>'
                     '<option value="">Choose</option><option>A</option><option>B</option><option value="tie">Equal preference</option>'
                     '</select></label><label>Comments<textarea maxlength="2000"></textarea></label></section>')
    return """<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>Mixroom listening session</title>
<style>body{font:16px system-ui;max-width:860px;margin:32px auto;padding:0 16px;color:#182538}
section{border-top:1px solid #bbc5d0;padding:8px 0 24px}.takes{display:flex;flex-wrap:wrap;gap:24px}
label,audio{display:block;margin:8px 0}input[type=number]{width:3em}textarea{display:block;width:95%}</style>
<h1>Mixroom listening session</h1><p>Play both takes at the same device volume. Score from 1 (poor) to 5 (excellent).
Leave an untouched pair blank if you did not listen to it.</p><label>Listener code <input id="listener" maxlength="80"></label>
""" + "\n".join(areas) + f'<button id="save" data-corpus="{manifest["corpus"]}">Download ratings</button><p id="status" role="status"></p>' + """
<script>
const save = document.querySelector('#save');
const status = document.querySelector('#status');
save.onclick = () => {
  const listener = document.querySelector('#listener').value.trim(), ratings = [];
  if (!listener) { status.textContent = 'Enter a listener code.'; return; }
  for (const panel of document.querySelectorAll('section')) {
    const preference = panel.querySelector('select').value, comments = panel.querySelector('textarea').value.trim();
    const fields = [...panel.querySelectorAll('input')];
    if (!preference && !comments && fields.every(e => !e.value)) continue;
    if (!preference || fields.some(e => !/^[1-5]$/.test(e.value))) {
      status.textContent = 'Complete the scores and preference for each started pair.'; return;
    }
    const scores = {A: {}, B: {}};
    for (const field of fields) scores[field.dataset.side][field.dataset.key] = Number(field.value);
    ratings.push({pair: panel.dataset.pair, preference, scores, comments});
  }
  if (!ratings.length) { status.textContent = 'Listen to and score at least one pair.'; return; }
  const href = URL.createObjectURL(new Blob([JSON.stringify({corpus: save.dataset.corpus, listener, ratings}, null, 2)],
    {type: 'application/json'}));
  const link = document.createElement('a'); link.href = href; link.download = 'mixroom-ratings.json';
  link.click(); URL.revokeObjectURL(href); status.textContent = 'Ratings exported.';
};
</script></html>
"""


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    make = sub.add_parser("prepare")
    make.add_argument("source", type=Path)
    make.add_argument("directory", type=Path)
    make.add_argument("--seed", type=int, default=45031)
    hosted = sub.add_parser("prepare-hosted")
    hosted.add_argument("baseline", type=Path)
    hosted.add_argument("candidate", type=Path)
    hosted.add_argument("directory", type=Path)
    hosted.add_argument("--seed", type=int, default=45031)
    hosted.add_argument("--ffmpeg", default="ffmpeg")
    collect = sub.add_parser("summarize")
    collect.add_argument("manifest", type=Path)
    collect.add_argument("output", type=Path)
    collect.add_argument("ratings", type=Path, nargs="*")
    args = parser.parse_args()
    if args.command == "prepare":
        print(prepare(args.source, args.directory, seed=args.seed))
    elif args.command == "prepare-hosted":
        print(prepare_hosted(args.baseline, args.candidate, args.directory, seed=args.seed, ffmpeg=args.ffmpeg))
    else:
        _write(args.output, summarize(json.loads(args.manifest.read_text()),
                                     [json.loads(path.read_text()) for path in args.ratings]))


if __name__ == "__main__":
    main()
