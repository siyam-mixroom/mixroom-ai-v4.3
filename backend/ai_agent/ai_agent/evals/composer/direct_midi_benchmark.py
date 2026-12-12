"""Generate a live, matched notation-versus-direct MIDI comparison on original fixtures."""
from __future__ import annotations

import argparse
import asyncio
import json
import random
import time
from contextvars import ContextVar
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from ...composer.graph import realize_commands
from ...composer.patterns import MemoryPatternStore
from ...config import get_settings
from ...llm.registry import get_registry
from ...llm.usage import UsageCallback
from .listening import blank_pairs

_PIANO = "sfz.vsco.upright_piano"
_DRUMS = "sfz.virtuosity.mixroom_drum_kit"
_STRINGS = "sfz.vsco.violin_ens_pizz"
_PAD = "mixroom.sarah_harmonic"
_BASS = "mixroom.duck_synth"
_INSTRUMENTS = [
    {"instrument_id": _PIANO, "name": "Upright Piano", "playable_pitch_ranges": [[21, 108]]},
    {"instrument_id": _DRUMS, "name": "Mixroom Acoustic Drum Kit", "playable_pitch_ranges": [[36, 36], [38, 38], [42, 42], [46, 46]],
     "note_names": {"36": "Kick", "38": "Snare", "42": "Closed Hi Hat", "46": "Open Hi Hat"}},
    {"instrument_id": _STRINGS, "name": "Violin Ensemble Pizzicato", "playable_pitch_ranges": [[55, 86]]},
    {"instrument_id": _PAD, "name": "Sarah Harmonic", "playable_pitch_ranges": [[36, 96]]},
    {"instrument_id": _BASS, "name": "Duck Synth", "playable_pitch_ranges": [[28, 60]]},
]


@dataclass(frozen=True)
class Case:
    name: str
    request: str
    parts: tuple[tuple[str, str], ...]
    tempo: int
    key: str
    bars: int = 8
    style: str = ""
    source: str = ""


CASES = (
    Case("piano", "Create a beautiful emotional eight-bar piano melody. Give it an answer phrase and a gentle ending.",
         (("melody", _PIANO),), 80, "A minor"),
    Case("lofi-drums", "Create a natural four-bar lo-fi drum groove with a laid-back backbeat, ghost notes, and a small turnaround.",
         (("drums", _DRUMS),), 80, "C major", 4, "lofi"),
    Case("jazz", "Create a warm jazz piano accompaniment with spacious comping, voice-leading, and a clear arrival.",
         (("chords", _PIANO),), 96, "F major", style="jazz"),
    Case("pop", "Create a catchy pop melody. Give it a singable hook and a different answer in the second half.",
         (("melody", _PIANO),), 120, "C major", style="pop"),
    Case("house", "Create a four-bar house bassline with a memorable syncopated pocket and a small variation in bar four.",
         (("bass", _BASS),), 120, "A minor", 4, "house"),
    Case("strings", "Create a cinematic string phrase using delicate pizzicato. Give it a rising gesture and a soft release.",
         (("melody", _STRINGS),), 80, "D minor"),
    Case("ambient", "Create a relaxing ambient pad with overlapping voicings and a slowly evolving sense of space.",
         (("pad", _PAD),), 80, "F major", style="ambient"),
    Case("jingle-bells", "Create an expressive eight-bar arrangement of the public-domain Jingle Bells chorus in C major. Keep the tune recognizable.",
         (("melody", _PIANO), ("chords", _PIANO), ("bass", _BASS)), 120, "C major"),
    Case("rewrite", "Improve this four-bar piano melody while preserving its identity. Keep the recognizable pitches and order. Improve phrasing and dynamics.",
         (("melody", _PIANO),), 96, "C major", 4, source="rewrite"),
    Case("complement", "Create a complementary piano accompaniment for the selected melody. Leave space where it is busy and support its ending.",
         (("chords", _PIANO),), 96, "C major", 4, source="reference"),
)
_PROVIDERS = ("llm", "direct_midi")
_active_take: ContextVar[str] = ContextVar("active_take", default="")
_SOURCE = [
    {"pitch": pitch, "start_beat": beat, "length_beats": length, "velocity": .68}
    for pitch, beat, length in ((64, 0., .7), (67, 1.5, 1.), (69, 3., .8), (67, 4., 1.6),
                                (64, 6., .75), (65, 8., .9), (69, 9.5, 1.), (67, 12., 1.), (60, 14., 1.8))
]


