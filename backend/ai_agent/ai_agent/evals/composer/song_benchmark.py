"""Prepare local, blinded whole-song listening fixtures and verify their JUCE renders."""
from __future__ import annotations

import argparse
import copy
import html
import json
import random
import re
import subprocess
from itertools import cycle, islice
from pathlib import Path
from typing import Any

from ...composer.blueprint import normalize_blueprint, section_phrases
from ...composer.context import default_harmony, harmony_spans
from ...composer.models import MidiNote, contract_problems
from ...composer.render import drum_lane_pitches
from ...composer.section_evaluation import section_review
from ...composer.theory import chord_classes
from ...composer.validate import validate

_KEYS = "sfz.vsco.upright_piano"
_PLUCK = "mixroom.air_pluck"
_PAD = "mixroom.sarah_harmonic"
_BASS = "mixroom.mellow_sub"
_DRUMS = "sfz.lmms.electronic_drum_kit"
_PITCH_NAMES = ("C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B")
_NATIVE_PALETTES = {
    "vlog": {"chords": _KEYS, "pad": _PAD, "melody": _PLUCK, "bass": _BASS, "drums": _DRUMS},
    "lofi": {"chords": "mixroom.fm_keys", "melody": _PLUCK, "bass": _BASS, "drums": _DRUMS},
    "piano-strings": {"chords": _KEYS, "melody": _KEYS, "pad": _PAD},
    "house": {"chords": "mixroom.house_organ", "bass": "mixroom.duck_synth", "drums": _DRUMS, "melody": _PLUCK},
    "ambient": {"chords": _KEYS, "melody": _PLUCK, "pad": _PAD},
    "accompaniment": {"melody": _KEYS, "chords": "mixroom.fm_keys", "bass": _BASS, "pad": _PAD},
}
_CASES = [
    ("vlog", "Warm two-minute YouTube vlog background", 120, "D", "major", 15, 4),
    ("lofi", "Relaxing lo-fi instrumental", 84, "C", "major", 4, 2),
    ("piano-strings", "Emotional piano and string-like synth texture", 80, "A", "minor", 4, 4),
    ("house", "Energetic house groove", 125, "A", "minor", 4, 4),
    ("ambient", "Sparse ambient instrumental", 72, "D", "major", 4, 4),
    ("accompaniment", "Existing melody with new complementary accompaniment", 100, "C", "major", 4, 2),
]


def _dump(path: Path, data: Any) -> None:
    path.write_text(json.dumps(data, indent=2) + "\n")


def _fixtures():
    for name, label, tempo, key, mode, bars, phrase in _CASES:
        palette = _NATIVE_PALETTES[name]
        sections = []
        for i, (section, function, energy) in enumerate((
            ("Opening", "intro", .25), ("Main", "chorus", .65), ("Response", "bridge", .8), ("Return", "outro", .3),
        )):
            roles = [role for role in palette if role not in {"drums", "bass"} or i in {1, 2} or (name == "house" and role == "drums")]
            sections.append({"name": section, "function": function, "start_bar": 1 + bars * i, "length_bars": bars,
                             "energy": energy, "parts": [{"role": role, "row_name": role} for role in roles]})
        plan = {"title": label, "project": {"meter": {"numerator": 4, "denominator": 4}, "tempo_bpm": tempo,
                                          "key": key, "scale": mode}, "sections": sections}
        yield name, plan, palette, phrase


def _shape(symbol: str, project: dict[str, Any], *, bass: bool, variation: int) -> str:
    tones = chord_classes(symbol, project["key"], project["scale"])
    root, third, fifth = [_PITCH_NAMES[tone] for tone in tones[:3]]
    if bass:
        return (f"{root}2/8 r/4 {fifth}2/4", f"{root}2/8 r/8", f"r/2 {root}2/10 r/4", f"{root}2/12 r/4")[variation]
    return (f"{third}4/4 {fifth}4/4 r/8", f"r/4 {fifth}4/4 {third}4/4 r/4",
            f"r/8 {third}4/4 r/4", f"{root}5/8 r/8")[variation]


