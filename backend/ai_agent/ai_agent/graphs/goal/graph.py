"""Goal graph (PLAN.md §3.5).

    START → load_context → feasibility → build_plan → approve
          → setup → composition → arrangement → mix → master → review → finalize → END

Composition writes one part per section and role, drums before bass before
chords. Each new row is created by one clip; later clips on that row are
applied after the row exists. A section marked reuse_from_section is copied
in the arrangement step. Mix and master then measure the project and
apply one mix goal toward the genre targets. The review compares that preview
with the targets.

An improve run plans changes to the open song instead: the improve planner
picks clips to rewrite from their own notes and a tempo, and mix and master
follow. Without that planner it mixes and masters what's there.
"""
from __future__ import annotations

import asyncio
import inspect
import json
import math
import re
import time
from collections.abc import Awaitable, Callable
from dataclasses import dataclass, field
from itertools import pairwise
from typing import Any, TypedDict

from langchain_core.runnables import RunnableConfig
from langgraph.config import get_config
from langgraph.graph import END, START, StateGraph
from langgraph.types import Command as GraphCommand
from langgraph.types import interrupt
from pydantic import BaseModel, Field

from ...bridge.daw_bridge import BridgeError, Command
from ...composer.blueprint import requested_song_use
from ...composer.brief import find_clip
from ...composer.context import describe_part
from ...composer.direct_midi import DraftResult, write_ensemble
from ...composer.graph import realize_commands
from ...composer.models import MidiNote
from ...composer.providers import ProviderError
from ...composer.render import drum_lane_pitches
from ...composer.rules_provider import vary
from ...composer.section_evaluation import section_review
from ...composer.source import IncompleteSource, note_limit, reference_window, source_notes
from ...composer.theory import beats_per_bar, project_key
from ...config import get_settings
from ...observability.logging import get_logger
from .. import dispatch
from ..common import interrupt_value, merge_usage, stable_id, stream_text
from .mix import (
    MAX_MASTER_PASSES,
    MAX_MIX_PASSES,
    background_gain_stage,
    background_limiter_stage,
    judge,
    level_commands,
    loudness_delta_db,
    master_commands,
    measure_window,
    measured_role_balance,
    mix_commands,
    song_faders,
)
from .plan import (
    COMPOSABLE,
    MAX_COMPOSE,
    arrangement_commands,
    assess,
    authored_section,
    batch_byte_limit,
    bind_embedded_rows,
    bind_song_instruments,
    composition_jobs,
    diff_plan,
    direct_song_plan,
    find_reuse_source,
    main_section,
    normalize_genre,
    normalize_improve,
    normalize_plan,
    normalize_scope,
    part_key,
    partition_embedded_rows,
    plan_decision,
    record_part_clips,
    reusable_clips,
    setup_commands,
    split_batches,
    verify_arrangement,
)
from .prompt import human_prompt, improve_human_prompt, improve_system_prompt, system_prompt
from .song_quality import critique, improves_finding, refinement_target

log = get_logger("goal")
MAX_REVISIONS = 3
MAX_PARALLEL_PARTS = 6
WrittenPart = tuple[dict[str, Any], list[dict[str, Any]], str | None, list[dict[str, Any]]]
_DONE_WORDS = {"setup": "setup", "composition": "parts", "arrangement": "arrangement", "mix": "mix"}
_APPROVE_OPTIONS = [
    {"option_id": "approve", "label": "Build it"},
    {"option_id": "edit", "label": "Change it"},
    {"option_id": "cancel", "label": "Cancel"},
]


class GoalState(TypedDict, total=False):
    plan_digest: str | None
    completion_status: str
    stopped_at: str | None
    user_text: str
    kind: str
    scope: str
    genre: str
    answers: list[Any]
    plan: dict[str, Any]
    revision_note: str
    revisions: int
    approved: bool
    rejected: bool
    stop: bool
    result_text: str
    summary: str
    receipts: list[dict[str, Any]]
    applied: list[str]
    made: dict[str, Any]
    review: str
    phase: str
    length_seconds: float
    intended_use: str | None
    reference_clip_ids: list[str]
    created_rows: list[int]
    skipped: list[str]
    reuse_skipped: list[str]
    music_evaluation: dict[str, Any]
    arrangement_verification: dict[str, Any]
    audio_verification: dict[str, Any]
    resume_missing: list[str] | None
    background_trims_db: dict[str, float]
    mix_next_pass: int
    master_next_pass: int


@dataclass
class PlanRequest:
    user_text: str
    genre: str
    snapshot: dict[str, Any]
    manifest: dict[str, Any]
    revision: str = ""
    errors: list[str] = field(default_factory=list)
    tier: str = "producer"
    run_id: str = ""
    user_id: str = ""
    length_seconds: float | None = None
    usage: Any = None
    intended_use: str | None = None
    reference_clip_ids: tuple[str, ...] = ()
    direct_song: bool = False


@dataclass
class ImproveRequest:
    user_text: str
    genre: str
    scope: str
    snapshot: dict[str, Any]
    analysis: dict[str, Any]
    fallback: dict[str, Any]
    manifest: dict[str, Any]
    revision: str = ""
    errors: list[str] = field(default_factory=list)
    tier: str = "producer"
    run_id: str = ""
    user_id: str = ""
    usage: Any = None


class PlanDraft(BaseModel):
    """Lowest-common-denominator structured output. The plan itself is a JSON string."""

    plan_json: str = Field(description="JSON object with title, project, sections, and summary.")
    summary: str = Field(max_length=600)


class ImproveDraft(BaseModel):
    plan_json: str = Field(description="JSON object with summary, analysis_summary, tempo_bpm, style_tags, and changes.")
    summary: str = Field(max_length=600)


def _cfg() -> dict[str, Any]:
    return get_config().get("configurable") or {}


async def load_context(state: GoalState) -> dict[str, Any]:
    cfg = _cfg()
    ctx: dispatch.JobContext = cfg["ctx"]
    bridge = cfg["bridge"]
    await bridge.status("running", mode="goal", phase="load_context", progress=0.1, message="Looking at the project")
    text = state.get("user_text") or ctx.payload.get("text") or ""
    supplied = ctx.payload.get("produce")
    produce = supplied if isinstance(supplied, dict) else {}
    kind = produce.get("kind") if produce.get("kind") in ("new_song", "improve") else "new_song"
    update: dict[str, Any] = {
        "user_text": text,
        "kind": kind,
        "scope": normalize_scope(produce.get("scope")),
        "genre": normalize_genre(produce.get("genre")),
        "phase": "load_context",
    }
    intent = requested_song_use(produce.get("intended_use"), str(ctx.payload.get("produce_original_request") or text))
    update["intended_use"] = intent or requested_song_use(None, text)
    selection = ctx.payload.get("selection") or {}
    references = produce.get("reference_clip_ids") or (
        selection.get("clip_ids") if isinstance(selection, dict) and intent == "accompaniment" else None
    )
    update["reference_clip_ids"] = list(dict.fromkeys(
        item for item in references if isinstance(item, str) and 0 < len(item) <= 160
    )) if isinstance(references, list) else []
    length = produce.get("length_seconds")
    if length is None and kind == "new_song":
        durations = {float(value) * (60 if unit.lower().startswith("m") else 1)
                     for value, unit in re.findall(r"(?<!\w)(\d{1,4}(?:\.\d+)?)\s*(minutes?|mins?|minits?|seconds?|secs?)\b",
                                                   text, re.IGNORECASE)}
        if len(durations) == 1:
            length = durations.pop()
    if isinstance(length, (int, float)) and not isinstance(length, bool) and 0 < length <= 1200:
        update["length_seconds"] = float(length)
    return update


def _improving(state: GoalState) -> bool:
    """The caller says new_song or improve. A run that doesn't say builds a new song."""
    return state.get("kind") == "improve"


async def feasibility(state: GoalState) -> dict[str, Any]:
    ctx: dispatch.JobContext = _cfg()["ctx"]
    commands = set(ctx.manifest.get("commands") or [])
    if _improving(state):
        if "mix.apply_goal" not in commands:
            message = "This device cannot apply a mix goal, so I didn't change the project."
            return {"stop": True, "result_text": message, "summary": message, "phase": "feasibility"}
        return {"phase": "feasibility"}
    if "midi.create_clip" not in commands:
        message = "This device cannot insert MIDI, so I didn't build the song."
        return {"stop": True, "result_text": message, "summary": message, "phase": "feasibility"}
    return {"phase": "feasibility"}


async def build_plan(state: GoalState) -> dict[str, Any]:
    cfg = _cfg()
    ctx: dispatch.JobContext = cfg["ctx"]
    bridge = cfg["bridge"]
    await bridge.status("running", mode="goal", phase="build_plan", progress=0.3, message="Planning")
    snapshot = await bridge.snapshot("essential")
    revision = snapshot.get("state_digest")
    settings = get_settings()
    provider = "llm" if cfg.get("spec_writer") is not None else settings.composer_provider
    if provider == "direct_midi" and not settings.is_local:
        return {"stop": True, "result_text": "Direct MIDI is available only in local development.", "phase": "build_plan"}
    if _improving(state):
        plan = await _diff(state, ctx, snapshot, cfg.get("improver"))
        plan["composer_provider"] = provider
        plan["feasibility"] = assess(plan, ctx.manifest, snapshot)
        if not plan["feasibility"]["ok"]:
            text = " ".join(plan["feasibility"]["notes"]) or "I can't build that on this device, so I didn't change the project."
            return {"stop": True, "plan": plan, "result_text": text, "summary": text[:200], "phase": "build_plan"}
        return {"plan": plan, "plan_digest": revision, "approved": False, "rejected": False, "stop": False, "summary": plan["summary"][:200], "phase": "build_plan"}
    planner = cfg.get("planner") or model_planner
    errors: list[str] = []
    plan = None
    genre = state.get("genre") or ""
    direct_song = provider == "direct_midi"
    references = (state.get("reference_clip_ids") or []) if direct_song else []
    if direct_song and state.get("intended_use") == "accompaniment" and not references:
        return {"stop": True, "result_text": "Select the MIDI melody you want me to accompany, then ask again.", "phase": "build_plan"}
    if len(references) > 8 or any((find_clip(snapshot, clip_id) or {}).get("kind") != "midi" for clip_id in references):
        return {"stop": True, "result_text": "The plan needs up to eight available MIDI reference clips.", "phase": "build_plan"}
    for _ in range(2):
        if _over_budget(cfg.get("usage")):
            break
        request = PlanRequest(
            user_text=state.get("user_text") or "",
            genre=state.get("genre") or "",
            snapshot=snapshot,
            manifest=ctx.manifest,
            revision=state.get("revision_note") or "",
            errors=errors,
            tier=ctx.tier,
            run_id=ctx.run_id,
            user_id=ctx.user_id,
            length_seconds=state.get("length_seconds"),
            usage=cfg.get("usage"),
            intended_use=state.get("intended_use") if direct_song else None,
            reference_clip_ids=tuple(references),
            direct_song=direct_song,
        )
        try:
            raw = planner(request)
            if inspect.isawaitable(raw):
                raw = await raw
            parsed = _parse_plan(raw)
            if isinstance(raw, PlanDraft) and not isinstance(parsed.get("blueprint"), dict):
                background = bool(re.search(r"\b(background|vlog|underscor(?:e|ing))\b", request.user_text, re.IGNORECASE))
                parsed["blueprint"] = {"objective": request.user_text, "intended_use": "background" if background else "featured"}
            genre = request.genre or _planned_genre(parsed)
            plan, errors = normalize_plan(parsed, snapshot=snapshot, genre=genre, run_id=ctx.run_id,
                                          length_seconds=request.length_seconds, direct_song=direct_song,
                                          intended_use=request.intended_use, references=request.reference_clip_ids)
            if plan is not None:
                if direct_song and settings.composer_joint_core_enabled:
                    from .plan import qualify_development

                    plan["composer_workflow"] = "direct_song_v2"
                    if errors := qualify_development(plan):
                        plan = None
                        continue
                bind_song_instruments(plan, ctx.manifest, snapshot, user_request=request.user_text)
                plan["feasibility"] = assess(plan, ctx.manifest, snapshot)
                if not plan["feasibility"]["ok"]:
                    errors = plan["feasibility"]["notes"]
        except (TypeError, ValueError, json.JSONDecodeError) as exc:
            plan, errors = None, [str(exc)[:300]]
        if plan is not None and not errors:
            break
    if plan is None:
        text = ("I couldn't make a plan safely. " + " ".join(errors[:3])).strip()
        return {"stop": True, "plan": None, "result_text": text, "summary": text, "phase": "build_plan"}
    if not plan["feasibility"]["ok"]:
        text = " ".join(plan["feasibility"]["notes"]) or "I can't build that on this device, so I didn't change the project."
        return {"stop": True, "plan": plan, "genre": genre, "result_text": text, "summary": text[:200], "phase": "build_plan"}
    plan["composer_provider"] = provider
    if direct_song:
        plan["user_request"] = state.get("user_text", "")[:4000]
    return {"plan": plan, "plan_digest": revision, "genre": genre, "approved": False, "rejected": False, "stop": False, "summary": plan["summary"][:200], "phase": "build_plan"}


