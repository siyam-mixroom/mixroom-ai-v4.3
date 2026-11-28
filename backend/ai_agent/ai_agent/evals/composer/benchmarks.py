"""Run an original 48-brief Composer comparison without hosted inference."""
from __future__ import annotations

import argparse
import asyncio
import json
import os
import random
import statistics
import subprocess
import sys
import time
from pathlib import Path
from typing import Any

GENRES = ("lofi", "hip_hop", "pop", "house", "rock", "rnb")
TASKS = (
    ("sketch", "melody", 2, "an original piano motif with a clear opening and gentle rests"),
    ("accompany", "melody", 4, "a complementary lead against the existing bass"),
    ("progression", "chords", 4, "an original piano chord progression with clear cadence"),
    ("bass", "bass", 4, "a supporting electric bass phrase with a restrained rhythm"),
    ("drums", "drums", 4, "a drum groove with a last-bar fill"),
    ("long", "chords", 16, "a longer piano section with a recognizable returning phrase"),
    ("humanize", "bass", 4, "humanize the existing bass without changing its notes"),
    ("reharmonize", "chords", 4, "reharmonize the melody using a contrasting progression"),
)


def corpus(*, extended: bool = False) -> list[dict[str, Any]]:
    cases = [{"case": f"{genre}:{task}", "genre": genre, "task": task, "role": role,
              "length_bars": bars, "prompt": f"Write {text} in {genre.replace('_', ' ')} style.", "seed": 47 + 17 * index + position}
             for index, genre in enumerate(GENRES) for position, (task, role, bars, text) in enumerate(TASKS)]
    if extended:
        fixtures = [
            ("lofi", "sketch", "melody", 3, "F# minor", (6, 8), "sfz.vsco_piano", "low", "Leave air in a compound-meter piano motif."),
            ("hip_hop", "drums", "drums", 4, "G minor", (7, 8), "mixroom.drum_kit_808", "med", "Group the drum groove in 2+2+3."),
            ("rnb", "bass", "bass", 4, "Eb dorian", (3, 4), "mixroom.bass_808", "low", "Use long, responsive bass notes in three."),
            ("pop", "progression", "chords", 8, "Bb major", (5, 4), "mixroom.ep_keys", "med", "Use playable polyphonic voicings in five."),
            ("house", "drums", "drums", 8, "A minor", (12, 8), "mixroom.drum_kit_acoustic", "high", "Keep a repeated compound pulse clearly audible."),
            ("rock", "long", "chords", 20, "D major", (3, 4), "mixroom.analog_poly", "med", "Keep a longer chord-led section playable."),
        ]
        cases.extend({"case": f"context:{genre}:{task}", "genre": genre, "task": task, "role": role, "length_bars": bars,
                      "prompt": text, "seed": 700 + index, "key": key, "meter": meter, "instrument": instrument,
                      "density": density, "supplemental": True}
                     for index, (genre, task, role, bars, key, meter, instrument, density, text) in enumerate(fixtures))
    return cases


def _fixture(case: dict[str, Any]):
    from fake_daw import FakeDaw
    from fake_daw.catalog import EFFECTS, INSTRUMENTS

    daw = FakeDaw.demo_project()
    snap = daw.project.snapshot("essential", INSTRUMENTS, EFFECTS, 0)
    snap["project"].update(key=case.get("key", "C major"), key_source="project", tempo_bpm=120)
    if "meter" in case:
        snap["project"]["meter"] = dict(zip(("numerator", "denominator"), case["meter"], strict=True))
    if case["task"] not in {"accompany", "reharmonize", "humanize"}:
        snap["clips"] = []
    if case["task"] == "reharmonize":
        snap["clips"] = [{"clip_id": "melody-reference", "kind": "midi", "start_beat": 0, "length_beats": 16,
                          "row_id": 2, "note_count": 8,
                          "midi_notes": [[pitch, index * 2, 1.25, .74] for index, pitch in enumerate((64, 67, 69, 64, 65, 69, 67, 62))]}]
    role = case["role"]
    target = {"drums": "mixroom.drum_kit_acoustic", "bass": "mixroom.sub_bass",
              "melody": "sfz.vsco_piano", "chords": "sfz.vsco_piano"}[role]
    args = {"role": role, "length_bars": case["length_bars"], "seed": case["seed"], "start_beat": 0,
            "style_tags": [case["genre"]], "instrument_id": case.get("instrument", target),
            "density": case.get("density", "high" if role == "drums" else "med")}
    if case["task"] == "humanize":
        args.update(clip_id="clip_bass_1", operation="humanize")
    if case["task"] in {"accompany", "reharmonize"}:
        symbols = ["Am", "F", "Dm", "G7"] if case["task"] == "reharmonize" else ["Am", "F", "C", "G"]
        args["harmony"] = {"harmonic_rhythm_beats": 4, "progression": [{"chord": item} for item in symbols]}
    return snap, daw.manifest(), args