def _notation(role: str, bars: list[str], project: dict[str, Any], style: str, mode: str, *, arranged: bool) -> dict[str, Any]:
    harmony = {"harmonic_rhythm_beats": 4, "progression": [{"chord": chord} for chord in bars]}
    if role in {"chords", "pad"}:
        pad = role == "pad"
        if arranged:
            rhythm = "....x-----------" if pad else (
                "x---......x-...." if mode in {"theme", "repeat"} else "x-----..........")
            octave = 5 if pad and style != "piano-strings" else 4 if pad else 3
        else:
            rhythm = "x---------------" if style != "house" else "x---x---x---x---"
            octave = 4
        return {"kind": "chords", "chords": {"harmony": harmony, "voicing": "pad" if pad else "close",
                                              "rhythm": rhythm, "octave_center": octave}}
    if role == "drums":
        lanes = {"kick": "x...x...x...x..." if style == "house" else "x.......x.......",
                 "snare": "....x.......x...", "hat_closed": "..g...g...g...g."}
        if arranged and mode in {"response", "variation"}:
            lanes["hat_closed"] = "..g...g...g..gg."
        if arranged and mode == "cadence" and style != "house":
            lanes = {"kick": "x...............", "snare": "............g..."}
        return {"kind": "drums", "drums": {"steps_per_bar": 16, "lanes": lanes}}
    if not arranged:
        bars = bars[:4]
    choice = {"theme": 0, "repeat": 0, "response": 1, "variation": 2, "cadence": 3}.get(mode, 0)
    phrases = [_shape(chord, project, bass=role == "bass", variation=choice if i % 2 == 0 or choice == 3 else 2)
               for i, chord in enumerate(bars)]
    return {"kind": "line", "line": {"tokens": " | ".join(phrases), "octave_center": 2 if role == "bass" else 4}}


def _write_part(role, case, project, section, instrument, manifest, phrase_bars, *, arranged):
    harmony = section.get("harmony") or default_harmony(project)
    length = section["length_bars"]
    bars = [chord for _, _, chord in harmony_spans(harmony, length * 4)]
    if len(bars) != length:
        bars = list(islice(cycle([chord["chord"] for chord in harmony["progression"]]), length))
    approved = {"harmonic_rhythm_beats": 4, "progression": [{"chord": chord} for chord in bars]}
    brief = {"project": {**project, "key_known": True}, "target": {"length_bars": length, "destination": {}},
             "role": role, "harmony": approved, "density": "high", "constraints": {"instrument_id": instrument}}
    if arranged:
        brief["harmony_origin"] = "approved_plan"
        brief["song_direction"] = {"intended_use": "background" if case in {"soft-focus", "vlog"} else "featured"}
    if not arranged or (case == "accompaniment" and role == "melody"):
        notation = _notation(role, bars, project, case, "theme", arranged=False)
    else:
        phrases = []
        offset = 0
        for i, phrase in enumerate(section_phrases(length, phrase_bars, section["function"])):
            count, mode = phrase["bars"], phrase["function"]
            if i == 0 and section["function"] == "outro":
                mode = "cadence"
            if i == 0 and section["function"] == "bridge":
                mode = "response"
            phrases.append({"bars": count, "velocity": "soft" if role != "chords" else "med",
                            "notation": _notation(role, bars[offset:offset + count], project, case, mode, arranged=True)})
            offset += count
        notation = {"kind": "phrases", "phrases": phrases}
    spec = {"spec_id": f"{case}-{section['name']}-{role}", "brief_id": f"{case}-{role}", "role": role, "summary": "Offline scripted notation",
            "instrument": {"instrument_id": instrument, "reason": "Fixed comparison palette"},
            "notation": notation, "performance": {"velocity": "soft", **({"swing": .2} if case == "lofi" else {})}}
    schema = contract_problems("CompositionSpec", spec)
    assert not schema, schema
    checked = validate(spec, brief, manifest)
    assert checked.ok, (case, section["name"], role, checked.errors)
    return checked.notes, approved


