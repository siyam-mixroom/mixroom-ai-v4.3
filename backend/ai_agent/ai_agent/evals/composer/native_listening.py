"""Create an offline, blinded scoring page alongside the native WAV files."""
from __future__ import annotations

import argparse
import html
import json
from pathlib import Path
from secrets import randbelow
from shutil import copyfile

from .benchmarks import corpus
from .listening import PAIR_CRITERIA, SCALE, blank_pairs
from .technical_audio import measure_wav, prepare_listening_pair

_BRIEFS = {
    "Piano motif": ("lofi:sketch",),
    "Drum groove": ("rock:drums",),
    "Multitrack house section": ("house:progression", "house:bass", "house:drums"),
}
_LABELS = {"coherence": "Musical coherence", "harmony": "Harmony", "groove": "Groove", "expression": "Expressiveness",
           "development": "Development", "arrangement": "Arrangement", "alignment": "Prompt alignment"}
_CRITERIA = [("harmony", "Melody, bass and harmony relate as intended."), *PAIR_CRITERIA]


def generate(directory: Path) -> Path:
    """Read the blank sheet and the audition filenames. The answer key is separate."""
    pairs = json.loads((directory / "native-listening-sheet.json").read_text())["pairs"]
    prompts = {case["case"]: case["prompt"] for case in corpus()}
    extra = {case.replace(":", " ").replace("_", " "): (case,) for case in prompts}
    sections = []
    f = html.escape
    for pair in pairs:
        identity, title = pair["pair"], pair["brief"]
        cases = _BRIEFS.get(title) or extra.get(title, ())
        brief = " ".join(prompts[case] for case in cases) or title
        variants = []
        for side in ("A", "B"):
            audio = Path("level-matched") / f"{identity}-{side}.wav"
            if not (directory / audio).is_file():
                raise FileNotFoundError(audio)
            fields = []
            for name, description in _CRITERIA:
                options = '<option value="">Unscored</option>' + "".join(f'<option>{rating}</option>' for rating in SCALE)
                fields.append(f'<label title="{f(description)}">{_LABELS[name]}<select name="{side}.{name}">{options}</select></label>')
            variants.append(f'<section><h3>{side}</h3><audio controls preload="none" src="{f(str(audio))}"></audio>{"".join(fields)}</section>')
        sections.append(f'''<form id="{f(identity)}" data-pair="{f(identity)}"><h2>{f(title)}</h2><p class="brief">{f(brief)}</p>
<div class="takes">{"".join(variants)}</div>
<button type="button" class="switch">Switch A/B at the same position</button>
<label>Overall preference<select name="preference"><option value="">Unscored</option><option>A</option><option>B</option><option value="tie">Tie</option></select></label>
<label>Comments (optional)<textarea name="comments" rows="2" maxlength="1500"></textarea></label></form>''')
    page = directory / "native-listening.html"
    page.write_text(_HEADER + "\n".join(sections) + _FOOTER)
    return page


def append_phrase_pair(directory: Path, capture: Path) -> None:
    """Add a verified two-track refinement to a local copy of the listening corpus."""
    sheet_path = directory / "native-listening-sheet.json"
    key_path = directory / "native-answer-key.json"
    sheet, answer = (json.loads(path.read_text()) for path in (sheet_path, key_path))
    pair = "native-05"
    if any(item["pair"] == pair for item in [*sheet["pairs"], *answer]):
        raise ValueError("The corpus already contains the phrase comparison.")
    sources = [capture / f"phrase-{index}.wav" for index in (0, 1, 2)]
    results = []
    for source in sources:
        claimed = json.loads(source.with_suffix(".json").read_text())
        measured = measure_wav(source, revision=claimed["project_revision"], range_beats=tuple(claimed["range_beats"]))
        if any(measured[field] != claimed[field] for field in ("sha256", "sample_rate", "channels", "frames")):
            raise ValueError("The captured audio does not match the native measurement.")
        results.append(measured)
    baseline, trial, active = results
    if (baseline["project_revision"] != trial["project_revision"]
            or active["project_revision"] == baseline["project_revision"]
            or baseline["sha256"] == trial["sha256"] or trial["sha256"] != active["sha256"]):
        raise ValueError("The measured comparison did not verify the applied phrase ending.")
    order = (0, 2) if randbelow(2) else (2, 0)
    files = (directory / f"{pair}-A.wav", directory / f"{pair}-B.wav")
    for source, target in zip(order, files, strict=True):
        if target.exists() or (directory / "level-matched" / target.name).exists():
            raise FileExistsError(target)
        copyfile(sources[source], target)
    audition = prepare_listening_pair(files, (results[order[0]], results[order[1]]), directory / "level-matched")
    title = "Give the repeated piano melody a more distinct ending while preserving its pitches and the other track."
    sheet["pairs"].extend(blank_pairs([{"pair": pair, "brief": title}])["pairs"])
    answer.append({"pair": pair, "brief": title, **{
        side: "baseline" if index == 0 else "verified refinement"
        for side, index in zip(("A", "B"), order, strict=True)
    }})
    sheet_path.write_text(json.dumps(sheet, indent=2))
    key_path.write_text(json.dumps(answer, indent=2))
    (directory / "phrase-audition-evidence.json").write_text(json.dumps(audition, indent=2, allow_nan=False))