def _save(path: Path, value: Any) -> None:
    path.write_text(json.dumps(value, indent=2, allow_nan=False) + "\n")


async def _take(case: Case, take: int, provider: str, budget: UsageCallback, attempts_dir: Path) -> dict[str, Any]:
    report_path = attempts_dir / f"{case.name}-{take}-{provider}.json"
    pattern_store = MemoryPatternStore()
    created: list[dict[str, Any]] = []
    parts: list[dict[str, Any]] = []
    clips: list[dict[str, Any]] = []
    rows: list[dict[str, Any]] = []
    length = case.bars * 4
    if case.source:
        rows.append({"row_id": 0, "kind": "midi", "instrument_id": _PIANO, "musical_role": "melody"})
        clips.append({"clip_id": "original-phrase", "row_id": 0, "kind": "midi", "start_beat": 0, "length_beats": length,
                      "note_count": len(_SOURCE), "midi_notes": _SOURCE})
        if case.source == "reference":
            parts.append({"preset": _PIANO, "notes": _SOURCE})

    started = time.monotonic()
    error = None
    for role, instrument in case.parts:
        snapshot = {"project": {"tempo_bpm": case.tempo, "key": case.key, "key_source": "project",
                               "meter": {"numerator": 4, "denominator": 4}}, "rows": rows, "clips": clips}
        args: dict[str, Any] = {"provider": provider, "role": role, "length_bars": case.bars, "start_beat": 0,
                                "instrument_id": instrument, "density": "high" if role == "drums" else "med",
                                "seed": 3200 + take, "brief": case.request}
        if case.style:
            args["style_tags"] = [case.style]
        if case.source == "rewrite":
            args["clip_id"] = "original-phrase"
        elif case.source == "reference":
            args["reference_clip_ids"] = ["original-phrase"]
        elif case.name == "jingle-bells":
            args["brief"] += (" Write the recognizable chorus tune in the melody lane." if role == "melody"
                              else f" Write the supporting {role} part only, using the existing tune as context."
                              " Use simple festive phrasing and a clear cadence.")
        evidence: list[dict[str, Any]] = []
        commands, error = await realize_commands(
            [{"name": "compose", "args": args}], snapshot=snapshot,
            manifest={"instruments": _INSTRUMENTS, "limits": {"max_notes_per_command": 256}},
            user_text=case.request, digest=f"benchmark:{case.name}:{take}:{len(created)}",
            run_id=f"direct-benchmark:{case.name}:{take}:{provider}", usage=budget,
            pattern_store=pattern_store, evidence=evidence,
        )
        created.append({"role": role, "instrument": instrument, "commands": commands, "evidence": evidence, "error": error})
        if error:
            break
        # A prospective render uses one lane of the selected instrument. If a
        # candidate spans more than one DAW clip, restore its project offsets.
        notes = [{**note, "start_beat": note["start_beat"] + command["args"].get("start_beat", 0)}
                 for command in commands if command["name"] in {"midi.create_clip", "midi.replace_notes"}
                 for note in command["args"]["notes"]]
        parts.append({"preset": instrument, "notes": notes})
        row = len(rows)
        rows.append({"row_id": row, "kind": "midi", "instrument_id": instrument, "musical_role": role})
        clips.append({"clip_id": f"take-{role}", "row_id": row, "kind": "midi", "start_beat": 0,
                      "length_beats": length, "note_count": len(notes), "midi_notes": notes})

    report = {"case": case.name, "request": case.request, "take": take, "provider": provider, "tempo_bpm": case.tempo,
              "key": case.key, "beats": length, "valid": error is None, "error": error,
              "latency_seconds": round(time.monotonic() - started, 3), "generated": created, "parts": parts}
    _save(report_path, report)
    print(f"{case.name} {take} {provider}: {'valid' if report['valid'] else error}", flush=True)
    return report