def _planned_genre(parsed: dict[str, Any]) -> str:
    """No style was given, so the planner chose one. Its first style tag names it."""
    tags = [str(tag) for tag in parsed.get("style_tags") or [] if str(tag).strip()]
    return normalize_genre(tags[0]) if tags else ""


async def approve(state: GoalState) -> dict[str, Any]:
    plan = state.get("plan") or {}
    answer = interrupt({
        "question_id": f"plan:{_cfg()['ctx'].run_id}:{int(state.get('revisions') or 0)}",
        "kind": "approve_plan",
        "phase": "approve",
        "prompt": plan.get("summary") or "Build this?",
        "options": _APPROVE_OPTIONS,
        "allow_free_text": True,
        "plan": plan,
    })
    decision, note = plan_decision(answer)
    if decision == "approved":
        cfg = _cfg()
        if state.get("plan_digest") != (await cfg["bridge"].snapshot("essential")).get("state_digest"):
            text = "The project changed after this plan was prepared. The plan needs to be reviewed again."
            return {"approved": False, "rejected": True, "stop": True, "result_text": text, "summary": text, "phase": "approve"}
        return {"approved": True, "rejected": False, "phase": "approve"}
    if decision == "edited" and int(state.get("revisions") or 0) < MAX_REVISIONS:
        return {"approved": False, "rejected": False, "revisions": int(state.get("revisions") or 0) + 1, "revision_note": note, "phase": "approve"}
    text = "Cancelled. I didn't change the project." if decision == "rejected" else f"I can revise a plan {MAX_REVISIONS} times, so I didn't build this one."
    return {"approved": False, "rejected": True, "stop": True, "result_text": text, "summary": text, "phase": "approve"}


def route_after_feasibility(state: GoalState) -> str:
    return "finalize" if state.get("stop") else "build_plan"


def route_after_plan(state: GoalState) -> str:
    return "finalize" if state.get("stop") or not state.get("plan") else "approve"


def route_after_approve(state: GoalState) -> str:
    if state.get("approved"):
        return "setup"
    if state.get("rejected") or state.get("stop"):
        return "finalize"
    return "build_plan"


async def setup(state: GoalState) -> dict[str, Any]:
    return await _phase(state, "setup", _setup_batch)


async def composition(state: GoalState) -> dict[str, Any]:
    return await _phase(state, "composition", _compose_batch)


async def arrangement(state: GoalState) -> dict[str, Any]:
    return await _phase(state, "arrangement", _arrange_batch)


async def mix(state: GoalState) -> dict[str, Any]:
    return await _phase(state, "mix", _mix_batch)


async def master(state: GoalState) -> dict[str, Any]:
    return await _phase(state, "master", _master_with_musical_review)


async def review(state: GoalState) -> dict[str, Any]:
    ctx: dispatch.JobContext = _cfg()["ctx"]
    review_text = (state.get("review") or "").strip()
    if review_text:
        await ctx.bridge.status("running", mode="goal", phase="review", progress=0.98, message="Summarizing verified results")
    return {"phase": "review", "review": review_text}


async def _phase(state: GoalState, name: str, build) -> dict[str, Any]:
    cfg = _cfg()
    ctx: dispatch.JobContext = cfg["ctx"]
    if await ctx.bridge.steering(ctx.meta.get("steering_seen") or []):
        text = "Paused production at a completed step to consider the user's updated instructions."
        return {"stop": True, "result_text": text, "summary": text, "phase": name}
    if await _cancelled(ctx):
        text = "Cancelled. I didn't finish the song."
        return {"stop": True, "result_text": text, "summary": text, "phase": name}
    if name == "setup" and _over_budget(cfg.get("usage")):
        text = "I stopped here so this run stays inside its budget."
        return {"stop": True, "result_text": text, "summary": text, "phase": name}
    plan = state.get("plan") or {}
    if (name in {"mix", "master"} and plan.get("kind") == "song" and direct_song_plan(plan)
            and not (state.get("arrangement_verification") or {}).get("complete")):
        text = "I couldn't verify the complete approved arrangement. I stopped before the mix and master."
        return {"stop": True, "result_text": text, "summary": text, "phase": name}
    try:
        extra = await build(state, ctx)
    except Exception as exc:
        if isinstance(exc, BridgeError) and exc.code == "unknown_outcome":
            raise
        log.warning("goal.phase_failed", phase=name, error=str(exc))
        if await _cancelled(ctx):
            done = [step for step in state.get("applied") or [] if step in _DONE_WORDS]
            kept = f" What I finished stays in the project: {', '.join(_DONE_WORDS[step] for step in done)}." if done else ""
            text = f"Stopped before the {name} step.{kept}"
            return {"stop": True, "result_text": text, "summary": text[:200], "phase": name}
        text = _sentence(f"I couldn't finish the {name} step, so I stopped. {exc}"[:400])
        text += await _remove_empty_rows(state, ctx)
        return {"stop": True, "result_text": text, "summary": text[:200], "phase": name}
    if extra.get("error"):
        text = _sentence(extra["error"])
        if not extra.get("hold_cleanup"):
            text += await _remove_empty_rows(state, ctx)
        return {"stop": True, "result_text": text, "summary": text[:200], "phase": name, "receipts": _join(state, extra.get("receipts")),
                "made": extra.get("made", state.get("made")), "skipped": extra.get("skipped", state.get("skipped")),
                "music_evaluation": extra.get("music_evaluation", state.get("music_evaluation")),
                "arrangement_verification": extra.get("arrangement_verification", state.get("arrangement_verification")),
                "reuse_skipped": extra.get("reuse_skipped", state.get("reuse_skipped")),
                "audio_verification": extra.get("audio_verification", state.get("audio_verification")),
                "background_trims_db": extra.get("background_trims_db", state.get("background_trims_db", {})),
                "mix_next_pass": extra.get("mix_next_pass", state.get("mix_next_pass", 0)),
                "master_next_pass": extra.get("master_next_pass", state.get("master_next_pass", 0))}
    applied = list(state.get("applied") or [])
    if extra.get("receipts"):
        applied.append(name)
    result = {"applied": applied, "receipts": _join(state, extra.get("receipts")), "made": extra.get("made", state.get("made")), "stop": False, "phase": name}
    if extra.get("review"):
        result["review"] = extra["review"]
    for key in ("created_rows", "skipped", "reuse_skipped", "music_evaluation", "arrangement_verification", "audio_verification",
                "background_trims_db", "mix_next_pass", "master_next_pass", "resume_missing"):
        if key in extra:
            result[key] = extra[key]
    return result


def _sentence(text: str) -> str:
    text = text.strip()
    return text if text.endswith((".", "!", "?")) else f"{text}."


async def _remove_empty_rows(state: GoalState, ctx: dispatch.JobContext) -> str:
    """After a failed step, delete the rows this run added that never got a clip."""
    created = set(state.get("created_rows") or [])
    if not created or "row.delete" not in set(ctx.manifest.get("commands") or []):
        return ""
    try:
        snapshot = await ctx.bridge.snapshot("essential")
        used = {clip.get("row_id") for clip in snapshot.get("clips") or [] if isinstance(clip, dict)}
        empty = [row["row_id"] for row in snapshot.get("rows") or [] if isinstance(row, dict) and row.get("row_id") in created and row["row_id"] not in used]
        if not empty:
            return ""
        commands = [{"name": "row.delete", "args": {"row_id": row_id}} for row_id in empty]
        _receipts, error = await _apply(ctx, commands, "Remove the empty rows", snapshot.get("state_digest"), "cleanup")
    except Exception as exc:
        if isinstance(exc, BridgeError) and exc.code == "unknown_outcome":
            raise
        log.warning("goal.cleanup_failed", error=str(exc))
        return ""
    return "" if error else " I removed the empty rows I had added."


async def _setup_batch(state: GoalState, ctx: dispatch.JobContext) -> dict[str, Any]:
    snapshot = await ctx.bridge.snapshot("essential")
    if snapshot.get("state_digest") != state.get("plan_digest"):
        return {"error": "The project changed after approval. Review the production plan again before applying it."}
    ctx.meta["goal_verified_revision"] = snapshot.get("state_digest")
    plan = state.get("plan") or {}
    feasibility = assess(plan, ctx.manifest, snapshot)
    if not feasibility["ok"]:
        return {"error": " ".join(feasibility["notes"])}
    commands = setup_commands(plan, snapshot, ctx.manifest)
    if commands:
        await ctx.bridge.status("running", mode="goal", phase="setup", progress=0.45, message="Setting up")
    receipts, error = await _apply(ctx, commands, "Set up the song", snapshot.get("state_digest"), "setup")
    key = next((command["args"] for command in commands if command["name"] == "project.set_key"), None)
    created = any(command["name"] == "row.create" for command in commands)
    if error or not (created or key):
        return {"receipts": receipts, "error": error}
    fresh = await ctx.bridge.snapshot("essential")
    created_rows = sorted(_row_ids(fresh) - _row_ids(snapshot)) if created else []
    if key and plan.get("blueprint"):
        project = fresh.get("project") or {}
        tonic, scale, known = project_key(project)
        if not known or project.get("key_source") == "estimate" or (tonic, scale) != (key["tonic"], key["mode"]):
            return {"receipts": receipts, "error": "The editor did not confirm the approved project key.", "created_rows": created_rows}
    return {"receipts": receipts, "error": None, "created_rows": created_rows}


def _row_ids(snapshot: dict[str, Any]) -> set[int]:
    return {row["row_id"] for row in snapshot.get("rows") or [] if isinstance(row, dict) and isinstance(row.get("row_id"), int)}


async def production_context(
    job: dict[str, Any], staged: list[dict[str, Any]], part_rows: dict[str, list[str]],
    core: dict[str, dict[str, Any]],
    read_part: Callable[[str, dict[str, Any]], Awaitable[dict[str, Any] | None]],
) -> tuple[list[dict[str, Any]], str | None]:
    role = job["role"]
    required_roles = set()
    if role != "drums" and role != "chords" and part_rows.get("chords"):
        required_roles.add("chords")
    if role == "bass" and part_rows.get("drums"):
        required_roles.add("drums")
    sections = {part["row_name"]: part for part in staged}
    required = {row for dependency in required_roles for row in part_rows[dependency]}
    if missing := sorted(required - sections.keys()):
        return [], f"Required same-section MIDI was unavailable for {', '.join(missing)}."
    context = [{**part, **({"required_reference": f"same-section {row}"} if row in required else {})}
               for row, part in sections.items()]
    if source := job.get("variation_source"):
        original = await read_part(source, job)
        if original is None:
            return [], f"Source MIDI for the phrase variation in {source} was unavailable."
        context.append({**original, "reference_only": True, "relationship": "develop_source_phrase",
                        "required_reference": f"{source} {job['row_name']}"})
    elif original := core.get(job["row_name"]):
        context.append({**original, "reference_only": True, "relationship": "develop_core_part"})
    core_roles = {"drums"} if role == "bass" else {"melody", "lead"} if role in {"chords", "pad", "arp"} else {"chords"}
    anchor = next((part for row, part in core.items() if row != job["row_name"] and part["role"] in core_roles), None)
    if anchor is not None:
        context.append({**anchor, "reference_only": True, "relationship": "complement_core_part"})
    return context, None