def _save_project(template, plan, palette, manifest, out, *, case, arranged, phrase):
    project = copy.deepcopy(template)
    destination = plan["project"]
    tempo = destination["tempo_bpm"]
    names = {item["instrument_id"]: item["name"] for item in manifest["instruments"]}
    roles = {part["row_name"]: part["role"] for section in plan["sections"] for part in section["parts"]}
    missing = set(palette.values()) - names.keys()
    if missing:
        raise ValueError(f"Fixture needs these presets in the macOS manifest: {sorted(missing)}")
    project.update(name="Listening fixture", projectId=out.name, tempoBpm=tempo, projectKey=f"{destination['key']} {destination['scale']}",
                   timeSignature=destination["meter"], tracks=[], rows=[], rowStates=[], rowEffects=[])
    project["ui"]["aiCompanion"] = {}
    project["ui"]["loopEnabled"] = False
    project["master"]["effects"] = copy.deepcopy(template["master"]["effects"]) if case == "soft-focus" else {"effects": []}
    prototype = template["tracks"][0]
    state = template["rowStates"][1]
    row_by_name = {}
    for position, (name, instrument) in enumerate(palette.items()):
        # Keep the exact original settings on the Soft Focus arm.
        source = next((row for row in template["rows"] if row["name"] == name and row.get("instrumentId") == instrument), None)
        index = position if source is None else template["rows"].index(source)
        params = {"instrumentParams": source["instrumentParams"]} if source else {}
        project["rows"].append({"rowId": position + 1, "name": name, "kind": "instrument", "iconId": 1,
                                "instrumentId": instrument, "instrumentName": names[instrument], **params})
        project["rowStates"].append({**(template["rowStates"][index] if source else state), "row": position, "rowId": position + 1})
        effects = template["rowEffects"][index]["effects"] if source else []
        project["rowEffects"].append({"row": position, "rowId": position + 1, "effects": effects})
        row_by_name[name] = (position, params)
    records = []
    for section in plan["sections"]:
        start, length = (section["start_bar"] - 1) * 4, section["length_bars"] * 4
        record = {**section, "start_beat": start, "expected_tracks": [part["row_name"] for part in section["parts"]],
                  "tracks": {}, "kick_pitches": {}}
        for part in section["parts"]:
            name = part["row_name"]
            role = roles[name]
            instrument = palette[name]
            notes, harmony = _write_part(role, case, destination, section, instrument, manifest, phrase, arranged=arranged)
            position, params = row_by_name[name]
            identifier = f"{out.name}-clip-{len(project['tracks'])}"
            project["tracks"].append({**{key: value for key, value in prototype.items() if key != "instrumentParams"}, **params,
                "clipId": identifier, "fileName": f"{identifier}.wav", "label": name, "rowIndex": position, "rowId": position + 1,
                "offset": start * 60 / tempo, "trimEndMs": round(length * 60 / tempo * 1000), "sourceTempoBpm": tempo,
                "instrumentId": instrument, "instrumentName": names[instrument],
                "midiNotes": [{"id": f"{identifier}-{index}", "pitch": note["pitch"], "velocity": note["velocity"],
                               "startBeat": note["start_beat"], "lengthBeats": note["length_beats"]} for index, note in enumerate(notes)]})
            record["harmony"] = harmony
            record["tracks"][name] = (role, [MidiNote.model_validate(note) for note in notes])
            if role == "drums":
                kit = next(item for item in manifest["instruments"] if item["instrument_id"] == instrument)
                record["kick_pitches"][name] = [drum_lane_pitches(kit)["kick"]]
        records.append(record)
    out.mkdir(exist_ok=True)
    _dump(out / "project.json", project)
    return section_review(records, destination, phrase)


