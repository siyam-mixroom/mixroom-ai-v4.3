"""Package verified V2.1 native excerpts for blinded human listening."""
from __future__ import annotations

import argparse
import csv
import hashlib
import html
import json
import random
import re
import shutil
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any

from jsonschema import Draft202012Validator

from .technical_audio import measure_wav, prepare_listening_pair

FAMILIES = ("midi_phrase_v21", "midi_bass_v21", "midi_chord_v21")
PREFERENCES = {"A", "B", "tie", "both_unacceptable", "cannot_judge"}
MODES = {"level_matched", "raw"}
OUTCOMES = ("win", "tie", "loss", "both_unacceptable", "cannot_judge")
PILOT_SCHEMA = "mixroom-refinement-pilot-2"
EXCERPTS = {f"excerpt-{index:02d}" for index in range(1, 13)}
SCORES = tuple(f"{metric}_{side}" for side in "AB" for metric in ("fulfillment", "coherence"))
RATINGS_SCHEMA = {
    "$schema": "https://json-schema.org/draft/2020-12/schema",
    "type": "object", "additionalProperties": False, "required": ["schema", "corpus", "listener", "ratings"],
    "properties": {
        "schema": {"const": PILOT_SCHEMA},
        "corpus": {"type": "string", "pattern": "^[0-9a-f]{64}$"},
        "listener": {"type": "string", "minLength": 1, "maxLength": 64},
        "ratings": {"type": "array", "minItems": 1, "maxItems": 12, "items": {
            "type": "object", "additionalProperties": False,
            "required": ["excerpt", "playback_mode", "preference", "fulfillment_A", "fulfillment_B", "coherence_A", "coherence_B", "comments"],
            "properties": {
                "excerpt": {"type": "string", "pattern": "^excerpt-[0-9]{2}$"},
                "playback_mode": {"enum": sorted(MODES)}, "preference": {"enum": sorted(PREFERENCES)},
                "comments": {"type": "string", "maxLength": 1500},
                **{field: {"type": ["integer", "null"], "minimum": 1, "maximum": 5} for field in SCORES},
            },
        }},
    },
}


def _write(path: Path, data: Any) -> None:
    path.write_text(json.dumps(data, indent=2, allow_nan=False) + "\n")


def corpus_identity(excerpts: list[dict[str, Any]]) -> str:
    return hashlib.sha256(json.dumps(excerpts, sort_keys=True, separators=(",", ":"), allow_nan=False).encode()).hexdigest()