def _scripted_notation(case, brief):
    role = brief["role"]
    harmony = {"harmonic_rhythm_beats": 4, "progression": [{"chord": chord} for chord in ("C", "Am", "F", "G")]}
    if role == "drums":
        notation = {"kind": "drums", "drums": {"steps_per_bar": 16, "lanes": {"kick": "x.......x.......", "snare": "....x.......x...",
                    "hat_closed": "x.x.x.x.x.x.x.x."}, "fills": [{"bar": 4, "kind": "snare_roll"}]}}
    elif role == "chords":
        notation = {"kind": "chords", "chords": {"harmony": harmony, "voicing": "close", "rhythm": "x---------------"}}
    else:
        notation = {"kind": "line", "line": {"tokens": "C2/8 G2/4 r/4" if role == "bass" else "E4/4 G4/4 r/4 C5/4",
                                              "octave_center": 2 if role == "bass" else 4}}
    instrument = case.get("instrument") or {"drums": "mixroom.drum_kit_acoustic", "bass": "mixroom.sub_bass", "melody": "sfz.vsco_piano",
                                          "chords": "sfz.vsco_piano"}[role]
    return {"spec_id": case["case"], "brief_id": brief["brief_id"], "role": role,
            "instrument": {"instrument_id": instrument, "reason": "fixture"}, "notation": notation,
            "performance": {"swing": 0, "humanize": 0}, "summary": "Frozen scripted notation.", "seed": case["seed"]}


def _scripted_writer(case):
    def write(brief, _errors):
        return _scripted_notation(case, brief)

    return write


def _legacy(*, extended: bool = False) -> None:
    from ai_agent.composer.brief import build_brief
    from ai_agent.composer.validate import validate

    cases = corpus(extended=extended)
    rows = []
    for case in cases:
        started = time.perf_counter()
        if case["task"] in {"humanize", "reharmonize"}:
            rows.append({"case": case["case"], "status": "unsupported", "reason": "no deterministic source or shared harmony mode"})
            continue
        snapshot, manifest, args = _fixture(case)
        brief = build_brief(args, snapshot, manifest, user_text=case["prompt"], digest=snapshot["state_digest"], run_id=case["case"])
        verdict = validate(_scripted_notation(case, brief), brief, manifest)
        rows.append({"case": case["case"], "status": "valid" if verdict.ok else "rejected", "seconds": time.perf_counter() - started,
                     "note_count": len(verdict.notes), "notes_per_bar": verdict.notes_per_bar, "findings": verdict.errors,
                     "notes": verdict.notes if verdict.ok else []})
    print(json.dumps(rows))


def _write_midi(target: Path, notes: list[dict[str, Any]], role: str) -> None:
    import mido

    score = mido.MidiFile(ticks_per_beat=960)
    track = score.add_track()
    channel = 9 if role == "drums" else 0
    track.append(mido.MetaMessage("set_tempo", tempo=500_000))
    if role != "drums":
        track.append(mido.Message("program_change", channel=channel, program=33 if role == "bass" else 0))
    events = []
    for note in notes:
        start = round(note["start_beat"] * 960)
        end = round((note["start_beat"] + note["length_beats"]) * 960)
        events.extend([(start, 1, note["pitch"], max(1, round(note["velocity"] * 127))), (max(start + 1, end), 0, note["pitch"], 0)])
    previous = 0
    for at, on, pitch, velocity in sorted(events):
        track.append(mido.Message("note_on" if on else "note_off", channel=channel, note=pitch, time=at - previous, velocity=velocity))
        previous = at
    score.save(target)


def _load_baseline(checkout: Path, extended: bool) -> dict[str, dict[str, Any]]:
    base = checkout.resolve()
    source = Path(__file__).resolve()
    cwd = base / "backend" / "ai_agent"
    result = subprocess.run([sys.executable, str(source), "--legacy", *(["--extended-contexts"] if extended else [])], cwd=cwd,
                            env={**os.environ, "PYTHONPATH": str(cwd), "OPENAI_API_KEY": "", "GOOGLE_API_KEY": "", "ANTHROPIC_API_KEY": ""},
                            capture_output=True, text=True, check=True)
    return {row["case"]: row for row in json.loads(result.stdout)}