async def _committed_part_context(
    ctx: dispatch.JobContext, plan: dict[str, Any], made: dict[str, Any], snapshot: dict[str, Any],
    section_name: str, part: dict[str, Any], catalog: dict[str, Any], rows: dict[int, Any],
) -> dict[str, Any] | None:
    section = next(item for item in plan["sections"] if item["name"] == section_name)
    origin = find_reuse_source(plan, made, {**part, "reuse_from_section": section_name})
    bar = beats_per_bar(plan["project"]["meter"])
    start, length = (section["start_bar"] - 1) * bar, section["length_bars"] * bar
    segments = reusable_clips(origin, target_length=length, snapshot=snapshot, source_start=start)
    if not segments:
        return None

    async def read(clip_id: str) -> Any:
        return await ctx.bridge.query("clip.notes", {"clip_id": clip_id})

    notes = []
    try:
        for segment in segments:
            clip = find_clip(snapshot, segment["clip_id"])
            if clip is None:
                return None
            source = await source_notes(clip, read if "clip.notes" in (ctx.manifest.get("queries") or []) else None)
            notes.extend(note.model_copy(update={"start_beat": note.start_beat + segment["offset_beats"]}) for note in source)
    except IncompleteSource:
        return None
    if not notes:
        return None
    instrument = rows.get(segments[0]["row_id"])
    pitch = drum_lane_pitches(catalog.get(instrument or "")).get("kick") if part["role"] == "drums" else None
    return {"row_name": part["row_name"], **describe_part(
        notes, role=part["role"], start_beat=start, length_beats=length, project_window=(start, start + length),
        kick_pitches=frozenset({pitch}) if pitch is not None else frozenset(),
        detailed=True, exact_events=True, instrument_id=instrument,
    )}


def _part_notes(clips: list[dict[str, Any]], start: float) -> list[MidiNote]:
    return [MidiNote.model_validate({**note, "start_beat": note["start_beat"] + clip["start_beat"] - start})
            for clip in clips for note in clip["notes"]]


async def _refine_song(
    written: list[WrittenPart], plan: dict[str, Any], ctx: dispatch.JobContext, snapshot: dict[str, Any],
    contexts: dict[tuple[str, str], dict[str, Any]], provider: str,
) -> dict[str, Any]:
    usage = _cfg().get("usage")
    if _over_budget(usage) or await _cancelled(ctx):
        return {"status": "skipped", "reason": "run_stopping"}
    bar = beats_per_bar(plan["project"]["meter"])
    sections = []
    for section in plan["sections"]:
        tracks = {}
        for part in section["parts"]:
            source = section["name"] if part.get("reuse_variation") else part.get("reuse_from_section") or section["name"]
            item = contexts.get((source, part["row_name"]))
            if item and not item["note_events_truncated"]:
                tracks[part["row_name"]] = part["role"], [MidiNote.model_validate(note) for note in item["note_events"]]
        sections.append({**section, "start_beat": (section["start_bar"] - 1) * bar,
                         "tracks": tracks, "expected_tracks": [part["row_name"] for part in section["parts"]]})
    selected = refinement_target(sections, plan, main_section(plan)["name"])
    if selected is None:
        return {"status": "kept", "reason": "no_supported_finding"}
    section, finding, name = selected
    index = next((i for i, (job, _, _, _) in enumerate(written) if job["section"] == section["name"] and job["row_name"] == name), None)
    evidence = {"section": section["name"], "target": name, "finding": finding["code"]}
    if index is None:
        return {**evidence, "status": "kept", "reason": "part_already_committed"}
    job = written[index][0]
    proposal = await critique(finding, job, {key: section[key] for key in ("name", "function", "harmony", "length_bars")}, usage)
    if proposal is None or not proposal.revise or not proposal.direction.strip() or await _cancelled(ctx):
        return {**evidence, "status": "kept", "reason": "no_model_revision"}
    references = list(job["args"]["staged_parts"])
    references.append({**contexts[(section["name"], name)], "reference_only": True,
                       "relationship": "revise_target_part", "required_reference": f"original {name}"})
    revision = {**job, "args": {**job["args"], "staged_parts": references},
                "user_text": f"{job['user_text']} Targeted refinement: {proposal.direction}"}
    try:
        async with asyncio.timeout(30):
            candidate = await _one_part(revision, snapshot, ctx, None, provider)
    except TimeoutError:
        return {**evidence, "status": "kept", "reason": "candidate_deadline"}
    clips = [command["args"] for command in candidate[1] if command["name"] == "midi.create_clip"]
    if not candidate[2] and clips and improves_finding(section, plan, finding, name, _part_notes(clips, job["start_beat"])):
        written[index] = candidate
        return {**evidence, "status": "replaced", "reason": "resolved_symbolic_finding"}
    return {**evidence, "status": "kept", "reason": "candidate_did_not_resolve_finding"}


