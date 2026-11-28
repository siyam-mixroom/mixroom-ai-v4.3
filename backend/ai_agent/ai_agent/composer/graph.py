"""Turn one CompositionBrief into MIDI commands: a new clip, or new notes for an existing clip.

    load skills → pattern search → write_spec → validate
    A failed spec is rewritten at most twice. Library patterns are examples in
    the prompt. The model still returns notation, and the renderer still expands it.
    The caller inserts the commands in the same transaction as the rest of the batch.
"""
from __future__ import annotations

import inspect
import json
import time
from collections.abc import Awaitable, Callable
from functools import partial
from typing import Any

from pydantic import BaseModel, Field

from ..config import get_settings
from ..graphs.common import stable_id
from ..observability.logging import get_logger
from .brief import build_brief, compose_problem, find_clip
from .context import brief_length, build_context, harmony_problem
from .evaluate import evaluate, rank
from .models import Candidate, MidiNote, MidiTrack, contract_problems
from .patterns import retrieve_patterns
from .prompt import human_prompt, system_prompt
from .providers import MidiLlmProvider, ProviderError
from .refine import reduce_strong_beat_tension
from .rules_provider import RulesProvider
from .source import IncompleteSource, note_limit
from .source import source_notes as read_source_notes
from .validate import Validation, insertion_commands, validate, validate_notes

log = get_logger("composer")

_ATTEMPTS = 3


class SpecDraft(BaseModel):
    """Lowest-common-denominator structured output. Notation is a JSON string."""

    instrument_id: str = Field(description="An instrument_id from the prompt list.")
    reason: str = Field(max_length=200)
    summary: str = Field(max_length=300)
    notation_json: str = Field(description="JSON object for the notation of this role.")
    swing: float = 0
    velocity: str = "med"
    humanize: float = 0


async def realize_commands(
    commands: list[dict[str, Any]],
    *,
    snapshot: dict[str, Any],
    manifest: dict[str, Any],
    user_text: str,
    digest: str | None,
    run_id: str,
    writer: Any | None = None,
    pattern_store: Any | None = None,
    read_notes: Callable[[str], Awaitable[Any]] | None = None,
    usage: Any = None,
    evidence: list[dict[str, Any]] | None = None,
) -> tuple[list[dict[str, Any]], str | None]:
    """Replace compose commands with midi.create_clip, or midi.replace_notes for a rewrite. Leave every other command as it is."""
    from ..graphs.agent.check import COMPOSE_NAMES

    expanded: list[dict[str, Any]] = []
    for command in commands:
        if command["name"] not in COMPOSE_NAMES:
            expanded.append(command)
            continue
        args = command["args"]
        if problem := compose_problem(args):
            return [], f"I couldn't write that part safely, so I didn't change the project. {problem}"
        source_notes = None
        if args.get("clip_id"):
            clip = find_clip(snapshot, args["clip_id"])
            if clip is None:
                return [], f"I couldn't find clip {args['clip_id']}, so I didn't change the project."
            if clip.get("kind") not in (None, "midi"):
                return [], f"compose rewrites MIDI clips only, and {clip.get('name') or args['clip_id']} is audio. I didn't change the project."
            try:
                original = await read_source_notes(clip, read_notes)
            except IncompleteSource as exc:
                return [], f"incomplete_source: {exc}. The original MIDI clip was preserved."
            limit = note_limit(manifest)
            if len(original) > limit:
                return [], f"unsupported_replacement: the source has {len(original)} notes, above the {limit}-note full-replacement limit."
            source_notes = [note.model_dump() for note in original]
        try:
            brief = build_brief(args, snapshot, manifest, user_text=user_text, digest=digest, run_id=run_id, source_notes=source_notes)
        except (KeyError, TypeError, ValueError) as exc:
            return [], f"I couldn't write that part safely, so I didn't change the project. {_short_write_error(exc)}"
        if problems := contract_problems("CompositionBrief", brief):
            return [], f"I couldn't use that composition brief. {problems[0]}"
        if brief.get("harmony") and (problem := harmony_problem(brief["harmony"], brief["project"])):
            return [], f"I couldn't use the shared harmony. {problem}"
        brief["musical_context"] = await build_context(brief, snapshot, read_notes, args.get("staged_parts"))
        provider = args.get("provider") or ("llm" if writer is not None else get_settings().composer_provider)
        if args.get("operation"):
            brief["operation"] = args["operation"]
            brief["variation_kind"] = args.get("variation_kind")
            brief["variation_amount"] = args.get("variation_amount")
            provider = "rules"
        if args.get("performance") is not None:
            if problems := contract_problems("Performance", args["performance"]):
                return [], f"Invalid performance controls. {problems[0]}"
            brief["performance"] = args["performance"]
        brief["refinement_cycles"] = args.get("refinement_cycles", 0)
        candidate, report, rejected = await _select_candidate(brief, manifest, provider, args.get("provider") is not None,
                                                              writer, pattern_store, usage)
        if candidate is None:
            detail = "; ".join(item["message"] for item in rejected[:3])
            return [], f"I couldn't write that part safely, so I didn't change the project. {detail}"
        track = candidate.tracks[0]
        try:
            expanded.extend(insertion_commands(brief, {"instrument": {"instrument_id": track.instrument_id}},
                                               [note.model_dump() for note in track.notes], manifest))
        except ValueError as exc:
            return [], f"I couldn't place that part safely. {exc}"
        if evidence is not None:
            evidence.append({"candidate_id": candidate.candidate_id, "provider": candidate.provider,
                             "provider_revision": candidate.provider_revision, "seed": candidate.seed, "provenance": candidate.provenance,
                             "project_revision": candidate.project_revision, "generation_seconds": round(candidate.generation_seconds, 3),
                             "evaluation": report, "rejected": rejected[:3]})
    limits = manifest.get("limits") or {}
    if len(expanded) > (limits.get("max_commands_per_batch") or 16):
        return [], "The generated phrases exceed the editor's atomic command capacity."
    added_rows = sum("new_row" in (item.get("args", {}).get("destination") or {}) for item in expanded)
    if added_rows and len(snapshot.get("rows") or []) + added_rows > (limits.get("max_rows") or 64):
        return [], "The generated phrases exceed the editor's row capacity."
    return expanded, None