async def run(args) -> None:
    from ai_agent.composer.graph import realize_commands
    from ai_agent.composer.providers import MidiLlmProvider
    from ai_agent.config import get_settings
    from ai_agent.evals.composer.listening import blank_pairs

    legacy = await asyncio.to_thread(_load_baseline, args.baseline, args.extended_contexts)
    cases = corpus(extended=args.extended_contexts)
    rows = []
    runtime = None
    previous_local: dict[str, dict[str, Any]] = {}
    if args.resume and args.output.exists():
        previous = json.loads(args.output.read_text())
        runtime = previous.get("runtime")
        previous_local = {row["case"]: row for row in previous["rows"]
                          if row["provider"] == "midi_llm" and row["status"] in {"valid", "rejected"}}
    local_remaining = args.local_limit
    if local_remaining:
        runtime = await MidiLlmProvider(get_settings()).health()
    rng = random.Random(2971)
    listening = []
    render_parts = {}
    local_preview = None
    for case in cases:
        snapshot, manifest, options = _fixture(case)
        providers = ["rules"]
        if case["task"] not in {"humanize", "reharmonize"}:
            providers += ["v2_frozen_notation", "hybrid_scripted_rules"]
        else:
            rows.extend({"case": case["case"], "provider": provider, "status": "unsupported"}
                        for provider in ("v2_frozen_notation", "hybrid_scripted_rules"))
        local_allowed = not case.get("supplemental") and case["task"] in {"sketch", "bass", "drums", "progression"}
        existing = previous_local.get(case["case"])
        if local_allowed and local_remaining and existing is None:
            providers.append("midi_llm")
            local_remaining -= 1
        baseline = legacy[case["case"]]
        baseline["provider"] = "baseline_scripted"
        legacy_notes = baseline.pop("notes", [])
        rows.append(baseline)
        for provider in providers:
            evidence: list[dict[str, Any]] = []
            diagnostics: list[dict[str, Any]] = []
            compose = {**options, "provider": provider}
            writer = None
            if provider in {"v2_frozen_notation", "hybrid_scripted_rules"}:
                compose["provider"] = "llm"
                compose["n_candidates"] = 2 if provider == "hybrid_scripted_rules" else 1
                writer = _scripted_writer(case)
            started = time.perf_counter()
            result, error = await realize_commands([{"name": "compose", "args": compose}],
                                                    snapshot=snapshot, manifest=manifest, user_text=case["prompt"], digest=None,
                                                    run_id=case["case"], evidence=evidence, provider_diagnostics=diagnostics, writer=writer)
            elapsed = time.perf_counter() - started
            count = sum(len(command["args"].get("notes") or []) for command in result)
            rows.append({"case": case["case"], "provider": provider, "status": "valid" if result else "rejected",
                         "seconds": elapsed, "note_count": count, "notes_per_second": count / elapsed if count else 0,
                         "error": error, "evidence": evidence, "provider_diagnostics": diagnostics})
            if args.listening_dir and legacy_notes and len(result) == 1 and provider == "rules" and len(listening) < 12:
                order = [("baseline_scripted", legacy_notes), ("rules", result[0]["args"]["notes"])]
                rng.shuffle(order)
                pair = f"pair-{len(listening) + 1:02}"
                for letter, (_, part) in zip(("A", "B"), order, strict=True):
                    _write_midi(args.listening_dir / f"{pair}-{letter}.mid", part, case["role"])
                listening.append({"pair": pair, "case": case["case"], "A": order[0][0], "B": order[1][0]})
            if args.listening_dir and legacy_notes and len(result) == 1 and provider == "rules":
                render_parts[case["case"]] = (legacy_notes, result[0]["args"]["notes"])
            if provider == "midi_llm" and case["case"] == args.listening_local_case and len(result) == 1:
                local_preview = result[0]["args"]["notes"]
            args.output.write_text(json.dumps({"runtime": runtime, "rows": rows}, indent=2))
        if "midi_llm" not in providers:
            rows.append(existing or {"case": case["case"], "provider": "midi_llm", "status": "unrun" if local_allowed else "unsupported"})
    if args.listening_dir:
        (args.listening_dir / "answer-key.json").write_text(json.dumps(listening, indent=2))
        briefs = {case["case"]: case["prompt"] for case in cases}
        sheet = blank_pairs([{"pair": item["pair"], "brief": briefs[item["case"]]} for item in listening])
        (args.listening_dir / "listening-sheet.json").write_text(json.dumps(sheet, indent=2))
        local_case = args.listening_local_case
        if local_case and local_preview is None:
            case = next(case for case in cases if case["case"] == local_case)
            snapshot, manifest, compose = _fixture(case)
            result, _ = await realize_commands([{"name": "compose", "args": {**compose, "provider": "midi_llm"}}],
                                                snapshot=snapshot, manifest=manifest, user_text=case["prompt"],
                                                digest=None, run_id=case["case"])
            if len(result) == 1:
                local_preview = result[0]["args"]["notes"]
        _native_listening_manifest(args.listening_dir, render_parts, rng, local_case, local_preview)
    if local_remaining != args.local_limit and runtime:
        runtime = {**runtime, "after": await MidiLlmProvider(get_settings()).health()}
    args.output.write_text(json.dumps({"runtime": runtime, "rows": rows}, indent=2))
    for provider in ("baseline_scripted", "v2_frozen_notation", "rules", "midi_llm", "hybrid_scripted_rules"):
        subset = [row for row in rows if row["provider"] == provider]
        statuses = {state: sum(row["status"] == state for row in subset) for state in ("valid", "rejected", "unsupported", "unrun")}
        elapsed = [row["seconds"] for row in subset if "seconds" in row]
        print(provider, statuses, "median_seconds", round(statistics.median(elapsed), 3) if elapsed else None)


