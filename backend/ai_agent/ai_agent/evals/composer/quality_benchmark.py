"""Run the Composer quality corpus without hosted inference and write auditable reports."""
from __future__ import annotations

import argparse
import asyncio
import hashlib
import json
import platform
import subprocess
import time
from collections import Counter
from pathlib import Path
from typing import Any

from langgraph.checkpoint.memory import MemorySaver

from ...bridge import relay
from ...bridge.daw_bridge import BridgeError, Command, DawBridge
from ...composer.graph import realize_commands
from ...composer.models import MidiNote
from ...composer.render import drum_lane_pitches
from ...composer.section_evaluation import section_review
from ...composer.validate import validate_notes
from ...config import get_settings
from ...contracts import get_contracts
from ...graphs.dispatch import JobContext, JobOutcome
from ...graphs.goal.graph import resume_goal, run_goal
from .quality_corpus import CORPUS, EDIT_TARGET, Case, build_plan, editor_fixture, load_corpus


async def _editor_loop(daw, redis, session: str, frames: list[dict[str, Any]], ready: asyncio.Event) -> None:
    async with redis.pubsub() as queue:
        await queue.subscribe(relay.session_channel(session))
        ready.set()
        while True:
            message = await queue.get_message(ignore_subscribe_messages=True, timeout=.05)
            if not message:
                continue
            frame = json.loads(message["data"])
            frames.append(frame)
            reply = daw.handle_frame(frame)
            if reply is not None:
                if reply["type"] == "command.result":
                    await relay.set_digest(redis, session, reply["state_digest"])
                if not await relay.publish_reply(redis, reply):
                    raise RuntimeError("The benchmark editor could not return its receipt.")


async def _edit(case: Case, ctx: JobContext, authored: list[dict[str, Any]]) -> JobOutcome:
    bridge = ctx.bridge
    snapshot = await bridge.snapshot("essential")

    async def notes(identifier: str) -> Any:
        return await bridge.query("clip.notes", {"clip_id": identifier})

    commands, error = await realize_commands(
        [{"name": "compose", "args": {"clip_id": "target", "role": EDIT_TARGET[case.layout], "operation": "humanize",
                                     "seed": case.seed, "performance": {"velocity_curve": "crescendo"}}}],
        snapshot=snapshot, manifest=ctx.manifest, user_text=case.prompt, digest=snapshot["state_digest"],
        run_id=ctx.run_id, read_notes=notes, evidence=authored,
    )
    if error:
        return JobOutcome(text=error, details={"status": "blocked"})
    batch = await bridge.batch([Command(item["name"], item["args"]) for item in commands],
                               expected_state_digest=snapshot["state_digest"], label="Approved benchmark clip edit",
                               already_confirmed=True)
    return JobOutcome(text="Controlled edit", receipts=batch.receipts,
                      details={"status": "completed" if batch.ok else "blocked", "approved": True})