def prepare(directory: Path, manifest_file: Path) -> None:
    supplied = json.loads(manifest_file.read_text())
    manifest = supplied[0] if isinstance(supplied, list) else supplied
    original = json.loads((directory / "baseline-soft-focus/project.json").read_text())
    plan = json.loads((directory / "approved-soft-focus.json").read_text())
    plan["blueprint"] = normalize_blueprint({"intended_use": "background", "phrase_bars": 4}, plan["title"])
    palette = {row["name"]: row["instrumentId"] for row in original["rows"] if row["kind"] == "instrument"}
    cases = [("soft-focus", plan, palette, 4), *_fixtures()]
    renders = []
    pairs = []
    evidence = {}
    rng = random.Random(124732)
    for index, (case, song, presets, phrase) in enumerate(cases, 1):
        pair = f"pair-{index:02d}"
        takes = ["baseline", "structured"]
        rng.shuffle(takes)
        seconds = max(item["start_bar"] + item["length_bars"] - 1 for item in song["sections"]) * 240 / song["project"]["tempo_bpm"]
        for side, condition in zip(("a", "b"), takes, strict=True):
            name = f"{pair}-{side}"
            folder = name
            if case == "soft-focus" and condition == "baseline":
                folder = "baseline-soft-focus"
            else:
                evidence[name] = _save_project(original, song, presets, manifest, directory / folder, case=case,
                                               arranged=condition == "structured", phrase=phrase)
            saved = original if folder == "baseline-soft-focus" else json.loads((directory / folder / "project.json").read_text())
            renders.append({"id": name, "project": folder, "seconds": seconds, "clips": len(saved["tracks"]),
                            "instruments": sorted(set(presets.values()))})
        pairs.append({"id": pair, "brief": "Original Soft Focus request" if case == "soft-focus" else song["title"],
                      "seconds": seconds, "a": takes[0], "b": takes[1], "palette": presets})
    _dump(directory / "native-render-projects.json", renders)
    _dump(directory / "answer-key.json", pairs)
    _dump(directory / "symbolic-evidence.json", evidence)


def _measure(binary: str, wav: Path) -> dict[str, float]:
    run = subprocess.run([binary, "-hide_banner", "-nostats", "-i", str(wav), "-af", "ebur128=peak=true", "-f", "null", "-"],
                         capture_output=True, text=True, check=True)
    summary = run.stderr.rsplit("Summary:", 1)[-1]
    integrated = re.search(r"I:\s+(-?\d+\.\d+) LUFS", summary)
    peak = re.search(r"Peak:\s+(-?\d+\.\d+) dBFS", summary)
    duration = re.search(r"Duration: (\d+):(\d+):(\d+\.\d+)", run.stderr)
    assert integrated and peak and duration, wav
    hours, minutes, seconds = map(float, duration.groups())
    return {"lufs": float(integrated[1]), "true_peak_dbtp": float(peak[1]),
            "duration_seconds": 3600 * hours + 60 * minutes + seconds}