async def _compose_batch(state: GoalState, ctx: dispatch.JobContext) -> dict[str, Any]:
    snapshot = await ctx.bridge.snapshot("essential")
    if not snapshot.get("state_digest"):
        return {"receipts": [], "error": "A current project revision is required before writing parts."}
    plan = state.get("plan") or {}
    blueprint = plan.get("blueprint")
    direct_song = direct_song_plan(plan)
    jobs = composition_jobs(plan, snapshot)
    if len(jobs) > MAX_COMPOSE:
        return {"receipts": [], "error": "The approved checkpoint exceeds the production part limit. It needs a new plan."}
    if (remaining := state.get("resume_missing")) is not None:
        missing = set(remaining)
        jobs = [job for job in jobs if part_key(job["section"], job["role"], job["row_name"]) in missing]
    if not jobs:
        return {"receipts": []}
    total = len(jobs)
    await ctx.bridge.status("running", mode="goal", phase="composition", progress=0.6, message=f"Writing {total} parts")
    writer = _cfg().get("spec_writer") or ctx.meta.get("spec_writer")
    provider = plan.get("composer_provider") or ("llm" if writer is not None else get_settings().composer_provider)
    log.info("goal.composer_provider", provider=provider, plan_id=plan.get("plan_id"), creative_parts=total)
    gate = asyncio.Semaphore(MAX_PARALLEL_PARTS)
    finished = generated = 0

    async def checked(valid: bool) -> None:
        nonlocal finished, generated
        finished += 1
        generated += valid
        await ctx.bridge.status("running", mode="goal", phase="composition", progress=0.6 + 0.15 * finished / total,
                                message=f"Validated {generated} of {total} parts ({finished} checked)")

    async def write(job: dict[str, Any]) -> WrittenPart:
        async with gate:
            result = await _one_part(job, snapshot, ctx, writer, provider)
        await checked(bool(result[1] and not result[2]))
        return result

    sections: dict[object, list[dict[str, Any]]] = {}
    for job in jobs:
        section_index = (job["args"].get("section") or {}).get("index")
        key = section_index if section_index is not None else job["args"].get("clip_id", job["section"])
        sections.setdefault(key, []).append(job)

    theme: list[list[float]] = []
    main_index = plan["sections"].index(main_section(plan)) if blueprint else None
    catalog = {item["instrument_id"]: item for item in ctx.manifest.get("instruments", [])}
    rows = {row["row_id"]: row.get("instrument_id") for row in snapshot.get("rows", [])}
    part_context: dict[tuple[str, str], dict[str, Any]] = {}
    core_context: dict[str, dict[str, Any]] = {}
    missing_context: list[str] = []

    def instrument_for(clip: dict[str, Any]) -> str | None:
        destination = clip["destination"]
        return rows.get(destination.get("row_id")) or (destination.get("new_row") or {}).get("instrument_id")

    def kick_for(clip: dict[str, Any]) -> int | None:
        return drum_lane_pitches(catalog.get(instrument_for(clip) or "")).get("kick")

    async def source_context(section_name: str, part: dict[str, Any]) -> dict[str, Any] | None:
        key = (section_name, part["row_name"])
        if key in part_context or not direct_song:
            return part_context.get(key)
        origin = authored_section(plan, section_name, part)
        if origin is None:
            return None
        origin_key = (origin["name"], part["row_name"])
        context = part_context.get(origin_key)
        if context is None:
            context = await _committed_part_context(ctx, plan, state.get("made") or {}, snapshot, origin["name"], part, catalog, rows)
            if context is None:
                return None
            part_context[origin_key] = context
        if section_name != origin["name"]:
            section = next(s for s in plan["sections"] if s["name"] == section_name)
            start = (section["start_bar"] - 1) * beats_per_bar(plan["project"]["meter"])
            context = {**context, "start_beat": start, "event_window_beats": [start, start + context["length_beats"]],
                       "planned_reuse_from": origin["name"]}
        part_context[key] = context
        return context

    async def write_section(section_jobs: list[dict[str, Any]]) -> list[WrittenPart]:
        written = []
        staged: list[dict[str, Any]] = []
        part_rows: dict[str, list[str]] = {}
        if blueprint:
            job = section_jobs[0]
            section = plan["sections"][job["args"]["section"]["index"]]
            writing = {item["row_name"] for item in section_jobs}
            for part in section["parts"]:
                part_rows.setdefault(part["role"], []).append(part["row_name"])
                if part.get("reuse_variation") or not (source := part.get("reuse_from_section")):
                    if direct_song and part["row_name"] not in writing:
                        if committed := await source_context(section["name"], part):
                            staged.append(committed)
                    continue
                if copied := await source_context(source, part):
                    relocated = {**copied, "start_beat": job["start_beat"], "planned_reuse_from": source}
                    if direct_song:
                        relocated["event_window_beats"] = [job["start_beat"], job["start_beat"] + copied["length_beats"]]
                    staged.append(relocated)
                elif direct_song:
                    missing_context.append(f"{section['name']}: {part['row_name']} copy from {source}")
        harmonic_first = direct_song and (
            state.get("genre") in {"ambient", "cinematic", "classical"} or "drums" not in part_rows
        )
        waves = (
            ({"chords"}, {"drums"}, {"bass"}, {"melody", "lead"}, {"pad", "arp"}) if harmonic_first else
            ({"drums"}, {"chords"}, {"bass"}, {"melody", "lead"}, {"pad", "arp"}) if direct_song else
            ({"drums"}, {"bass"}, {"chords"}, {"melody", "lead"}, {"pad", "arp"})
        )
        joint = (plan.get("composer_workflow") == "direct_song_v2" and section_jobs[0]["args"]["section"]["index"] == main_index
                 and state.get("resume_missing") is None and not writer)
        ensemble_jobs = [job for job in section_jobs if job["role"] in {"chords", "bass", "melody", "lead"}]
        joint = joint and 2 <= len(ensemble_jobs) <= 4 and all(not job.get("variation_source") for job in ensemble_jobs)
        drafts: dict[str, DraftResult] = {}
        if joint:
            waves = ({"drums"}, {"chords"}, {"bass"}, {"melody", "lead"}, {"pad", "arp"})
        for roles in waves:
            if joint and roles == {"chords"}:
                if _over_budget(_cfg().get("usage")):
                    raise ValueError("The composition budget expired before the joint score.")
                score_parts = []
                for job in ensemble_jobs:
                    row = next(r for r in plan["rows"] if r["row_name"] == job["row_name"])
                    instrument = catalog.get(row.get("instrument_id")) or {}
                    score_parts.append({"row_name": job["row_name"], "role": job["role"], "brief": job["user_text"],
                                        "instrument_id": row.get("instrument_id"), "ranges": instrument.get("playable_pitch_ranges"),
                                        "length_beats": job["args"]["length_bars"] * beats_per_bar(plan["project"]["meter"]),
                                        "harmony": job["args"]["harmony"], "constraints": job["args"].get("constraints", {}),
                                        "returns_in": [s["name"] for s in plan["sections"] if any(
                                            p["row_name"] == job["row_name"] and p.get("reuse_from_section") == job["section"]
                                            and not p.get("reuse_variation") for p in s["parts"])]})
                locked = []
                start = ensemble_jobs[0]["start_beat"]
                end = start + score_parts[0]["length_beats"]
                async def read_source(clip_id: str):
                    return await ctx.bridge.query("clip.notes", {"clip_id": clip_id})
                for clip_id in plan.get("reference_clip_ids", []):
                    clip = find_clip(snapshot, clip_id)
                    if clip is None:
                        raise IncompleteSource("The approved reference clip is unavailable.")
                    left, right = max(0., start - clip["start_beat"]), min(clip["length_beats"], end - clip["start_beat"])
                    events = await reference_window(clip, left, right,
                        (lambda args: ctx.bridge.query("clip.reference_notes", args)) if "clip.reference_notes" in ctx.manifest.get("queries", []) else None,
                        read_source, snapshot["state_digest"]) if right > left else []
                    part = describe_part(events, role=None, start_beat=clip["start_beat"], length_beats=clip["length_beats"],
                                         project_window=(start, end), clip_id=clip_id, exact_events=True)
                    if part["note_events_truncated"] or sum(item["note_count"] for item in locked) + part["note_count"] > 2048:
                        raise IncompleteSource("The requested locked reference range exceeds the joint score budget.")
                    locked.append(part)
                try:
                    async with asyncio.timeout(get_settings().composer_request_timeout):
                        drafts = await write_ensemble({"project": plan["project"], "parts": score_parts,
                            "groove": [p["note_events"] for p in staged if p["role"] == "drums"],
                            "locked_sources": locked, "direction": blueprint}, _cfg().get("usage"))
                except (TimeoutError, ProviderError) as exc:
                    log.info("goal.joint_score_unavailable", reason=type(exc).__name__)
            wave = []
            for job in section_jobs:
                if job["role"] not in roles:
                    continue
                args = {**job["args"], "staged_parts": list(staged)}
                if direct_song:
                    context, error = await production_context(job, staged, part_rows, core_context, source_context)
                    if error:
                        missing_context.append(f"{job['section']}: {error}")
                        written.append((job, [], error, []))
                        await checked(False)
                        continue
                    args["staged_parts"] = context
                elif theme and args.get("song_direction"):
                    args["song_direction"] = {**args["song_direction"], "theme_reference": theme}
                if any(part["role"] == "drums" for part in staged):
                    args["groove"] = {"density": args.get("density", "med")}
                    if (not direct_song and blueprint and job["role"] == "bass" and args["section"]["index"] == main_index and blueprint["intended_use"] != "background"
                            and any(part["kick_onsets"] for part in staged if part["role"] == "drums")):
                        args.update(n_candidates=2, refinement_cycles=1)
                        # A staged part has no persistent clip ID. Its real kick
                        # attacks and the requested lock are represented separately.
                        args["lock_bass_to_staged_kick"] = True
                wave.append({**job, "args": args, **({"initial_direct_draft": drafts[job["row_name"]]} if job["row_name"] in drafts else {})})
            results = await asyncio.gather(*(write(job) for job in wave))
            written.extend(results)
            for job, commands, error, _evidence in results:
                if error:
                    continue
                clips = [command["args"] for command in commands if command["name"] == "midi.create_clip"]
                if not clips:
                    continue
                start = job["start_beat"]
                end = max(clip["start_beat"] + clip["length_beats"] for clip in clips)
                notes = _part_notes(clips, start)
                pitch = kick_for(clips[0]) if job["role"] == "drums" else None
                kick = frozenset({pitch}) if pitch is not None else frozenset() if blueprint else frozenset({35, 36})
                context = describe_part(notes, role=job["role"], start_beat=start, length_beats=end - start,
                                        project_window=(start, end), kick_pitches=kick, detailed=bool(blueprint),
                                        exact_events=direct_song, instrument_id=instrument_for(clips[0]))
                if direct_song:
                    context["row_name"] = job["row_name"]
                staged.append(context)
                if blueprint:
                    part_context[(job["section"], job["row_name"])] = context
        return written

    written = []
    if blueprint:
        named = {section["name"]: index for index, section in enumerate(plan["sections"])}
        dependencies = {index: {named[source] for part in section["parts"]
                                if (source := part.get("development_source") or part.get("reuse_from_section"))
                                and (direct_song or not part.get("reuse_variation"))}
                        for index, section in enumerate(plan["sections"])}
        if direct_song:
            for index, section in enumerate(plan["sections"]):
                for part in section["parts"]:
                    source = part.get("development_source") or part.get("reuse_from_section")
                    if source and (origin := authored_section(plan, source, part)):
                        dependencies[index].add(named[origin["name"]])
        if main_index is not None and main_index in sections:
            required = set(dependencies[main_index])
            for index in reversed(range(main_index)):
                if index in required:
                    required.update(dependencies[index])
            for index in sorted(required):
                if group := sections.pop(index, None):
                    written.extend(await write_section(group))
            anchor = await write_section(sections.pop(main_index))
            written.extend(anchor)
            if not direct_song:
                first_notes = next((commands[0]["args"]["notes"] for job, commands, error, _ in anchor
                                    if not error and job["role"] in {"melody", "lead"} and commands
                                    and commands[0]["name"] == "midi.create_clip"), [])
                theme = [[note["pitch"], note["start_beat"], note["length_beats"]] for note in first_notes[:8]]
        if direct_song and main_index is not None:
            core = plan["sections"][main_index]
            for part in core["parts"]:
                origin = part.get("reuse_from_section") if not part.get("reuse_variation") else None
                if context := await source_context(origin or core["name"], part):
                    core_context[part["row_name"]] = context
        while sections:
            ready = [index for index in dependencies if index in sections and not dependencies[index].intersection(sections)]
            if not ready:
                return {"receipts": [], "error": "The approved plan contains an unresolved section dependency."}
            groups = await asyncio.gather(*(write_section(sections.pop(index)) for index in ready))
            written.extend(part for group in groups for part in group)
    else:
        written = [part for group in await asyncio.gather(*(write_section(group) for group in sections.values())) for part in group]
    refinement = await _refine_song(written, plan, ctx, snapshot, part_context, provider) if direct_song and writer is None else None
    written.sort(key=lambda item: (COMPOSABLE.index(item[0]["role"]), item[0]["start_beat"], item[0]["section"]))
    ordered: list[tuple[dict[str, Any], dict[str, Any]]] = []
    skipped: list[str] = []
    parts = []
    first_error = None
    for job, commands, error, evidence in written:
        if error:
            # One part the composer can't write safely shouldn't cost the whole song.
            log.warning("goal.part_skipped", section=job["section"], role=job["role"], error=error)
            skipped.append(f"the {job['role']} in {job['section']}")
            first_error = first_error or error
            continue
        ordered.extend((job, command) for command in commands)
        if evidence:
            result = evidence[0]
            report = result["evaluation"]
            parts.append({"section": job["section"], "role": job["role"], "start_beat": job["start_beat"],
                          "candidate_id": result["candidate_id"], "provider": result["provider"], "seed": result["seed"],
                          "writer": (result.get("provenance") or {}).get("writer"),
                          "attempts": report["attempts"], "rejections": [item["code"] for item in result["rejected"]],
                          "generation_seconds": result["generation_seconds"], "provider_revision": result["provider_revision"],
                          "selection": report["selection"], "alternatives": report["alternatives"],
                          "metrics": report["metrics"], "context_coverage": report["coverage"], "harmony_coverage": report["harmony_coverage"],
                          "findings": report["findings"][:4]})
    from ...composer.evaluate import arrangement_evidence

    review = arrangement_evidence(parts, expected=total)
    review["project_revision"] = snapshot["state_digest"]
    review["scope"] = "generated_parts_before_placement"
    if direct_song:
        review["core_note_references"] = list(core_context)
        review["missing_staged_context"] = missing_context
        review["refinement"] = refinement
    if blueprint:
        bar = beats_per_bar(plan["project"]["meter"])
        staged_sections = [{**section, "start_beat": (section["start_bar"] - 1) * bar,
                            "expected_tracks": [part["row_name"] for part in section["parts"]],
                            "tracks": {}, "kick_pitches": {}} for section in plan["sections"]]
        for job, command in ordered:
            if command["name"] != "midi.create_clip":
                continue
            section = staged_sections[job["args"]["section"]["index"]]
            args = command["args"]
            offset = args["start_beat"] - section["start_beat"]
            name = job["row_name"]
            notes = section["tracks"].setdefault(name, (job["role"], []))[1]
            notes.extend(MidiNote.model_validate({**note, "start_beat": note["start_beat"] + offset}) for note in args["notes"])
            if job["role"] == "drums":
                pitch = kick_for(args)
                if pitch is not None:
                    section["kick_pitches"][name] = [pitch]
        # Exact reuse has the same section-relative notes. Phrase variations and
        # previously committed clips need separate readback and stay unavailable.
        by_name = {section["name"]: section for section in staged_sections}
        for section in staged_sections:
            for part in section["parts"]:
                if part.get("reuse_variation") or not (origin := by_name.get(part.get("reuse_from_section"))):
                    continue
                name = part["row_name"]
                if name not in origin["tracks"]:
                    continue
                section["tracks"][name] = origin["tracks"][name]
                section.setdefault("planned_copies", []).append(name)
                if name in origin["kick_pitches"]:
                    section["kick_pitches"][name] = origin["kick_pitches"][name]
        review["sections"] = section_review(staged_sections, plan["project"], blueprint["phrase_bars"])
        review["sections"]["placement"] = "before_commit"
    if not ordered:
        return {"error": first_error or "I couldn't write any of the parts, so I stopped.", "music_evaluation": review}
    receipts, error, placed, hold_cleanup = await _apply_parts(ctx, ordered, snapshot)
    made = dict(state.get("made") or {})
    before = {clip["clip_id"] for clip in snapshot.get("clips") or [] if isinstance(clip, dict) and clip.get("clip_id")}
    verified_digest = ctx.bridge.last_state_digest
    fresh = await ctx.bridge.snapshot("essential") if not error else None
    if fresh is not None and fresh.get("state_digest") != verified_digest:
        fresh = None
    recorded = record_part_clips(ordered, placed, fresh, previous=before)
    made.update(recorded)
    for key, part in recorded.items():
        if len(part["clips"]) != part["expected_clips"]:
            section, role, *_row = key.split("\n", 2)
            skipped.append(f"the unverified {role} segments in {section}")
    review["verified_placed_parts"] = sum(len(part["clips"]) == part["expected_clips"] for part in recorded.values())
    if not error:
        await _remove_empty_rows(state, ctx)
    return {"receipts": receipts, "error": error, "made": made, "skipped": skipped,
            "music_evaluation": review, "hold_cleanup": hold_cleanup}


async def _apply_parts(ctx: dispatch.JobContext, ordered: list[tuple[dict[str, Any], dict[str, Any]]], snapshot: dict[str, Any]) -> tuple[list[dict[str, Any]], str | None, list[tuple[dict[str, Any], dict[str, Any], dict[str, Any]]], bool]:
    """Place one creator for a new instrument row, then bind later clips to that verified row."""
    pending = list(ordered)
    receipts: list[dict[str, Any]] = []
    placed: list[tuple[dict[str, Any], dict[str, Any], dict[str, Any]]] = []
    current = snapshot
    wave = 0
    while pending:
        jobs = [job for job, _command in pending]
        commands = bind_embedded_rows([command for _job, command in pending], current)
        now, later = partition_embedded_rows(list(zip(jobs, commands, strict=True)))
        if not now:
            return receipts, "Remaining parts could not be safely mapped to rows.", placed, True
        identified = [(job, {**command, "command_id": stable_id(ctx.run_id, f"part:{wave}:{index}")})
                      for index, (job, command) in enumerate(now)]
        failed: dict[str, Any] = {}
        chunk, error = await _apply(ctx, [command for _job, command in identified], "Write the parts", current.get("state_digest"),
                                    f"composition:{wave}", failure=failed)
        receipts.extend(chunk)
        by_id = {receipt.get("command_id"): receipt for receipt in chunk if receipt.get("ok")}
        placed.extend((job, command, by_id[command["command_id"]]) for job, command in identified if command["command_id"] in by_id)
        if error:
            return receipts, error, placed, failed.get("code") in {"stale_state", "cancelled", "steered"}
        wave += 1
        pending = later
        if pending:
            verified_digest = ctx.bridge.last_state_digest
            current = await ctx.bridge.snapshot("essential")
            if not verified_digest or current.get("state_digest") != verified_digest:
                return receipts, "The project changed between composition batches. Remaining generated parts were held.", placed, True
    return receipts, None, placed, False


async def _one_part(job: dict[str, Any], snapshot: dict[str, Any], ctx: dispatch.JobContext, writer: Any,
                    provider: str) -> tuple[dict[str, Any], list[dict[str, Any]], str | None, list[dict[str, Any]]]:
    async def read_notes(clip_id: str) -> Any:
        return await ctx.bridge.query("clip.notes", {"clip_id": clip_id})

    evidence: list[dict[str, Any]] = []
    commands, error = await realize_commands(
        [{"name": "compose", "args": job["args"]}],
        snapshot=snapshot,
        manifest=ctx.manifest,
        user_text=job["user_text"],
        digest=snapshot.get("state_digest"),
        run_id=ctx.run_id,
        writer=writer,
        usage=_cfg().get("usage"),
        read_notes=read_notes if "clip.notes" in (ctx.manifest.get("queries") or []) else None,
        share_new_row=True,
        evidence=evidence,
        repair_with_rules=provider != "direct_midi" and not job["args"].get("clip_id"),
        creative_provider=provider,
        initial_direct_draft=job.get("initial_direct_draft"),
        read_window=(lambda args: ctx.bridge.query("clip.reference_notes", args)) if "clip.reference_notes" in ctx.manifest.get("queries", []) else None,
    )
    return job, commands, error, evidence


