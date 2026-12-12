"""Generate matched Produce projects using a configured model and a bounded budget."""
from __future__ import annotations

import argparse
import asyncio
import copy
import json
import os
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from langgraph.checkpoint.memory import MemorySaver

from ...bridge import relay
from ...bridge.daw_bridge import BridgeError, DawBridge
from ...config import get_settings
from ...contracts import get_contracts
from ...graphs.dispatch import JobContext
from ...graphs.goal.graph import resume_goal, run_goal
from ...llm.registry import get_registry
from .direct_midi_benchmark import MatrixUsage, _active_take
from .quality_benchmark import _editor_loop

PIANO = "sfz.vsco.upright_piano"
DRUMS = "sfz.virtuosity.mixroom_drum_kit"
BASS = "mixroom.mellow_sub"
PAD = "mixroom.sarah_harmonic"
PLUCK = "mixroom.gentle_pluck"
KIT = "sfz.lmms.electronic_drum_kit"


@dataclass(frozen=True)
class Case:
    key: str
    request: str
    tempo: int
    genre: str
    intended_use: str
    palette: tuple[tuple[str, str], ...]
    bars: tuple[int, ...]
    reference: bool = False


CASES = (
    Case("vlog", "Make two minutes of warm, relaxing background music for spoken YouTube narration. Leave space for voice.",
         96, "lofi", "background", (("chords", PIANO), ("bass", BASS), ("drums", DRUMS), ("melody", PLUCK)), (8, 8, 8, 8, 8, 8)),
    Case("cinematic", "Make a one-minute cinematic instrumental. Start with restrained piano, lift into a string-like swell, and resolve quietly.",
         80, "cinematic", "featured", (("chords", PIANO), ("melody", PIANO), ("pad", PAD)), (4, 8, 4, 4)),
    Case("piano", "Write a warm acoustic piano arrangement with a theme, a related answer, and a tender final cadence.",
         80, "ambient", "featured", (("chords", PIANO), ("melody", PIANO)), (4, 4, 4)),
    Case("lofi", "Create a relaxed lo-fi instrumental with a natural drum groove, offbeat ghost notes, and room for the piano.",
         84, "lofi", "featured", (("chords", PIANO), ("bass", BASS), ("drums", DRUMS)), (4, 8, 8, 4)),
    Case("electronic", "Write a catchy electronic instrumental. Establish a short hook and bass groove, thin it out, then return with a variation.",
         128, "house", "featured", (("chords", "mixroom.house_organ"), ("bass", "mixroom.duck_synth"), ("drums", KIT), ("melody", PLUCK)), (4, 8, 8, 8, 4)),
    Case("ambient", "Produce a sparse ambient composition with a gently evolving texture, long gaps, and a soft ending.",
         72, "ambient", "background", (("chords", PIANO), ("pad", PAD)), (4, 4, 4)),
    Case("jingle", "Arrange the public-domain Jingle Bells chorus. Keep its melody recognizable and give it a clear ending.",
         120, "pop", "featured", (("melody", PIANO), ("chords", PIANO), ("bass", BASS)), (8, 8)),
    Case("reference", "Add quiet complementary chords and bass under the existing melody. Preserve the original clip and its note events.",
         96, "lofi", "accompaniment", (("chords", "mixroom.fm_keys"), ("bass", BASS)), (4, 4), True),
)
_NAMES = {"chords": "Keys", "bass": "Bass", "drums": "Drums", "melody": "Theme", "pad": "Texture"}
_SOURCE = ((0., 64), (1.5, 67), (3., 69), (4., 64), (6.5, 60), (8., 64),
           (9.5, 67), (12., 65), (14., 62), (15., 59), (16., 60), (18., 67),
           (20., 69), (22., 64), (24., 67), (26.5, 64), (29., 62), (30., 60))