def _composition_checks(case: Case, approved, project, before_clips, before_rows, manifest) -> dict[str, Any]:
    errors: list[dict[str, Any]] = []
    source = {"preserved_clips": [], "target_changed": None}
    role_by_row = {}
    received_roles = {}
    records = []
    if approved:
        names = {item["row_name"]: item for item in approved["rows"]}
        role_by_row = {row.row_id: names[row.name]["role"] for row in project.rows.values() if row.name in names}
        catalog = {item["instrument_id"]: item for item in manifest["instruments"]}
        for item in approved["sections"]:
            left = (item["start_bar"] - 1) * case.bar
            right = left + item["length_bars"] * case.bar
            record = {**item, "start_beat": left, "expected_tracks": [p["row_name"] for p in item["parts"]],
                      "tracks": {}, "kick_pitches": {}}
            for part in item["parts"]:
                name, role = part["row_name"], part["role"]
                rows = [row for row in project.rows.values() if row.name == name]
                clips = [clip for row in rows for clip in project.clips_on_row(row.row_id)
                         if left <= clip.start_beat < right and clip.clip_id not in before_clips]
                resolved = sorted(clips, key=lambda clip: clip.start_beat)
                if (not resolved or abs(resolved[0].start_beat - left) > .002
                        or abs(resolved[-1].start_beat + resolved[-1].length_beats - right) > .002
                        or any(abs(a.start_beat + a.length_beats - b.start_beat) > .002 for a, b in zip(resolved, resolved[1:], strict=False))):
                    errors.append({"code": "missing_required_part", "section": item["name"], "track": name})
                    continue
                notes = [MidiNote.model_validate({**note.to_json(), "start_beat": note.start_beat + clip.start_beat - left})
                         for clip in resolved for note in clip.notes]
                record["tracks"][name] = (role, notes)
                preset = names[name].get("instrument_id")
                if not preset or any(clip.instrument_id != preset for clip in resolved):
                    errors.append({"code": "instrument_mapping", "track": name, "section": item["name"]})
                if role == "drums":
                    kick = drum_lane_pitches(catalog.get(preset)).get("kick")
                    if kick is not None:
                        record["kick_pitches"][name] = [kick]
                received_roles[name] = preset
            records.append(record)
    for identifier, before in before_clips.items():
        live = project.clips.get(identifier)
        current = live.to_json(True) if live else None
        if case.scope == "target_velocity" and identifier == "target" and current:
            old_midi, new_midi = before["midi_notes"], current["midi_notes"]
            source["target_changed"] = old_midi != new_midi
            if (not source["target_changed"] or {**current, "midi_notes": old_midi} != before or
                    [{k: v for k, v in note.items() if k != "velocity"} for note in new_midi] !=
                    [{k: v for k, v in note.items() if k != "velocity"} for note in old_midi]):
                errors.append({"code": "protected_content_changed", "clip": identifier, "scope": "velocity_only"})
        elif before == current:
            source["preserved_clips"].append(identifier)
        else:
            errors.append({"code": "protected_content_changed", "clip": identifier})
    if any(not project.rows.get(row) or project.rows[row].to_json() != old for row, old in before_rows.items()):
        errors.append({"code": "protected_content_changed", "scope": "source_rows"})
    if case.scope == "target_velocity" and (source["target_changed"] is not True or set(project.clips) != set(before_clips)):
        errors.append({"code": "missing_required_part", "track": "target", "scope": "velocity_only"})
    if case.scope == "add_only" and any(project.clips[key].row_id in before_rows for key in project.clips.keys() - before_clips.keys()):
        errors.append({"code": "protected_content_changed", "scope": "new_rows_only"})

    instruments = {item["instrument_id"]: item for item in manifest["instruments"]}
    for clip in project.clips.values():
        if clip.clip_id in before_clips and clip.clip_id != "target":
            continue
        role = role_by_row.get(clip.row_id, EDIT_TARGET.get(case.layout, "melody"))
        instrument = instruments.get(clip.instrument_id)
        verdict = validate_notes([note.to_json() for note in clip.notes],
                                 {"role": role, "project": case.project, "density": "high",
                                  "target": {"destination": {}, "length_bars": clip.length_beats / case.bar},
                                  "source": {"length_beats": clip.length_beats}},
                                 manifest, instrument, pitched=role != "drums")
        if not instrument or not verdict.ok:
            code = "out_of_range" if any("range" in err for err in verdict.errors) else "invalid_note"
            errors.append({"code": code, "clip": clip.clip_id, "reasons": verdict.errors})
    duration = project.length_beats() * 60 / project.tempo_bpm
    if not case.duration_seconds[0] <= duration <= case.duration_seconds[1]:
        errors.append({"code": "wrong_duration", "actual_seconds": duration, "expected_seconds": case.duration_seconds})
    arrangement = section_review(records, case.project, 4) if records else None
    return {"hard_failures": errors, "source": source, "duration_seconds": duration, "selected_instruments": received_roles,
            "arrangement": arrangement}