def _native_listening_manifest(directory: Path, parts: dict[str, Any], rng: random.Random,
                               local_case: str | None, local_preview: list[dict[str, Any]] | None) -> None:
    presets = {"sketch": "sfz.vsco.upright_piano", "progression": "sfz.vsco.upright_piano",
               "bass": "mixroom.sub_bass", "drums": "mixroom.drum_kit_acoustic"}
    fixtures = [("Piano motif", ("lofi:sketch",), 8), ("Drum groove", ("rock:drums",), 16),
                ("Multitrack house section", ("house:progression", "house:bass", "house:drums"), 16)]
    renders, answer = [], []
    for title, cases, beats in fixtures:
        if any(case not in parts for case in cases):
            continue
        pair = f"native-{len(answer) + 1:02d}"
        order = [0, 1]
        rng.shuffle(order)
        for suffix, side in zip(("A", "B"), order, strict=True):
            renders.append({"id": f"{pair}-{suffix}", "beats": beats, "parts": [
                {"preset": presets[case.split(":")[1]], "notes": parts[case][side]} for case in cases]})
        sources = ["legacy_frozen_notation", "genre_rules"]
        answer.append({"pair": pair, "brief": title, "A": sources[order[0]], "B": sources[order[1]]})
    if local_case and local_preview and local_case in parts:
        genre, role = local_case.split(":")
        pair = f"native-{len(answer) + 1:02d}"
        sources = [("genre_rules", parts[local_case][1]), ("midi_llm", local_preview)]
        rng.shuffle(sources)
        for suffix, (_, notes) in zip(("A", "B"), sources, strict=True):
            renders.append({"id": f"{pair}-{suffix}", "beats": 8 if role == "sketch" else 16,
                            "parts": [{"preset": presets[role], "notes": notes}]})
        answer.append({"pair": pair, "brief": f"{genre.replace('_', ' ')} {role}", "A": sources[0][0], "B": sources[1][0]})
    from .listening import blank_pairs

    (directory / "native-render-input.json").write_text(json.dumps(renders, indent=2))
    (directory / "native-answer-key.json").write_text(json.dumps(answer, indent=2))
    (directory / "native-listening-sheet.json").write_text(json.dumps(
        blank_pairs([{"pair": item["pair"], "brief": item["brief"]} for item in answer]), indent=2))


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--legacy", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("--baseline", type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--local-limit", type=int, choices=range(25), default=0, metavar="0..24")
    parser.add_argument("--resume", action="store_true", help="keep completed local results in the output and evaluate the next cases")
    parser.add_argument("--listening-dir", type=Path)
    parser.add_argument("--extended-contexts", action="store_true", help="add six offline cases without changing the local comparison denominator")
    parser.add_argument("--listening-local-case", choices=[case["case"] for case in corpus()
                        if case["task"] in {"sketch", "bass", "drums", "progression"}],
                        help="opt-in local inference for a fourth native listening pair")
    args = parser.parse_args()
    if args.legacy:
        _legacy(extended=args.extended_contexts)
        return
    if not args.baseline or not args.output:
        parser.error("--baseline and --output are required")
    if args.listening_local_case and not args.listening_dir:
        parser.error("--listening-local-case requires --listening-dir")
    if args.listening_dir:
        args.listening_dir.mkdir(parents=True, exist_ok=True)
    asyncio.run(run(args))


if __name__ == "__main__":
    main()