def matched_plan(case: Case) -> dict[str, Any]:
    """Supply the same form, harmonic timeline and palette to each provider."""
    rows = [{"row_name": _NAMES[role], "role": role, "instrument_hint": instrument} for role, instrument in case.palette]
    sections: list[dict[str, Any]] = []
    at = 1
    base_chords = ["C", "Am", "F", "G"]
    contrast = ["Am", "Em", "F", "G"]
    ending = ["F", "Dm", "G7", "C"]
    source_bars = next(iter(case.bars[1:2]), 0)
    for index, bars in enumerate(case.bars):
        intro = index == 0 and len(case.bars) > 2
        final = index == len(case.bars) - 1
        core = index == (1 if len(case.bars) > 2 else 0)
        name = "Opening" if intro else "Ending" if final else "Main" if core else f"Development {index - 1}"
        chords = ending if final else contrast if index == 2 else base_chords
        parts = []
        for row in rows:
            role = row["role"]
            if (intro or final) and role == "drums":
                continue
            if intro and role == "bass":
                continue
            direction = {
                "drums": "Use the requested groove, phrase accents and small changes. For lo-fi use quiet hats and ghost notes.",
                "bass": "Support the chord changes and leave space around the drum accents.",
                "chords": "Use warm, separated voicings with room between attacks.",
                "melody": "Develop a recognizable motif with a related answer and space between phrases.",
                "pad": "Carry a distinct sustained texture through gaps in the piano.",
            }[role]
            if final:
                direction += " Thin the texture. Resolve gently and allow the final harmony to settle."
            part = {**row, "density": "med" if role == "drums" else "low", "notes_for_composer": direction}
            if index >= 3 and not final and bars == source_bars:
                part["reuse_from_section"] = "Main"
                if role == "melody":
                    part["reuse_variation"] = "phrase"
            parts.append(part)
        sections.append({"name": name, "function": "intro" if intro else "outro" if final else "chorus" if core else "bridge",
                         "start_bar": at, "length_bars": bars, "energy": .25 if intro or final else .62 if core else .43,
                         "parts": parts, "harmony": {"harmonic_rhythm_beats": 4,
                                                    "progression": [{"chord": chord} for chord in chords]}})
        at += bars
    return {"title": case.key, "project": {"key": "C", "scale": "major", "tempo_bpm": case.tempo,
                                          "meter": {"numerator": 4, "denominator": 4}},
            "style_tags": [case.genre], "rows": rows, "sections": sections,
            "blueprint": {"objective": case.request, "intended_use": case.intended_use, "phrase_bars": 4,
                          "theme": "A clear short motif and a related response",
                          "ending": "Thin the texture, resolve the last change to the tonic, and let it settle."}}


def editor_fixture(case: Case, identity: str):
    from fake_daw import FakeDaw
    from fake_daw.model import Clip, MidiNote, Project, Row

    project = Project(project_id=identity, tempo_bpm=case.tempo)
    if case.reference:
        row = Row(project.new_row_id(), "Source melody", "midi", PIANO, role_override="melody")
        project.rows[row.row_id] = row
        project.row_order.append(row.row_id)
        project.clips["reference"] = Clip(
            "reference", row.row_id, "midi", 0., 32., "Reference melody", instrument_id=PIANO,
            notes=[MidiNote(pitch, beat, min(.8, 32. - beat), .50 + index % 3 * .07)
                   for index, (beat, pitch) in enumerate(_SOURCE)],
        )
        project.selection = {"clip_ids": ["reference"], "row_ids": [row.row_id]}
    return FakeDaw(project, platform="macos", extra_commands=("project.set_key", "project.set_time_signature"))