async def run_case(case: Case, defaults: dict[str, Any]) -> dict[str, Any]:
    from fakeredis.aioredis import FakeRedis

    daw = editor_fixture(case)
    manifest = daw.manifest()
    if case.scope == "add_only":
        # Additive benchmark jobs authorize new rows and clips only. Negotiate
        # out global adjustments instead of masking changed source rows.
        manifest["commands"] = [command for command in manifest["commands"] if command not in {"mix.apply_goal", "row.adjust_gain_db"}]
    before_clips = {key: item.to_json(True) for key, item in daw.project.clips.items()}
    before_rows = {key: item.to_json() for key, item in daw.project.rows.items()}
    before_revision = daw.project.state_digest()
    frames: list[dict[str, Any]] = []
    authored: list[dict[str, Any]] = []
    started = time.monotonic()
    approved = None
    planner_calls = 0

    def planner(_request):
        nonlocal planner_calls
        planner_calls += 1
        return build_plan(case)

    # The live goal graph uses the configured provider when no writer was
    # injected. The offline CLI fixes it to rules even if .env sets a model.
    settings = get_settings()
    saved_provider = settings.composer_provider
    settings.composer_provider = "rules"
    try:
        async with FakeRedis() as redis:
            session = f"quality:{case.id}"
            ready = asyncio.Event()
            worker = asyncio.create_task(_editor_loop(daw, redis, session, frames, ready))
            try:
                await asyncio.wait_for(ready.wait(), 3.)
                await relay.set_run_session(redis, case.id, session)
                async with (DawBridge(redis, session, case.id, get_contracts(), command_timeout=3, query_timeout=3,
                                      job_timeout=5, manifest=manifest) as bridge,
                            asyncio.timeout(defaults["max_seconds"])):
                    job = JobContext(case.id, session, "benchmark", case.id, "goal", "en", "producer", manifest,
                                     {"text": case.prompt, "ask_via_agent": True,
                                      "produce": {"kind": "new_song", "genre": case.genre}},
                                     bridge=bridge, meta={"checkpointer": MemorySaver(), "planner": planner, "persist_usage": False,
                                           "disable_tracing": True})
                    if case.scope == "target_velocity":
                        outcome = await _edit(case, job, authored)
                    else:
                        paused = await run_goal(job)
                        if paused.waiting_user:
                            approved = paused.details["question"]["plan"]
                            if daw.project.state_digest() != before_revision or daw.applied_batches:
                                raise RuntimeError("A benchmark plan mutated the project before simulated approval.")
                            job.payload["answer"] = {"kind": "option", "option_id": "approve"}
                            outcome = await resume_goal(job)
                        else:
                            outcome = paused
            except TimeoutError:
                outcome = JobOutcome(text="Benchmark deadline", details={"status": "budget_exhausted"})
            except BridgeError as error:
                outcome = JobOutcome(text=f"{error.code}: {error.message}", details={"status": "blocked"})
            finally:
                if worker.done():
                    worker.result()
                worker.cancel()
                await asyncio.gather(worker, return_exceptions=True)
    finally:
        settings.composer_provider = saved_provider

    elapsed = time.monotonic() - started
    checks = _composition_checks(case, approved, daw.project, before_clips, before_rows, manifest)
    failures = checks.pop("hard_failures")
    if case.scope != "target_velocity" and approved is None:
        failures.append({"code": "missing_required_part", "reason": "Plan was not approved", "detail": outcome.text[:300]})
    if case.scope != "target_velocity" and approved is not None:
        placement = outcome.details.get("arrangement_verification") or {}
        if not placement.get("complete"):
            failures.append({"code": "missing_required_part", "detail": outcome.text[:300]})
    batches = [frame for frame in frames if frame["type"] == "command.exec_batch"]
    results = [daw.applied_batches.get(frame["batch_id"]) for frame in batches]
    receipts = [{"batch_id": result["batch_id"], "ok": result["ok"], "revision": result["state_digest"],
                 "commands": [command["name"] for command in frame["commands"]]}
                for frame, result in zip(batches, results, strict=True) if result]
    if not results or any(result is None or not result["ok"] for result in results):
        failures.append({"code": "receipt_missing"})
    tools = Counter(frame["name"] for frame in frames if frame["type"] == "query.exec")
    tools.update(command["name"] for frame in batches for command in frame["commands"])
    if (elapsed > defaults["max_seconds"] or sum(tools.values()) > defaults["max_tool_calls"]
            or any(outcome.usage.get(field, 0) for field in ("input_tokens", "output_tokens", "cost_usd"))):
        failures.append({"code": "budget_exceeded"})
    final_revision = daw.project.state_digest()
    while daw.undo_stack:
        daw.undo()
    restored = daw.project.state_digest() == before_revision
    if not restored:
        failures.append({"code": "undo_mismatch"})
    music = outcome.details.get("music_evaluation") or {}
    arrangements = checks.get("arrangement") or {}
    warnings = [finding for section in arrangements.get("sections", []) for finding in section["findings"]]
    return {
        "id": case.id, "split": case.split, "scope": case.scope, "status": "failed" if failures else "passed",
        "project_revision": final_revision, "initial_revision": before_revision, "generation_seconds": round(elapsed, 4),
        "fixture": case.fixture, "prompt": case.prompt, "execution_budget": {key: value for key, value in defaults.items() if key.startswith("max_")},
        "evaluation_config": defaults["evaluation"], "expected_duration_seconds": case.duration_seconds,
        "structure": [{"function": section["function"], "length_bars": section["length_bars"],
                       "parts": [part["role"] for part in section["parts"]]} for section in (approved or {}).get("sections", [])],
        "render_seconds": None, "model_calls": 0, "scripted_planner_calls": planner_calls, "usage": outcome.usage,
        "tool_calls": dict(sorted(tools.items())), "hard_failures": failures, "soft_warnings": warnings,
        "symbolic": {"status": "evaluated", **checks, "parts": music.get("parts", authored)},
        "acoustic": {"status": "unavailable", "reason": "fake_editor_has_no_native_render"},
        "human": {"status": "pending"}, "receipts": receipts, "undo_restored": restored,
        "production_status": outcome.details.get("status"), "effective_edit_seed": case.seed if authored else None,
    }