async def _arrange_batch(state: GoalState, ctx: dispatch.JobContext) -> dict[str, Any]:
    snapshot = await ctx.bridge.snapshot("essential")
    plan = state.get("plan") or {}
    made = dict(state.get("made") or {})
    skipped: list[str] = []
    reuse: list[dict[str, Any]] = []
    remaining = state.get("resume_missing")
    only = set(remaining) if remaining is not None else None
    commands = arrangement_commands(plan, made, ctx.manifest, snapshot=snapshot, skipped=skipped, reuse_evidence=reuse, only=only)
    for section in plan.get("sections") or []:
        for part in section["parts"]:
            if only is not None and part_key(section["name"], part["role"], part["row_name"]) not in only:
                continue
            if direct_song_plan(plan) or part.get("reuse_variation") != "phrase":
                continue
            variation = await _arrangement_variation(ctx, snapshot, plan, made, section, part)
            if variation:
                commands.extend(variation)
                reuse.append({"section": section["name"], "source_section": part["reuse_from_section"],
                              "role": part["role"], "row_name": part["row_name"], "mode": "phrase_variation",
                              "verified_segments": len(variation)})
            else:
                skipped.append(f"the complete {part['role']} variation in {section['name']}")
    if commands:
        await ctx.bridge.status("running", mode="goal", phase="arrangement", progress=0.8, message="Arranging")
    receipts, error = await _apply(ctx, commands, "Arrange the sections", snapshot.get("state_digest"), "arrangement")
    result = {"receipts": receipts, "error": error, "reuse_skipped": skipped, "hold_cleanup": bool(error)}
    if plan.get("kind") == "song":
        revision = ctx.meta.get("goal_verified_revision")
        current = await ctx.bridge.snapshot("essential") if receipts else snapshot
        old_ids = {clip["clip_id"] for clip in snapshot.get("clips") or []}
        copied_ids = {clip["clip_id"] for clip in current.get("clips") or [] if clip["clip_id"] not in old_ids} if (
            receipts and current.get("state_digest") == revision and all(receipt.get("ok") for receipt in receipts)
        ) else set()
        if only is not None:
            copied_ids.update(clip_id for item in (state.get("arrangement_verification") or {}).get("parts", [])
                              if item.get("source_section") for clip_id in item["clip_ids"])
        verified = verify_arrangement(plan, made, current, placed_copies=copied_ids)
        result["arrangement_verification"] = verified
        result["resume_missing"] = None
        if direct_song_plan(plan) and not error and not verified["complete"]:
            missing = set(verified["missing_parts"])
            attempted_copies = {part_key(item["section"], item["role"], item["row_name"]) for item in reuse}
            verified["safe_missing_retry"] = bool(revision and current.get("state_digest") == revision and missing
                                                  and missing.isdisjoint(attempted_copies) and missing.isdisjoint(made))
            labels = [f"{s['name']} ({', '.join(absent)})" for s in plan["sections"]
                      if (absent := [p["row_name"] for p in s["parts"] if part_key(s["name"], p["role"], p["row_name"]) in missing])]
            reason = "Missing " + ", ".join(labels) if labels else "The approved duration could not be verified"
            result.update(error=f"The arrangement is partial. Verified {verified['verified_parts']} of {verified['required_parts']} "
                                f"required parts. {reason}. I stopped before mixing and mastering.", hold_cleanup=True)
    if reuse and not error and len(receipts) == len(commands) and all(receipt.get("ok") for receipt in receipts):
        sections = sorted(plan["sections"], key=lambda item: item["start_bar"])
        bar = beats_per_bar(plan["project"]["meter"])
        transitions = [{"from_section": prior["name"], "to_section": section["name"],
                        "at_beat": (section["start_bar"] - 1) * bar,
                        "planned_gap_beats": (section["start_bar"] - prior["start_bar"] - prior["length_bars"]) * bar,
                        "verified_reuse": [part for part in reuse if part["section"] == section["name"]]}
                       for prior, section in pairwise(sections) if any(part["section"] == section["name"] for part in reuse)]
        result["music_evaluation"] = {**(state.get("music_evaluation") or {}), "arranged_reuse": {
            "evidence_origin": "production_plan_and_placement_receipts", "project_revision": ctx.bridge.last_state_digest,
            "verified_segments": len(receipts), "partial": bool(skipped), "transition_count": len(transitions),
            "transitions": transitions[:12],
        }}
    return result


async def _arrangement_variation(ctx, snapshot, plan, made, section, part) -> list[dict[str, Any]]:
    origin = find_reuse_source(plan, made, part)
    if "midi.create_clip" not in (ctx.manifest.get("commands") or []):
        return []

    async def read(clip_id: str) -> Any:
        return await ctx.bridge.query("clip.notes", {"clip_id": clip_id})

    bar = beats_per_bar(plan["project"]["meter"])
    source = next((item for item in plan.get("sections") or [] if item["name"] == part["reuse_from_section"]), None)
    source_start = (source["start_bar"] - 1) * bar if source else None
    clips = reusable_clips(origin, target_length=section["length_bars"] * bar, snapshot=snapshot, source_start=source_start)
    if not clips:
        return []
    limit = note_limit(ctx.manifest)
    source_rows = []
    try:
        for segment in clips:
            clip = find_clip(snapshot, segment["clip_id"])
            if clip is None:
                return []
            notes = await source_notes(clip, read if "clip.notes" in (ctx.manifest.get("queries") or []) else None)
            if not notes or len(notes) > limit:
                return []
            source_rows.append(notes)
    except IncompleteSource:
        return []
    # One final-bar boundary for the whole logical part, in each clip's local coordinates.
    part_end = max(segment["offset_beats"] + segment["length_beats"] for segment in clips)
    start = (section["start_bar"] - 1) * bar
    return [{"name": "midi.create_clip", "args": {
        "destination": {"row_id": segment["row_id"]}, "start_beat": start + segment["offset_beats"],
        "length_beats": segment["length_beats"],
        "notes": [note.model_dump() for note in vary(notes, length=segment["length_beats"], bar=bar, seed=section["start_bar"],
                  percussion=part["role"] == "drums", variation_start=max(0., part_end - bar - segment["offset_beats"]))],
    }} for segment, notes in zip(clips, source_rows, strict=True)]


async def _mix_batch(state: GoalState, ctx: dispatch.JobContext) -> dict[str, Any]:
    plan = state.get("plan") or {}
    if plan.get("reference_clip_ids"):
        return {"receipts": []}
    if "mix.apply_goal" not in set(ctx.manifest.get("commands") or []):
        return {"receipts": []}
    receipts: list[dict[str, Any]] = []
    trims = dict(state.get("background_trims_db") or {})
    next_pass = state.get("mix_next_pass", 0)
    for index in range(next_pass, MAX_MIX_PASSES):
        if await _cancelled(ctx):
            return {"receipts": receipts, "error": "Cancelled. I didn't finish the song.", "mix_next_pass": next_pass}
        snapshot = await ctx.bridge.snapshot("essential")
        revision = snapshot.get("state_digest")
        scoped = (plan.get("blueprint") or {}).get("intended_use") == "background"
        if scoped and index == 2 and plan.get("composer_workflow") == "direct_song_v2":
            from ...composer.peak_refinement import render_whole_song_peak, supports_whole_song_peak

            verification = state.get("arrangement_verification") or {}
            faders = song_faders(snapshot, verification, set(state.get("created_rows") or []))
            if (not faders or not revision or revision != ctx.meta.get("goal_verified_revision")
                    or not ctx.payload.get("ask_via_agent") or "row.adjust_gain_db" not in ctx.manifest["commands"]
                    or not supports_whole_song_peak(ctx.manifest)):
                log.info("goal.background_stage_unavailable", owned_rows=len(state.get("created_rows") or []),
                         eligible_faders=len(faders), current_revision=bool(revision and revision == ctx.meta.get("goal_verified_revision")),
                         render_supported=supports_whole_song_peak(ctx.manifest))
                break
            # Always leave time for an independent final render, trial and readback.
            deadline = ctx.meta.get("production_turn_deadline", 0.) - 3 * get_settings().composer_whole_song_render_seconds
            if deadline <= time.monotonic() + 1:
                break
            try:
                wave = await render_whole_song_peak(ctx.bridge, revision, None, deadline=deadline)
            except (TimeoutError, BridgeError):
                break
            commands = background_limiter_stage(wave, faders, revision=revision, end=verification["end_beat"],
                                                targets=plan["mix"]["targets"], manifest=ctx.manifest)
            commands = commands or background_gain_stage(wave, faders, revision=revision, end=verification["end_beat"],
                                             targets=plan["mix"]["targets"])
        elif scoped and index > 0:
            direct = direct_song_plan(plan)
            if not revision or index != 1 or "row.adjust_gain_db" not in ctx.manifest.get("commands", []):
                break
            section = main_section(plan)
            meter = beats_per_bar(plan["project"]["meter"])
            start = (section["start_bar"] - 1) * meter
            end = start + min(section["length_bars"] * meter, plan["project"]["tempo_bpm"] / 2.)
            names = {part["row_name"].casefold() for part in section["parts"]}
            row_ids = [row["row_id"] for row in snapshot.get("rows", []) if str(row.get("name") or "").casefold() in names]
            analysis = await ctx.bridge.query("analysis.rows", {"row_ids": row_ids, "range": {"start_beat": start, "end_beat": end}})
            commands = measured_role_balance(analysis, plan, revision, direct_song=direct)
        elif scoped:
            commands = mix_commands({}, plan, index)
        else:
            analysis = await ctx.bridge.query("analysis.rows", {})
            commands = mix_commands(analysis, plan, index)
        if scoped and index == 1 and not commands and plan.get("composer_workflow") == "direct_song_v2":
            continue
        if not commands:
            break
        for cmd in commands:
            if cmd["name"] == "row.adjust_gain_db":
                cmd["command_id"] = stable_id(ctx.payload.get('goal_thread_id') or ctx.run_id, f"background:{index}:{cmd['args']['row_id']}")
        if scoped and index == 2:
            limit = (ctx.manifest.get("limits") or {}).get("max_commands_per_batch") or 16
            if len(split_batches(commands, max_commands=limit, max_bytes=batch_byte_limit(ctx.manifest))) != 1:
                break
        if index == 0:
            await ctx.bridge.status("running", mode="goal", phase="mix", progress=0.9, message="Mixing")
        chunk, error = await _apply(ctx, commands, "Mix the song", revision, f"mix:{index}")
        receipts.extend(chunk)
        confirmed = {r.get("command_id") for r in chunk if r.get("ok")}
        for command in commands:
            if command.get("command_id") in confirmed and command["name"] == "row.adjust_gain_db":
                row = str(command["args"]["row_id"])
                trims[row] = trims.get(row, 0.) + command["args"]["delta_db"]
        if error:
            return {"receipts": receipts, "error": error, "mix_next_pass": next_pass, "background_trims_db": trims}
        next_pass = index + 1
    return {"receipts": receipts, "mix_next_pass": MAX_MIX_PASSES, "background_trims_db": trims}


async def _master_with_musical_review(state: GoalState, ctx: dispatch.JobContext) -> dict[str, Any]:
    result = await _master_batch(state, ctx)
    audio = result.get("audio_verification") or {}
    if (not get_settings().composer_harmonic_refinement_enabled or audio.get("decision") != "already_meets_ceiling"
            or not state.get("approved") or (state.get("plan") or {}).get("kind") != "song"):
        return result
    from ...composer.audio_evidence import MIDI_TRIAL_QUERY
    from ...composer.harmonic_repair import production_repairs
    from ...composer.midi_refinement import choose_refinement

    if ("midi.replace_notes" not in ctx.manifest.get("commands", [])
            or not {MIDI_TRIAL_QUERY, "project.snapshot", "clip.notes"} <= set(ctx.manifest.get("queries", []))):
        return result
    deadline = min(ctx.meta.get("production_turn_deadline", 0.) - 40., time.monotonic() + 85.)
    findings: list[dict[str, Any]] = []
    audition: dict[str, Any] = {"decision": "no_supported_repair", "coverage": "bounded", "findings": findings}
    audio = {**audio, "harmonic_review": audition}
    result["audio_verification"] = audio
    active_clip = None
    selected = False
    try:
        if deadline - time.monotonic() < 5.:
            audition.update(decision="budget_exhausted", coverage="unavailable")
            return result
        async with asyncio.timeout_at(deadline):
            snapshot = await ctx.bridge.snapshot("essential")
            if snapshot.get("state_digest") != audio["baseline"].get("project_revision"):
                audition.update(decision="stale", coverage="unavailable")
                return result
            plan = state.get("plan") or {}
            requests = production_repairs(plan, state.get("arrangement_verification") or {}, snapshot)
            audible_limit = (25.9 - .75) * plan["project"]["tempo_bpm"] / 60.
            audition.update(eligible_clips=sum(request.phrase_range.end_beat <= audible_limit for request in requests),
                            arrangement_candidates=len(requests))
            seen = ctx.meta.get("steering_seen") or []
            # Late clips can yield bounded symbolic findings even when they
            # cannot be auditioned and must stay unchanged.
            for request in requests[:8]:
                active_clip = request.clip_id
                comparison = await choose_refinement(ctx.bridge, ctx.manifest, request, seen, deadline=deadline)
                if diagnosis := comparison.get("diagnosis"):
                    findings.append(diagnosis)
                if comparison.get("proposal") and not await ctx.bridge.steering(seen):
                    selected = True
                    audition["decision"] = "approval_required"
                    audio["pending_native_midi"] = comparison
                    break
                if comparison.get("search") or comparison["decision"] in {"stale", "budget_exhausted"}:
                    audition.update(decision=comparison["decision"], reason=comparison["reason"])
                    break
                active_clip = None
    except TimeoutError:
        audition["decision"] = "budget_exhausted"
    except BridgeError as exc:
        if await _cancelled(ctx):
            raise
        audition.update(decision="comparison_unavailable", reason=exc.code)
    finally:
        if active_clip is not None and not selected:
            try:
                await ctx.bridge.query(MIDI_TRIAL_QUERY, {"clip_id": active_clip, "expected_state_digest": "discard",
                                       "end_beat": 1, "notes": None, "operation": "discard"}, timeout_s=2.)
            except BridgeError:
                pass
    return result