def prepare(capture_base: Path, destination: Path, *, seed: int = 217) -> None:
    """Use all four predeclared fixtures per family; reject incomplete corpora."""
    sources = []
    for family in FAMILIES:
        folder = capture_base / family
        records = json.loads((folder / "verification.json").read_text())
        if [record["variant"] for record in records] != list(range(4)):
            raise ValueError(f"Four fixed native fixtures are required for {family}.")
        for record in records:
            variant, evidence = record["variant"], record["evidence"]
            if (evidence["decision"] != "verified_applied"
                    or evidence["candidate"]["pcm_sha256"] != evidence["final"]["pcm_sha256"]
                    or evidence["candidate"]["render_fingerprint"] != evidence["final"]["render_fingerprint"]):
                raise ValueError(f"Applied proof is incomplete for {family} {variant}.")
            midi_path = folder / f"variant-{variant}-midi.json"
            notes = json.loads(midi_path.read_text())
            if notes["before"] == notes["committed"] or notes["before"] != notes["undo"]:
                raise ValueError("A fixture failed the before/commit/Undo gate.")
            reports = {}
            for path in sorted(folder.glob(f"variant-{variant}-render-*.json")):
                claimed = json.loads(path.read_text())
                reports.setdefault(claimed["sha256"], (path.with_suffix(".wav"), claimed))
            baseline = reports[evidence["baseline"]["sha256"]]
            candidate = reports[evidence["candidate"]["sha256"]]
            if notes["audition"]["original"] != baseline[1]["sha256"] or notes["audition"]["candidate"] != candidate[1]["sha256"]:
                raise ValueError("The audition artifacts do not match the approved comparison.")
            sources.append((family, record, baseline, candidate))

    randomizer = random.Random(seed)
    randomizer.shuffle(sources)
    destination.mkdir()
    public = destination / "blind"
    raw = public / "raw"
    raw.mkdir(parents=True)
    level_matched = public / "level-matched"
    key, manifest = [], []
    for index, (family, record, baseline, candidate) in enumerate(sources, 1):
        excerpt = f"excerpt-{index:02d}"
        randomized = [("original", baseline), ("candidate", candidate)]
        randomizer.shuffle(randomized)
        files = (raw / f"{excerpt}-A.wav", raw / f"{excerpt}-B.wav")
        measured = []
        for (_, (path, claimed)), target in zip(randomized, files, strict=True):
            shutil.copyfile(path, target)
            result = measure_wav(target, revision=claimed["project_revision"], range_beats=tuple(claimed["range_beats"]))
            if any(result[field] != claimed[field] for field in ("sha256", "pcm_sha256", "sample_rate", "frames", "channels")):
                raise ValueError("Playback data does not match its native measurement.")
            measured.append(result)
        audition = prepare_listening_pair(files, (measured[0], measured[1]), level_matched)
        task = record["request"].split(" Fixture ")[0]
        manifest.append({"excerpt": excerpt, "task": task, "audio": {
            "raw": [take["sha256"] for take in measured],
            "level_matched": [take["measurements"]["sha256"] for take in audition["takes"]],
        }})
        key.append({"excerpt": excerpt, "family": family, "variant": record["variant"],
                    "A": randomized[0][0], "B": randomized[1][0], "measurements": audition,
                    "native_receipt": record["receipt"], "approval": record["approval"],
                    "native_comparison": record["evidence"]})
    corpus = corpus_identity(manifest)
    _write(destination / "answer-key.json", {"schema": PILOT_SCHEMA, "corpus": corpus,
           "selection": "four fixed fixtures per operator", "seed": seed, "excerpts": key})
    _write(public / "ratings.schema.json", RATINGS_SCHEMA)
    _write(public / "excerpts.json", {"schema": PILOT_SCHEMA, "corpus": corpus, "excerpts": manifest})
    (public / "index.html").write_text(_page(manifest, corpus))
    with (public / "ratings-template.csv").open("w", newline="") as output:
        fields = ["schema", "corpus", "listener", *RATINGS_SCHEMA["properties"]["ratings"]["items"]["required"]]
        writer = csv.DictWriter(output, fieldnames=fields)
        writer.writeheader()
        writer.writerows({"schema": PILOT_SCHEMA, "corpus": corpus, "excerpt": entry["excerpt"]} for entry in manifest)


def _validated_excerpts(key: dict[str, Any], manifest: dict[str, Any]) -> tuple[str, dict[str, Any]]:
    message = "The answer key and public manifest must identify the same complete pilot corpus."
    try:
        public = manifest["excerpts"]
        corpus = corpus_identity(public)
        if (any(item.get("schema") != PILOT_SCHEMA or item.get("corpus") != corpus for item in (key, manifest))
                or len(public) != 12 or {item["excerpt"] for item in public} != EXCERPTS
                or len(key["excerpts"]) != 12 or {item["excerpt"] for item in key["excerpts"]} != EXCERPTS
                or {(item["family"], item["variant"]) for item in key["excerpts"]} !=
                {(family, variant) for family in FAMILIES for variant in range(4)}):
            raise ValueError(message)
        excerpts = {item["excerpt"]: item for item in key["excerpts"]}
        for entry in public:
            private = excerpts[entry["excerpt"]]
            if (set(entry) != {"excerpt", "task", "audio"} or not isinstance(entry["task"], str)
                    or not 1 <= len(entry["task"]) <= 1000 or set(entry["audio"]) != MODES
                    or {private["A"], private["B"]} != {"candidate", "original"}):
                raise ValueError(message)
            expected_raw = [private["native_comparison"]["baseline" if private[side] == "original" else "candidate"]["sha256"]
                            for side in "AB"]
            expected_matched = [take["measurements"]["sha256"] for take in private["measurements"]["takes"]]
            for mode, expected in (("raw", expected_raw), ("level_matched", expected_matched)):
                hashes = entry["audio"][mode]
                if hashes != expected or len(hashes) != 2 or any(re.fullmatch(r"[0-9a-f]{64}", item) is None for item in hashes):
                    raise ValueError(message)
        return corpus, excerpts
    except (AttributeError, KeyError, TypeError, ValueError) as error:
        raise ValueError(message) from error