def finish(directory: Path, ffmpeg: str) -> None:
    pairs = json.loads((directory / "answer-key.json").read_text())
    evidence = {}
    entries = []
    template = '<audio controls preload="none" src="{name}"></audio>'
    for item in pairs:
        pair = item["id"]
        paths = {side: f"{pair}-{side}" for side in ("a", "b")}
        raw = {side: _measure(ffmpeg, directory / f"{name}.wav") for side, name in paths.items()}
        start = round(item["seconds"] * .35, 2)
        clip_duration = min(16., item["seconds"] - start)
        excerpt_sources = {}
        for side, name in paths.items():
            excerpt_source = directory / f"{name}-excerpt-raw.wav"
            subprocess.run([ffmpeg, "-v", "error", "-y", "-i", str(directory / f"{name}.wav"), "-ss", str(start),
                            "-t", str(clip_duration), "-c:a", "pcm_s24le", str(excerpt_source)], check=True)
            excerpt_sources[side] = excerpt_source
        excerpt_raw = {side: _measure(ffmpeg, source) for side, source in excerpt_sources.items()}
        players = []
        for side, name in paths.items():
            full, clip = f"{name}-full.wav", f"{name}-excerpt.wav"
            checked = {}
            for label, dest, source, measures, duration in (
                ("matched", full, directory / f"{name}.wav", raw, item["seconds"]),
                ("matched_excerpt", clip, excerpt_sources[side], excerpt_raw, clip_duration),
            ):
                target = min(-18., *(result["lufs"] + min(0., -1.2 - result["true_peak_dbtp"])
                                      for result in measures.values()))
                gain = target - measures[side]["lufs"]
                subprocess.run([ffmpeg, "-v", "error", "-y", "-i", str(source), "-af", f"volume={gain}dB",
                                "-c:a", "pcm_s24le", str(directory / dest)], check=True)
                matched = _measure(ffmpeg, directory / dest)
                assert abs(matched["lufs"] - target) <= .2 and abs(matched["duration_seconds"] - duration) < .06, (name, matched)
                assert matched["true_peak_dbtp"] <= -1., (name, matched)
                checked[label] = matched
            native = json.loads((directory / f"{name}.native.json").read_text())
            evidence[name] = {"raw": raw[side], **checked, "native": native}
            players.append(f'<div><strong>{side.upper()}</strong><p>Full arrangement {template.format(name=full)}</p>'
                           f'<p>Excerpt {template.format(name=clip)}</p></div>')
        for source in excerpt_sources.values():
            source.unlink()
        entries.append(f'<section><h2>{html.escape(item["brief"])}</h2><div class="players">{"".join(players)}</div>'
                       f'<label>Preference and listening notes <textarea data-pair="{pair}" rows="3"></textarea></label></section>')
    _dump(directory / "render-measurements.json", evidence)
    (directory / "listening.html").write_text('''<!doctype html>
<html lang="en"><meta charset="utf-8"><title>Mixroom blind listening</title>
<style>body{max-width:900px;margin:38px auto;padding:0 18px;font:16px system-ui;color:#19273a}
section{border-top:1px solid #acb7c6;padding:12px 0 22px}.players{display:flex;flex-wrap:wrap;gap:22px}
audio{display:block}textarea{display:block;width:98%;font:inherit}</style>
<h1>Mixroom blind listening</h1>
<p>Listen to A and B at the same playback volume. Record A, B or tie and describe the motif, space, transition and instrument balance you heard.</p>
'''+ "\n".join(entries) + '''
<button id="save">Download listening notes</button>
<script>
document.querySelector('#save').onclick = () => {
  const notes = Object.fromEntries([...document.querySelectorAll('textarea')].map(e => [e.dataset.pair, e.value]));
  const link = document.createElement('a');
  link.href = URL.createObjectURL(new Blob([JSON.stringify(notes, null, 2)], {type: 'application/json'}));
  link.download = 'mixroom-listening-notes.json'; link.click(); URL.revokeObjectURL(link.href);
};
</script></html>''')


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    subcommands = parser.add_subparsers(dest="command", required=True)
    generate = subcommands.add_parser("prepare")
    generate.add_argument("directory", type=Path)
    generate.add_argument("manifest", type=Path)
    render = subcommands.add_parser("finish")
    render.add_argument("directory", type=Path)
    render.add_argument("--ffmpeg", default="ffmpeg")
    args = parser.parse_args()
    if args.command == "prepare":
        prepare(args.directory, args.manifest)
    else:
        finish(args.directory, args.ffmpeg)


if __name__ == "__main__":
    main()