def compare(previous: dict[str, Any], current: dict[str, Any]) -> dict[str, Any]:
    for field in ("benchmark_version", "corpus_sha256", "execution_config"):
        if previous[field] != current[field]:
            raise ValueError(f"Benchmarks use different {field}.")
    earlier = {row["id"]: row for row in previous["cases"]}
    later = {row["id"]: row for row in current["cases"]}
    if earlier.keys() != later.keys():
        raise ValueError("Benchmarks contain different case sets.")
    return {identifier: {"status": [earlier[identifier]["status"], later[identifier]["status"]],
                         "generation_seconds_delta": round(later[identifier]["generation_seconds"] -
                                                           earlier[identifier]["generation_seconds"], 4)}
            for identifier in sorted(earlier)}


def write_report(report: dict[str, Any], directory: Path) -> None:
    directory.mkdir(parents=True, exist_ok=True)
    (directory / "quality-report.json").write_text(json.dumps(report, indent=2, allow_nan=False) + "\n")
    text = ["# Composer quality benchmark", "", f"Commit `{report['git_sha']}`", "",
            "This run uses the scripted Goal planner and real deterministic Composer on a fake editor. Native audio and human evaluations are separate.", "",
            "| Case | Symbolic gate | Production state | Seconds | Hard failures |",
            "|---|---|---|---:|---|"]
    for case in report["cases"]:
        failures = ", ".join(dict.fromkeys(item["code"] for item in case["hard_failures"])) or "None"
        text.append(f"| {case['id']} | {case['status']} | {case['production_status']} | {case['generation_seconds']:.3f} | {failures} |")
    if evidence := report.get("soft_focus"):
        text.extend(["", "## Soft Focus", "",
                     f"Original symbolic failure reproduced: {evidence['expected_failures_reproduced']}.",
                     f"Controlled symbolic check passed: {evidence['controlled_harmony_and_register_checks_passed']}."
                     " Independent listener ratings are pending.", ""])
        for arm in ("original", "controlled"):
            if acoustic := evidence[arm]["acoustic"].get("measurement"):
                text.append(f"- {arm.capitalize()} continuous native export measured {acoustic['lufs']:.1f} LUFS "
                            f"and {acoustic['true_peak_dbtp']:.1f} dBTP for {acoustic['duration_seconds']:g} seconds.")
    (directory / "quality-report.md").write_text("\n".join(text) + "\n")


async def run(args) -> int:
    version, config, cases = load_corpus()
    selected = [case for case in cases if args.split == "all" or case.split == args.split]
    if args.smoke:
        smoke_ids = {"background-01", "cinematic-02", "electronic-01", "chill-01", "existing-01", "existing-05"}
        selected = [case for case in selected if case.id in smoke_ids]
    if not selected:
        raise ValueError("No matching benchmark cases.")
    counts = Counter()
    results = []
    for case in selected:
        result = await run_case(case, config)
        results.append(result)
        counts[result["status"]] += 1
    report = {"benchmark_version": version, "corpus_sha256": hashlib.sha256(CORPUS.read_bytes()).hexdigest(),
              "git_sha": (await asyncio.to_thread(subprocess.check_output, ["git", "rev-parse", "HEAD"], text=True)).strip(),
              "git_dirty": bool(await asyncio.to_thread(subprocess.check_output, ["git", "status", "--porcelain", "--untracked-files=no"], text=True)),
              "agent_version": "unified-v4-goal", "composer_version": "song-blueprint", "execution_config": config,
              "environment": {"platform": platform.platform(), "python": platform.python_version(), "editor": "FakeDaw"},
              "estimated_cost_pricing": {"source": "No hosted model calls", "currency": "USD", "estimated_total": 0.},
              "summary": dict(counts), "cases": results}
    if args.soft_focus:
        from .soft_focus import compare_fixture

        evidence = await asyncio.to_thread(compare_fixture, args.soft_focus)
        report["soft_focus"] = evidence
        if not (evidence["expected_failures_reproduced"] and evidence["controlled_harmony_and_register_checks_passed"]):
            counts["failed"] += 1
            report["summary"] = dict(counts)
    if args.compare:
        report["comparison"] = compare(json.loads(args.compare.read_text()), report)
    write_report(report, args.output)
    print(json.dumps(report["summary"], sort_keys=True))
    return 1 if counts["failed"] else 0


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--split", choices=("all", "development", "held_out"), default="all")
    parser.add_argument("--smoke", action="store_true")
    parser.add_argument("--soft-focus", type=Path, help="Optional local directory with the two disposable Soft Focus fixtures")
    parser.add_argument("--compare", type=Path, help="The earlier comparable quality-report.json")
    raise SystemExit(asyncio.run(run(parser.parse_args())))


if __name__ == "__main__":
    main()