def summarize(key: dict[str, Any], sessions: list[dict[str, Any]], *, manifest: dict[str, Any]) -> dict[str, Any]:
    corpus, excerpts = _validated_excerpts(key, manifest)
    per_excerpt: dict[str, Counter[str]] = defaultdict(Counter)
    by_family: dict[str, Counter[str]] = defaultdict(Counter)
    voters: set[str] = set()
    judgments: set[tuple[str, str]] = set()
    missing_scores: Counter[str] = Counter()
    validator = Draft202012Validator(RATINGS_SCHEMA)
    for session in sessions:
        if not validator.is_valid(session) or session["corpus"] != corpus:
            raise ValueError("A rating session does not match the declared schema or corpus.")
        listener = session["listener"].strip()
        if not listener:
            raise ValueError("A nonblank listener code is required.")
        for row in session["ratings"]:
            excerpt, choice = row["excerpt"], row["preference"]
            if (excerpt not in excerpts or choice not in PREFERENCES
                    or row["playback_mode"] not in MODES or (listener, excerpt) in judgments):
                raise ValueError("Use one valid preference per listener and excerpt across playback modes.")
            voters.add(listener)
            judgments.add((listener, excerpt))
            missing_scores[excerpt] += sum(row[field] is None for field in SCORES)
            entry = excerpts[excerpt]
            outcome = ("win" if entry[choice] == "candidate" else "loss") if choice in {"A", "B"} else choice
            per_excerpt[excerpt][outcome] += 1
            by_family[entry["family"]][outcome] += 1
    disagreements = {
        excerpt for excerpt, counts in per_excerpt.items()
        if sum(bool(counts[name]) for name in ("win", "tie", "loss", "both_unacceptable")) > 1
    }
    coverage = {excerpt: per_excerpt[excerpt].total() for excerpt in sorted(excerpts)}
    under_covered = [excerpt for excerpt, count in coverage.items() if count < 3]
    return {"corpus": corpus, "listeners": len(voters), "judgments": len(judgments), "listeners_required_per_excerpt": 3,
            "pilot_complete": not under_covered, "under_covered_excerpts": under_covered,
            "missing_excerpts": [excerpt for excerpt, count in coverage.items() if not count],
            "status": "human_ratings" if judgments else "no_ratings",
            "by_excerpt": {excerpt: {**{outcome: per_excerpt[excerpt][outcome] for outcome in OUTCOMES},
                                     "listeners": coverage[excerpt], "missing_scores": missing_scores[excerpt],
                                     "disagreement": excerpt in disagreements}
                           for excerpt in excerpts},
            "by_family": {family: {**{outcome: by_family[family][outcome] for outcome in OUTCOMES},
                                   "judgments": by_family[family].total(),
                                   "missing_scores": sum(missing_scores[excerpt] for excerpt in excerpts
                                                         if excerpts[excerpt]["family"] == family),
                                   "disagreements": sum(excerpts[excerpt]["family"] == family for excerpt in disagreements)}
                          for family in FAMILIES}}


def _page(manifest: list[dict[str, Any]], corpus: str) -> str:
    fields = {
        "fulfillment_A": "A task fulfillment", "fulfillment_B": "B task fulfillment",
        "coherence_A": "A coherence and artifacts", "coherence_B": "B coherence and artifacts",
    }
    scale = '<option value="">Unscored</option>' + "".join(f"<option>{number}</option>" for number in range(1, 6))
    forms = []
    for pair in manifest:
        excerpt, task = html.escape(pair["excerpt"]), html.escape(pair["task"])
        scores = "".join(f'<label>{title}<select name="{name}">{scale}</select></label>' for name, title in fields.items())
        forms.append(f'''<form data-excerpt="{excerpt}"><h2>{task}</h2>
  <label>Playback mode<select name="playback_mode"><option value="level_matched">Level-matched full mix</option>
  <option value="raw">Raw full mix</option></select></label>
  <div class="takes"><label>A<audio controls preload="none" data-side="A" src="level-matched/{excerpt}-A.wav"></audio></label>
  <label>B<audio controls preload="none" data-side="B" src="level-matched/{excerpt}-B.wav"></audio></label></div>
  <label>Preference<select name="preference"><option value="">Unscored</option><option>A</option><option>B</option>
  <option value="tie">Tie</option><option value="both_unacceptable">Both unacceptable</option>
  <option value="cannot_judge">Cannot judge</option></select></label>
  {scores}<label>Comments<textarea name="comments" rows="2" maxlength="1500"></textarea></label>
  </form>''')
    return _DOCUMENT.replace("<!-- pairs -->", "\n".join(forms)).replace("__CORPUS__", corpus)