async def generate_take(case: Case, identity: str, native_manifest: dict[str, Any], usage: MatrixUsage, *,
                        live_plan: bool = False) -> dict[str, Any]:
    from fakeredis.aioredis import FakeRedis

    started = time.monotonic()
    daw = editor_fixture(case, identity)
    original = daw.project.canonical()
    plan = None if live_plan else matched_plan(case)
    manifest = copy.deepcopy(native_manifest)
    # The in-memory editor never substitutes estimates for JUCE acceptance.
    manifest["commands"] = [name for name in manifest["commands"] if name not in {
        "mix.apply_goal", "row.adjust_gain_db", "project.set_master_gain_db",
    }]
    manifest["queries"] = [name for name in manifest["queries"] if name in {"project.snapshot", "clip.notes"}]
    manifest["renderers"] = []
    frames: list[dict[str, Any]] = []
    approved: dict[str, Any] = {}
    outcome: dict[str, Any] = {}
    description = ""
    async with FakeRedis() as redis:
        ready = asyncio.Event()
        worker = asyncio.create_task(_editor_loop(daw, redis, identity, frames, ready))
        try:
            await ready.wait()
            await relay.set_run_session(redis, identity, identity)
            async with (DawBridge(redis, identity, identity, get_contracts(), manifest=manifest, command_timeout=8,
                                  query_timeout=8, job_timeout=600) as bridge, asyncio.timeout(420.)):
                produce = {"kind": "new_song", "genre": case.genre, "intended_use": case.intended_use,
                           **({"reference_clip_ids": ["reference"]} if case.reference else {})}
                if live_plan:
                    produce["length_seconds"] = 240 * sum(case.bars) / case.tempo
                job = JobContext(identity, identity, "local-benchmark", identity, "goal", "en", "producer", manifest,
                                 {"text": case.request, "ask_via_agent": True, "produce": produce,
                                  "selection": daw.project.selection}, bridge=bridge,
                                 meta={"checkpointer": MemorySaver(), **({"planner": lambda _: plan} if plan is not None else {}),
                                       "usage": usage,
                                       "persist_usage": False, "disable_tracing": True})
                result = await run_goal(job)
                if result.waiting_user:
                    if daw.applied_batches:
                        raise RuntimeError("The editor changed before benchmark approval.")
                    approved = result.details["question"]["plan"]
                    job.payload["answer"] = {"kind": "option", "option_id": "approve"}
                    result = await resume_goal(job)
                outcome, description = result.details or {}, result.text
        except (TimeoutError, BridgeError) as exc:
            outcome = {"status": "blocked", "failure": type(exc).__name__}
            description = str(exc)
        finally:
            worker.cancel()
            await asyncio.gather(worker, return_exceptions=True)
    project = daw.project.canonical()
    retained = [clip for clip in project["clips"] if clip["clip_id"] == "reference"]
    source_preserved = not case.reference or (retained == original["clips"] and project["rows"][:1] == original["rows"])
    provider = get_settings().composer_provider
    parts = (outcome.get("music_evaluation") or {}).get("parts", [])
    return {"case": case.key, "purpose": case.request, "provider": provider, "approved": approved, "result": outcome,
            "message": description, "project": project, "seconds": round(time.monotonic() - started, 3),
            "confirmed_batches": len(daw.applied_batches), "reference_preserved": source_preserved,
            "actual_providers": sorted({part["provider"] for part in parts})}


async def run(args: argparse.Namespace) -> None:
    from fake_daw import catalog

    manifest = json.loads(args.manifest.read_text())
    catalog.INSTRUMENTS = manifest["instruments"]
    registry = get_registry()
    models = registry.candidates_for("composer")
    if models != ["openai:gpt-6-luna"] or any(model not in registry.pricing for model in models):
        raise SystemExit("Select the configured and priced GPT-6 Luna Composer for this matched fixture.")
    if not get_settings().is_local or not os.environ.get("OPENAI_API_KEY"):
        raise SystemExit("A configured local OpenAI development environment is required.")
    args.output.mkdir(parents=True, exist_ok=False)
    usage = MatrixUsage(args.budget_usd)
    slots = asyncio.Semaphore(args.parallel)

    async def one(case: Case, take: int) -> dict[str, Any]:
        async with slots:
            identity = f"{args.arm}-{case.key}-{take}"
            scope = _active_take.set(identity)
            try:
                result = await generate_take(case, identity, manifest, usage, live_plan=args.live_plan)
            except Exception as exc:
                result = {"case": case.key, "result": {"status": "failed", "failure": type(exc).__name__},
                          "message": str(exc)[:500]}
            finally:
                _active_take.reset(scope)
            result.update(arm=args.arm, id=identity, take=take, model_calls=usage.receipts.pop(identity, []))
            (args.output / f"{identity}.json").write_text(json.dumps(result, indent=2, allow_nan=False) + "\n")
            print(identity, result["result"].get("status"), result.get("actual_providers"), flush=True)
            return result

    cases = [case for case in CASES if not args.case or case.key in args.case]
    results = await asyncio.gather(*(one(case, take) for take in range(1, args.takes + 1) for case in cases))
    (args.output / "generation-report.json").write_text(json.dumps({
        "budget_usd": args.budget_usd, "usage": usage.totals.to_json(), "attempts": len(results),
        "source_revision": args.revision, "model": models[0],
    }, indent=2) + "\n")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--arm", choices=("a", "b", "c"), required=True)
    parser.add_argument("--budget-usd", type=float, required=True)
    parser.add_argument("--revision", required=True)
    parser.add_argument("--takes", type=int, choices=(1, 2, 3), default=2)
    parser.add_argument("--parallel", type=int, choices=(1, 2, 3), default=2)
    parser.add_argument("--case", choices=[c.key for c in CASES], action="append")
    parser.add_argument("--live-plan", action="store_true", help="Call the live planner for an additional qualitative run.")
    args = parser.parse_args()
    if not 0 < args.budget_usd <= 10:
        parser.error("Supply an explicitly authorized estimated cap between $0 and $10.")
    asyncio.run(run(args))


if __name__ == "__main__":
    main()