async def _master_batch(state: GoalState, ctx: dispatch.JobContext) -> dict[str, Any]:
    can_mix = "mix.apply_goal" in set(ctx.manifest.get("commands") or [])
    plan = state.get("plan") or {}
    if plan.get("reference_clip_ids"):
        return {"receipts": [], "audio_verification": {"coverage": "unavailable", "reason": "preserve_reference_mix"}}
    targets = plan.get("mix", {}).get("targets") or {}
    end = (state.get("arrangement_verification") or {}).get("end_beat")
    from ...composer.peak_refinement import choose_whole_song_peak, supports_whole_song_peak, whole_song_phase_deadline

    if end and targets.get("true_peak_dbtp") == -1. and ctx.payload.get("ask_via_agent") and supports_whole_song_peak(ctx.manifest):
        deadline = whole_song_phase_deadline(ctx.meta.get("production_turn_deadline", 0.))
        if deadline - time.monotonic() <= 1.:
            return {"error": "The arrangement is saved. The whole-song render budget was exhausted.", "hold_cleanup": True}
        await ctx.bridge.status("running", mode="goal", phase="master", progress=0.95, message="Rendering the whole master")
        result: dict[str, Any] = {}
        try:
            async with asyncio.timeout_at(deadline):
                revision = (await ctx.bridge.snapshot("essential")).get("state_digest")
                if revision:
                    result = await choose_whole_song_peak(ctx.bridge, revision, ctx.meta.get("steering_seen") or [], deadline=deadline,
                        target_lufs=targets['integrated_lufs'] if direct_song_plan(plan) else None)
        except TimeoutError:
            result = {"decision": "budget_exhausted"}
        except BridgeError as exc:
            if await _cancelled(ctx):
                raise
            result = {"decision": exc.code}
        original = result.get("baseline") or {}
        bounds = original.get("range_beats") or []
        report = {"scope": "whole_song", "baseline": original or None, "decision": result.get("decision", "render_unavailable")}
        if result.get("decision") == "budget_exhausted" or result.get("decision") == "render_stopped":
            return {"error": "The arrangement is saved. I ran out of time to verify the whole master.",
                    "audio_verification": {**report, "reason": result.get("reason")}, "hold_cleanup": True}
        if len(bounds) != 2 or abs(bounds[-1] - end) > .008:
            return {"error": "The arrangement is saved. I couldn't verify the complete native master.",
                    "audio_verification": report, "hold_cleanup": True}
        if direct_song_plan(plan) and original:
            levels = original["loudness"]
            target = targets["integrated_lufs"]
            report.update(target_lufs=target, integrated_lufs=levels["integrated_lufs"],
                          loudness_status="met" if abs(levels["integrated_lufs"] - target) <= 1 else "unmet",
                          peak_status="met" if levels["true_peak_dbtp"] <= targets["true_peak_dbtp"] else "exceeded")
            if result["decision"] == "loudness_target_unmet":
                return {"error": f"{_done_lead(plan, state)} Loudness target unmet. The whole song measured "
                                 f"{levels['integrated_lufs']:.1f} LUFS against {target:g} LUFS, with a peak of {levels['true_peak_dbtp']:.1f} dBTP.",
                        "hold_cleanup": True, "audio_verification": report}
        if result.get("proposal"):
            return {"error": "The arrangement is saved. A measured master gain adjustment is ready for approval.",
                    "hold_cleanup": True, "audio_verification": {**report, "pending_native_peak": result}}
        if result["decision"] == "already_meets_ceiling":
            peak = original["loudness"]["true_peak_dbtp"]
            level_text = f"{peak:.1f} dBTP"
            if "target_lufs" in report:
                level_text += f" and {report['integrated_lufs']:.1f} LUFS (target {report['target_lufs']:g} LUFS)"
            return {"review": f"{_done_lead(plan, state)} The whole master measured {level_text}.", "audio_verification": report}
        return {"error": "The arrangement is saved. No isolated master gain candidate passed verification.",
                "hold_cleanup": True, "audio_verification": report}
    if "analysis.peak_trial" in set(ctx.manifest.get("queries") or []) and end:
        return await _master_measured(state, ctx, plan, targets, end)
    lead = _done_lead(plan, state)
    if plan.get("composer_workflow") == "direct_song_v2":
        return {"error": f"{lead} I couldn't verify the whole-song loudness and peak on this editor.",
                "hold_cleanup": True, "audio_verification": {"scope": "unavailable", "loudness_status": "unverified",
                    "peak_status": "unverified", "target_lufs": targets.get("integrated_lufs")}}
    preview_unavailable = f"{lead} I couldn't verify the master preview."
    receipts: list[dict[str, Any]] = []
    measured: dict[str, Any] = {}
    window = measure_window(plan, await ctx.bridge.snapshot("essential"))
    query_args = {"range": window, "upload_preview": False}
    next_pass = state.get("master_next_pass", 0)
    for index in range(min(next_pass, MAX_MASTER_PASSES - 1), MAX_MASTER_PASSES):
        if await _cancelled(ctx):
            return {"receipts": receipts, "error": "Cancelled. I didn't finish the song."}
        snapshot = await ctx.bridge.snapshot("essential")
        revision = snapshot.get("state_digest")
        measured = await ctx.bridge.query("analysis.master", query_args)
        analysis = measured.get("analysis") or {}
        if analysis.get("source") != "export":
            return {"receipts": receipts, "error": preview_unavailable}
        waveform = analysis.get("waveform") or {}
        if waveform and waveform.get("project_revision") != revision:
            return {"receipts": receipts, "error": "The project changed during the master preview. I paused before adjusting it."}
        commands = master_commands(analysis, targets) if can_mix and index >= next_pass else []
        delta = loudness_delta_db(analysis, targets) if index >= next_pass else None
        if delta is not None and "row.adjust_gain_db" in set(ctx.manifest.get("commands") or []):
            rows = await ctx.bridge.query("analysis.rows", {})
            commands.extend(level_commands(rows, delta))
        if not commands:
            break
        if index == 0:
            message = "Mastering" if delta is None else f"Moving the faders by {delta:+.1f} dB"
            await ctx.bridge.status("running", mode="goal", phase="master", progress=0.95, message=message)
        chunk, error = await _apply(ctx, commands, "Master the song", revision, f"master:{index}")
        receipts.extend(chunk)
        if error:
            return {"receipts": receipts, "error": error, "review": judge(measured, targets, can_mix=can_mix, lead=lead), "master_next_pass": next_pass}
        next_pass = index + 1
    if receipts:
        measured = await ctx.bridge.query("analysis.master", query_args)
        if (measured.get("analysis") or {}).get("source") != "export":
            return {"receipts": receipts, "error": preview_unavailable, "master_next_pass": next_pass}
    review = judge(measured, targets, can_mix=can_mix, lead=lead)
    return {"receipts": receipts, "review": review, "audio_verification": {"scope": "one_preview_window", "windows": []},
            "master_next_pass": MAX_MASTER_PASSES}