async def _select_candidate(brief, manifest, provider, explicit, writer, pattern_store, usage):
    settings = get_settings()
    count = brief.get("n_candidates") or 1
    refinements = min(brief.get("refinement_cycles", 0), count - 1)
    initial_count = count - refinements
    order = [provider]
    if provider == "hybrid":
        order = ["llm", "midi_llm", "rules"] if settings.composer_midi_llm_enabled else ["llm", "rules"]
    elif provider == "midi_llm" and not explicit:
        order.append("llm")
    if count > 1 and provider in {"llm", "rules", "hybrid"}:
        order.extend(["rules"] * (count - 1))
    eligible = []
    rejected = []
    for index, kind in enumerate(order):
        if len(eligible) == initial_count or (usage is not None and usage.over_budget()):
            break
        variation = {**brief, "seed": (brief.get("seed") or 0) + index}
        try:
            if kind == "llm":
                candidate = await _llm_candidate(variation, manifest, writer, pattern_store, usage)
            else:
                adapter = MidiLlmProvider(settings) if kind == "midi_llm" else RulesProvider()
                candidate = await adapter.generate(variation, manifest, time_budget=settings.composer_midi_llm_timeout)
                track = candidate.tracks[0]
                instrument = next((item for item in manifest.get("instruments") or [] if item.get("instrument_id") == track.instrument_id), None)
                if instrument is None:
                    raise ProviderError("instrument_unavailable", "The candidate instrument is unavailable.")
                result = validate_notes([note.model_dump() for note in track.notes], brief, manifest, instrument, pitched=not track.percussion)
                if not result.ok:
                    raise ProviderError("candidate_rejected", "; ".join(result.errors[:3]))
            report = evaluate(candidate, brief)
            eligible.append((candidate, report))
        except (ProviderError, ValueError) as exc:
            rejected.append({"provider": kind, "code": exc.code if isinstance(exc, ProviderError) else "candidate_rejected",
                             "message": _short_write_error(exc)})
    if not eligible:
        return None, {}, rejected or [{"code": "budget", "message": "The run reached its model usage limit."}]
    candidate, report = max(eligible, key=lambda item: rank(item[1], brief))
    for _ in range(refinements):
        if usage is not None and usage.over_budget():
            break
        track = candidate.tracks[0]
        instrument = next((item for item in manifest.get("instruments") or [] if item.get("instrument_id") == track.instrument_id), None)
        if instrument is None:
            break
        improved = reduce_strong_beat_tension(candidate, report, brief, instrument)
        if improved is None:
            break
        corrected = validate_notes([note.model_dump() for note in improved.tracks[0].notes], brief, manifest, instrument)
        if not corrected.ok:
            break
        measure = evaluate(improved, brief)
        if rank(measure, brief) <= rank(report, brief):
            break
        eligible.append((improved, measure))
        candidate, report = improved, measure
    report["alternatives"] = [{"provider": item.provider, "seed": item.seed, "metrics": other["metrics"]}
                              for item, other in eligible if item.candidate_id != candidate.candidate_id]
    return candidate, report, rejected


async def _llm_candidate(brief, manifest, writer, pattern_store, usage) -> Candidate:
    started = time.monotonic()
    brief = await _attach_patterns(brief, pattern_store)
    spec, validation = await _write_until_valid(brief, manifest, writer, usage=usage)
    if spec is None or validation is None or isinstance(validation, _Rejected) or not validation.ok:
        raise ProviderError("candidate_rejected", "; ".join((validation.errors if validation else ["no usable notation"])[:3]))
    role, project = brief["role"], brief["project"]
    model_ref = None
    if writer is None:
        from ..llm.registry import RegistryError, get_registry

        try:
            model_ref = get_registry().candidates_for("composer")[0]
        except RegistryError:
            pass
    return Candidate(candidate_id=stable_id(brief["brief_id"], f"llm:{brief['seed']}"), provider="llm",
                     provider_revision=model_ref,
                     seed=brief["seed"], project_revision=brief["project_digest"], context_ref=brief["brief_id"],
                     tracks=[MidiTrack(track_id=f"generated:{role}", role=role, instrument_id=spec["instrument"]["instrument_id"],
                                       percussion=role == "drums", length_beats=brief_length(brief), project_start_beat=brief["target"]["start_beat"],
                                       section=(brief.get("section") or {}).get("name"), notes=[MidiNote.model_validate(note) for note in validation.notes])],
                     tempo_events=[(0, project["tempo_bpm"])], meter_events=[(0, project["meter"]["numerator"], project["meter"]["denominator"])],
                     generation_seconds=time.monotonic() - started, provenance={"renderer": "rules", "writer": "injected" if writer else "configured"})