_DOCUMENT = """<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Mixroom refinement listening pilot</title><style>
:root{color-scheme:light dark;font:16px system-ui}body{max-width:54rem;margin:2rem auto;padding:0 1rem}
form{padding:1rem;border:1px solid GrayText;border-radius:.75rem;margin:1rem 0}
h2{font-size:1.1rem}label{display:flex;justify-content:space-between;gap:.8rem;margin:.5rem 0}
.takes{display:grid;grid-template-columns:repeat(auto-fit,minmax(14rem,1fr));gap:.75rem}
.takes label{display:block}audio{display:block;width:100%}textarea{width:65%}
button,textarea,input,select{font:inherit;padding:.35rem}
</style></head><body><main><h1>Mixroom refinement listening pilot</h1>
<p>Compare the two takes against each request. For fulfillment, 1 means the request was missed and 5 means it was met.
For coherence, 1 means severe artifacts or musical disruption and 5 means coherent with no distracting artifacts.
Leave unavailable scores unscored. Complete all twelve comparisons, using Cannot judge when appropriate.
Level matching can change how overall intensity feels. Use raw playback to hear the original dynamics.</p>
<label>Anonymous listener code <input id="listener" maxlength="64" autocomplete="off"></label>
<!-- pairs -->
<button type="button" id="export">Download ratings</button><p role="status" id="status"></p>
</main><script>
const players = [...document.querySelectorAll('audio')];
players.forEach(player => player.addEventListener('play', () => {
  players.filter(other => other !== player).forEach(other => other.pause());
}));
const forms = [...document.querySelectorAll('form')];
for (const form of forms) {
  form.elements.playback_mode.addEventListener('change', () => {
    const directory = form.elements.playback_mode.value === 'raw' ? 'raw' : 'level-matched';
    for (const take of form.querySelectorAll('audio')) {
      take.pause();
      take.src = directory + '/' + form.dataset.excerpt + '-' + take.dataset.side + '.wav';
    }
  });
}
document.querySelector('#export').onclick = () => {
  const listener = document.querySelector('#listener').value.trim();
  const status = document.querySelector('#status');
  const ratings = forms.flatMap(form => {
    const fields = Object.fromEntries(new FormData(form));
    if (!fields.preference) return [];
    for (const name of ['fulfillment_A','fulfillment_B','coherence_A','coherence_B']) {
      fields[name] = fields[name] ? Number(fields[name]) : null;
    }
    return [{excerpt: form.dataset.excerpt, ...fields}];
  });
  if (!listener || !ratings.length) {
    status.textContent = 'Enter a listener code and at least one judgment.';
    return;
  }
  const file = new Blob([JSON.stringify({schema:'mixroom-refinement-pilot-2', corpus:'__CORPUS__', listener, ratings}, null, 2)], {type:'application/json'});
  const url = URL.createObjectURL(file);
  const download = document.createElement('a');
  download.href = url;
  download.download = 'mixroom-refinement-ratings.json';
  download.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
  status.textContent = 'Ratings downloaded.';
};
</script></body></html>
"""


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    stage = commands.add_parser("prepare")
    stage.add_argument("capture", type=Path)
    stage.add_argument("destination", type=Path)
    tally = commands.add_parser("summarize")
    tally.add_argument("key", type=Path)
    tally.add_argument("ratings", nargs="*", type=Path)
    args = parser.parse_args()
    if args.action == "prepare":
        prepare(args.capture, args.destination)
    else:
        manifest = json.loads((args.key.parent / "blind" / "excerpts.json").read_text())
        print(json.dumps(summarize(json.loads(args.key.read_text()), [json.loads(path.read_text()) for path in args.ratings], manifest=manifest), indent=2))


if __name__ == "__main__":
    main()
