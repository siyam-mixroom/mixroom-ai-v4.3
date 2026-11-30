"""Create an offline, blinded scoring page alongside the native WAV files."""
from __future__ import annotations

import argparse
import html
import json
from pathlib import Path

from .benchmarks import corpus
from .listening import PAIR_CRITERIA, SCALE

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
        sections.append(f'''<form data-pair="{f(identity)}"><h2>{f(title)}</h2><p class="brief">{f(brief)}</p>
<div class="takes">{"".join(variants)}</div>
<label>Overall preference<select name="preference"><option value="">Unscored</option><option>A</option><option>B</option><option value="tie">Tie</option></select></label>
<label>Comments (optional)<textarea name="comments" rows="2" maxlength="1500"></textarea></label></form>''')
    page = directory / "native-listening.html"
    page.write_text(_HEADER + "\n".join(sections) + _FOOTER)
    return page


_HEADER = '''<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Mixroom blind listening</title>
<style>
:root{color-scheme:light dark;font:16px system-ui,sans-serif}body{max-width:64rem;margin:2rem auto;padding:0 1rem;line-height:1.45}
form{border:1px solid GrayText;border-radius:1rem;padding:1.5rem;margin-block:1rem}h1,h2,h3{margin:0}p{margin:.6rem 0 1.2rem}
.takes{display:grid;grid-template-columns:repeat(auto-fit,minmax(15rem,1fr));gap:2rem;margin-bottom:1rem}
audio{display:block;width:100%;margin:.6rem 0}label{display:flex;align-items:center;justify-content:space-between;gap:1rem;margin:.5rem 0}
select,button,textarea{font:inherit;padding:.35rem}textarea{width:65%}button{padding:.5rem 1rem;margin-bottom:2rem}
</style></head><body><main><h1>Mixroom blind listening</h1>
<p>Listen to the level-matched takes, then rate each from 1 to 5. Leave criteria unscored when they do not apply. Export your ratings before closing the page.</p>
'''

_FOOTER = '''<button type="button" id="export" disabled>Export anonymous ratings</button></main>
<script>
const plays = [...document.querySelectorAll('audio')];
for (const player of plays) player.addEventListener('play', () => {
  for (const other of plays) if (other !== player) other.pause();
});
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
    print(generate(parser.parse_args().directory))