_HEADER = '''<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Mixroom blind listening</title>
<style>
:root{color-scheme:light dark;font:16px system-ui,sans-serif}body{max-width:64rem;margin:2rem auto;padding:0 1rem;line-height:1.45}
form{border:1px solid GrayText;border-radius:1rem;padding:1.5rem;margin-block:1rem}h1,h2,h3{margin:0}p{margin:.6rem 0 1.2rem}
.takes{display:grid;grid-template-columns:repeat(auto-fit,minmax(15rem,1fr));gap:2rem;margin-bottom:1rem}
audio{display:block;width:100%;margin:.6rem 0}label{display:flex;align-items:center;justify-content:space-between;gap:1rem;margin:.5rem 0}
select,button,textarea{font:inherit;padding:.35rem}textarea{width:65%}button{padding:.5rem 1rem;margin-bottom:2rem}
button.switch{margin-bottom:.75rem}
</style></head><body><main><h1>Mixroom blind listening</h1>
<p>Listen to the level-matched takes, then rate each from 1 to 5. Leave criteria unscored when they do not apply. Export your ratings before closing the page.</p>
'''

_FOOTER = '''<button type="button" id="export" disabled>Export anonymous ratings</button></main>
<script>
const plays = [...document.querySelectorAll('audio')];
for (const player of plays) player.addEventListener('play', () => {
  player.closest('form').activePlayer = player;
  for (const other of plays) if (other !== player) other.pause();
});
for (const form of document.querySelectorAll('form')) {
  form.querySelector('.switch').addEventListener('click', () => {
    const [a, b] = form.querySelectorAll('audio');
    const source = form.activePlayer;
    const target = source === a ? b : a;
    target.currentTime = source ? source.currentTime : 0;
    void target.play().catch(() => {});
  });
}
const button = document.querySelector('#export');
document.addEventListener('change', () => {
  button.disabled = ![...document.querySelectorAll('select')].some(field => field.value);
});
button.addEventListener('click', () => {
  const pairs = [...document.querySelectorAll('form')].map(form => {
    const data = new FormData(form);
    const scores = {A: {}, B: {}};
    for (const [key, value] of data) {
      if (key.includes('.')) {
        const [side, criterion] = key.split('.');
        scores[side][criterion] = value ? Number(value) : null;
      }
    }
    return {pair: form.dataset.pair, brief: form.querySelector('.brief').textContent,
      scores, overall_preference: data.get('preference') || null,
      comments: data.get('comments').trim() || null};
  });
  const blob = new Blob([JSON.stringify({status: 'human-entered', pairs}, null, 2)], {type: 'application/json'});
  const url = URL.createObjectURL(blob);
  const link = Object.assign(document.createElement('a'), {href: url, download: 'mixroom-listening-ratings.json'});
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
});
</script></body></html>'''


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--phrase-capture", type=Path)
    args = parser.parse_args()
    if args.phrase_capture:
        append_phrase_pair(args.directory, args.phrase_capture)
    print(generate(args.directory))