async def _master_measured(state: GoalState, ctx: dispatch.JobContext, plan: dict[str, Any], targets: dict[str, Any],
                           end: float) -> dict[str, Any]:
    receipts: list[dict[str, Any]] = []
    step = plan["project"]["tempo_bpm"] / 2.
    window_count = math.ceil(end / step)
    indices = list(range(window_count)) if window_count <= 4 else [0, window_count // 2, window_count - 1]
    ceiling = targets["true_peak_dbtp"]
    # Reserve one corrective trim for an observed overshoot after the normal
    # passes. Row fader moves can interact with nonlinear mix processing.
    final_pass = MAX_MASTER_PASSES + 1
    start_at = state.get("master_next_pass", 0)
    for index in range(start_at, final_pass + 1):
        snapshot = await ctx.bridge.snapshot("essential")
        revision = snapshot.get("state_digest")
        report: dict[str, Any] = {"scope": "contiguous_windows" if len(indices) == window_count else "bounded_windows",
                                  "project_revision": revision, "expected_windows": len(indices), "windows": [],
                                  "target_lufs": targets["integrated_lufs"], "loudness_status": "unverified",
                                  "peak_status": "unverified", "peak_ceiling_dbtp": ceiling,
                                  "arrangement_complete": bool((state.get("arrangement_verification") or {}).get("complete"))}
        for window_index in indices:
            if await _cancelled(ctx):
                return {"receipts": receipts, "error": "Cancelled during master verification.", "master_next_pass": index}
            start, stop = window_index * step, min(end, (window_index + 1) * step)
            arguments = {"range": {"start_beat": start, "end_beat": stop}, "upload_preview": False}
            response = await ctx.bridge.query("analysis.master", arguments)
            waveform = (response.get("analysis") or {}).get("waveform") or {}
            bounds = waveform.get("range_beats") or []
            if (waveform.get("project_revision") != revision or not waveform.get("scope")
                    or len(bounds) != 2 or any(abs(a - b) > .002 for a, b in zip(bounds, [start, stop], strict=True))):
                continue
            report["windows"].append({"range_beats": [start, stop], "sha256": waveform["sha256"],
                                      "loudness": waveform["loudness"], "sample_rate": waveform["sample_rate"],
                                      "channels": waveform["channels"], "duration_seconds": waveform["frames"] / waveform["sample_rate"]})
        windows = report["windows"]
        audible = [item["loudness"] for item in windows if item["loudness"].get("integrated_lufs") is not None]
        report.update(rendered_seconds=round(sum(item["duration_seconds"] for item in windows), 3), audible_windows=len(audible))
        if len(windows) != len(indices) or not audible or any(item.get("true_peak_dbtp") is None for item in audible):
            report["scope"] = "incomplete_windows"
            return {"receipts": receipts, "error": "I couldn't verify the planned master windows.",
                    "audio_verification": report, "master_next_pass": index}
        if (await ctx.bridge.snapshot("essential")).get("state_digest") != revision:
            return {"receipts": receipts, "error": "The project changed during master verification.", "master_next_pass": index}
        loudest = max(item["integrated_lufs"] for item in audible)
        peak = max(item["true_peak_dbtp"] for item in audible)
        report.update(loudest_window_lufs=loudest, highest_true_peak_dbtp=peak, peak_ceiling_dbtp=ceiling)
        level = targets["integrated_lufs"] - loudest
        requested = level if level < -1.0 or (index == 0 and level > 1.0 and len(indices) == window_count) else 0.
        if plan.get("composer_workflow") == "direct_song_v2" and requested > 0:
            requested = 0.  # Raising programme level requires the verified whole-song master trial.
        reserve = .35 if plan.get("blueprint") else .1
        headroom = ceiling - peak - reserve if peak > ceiling or requested > 0 else 0.
        delta = round(max(-6., min(6., requested, headroom)), 1)
        if index >= MAX_MASTER_PASSES:
            delta = round(max(-6., ceiling - peak - .5), 1) if peak > ceiling else 0.
        row_ids = {clip.get("row_id") for clip in snapshot.get("clips") or [] if not clip.get("muted")}
        commands = []
        if delta and index < final_pass:
            if peak > ceiling and len(row_ids) == 1 and end <= step and ceiling == -1.0 and "row.set_gain_db" in ctx.manifest["commands"]:
                from ...composer.peak_refinement import choose_peak_trim

                row_id = next(iter(row_ids))
                trial = await choose_peak_trim(ctx.bridge, {"row_id": row_id, "start_beat": 0, "end_beat": end},
                                               ctx.meta.get("steering_seen") or [])
                if trial.get("proposal") and trial.get("revision_before") == revision:
                    commands = [{"name": "row.set_gain_db", "args": trial["proposal"]}]
            if not commands and "row.adjust_gain_db" in set(ctx.manifest.get("commands") or []):
                commands = level_commands({"rows": [row for row in snapshot.get("rows") or [] if row.get("row_id") in row_ids]}, delta)
        if commands:
            if index == start_at:
                await ctx.bridge.status("running", mode="goal", phase="master", progress=0.95, message="Adjusting verified master levels")
            chunk, error = await _apply(ctx, commands, "Master the song", revision, f"master:{index}")
            receipts.extend(chunk)
            if error:
                # A second pass could move a fader twice if only part of this edit landed.
                return {"receipts": receipts, "error": error, "master_next_pass": final_pass if chunk else index}
            continue
        summary = (f"Verified {len(windows)} rendered windows covering {report['rendered_seconds']:g} seconds. "
                   f"The loudest window measured {loudest:.1f} LUFS. The highest measured true peak was {peak:.1f} dBTP.")
        if len(indices) < window_count:
            report["peak_status"] = "exceeded" if peak > ceiling else "within_sampled_windows"
            return {"receipts": receipts, "error": f"I measured a sample of {len(windows)} master windows. Complete peak verification is unavailable. {summary}",
                    "audio_verification": report, "master_next_pass": final_pass}
        target = targets["integrated_lufs"]
        report["peak_status"] = "met" if peak <= ceiling else "exceeded"
        if peak > ceiling:
            prefix = "The approved arrangement is in the project. " if (state.get("arrangement_verification") or {}).get("complete") else ""
            return {"receipts": receipts, "error": f"{prefix}The measured master still exceeds the {ceiling:g} dBTP ceiling. {summary}",
                    "audio_verification": report, "master_next_pass": final_pass}
        if plan.get("composer_workflow") and (len(windows) > 1 or abs(target - loudest) > 1):
            verdict = (f"The measured audio missed the {target:g} LUFS target." if len(windows) == 1 or loudest < target - 1
                       else f"The {target:g} LUFS target needs a whole-song measurement.")
            arranged = "Arrangement complete. " if report["arrangement_complete"] else ""
            if len(windows) == 1 or loudest < target - 1:
                report["loudness_status"] = "unmet_in_measured_windows"
            return {"receipts": receipts, "error": f"{arranged}{verdict} {summary}",
                    "hold_cleanup": True, "audio_verification": report, "master_next_pass": final_pass}
        if len(windows) == 1 and abs(target - loudest) <= 1:
            report["loudness_status"] = "met"
        return {"receipts": receipts, "review": f"Finished. {_done_lead(plan, state)} {summary}",
                "audio_verification": report, "master_next_pass": final_pass}
    raise AssertionError("The bounded master loop must return a verified result")


def _done_lead(plan: dict[str, Any], state: GoalState) -> str:
    """What the earlier steps really changed, from the steps that applied something."""
    applied = set(state.get("applied") or [])
    mixed = "mix" in applied
    if plan.get("kind") != "diff":
        if (arrangement := state.get("arrangement_verification")) and not arrangement["complete"]:
            return "I mixed the verified parts." if mixed else "I placed the verified parts."
        return "I built and mixed the song." if mixed else "I built the song."
    done = []
    if "setup" in applied and any(change.get("kind") == "tempo" for change in plan.get("changes") or []):
        done.append(f"moved the tempo to {float(plan['project']['tempo_bpm']):g} BPM")
    if "composition" in applied:
        count = len(plan.get("rewrites") or []) - len(state.get("skipped") or [])
        done.append(f"rewrote {count} part{'s' if count != 1 else ''}" if count > 0 else "rewrote the parts")
    if mixed:
        done.append("mixed what's there")
    if not done:
        text = "The mix pass found nothing to change."
    elif len(done) == 1:
        text = f"I {done[0]}."
    else:
        text = f"I {', '.join(done[:-1])} and {done[-1]}."
    if plan.get("work_on_copy") and "setup" in applied:
        text = f"{text} I worked on a copy, so the original is still there."
    return text


async def _diff(state: GoalState, ctx: dispatch.JobContext, snapshot: dict[str, Any], improver: Any) -> dict[str, Any]:
    """The improve planner reads the song and its analysis and picks the changes.

    When it isn't available or its plan doesn't hold up twice, the run mixes and
    masters what's there.
    """
    analysis: dict[str, Any] = {}
    wanted = [("analysis.key_tempo", {"clip_id": None}), ("analysis.roles", {})]
    if improver is not None:
        wanted.append(("analysis.rows", {}))
    advertised = set(ctx.manifest.get("queries") or [])
    for name, args in wanted:
        if name not in advertised:
            continue
        try:
            analysis[name] = await ctx.bridge.query(name, args)
        except Exception as exc:
            log.warning("goal.analysis_failed", query=name, error=str(exc))
    fallback = diff_plan(
        genre=state.get("genre") or "",
        scope=state.get("scope") or "whole_song",
        snapshot=snapshot,
        key_tempo=analysis.get("analysis.key_tempo") or {},
        roles=analysis.get("analysis.roles") or {},
        manifest=ctx.manifest,
        run_id=ctx.run_id,
    )
    if improver is None:
        return fallback
    errors: list[str] = []
    for _ in range(2):
        if _over_budget(_cfg().get("usage")):
            break
        request = ImproveRequest(
            user_text=state.get("user_text") or "",
            genre=state.get("genre") or "",
            scope=state.get("scope") or "whole_song",
            snapshot=snapshot,
            analysis=analysis,
            fallback=fallback,
            manifest=ctx.manifest,
            revision=state.get("revision_note") or "",
            errors=errors,
            tier=ctx.tier,
            run_id=ctx.run_id,
            user_id=ctx.user_id,
            usage=_cfg().get("usage"),
        )
        try:
            raw = improver(request)
            if inspect.isawaitable(raw):
                raw = await raw
            plan, errors = normalize_improve(_parse_plan(raw), base=fallback, snapshot=snapshot, manifest=ctx.manifest, run_id=ctx.run_id)
        except (TypeError, ValueError, json.JSONDecodeError) as exc:
            plan, errors = None, [str(exc)[:300]]
        except Exception as exc:
            log.warning("goal.improver_failed", error=str(exc))
            return fallback
        if plan is not None:
            return plan
    log.warning("goal.improve_plan_rejected", errors=errors[:4])
    return fallback


async def _apply(ctx: dispatch.JobContext, commands: list[dict[str, Any]], label: str, digest: str | None, phase: str,
                 *, failure: dict[str, Any] | None = None) -> tuple[list[dict[str, Any]], str | None]:
    if not commands:
        return [], None
    verified = ctx.meta.get("goal_verified_revision")
    if not digest or (verified and digest != verified):
        return [], "The project changed since the last verified production edit. I paused before applying further changes."
    limit = int((ctx.manifest.get("limits") or {}).get("max_commands_per_batch") or 16)
    receipts: list[dict[str, Any]] = []
    index = 0
    for chunk in split_batches(commands, max_commands=limit, max_bytes=batch_byte_limit(ctx.manifest)):
        if await ctx.bridge.steering(ctx.meta.get("steering_seen") or []):
            if failure is not None:
                failure["code"] = "steered"
            return receipts, "Paused production between verified edits to consider the user's updated instructions."
        operation = f"{ctx.payload.get('goal_thread_id') or ctx.run_id}:{phase}:{index}"
        sent = [Command(command["name"], command["args"], command_id=command.get("command_id") or stable_id(ctx.run_id, f"{operation}:{offset}:{command['name']}")) for offset, command in enumerate(chunk)]
        result = await ctx.bridge.batch(sent, label=label, expected_state_digest=digest,
                                        batch_id=stable_id(ctx.run_id, operation), already_confirmed=True)
        if not result.ok:
            error = result.error or {}
            if failure is not None:
                failure.update(error)
            if error.get("code") == "unknown_outcome" or (not result.rolled_back and not result.user_declined):
                raise BridgeError("unknown_outcome", "The DAW could not verify the production edit. Check the project before retrying.")
            log.warning("goal.batch_failed", phase=phase, commands=len(sent), code=error.get("code"), message=error.get("message"))
            return receipts, f"I didn't finish the song. {_failure_text(error)}"
        receipts.extend(result.receipts)
        digest = result.state_digest or None
        if digest:
            ctx.meta["goal_verified_revision"] = digest
        index += len(chunk)
    return receipts, None


def _failure_text(error: dict[str, Any]) -> str:
    detail = error.get("message") or "the project rejected the change"
    if detail == "v3_provider_plan_too_large":
        return "The parts were too big for the editor to take in one step."
    if isinstance(detail, str) and detail.startswith("v3_"):
        return f"The editor couldn't apply that part ({detail})."
    return _sentence(str(detail))


def _join(state: GoalState, receipts: list[dict[str, Any]] | None) -> list[dict[str, Any]]:
    return list(state.get("receipts") or []) + list(receipts or [])


async def finalize(state: GoalState) -> dict[str, Any]:
    arrangement = state.get("arrangement_verification") or {}
    if result := state.get("result_text"):
        text = result
    elif state.get("rejected"):
        text = "Cancelled. I didn't change the project."
    else:
        review = (state.get("review") or "").strip()
        if review:
            # The plan summary is the proposal shown before Build it.
            # After the work, report the result instead of repeating "I'll...".
            text = review
        else:
            summary = (state.get("plan") or {}).get("summary") or "Done."
            text = summary if summary.endswith((".", "!", "?")) else f"{summary}."
        notes = list((state.get("plan") or {}).get("feasibility", {}).get("notes") or [])
        skipped = state.get("skipped") or []
        if skipped:
            notes.append(f"I left out {', '.join(skipped)} because I couldn't write {'it' if len(skipped) == 1 else 'them'} safely.")
        if reuse_skipped := state.get("reuse_skipped"):
            notes.append(f"I could not safely arrange {', '.join(reuse_skipped)}.")
        if notes:
            text = text + " " + " ".join(notes)
    incomplete = bool(arrangement and not arrangement["complete"])
    if incomplete and not state.get("result_text"):
        text = f"The arrangement is partial. I verified {arrangement['verified_parts']} of {arrangement['required_parts']} required parts. {text.removeprefix('Finished. ')}"
    cancelled = state.get("rejected") or await _cancelled(_cfg()["ctx"])
    status = "cancelled" if cancelled else "partial" if incomplete or state.get("skipped") or state.get("reuse_skipped") or state.get("result_text") else "completed"
    if status == "partial" and not state.get("receipts") and not state.get("applied"):
        status = "blocked"
    return {"stop": True, "result_text": text, "summary": text.split("\n", 1)[0][:200],
            "phase": "finalize", "completion_status": status, "stopped_at": state.get("phase")}


def route_after_setup(state: GoalState) -> str:
    return "finalize" if state.get("stop") else "composition"


def route_after_composition(state: GoalState) -> str:
    return "finalize" if state.get("stop") else "arrangement"


def route_after_arrangement(state: GoalState) -> str:
    return "finalize" if state.get("stop") else "mix"


def route_after_mix(state: GoalState) -> str:
    return "finalize" if state.get("stop") else "master"


def route_after_master(state: GoalState) -> str:
    return "finalize" if state.get("stop") else "review"


def compile_graph(checkpointer: Any):
    builder = StateGraph(GoalState)
    for name, node in (
        ("load_context", load_context), ("feasibility", feasibility), ("build_plan", build_plan),
        ("approve", approve), ("setup", setup), ("composition", composition), ("arrangement", arrangement),
        ("mix", mix), ("master", master), ("review", review), ("finalize", finalize),
    ):
        builder.add_node(name, node)
    builder.add_edge(START, "load_context")
    builder.add_edge("load_context", "feasibility")
    builder.add_conditional_edges("feasibility", route_after_feasibility, {"build_plan": "build_plan", "finalize": "finalize"})
    builder.add_conditional_edges("build_plan", route_after_plan, {"approve": "approve", "finalize": "finalize"})
    builder.add_conditional_edges("approve", route_after_approve, {"setup": "setup", "build_plan": "build_plan", "finalize": "finalize"})
    builder.add_conditional_edges("setup", route_after_setup, {"composition": "composition", "finalize": "finalize"})
    builder.add_conditional_edges("composition", route_after_composition, {"arrangement": "arrangement", "finalize": "finalize"})
    builder.add_conditional_edges("arrangement", route_after_arrangement, {"mix": "mix", "finalize": "finalize"})
    builder.add_conditional_edges("mix", route_after_mix, {"master": "master", "finalize": "finalize"})
    builder.add_conditional_edges("master", route_after_master, {"review": "review", "finalize": "finalize"})
    builder.add_edge("review", "finalize")
    builder.add_edge("finalize", END)
    return builder.compile(checkpointer=checkpointer)


def register_goal() -> None:
    dispatch.register("goal", run_goal, resume=resume_goal)


async def run_goal(ctx: dispatch.JobContext) -> dispatch.JobOutcome:
    return await invoke_goal(ctx, resume_value=None)


async def resume_goal(ctx: dispatch.JobContext) -> dispatch.JobOutcome:
    return await invoke_goal(ctx, resume_value=ctx.payload.get("answer"))


async def invoke_goal(ctx: dispatch.JobContext, *, resume_value: Any) -> dispatch.JobOutcome:
    supplied = ctx.meta.get("checkpointer")
    if supplied is not None:
        return await _invoke(ctx, resume_value, supplied)
    from ...llm.checkpointer import checkpointer as open_checkpointer

    async with open_checkpointer() as saver:
        return await _invoke(ctx, resume_value, saver)


async def _invoke(ctx: dispatch.JobContext, resume_value: Any, saver: Any) -> dispatch.JobOutcome:
    from ...llm.registry import get_registry
    from ...llm.usage import UsageCallback

    started = time.monotonic()
    usage = ctx.meta.get("usage")
    if usage is None:
        usage = UsageCallback(get_registry(), run_id=ctx.run_id, user_id=ctx.user_id, role="goal_planner", budget_usd=ctx.budget_usd, persist=bool(ctx.meta.get("persist_usage", True)))
    app = compile_graph(saver)
    config: RunnableConfig = {
        "configurable": {
            "thread_id": ctx.payload.get("goal_thread_id") or ctx.run_id,
            "bridge": ctx.bridge,
            "planner": ctx.meta.get("planner") or model_planner,
            "improver": ctx.meta["improver"] if "improver" in ctx.meta else model_improver,
            "spec_writer": ctx.meta.get("spec_writer"),
            "ctx": ctx,
            "usage": usage,
        },
        "recursion_limit": 30,
    }
    graph_input: Any = {"user_text": ctx.payload.get("text") or ""} if resume_value is None else GraphCommand(resume=resume_value)
    continuation = ctx.payload.get("resume_production")
    previous: dict[str, Any] = {}
    if resume_value is not None or continuation:
        checkpoint = await app.aget_state(config)
        previous = checkpoint.values or {}
        pending_plan = previous.get("plan")
        if pending_plan and get_settings().is_local and not pending_plan.get("composer_provider"):
            return dispatch.JobOutcome(text="Create and approve a fresh plan to choose the Composer for this build.",
                                       details={"status": "blocked", "error": "unpinned_composer_provider"})
        if (pending_plan or {}).get("composer_provider") == "direct_midi" and not get_settings().is_local:
            return dispatch.JobOutcome(text="This approved build uses Direct MIDI and can continue in local development.",
                                       details={"status": "blocked", "error": "composer_provider_unavailable"})
    if continuation:
        last_arrangement = previous.get("arrangement_verification") or {}
        current = await ctx.bridge.snapshot("essential")
        if (not previous.get("approved") or (previous.get("plan") or {}).get("plan_id") != continuation.get("plan_id")
                or not continuation.get("verified_revision") or current.get("state_digest") != continuation["verified_revision"]
                or not (ctx.manifest.get("access") or {}).get("can_mutate", True)):
            return dispatch.JobOutcome(text="I couldn't confirm that the last approved build still matches the current project.",
                                       details={"status": "blocked", "error": "unverified_production_checkpoint"})
        missing = last_arrangement.get("missing_parts") or []
        phase = previous.get("stopped_at")
        made = previous.get("made") or {}
        if phase == "composition" or (phase == "arrangement" and missing and not last_arrangement.get("safe_missing_retry")) or any(
            key in made and made[key].get("clips") for key in missing
        ):
            return dispatch.JobOutcome(text="The previous build may have placed part of a phrase. I stopped before writing any more clips.",
                                       details={"status": "blocked", "error": "partial_clip_placement"})
        if missing:
            after = "setup"
        elif last_arrangement.get("complete") and phase in {"mix", "master"}:
            after = "arrangement" if phase == "mix" else "mix"
        else:
            return dispatch.JobOutcome(text="The previous checkpoint does not identify a safe unfinished production phase.",
                                       details={"status": "blocked", "error": "unsupported_production_checkpoint"})
        ctx.meta["goal_verified_revision"] = current["state_digest"]
        await app.aupdate_state(config, {"stop": False, "result_text": "", "receipts": [], "skipped": [], "reuse_skipped": [],
                                         "resume_missing": missing if missing else None}, as_node=after)
        graph_input = None
    try:
        result = await _ainvoke(app, graph_input, config)
    finally:
        flush = getattr(usage, "flush", None)
        if flush is not None:
            await flush()
    result = await _with_checkpoint(app, config, result)
    paused = interrupt_value(result)
    totals = getattr(usage, "totals", None)
    merged = merge_usage(result.get("usage"), totals.to_json() if totals is not None and hasattr(totals, "to_json") else None)
    if paused and ctx.payload.get("ask_via_agent"):
        # The agent writes the question card from this plan and answers it with produce_decide.
        question = {"question_id": paused.get("question_id"), "kind": paused.get("kind"), "plan": paused.get("plan")}
        return dispatch.JobOutcome(text="", summary=result.get("summary"), usage=merged, waiting_user=True, phase=paused.get("phase") or paused.get("kind"),
                                   latency_ms=_latency(started), details={"question": question})
    if paused:
        await ctx.bridge.ask(
            paused.get("question_id") or f"goal:{ctx.run_id}",
            paused.get("kind") or "clarify",
            paused.get("prompt") or "Continue?",
            paused.get("options") or [],
            allow_free_text=bool(paused.get("allow_free_text", True)),
            plan=paused.get("plan") if paused.get("kind") == "approve_plan" else None,
        )
        return dispatch.JobOutcome(text="", summary=result.get("summary"), usage=merged, waiting_user=True, phase=paused.get("phase") or paused.get("kind"), latency_ms=_latency(started))
    text = result.get("result_text") or "Done."
    already = str(ctx.meta.get("streamed_reply") or "").strip()
    if not ctx.payload.get("ask_via_agent") and text.strip() and not already.endswith(text.strip()):
        await stream_text(ctx.bridge, ctx.payload.get("message_id") or ctx.run_id, text)
    details = _details(result)
    details.update(plan_id=(result.get("plan") or {}).get("plan_id"), verified_revision=ctx.meta.get("goal_verified_revision"))
    return dispatch.JobOutcome(
        text=text, receipts=list(result.get("receipts") or []), summary=result.get("summary") or text[:200],
        usage=merged, phase=result.get("phase") or "finalize", latency_ms=_latency(started), details=details,
    )


def _details(result: dict[str, Any]) -> dict[str, Any]:
    plan = result.get("plan") or {}
    return {
        "kind": result.get("kind") or ("improve" if plan.get("kind") == "diff" else "new_song"),
        "genre": result.get("genre") or None,
        "plan_title": plan.get("title"),
        "composer_provider": plan.get("composer_provider"),
        "plan_summary": plan.get("summary"),
        "approved": bool(result.get("approved")),
        "cancelled": result.get("completion_status") == "cancelled",
        "applied": list(dict.fromkeys(result.get("applied") or [])),
        "status": result.get("completion_status") or "failed",
        "skipped": list(result.get("skipped") or []) + list(result.get("reuse_skipped") or []),
        "stopped_at": result.get("stopped_at") or result.get("phase"),
        "review": result.get("review") or None,
        "music_evaluation": result.get("music_evaluation"),
        "arrangement_verification": result.get("arrangement_verification"),
        "audio_verification": result.get("audio_verification"),
        "background_trims_db": result.get("background_trims_db") or {},
    }


async def model_planner(request: PlanRequest) -> PlanDraft:
    from langchain_core.messages import HumanMessage, SystemMessage

    from ...llm.registry import get_registry

    registry = get_registry()
    resolved = registry.model("goal_planner", tier=request.tier)
    chain = resolved.runnable(structured_output=PlanDraft, callbacks=[request.usage] if request.usage is not None else None,
                              attempt="repair_infeasible_plan" if request.errors else "initial")
    messages = [
        SystemMessage(content=system_prompt(request.genre, direct_song=request.direct_song)),
        HumanMessage(content=human_prompt(user_text=request.user_text, genre=request.genre, snapshot=request.snapshot,
                                         revision=request.revision, errors=request.errors, length_seconds=request.length_seconds,
                                         intended_use=request.intended_use, reference_clip_ids=request.reference_clip_ids,
                                         instruments=request.manifest.get('instruments') if request.direct_song else None)),
    ]
    return await chain.ainvoke(registry.prepare_messages(resolved.provider, messages))


async def model_improver(request: ImproveRequest) -> ImproveDraft:
    from langchain_core.messages import HumanMessage, SystemMessage

    from ...llm.registry import get_registry

    registry = get_registry()
    resolved = registry.model("goal_planner", tier=request.tier)
    chain = resolved.runnable(structured_output=ImproveDraft, callbacks=[request.usage] if request.usage is not None else None,
                              attempt="repair_infeasible_plan" if request.errors else "initial")
    messages = [
        SystemMessage(content=improve_system_prompt(request.genre)),
        HumanMessage(content=improve_human_prompt(
            user_text=request.user_text, genre=request.genre, scope=request.scope, snapshot=request.snapshot,
            analysis=request.analysis, fallback=request.fallback, manifest=request.manifest,
            revision=request.revision, errors=request.errors,
        )),
    ]
    return await chain.ainvoke(registry.prepare_messages(resolved.provider, messages))


def _parse_plan(raw: Any) -> dict[str, Any]:
    if isinstance(raw, (PlanDraft, ImproveDraft)):
        parsed = json.loads(raw.plan_json or "{}")
    elif isinstance(raw, dict) and "plan_json" in raw and "sections" not in raw:
        parsed = json.loads(raw.get("plan_json") or "{}")
    elif isinstance(raw, dict):
        parsed = raw
    elif hasattr(raw, "model_dump"):
        return _parse_plan(raw.model_dump())
    else:
        raise TypeError("planner returned an unexpected plan")
    if not isinstance(parsed, dict):
        raise ValueError("plan_json must be an object")
    if isinstance(raw, (PlanDraft, ImproveDraft)) and raw.summary and not parsed.get("summary"):
        parsed["summary"] = raw.summary
    return parsed


def _over_budget(usage: Any) -> bool:
    check = getattr(usage, "over_budget", None)
    return bool(check()) if callable(check) else False


async def _cancelled(ctx: dispatch.JobContext) -> bool:
    from ...bridge import relay

    return await relay.is_cancelled(ctx.bridge.redis, ctx.run_id)


async def _ainvoke(app: Any, graph_input: Any, config: RunnableConfig) -> dict[str, Any]:
    try:
        result = await app.ainvoke(graph_input, config)
    except Exception as exc:
        if exc.__class__.__name__ != "GraphInterrupt":
            raise
        raw = exc.args[0] if exc.args else ()
        interrupts = list(raw) if isinstance(raw, (list, tuple)) else [raw]
        return {"__interrupt__": interrupts}
    return result if isinstance(result, dict) else {}


async def _with_checkpoint(app: Any, config: RunnableConfig, result: dict[str, Any]) -> dict[str, Any]:
    interrupts = result.get("__interrupt__")
    snap = None
    try:
        snap = await app.aget_state(config)
        values = dict(getattr(snap, "values", None) or {})
    except Exception:
        values = {}
    merged = {**values, **{key: value for key, value in result.items() if key != "__interrupt__"}}
    if interrupts:
        merged["__interrupt__"] = interrupts
    elif snap is not None and not merged.get("result_text"):
        pending = tuple(getattr(snap, "interrupts", ()) or ())
        if pending:
            merged["__interrupt__"] = pending
    return merged


def _latency(started: float) -> dict[str, int]:
    return {"total_ms": int((time.monotonic() - started) * 1000)}