class MatrixUsage(UsageCallback):
    """Share one budget and retain the actual model receipts by concurrent take."""

    def __init__(self, budget_usd: float):
        super().__init__(get_registry(), run_id=None, user_id=None, role="composer", budget_usd=budget_usd, persist=False)
        self.receipts: dict[str, list[dict[str, Any]]] = {}
        self.calls: dict[Any, tuple[str, float]] = {}

    async def _reserve(self, serialized, kwargs, run_id, prompt_tokens, sizes) -> None:
        await super()._reserve(serialized, kwargs, run_id, prompt_tokens, sizes)
        self.calls[run_id] = (_active_take.get(), time.monotonic())

    async def on_llm_end(self, response, *, run_id, **kwargs) -> None:
        from ...llm.usage import _extract_usage, _refine_model_ref

        entry, self_call = self._starts.get(run_id), self.calls.pop(run_id, None)
        if entry is not None and self_call is not None:
            take, started = self_call
            self.receipts.setdefault(take, []).append({"model": _refine_model_ref(response, entry[1]),
                                                       "seconds": round(time.monotonic() - started, 3),
                                                       **_extract_usage(response)})
        await super().on_llm_end(response, run_id=run_id, **kwargs)

    async def on_llm_error(self, error, *, run_id, **kwargs) -> None:
        entry, self_call = self._starts.get(run_id), self.calls.pop(run_id, None)
        if entry is not None and self_call is not None:
            take, started = self_call
            self.receipts.setdefault(take, []).append({"model": entry[1], "seconds": round(time.monotonic() - started, 3),
                                                       "error": type(error).__name__})
        await super().on_llm_error(error, run_id=run_id, **kwargs)


async def generate(directory: Path, budget_usd: float, take_count: int, only: list[str]) -> None:
    if not get_settings().is_local or len(get_registry().candidates_for("composer")) != 1:
        raise ValueError("Run locally with one resolved Composer model for both arms.")
    model = get_registry().candidates_for("composer")[0]
    if model not in get_registry().pricing:
        raise ValueError("Configure pricing for the Composer model before running a live comparison.")
    await asyncio.to_thread(directory.mkdir, parents=True, exist_ok=False)
    attempts = directory / "takes"
    attempts.mkdir()
    budget = MatrixUsage(budget_usd)
    slots = asyncio.Semaphore(5)
    cases = [case for case in CASES if not only or case.name in only]

    async def one(case: Case, take: int, provider: str) -> dict[str, Any]:
        async with slots:
            key = f"{case.name}-{take}-{provider}"
            reset = _active_take.set(key)
            try:
                result = await _take(case, take, provider, budget, attempts)
                result["model_calls"] = budget.receipts.pop(key, [])
                _save(attempts / f"{case.name}-{take}-{provider}.json", result)
                return result
            finally:
                _active_take.reset(reset)

    all_reports = await asyncio.gather(*(one(case, take, provider)
                                        for take in range(1, take_count + 1) for case in cases for provider in _PROVIDERS))
    _save(directory / "generation-report.json", {"model": model, "budget_usd": budget_usd, "calls": budget.totals.calls,
                                                "usage": budget.totals.to_json(), "takes": all_reports})
    for take in range(1, take_count + 1):
        run = directory / f"take-{take}"
        run.mkdir()
        manifest, answer = [], []
        for index, case in enumerate(cases, 1):
            pair = f"native-{index:02d}"
            arms = [item for item in all_reports if item["case"] == case.name and item["take"] == take]
            if len(arms) != 2 or not all(item["valid"] for item in arms):
                continue
            random.Random(take * 1024 + index).shuffle(arms)
            key = {"pair": pair, "brief": case.request}
            for side, arm in zip("AB", arms, strict=True):
                key[side] = arm["provider"]
                manifest.append({"id": f"{pair}-{side}", "beats": arm["beats"], "tempo_bpm": arm["tempo_bpm"],
                                 "project_key": arm["key"], "parts": arm["parts"]})
            answer.append(key)
        _save(run / "native-render-input.json", manifest)
        _save(run / "native-answer-key.json", answer)
        _save(run / "native-listening-sheet.json", blank_pairs(answer))


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--budget-usd", type=float, required=True, help="Authorize this live run with an estimated USD cap.")
    parser.add_argument("--takes", type=int, choices=(1, 2, 3), default=2)
    parser.add_argument("--case", action="append", choices=[case.name for case in CASES], default=[])
    args = parser.parse_args()
    if not 0 < args.budget_usd <= 2:
        parser.error("Choose an explicit estimated budget up to USD 2.")
    asyncio.run(generate(args.directory, args.budget_usd, args.takes, args.case))


if __name__ == "__main__":
    main()