async def _attach_patterns(brief: dict[str, Any], store: Any | None) -> dict[str, Any]:
    if brief.get("patterns"):
        return brief
    try:
        hits = await retrieve_patterns(brief, store=store)
    except Exception as exc:
        log.warning("pattern.search_failed", error=str(exc))
        return {**brief, "patterns": []}
    return {**brief, "patterns": [hit.to_prompt() for hit in hits]}


class _Rejected:
    ok = False

    def __init__(self, errors: list[str]):
        self.errors = errors


def _short_write_error(exc: Exception) -> str:
    text = " ".join(str(exc).split("CompletionUsage", 1)[0].split())
    return (text[:240] or "the part could not be written").rstrip(" -")


async def _write_until_valid(brief: dict[str, Any], manifest: dict[str, Any], writer: Any | None, *, usage: Any = None):
    errors: list[str] = []
    spec = None
    validation = None
    for _ in range(_ATTEMPTS):
        if usage is not None and usage.over_budget():
            return None, _Rejected(["The run reached its model usage limit."])
        try:
            spec = await _call(writer or partial(_model_writer, usage=usage), brief, errors, manifest)
        except (TypeError, ValueError, json.JSONDecodeError) as exc:
            errors = [_short_write_error(exc)]
            continue
        except Exception as exc:
            errors = [_short_write_error(exc)]
            log.warning("composer.write_failed", error=errors[0])
            if "length limit" in errors[0]:
                break
            continue
        spec = {"spec_id": brief["brief_id"], "brief_id": brief["brief_id"], **spec}
        if writer is not None and "summary" not in spec:
            spec["summary"] = f"Generated {brief['role']} part."
        problems = contract_problems("CompositionSpec", spec)
        if problems:
            validation = Validation(False, problems)
        else:
            _force_instrument(spec, brief)
            validation = validate(spec, brief, manifest)
        if validation.ok:
            return spec, validation
        errors = validation.errors
    if validation is None and errors:
        return None, _Rejected(errors)
    return spec, validation


async def _call(writer: Any, brief: dict[str, Any], errors: list[str], manifest: dict[str, Any]) -> dict[str, Any]:
    if "manifest" in inspect.signature(writer).parameters:
        result = writer(brief, errors, manifest)
    else:
        result = writer(brief, errors)
    if inspect.isawaitable(result):
        result = await result
    if isinstance(result, SpecDraft):
        return _from_draft(result, brief)
    if not isinstance(result, dict):
        raise TypeError("composer returned an unexpected spec")
    if "notation_json" in result and "notation" not in result:
        return _from_draft(SpecDraft.model_validate(result), brief)
    return result


def _from_draft(draft: SpecDraft, brief: dict[str, Any]) -> dict[str, Any]:
    notation = json.loads(draft.notation_json or "{}")
    if not isinstance(notation, dict):
        raise ValueError("notation_json must be an object")
    return {
        "spec_id": brief["brief_id"],
        "brief_id": brief["brief_id"],
        "role": brief["role"],
        "instrument": {"instrument_id": draft.instrument_id, "reason": draft.reason[:200] or "fits the brief"},
        "notation": notation,
        "performance": {"swing": draft.swing, "velocity": draft.velocity if draft.velocity in {"soft", "med", "hard"} else "med", "humanize": draft.humanize},
        "summary": draft.summary[:300] or "New part.",
        "seed": brief.get("seed") or 0,
    }


def _force_instrument(spec: dict[str, Any], brief: dict[str, Any]) -> None:
    forced = (brief.get("constraints") or {}).get("instrument_id")
    if forced:
        spec.setdefault("instrument", {})["instrument_id"] = forced


async def _model_writer(brief: dict[str, Any], errors: list[str], manifest: dict[str, Any], *, usage: Any = None) -> SpecDraft:
    from langchain_core.messages import HumanMessage, SystemMessage

    from ..llm.registry import get_registry

    registry = get_registry()
    resolved = registry.model("composer")
    chain = resolved.runnable(structured_output=SpecDraft, callbacks=[usage] if usage is not None else None)
    messages = [
        SystemMessage(content=system_prompt(brief, manifest)),
        HumanMessage(content=human_prompt(brief, errors)),
    ]
    return await chain.ainvoke(registry.prepare_messages(resolved.provider, messages))
