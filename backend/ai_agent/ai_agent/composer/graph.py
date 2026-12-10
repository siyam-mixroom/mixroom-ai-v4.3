"""Turn one CompositionBrief into MIDI commands: a new clip, or new notes for an existing clip.

The notation provider renders a CompositionSpec. Direct MIDI supplies the events
itself. The caller inserts validated commands in the same transaction as the rest
of the batch.
"""
from __future__ import annotations

import asyncio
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
from .context import brief_length, build_context, harmony_problem, harmony_spans, resolve_references
from .direct_midi import DraftResult, generate_direct_midi
from .drum_edit import hat_interval, phrase_hats, requested_ending_fill
from .evaluate import comparable_preferences, evaluate
from .models import Candidate, MidiNote, MidiTrack, contract_problems
from .patterns import retrieve_patterns
from .prompt import human_prompt, system_prompt
from .providers import MidiLlmProvider, ProviderError
from .refine import align_bass_attack, reduce_strong_beat_tension
from .rules_provider import RulesProvider
from .source import IncompleteSource, replacement_limit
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
    share_new_row: bool = False,
    provider_diagnostics: list[dict[str, Any]] | None = None,
    repair_with_rules: bool = False,
    creative_provider: str | None = None,
    initial_direct_draft: DraftResult | None = None,
    read_window: Callable[[dict[str, Any]], Awaitable[Any]] | None = None,
) -> tuple[list[dict[str, Any]], str | None]:
    """Replace compose commands with midi.create_clip, or midi.replace_notes for a rewrite. Leave every other command as it is."""
    from ..graphs.agent.check import COMPOSE_NAMES

    expanded: list[dict[str, Any]] = []
    reference_rows: set[int] = set()
    settings = get_settings()
    deadline = time.monotonic() + settings.composer_request_timeout
    default_provider = creative_provider or ("llm" if writer is not None else settings.composer_provider)
    for command in commands:
        if command["name"] not in COMPOSE_NAMES:
            expanded.append(command)
            continue
        args = command["args"]
        if problem := compose_problem(args):
            return [], f"I couldn't write that part safely, so I didn't change the project. {problem}"
        provider = args.get("provider") or default_provider
        if args.get("operation"):
            provider = "rules"
        direct_midi = provider == "direct_midi"
        if direct_midi and not settings.is_local:
            return [], "Direct MIDI is available only in local development."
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
            limit = replacement_limit(manifest)
            if len(original) > limit:
                return [], f"unsupported_replacement: the source has {len(original)} notes, above the {limit}-note full-replacement limit."
            source_notes = [note.model_dump() for note in original]
        try:
            brief = build_brief(args, snapshot, manifest, user_text=user_text, digest=digest, run_id=run_id, source_notes=source_notes)
        except (KeyError, TypeError, ValueError) as exc:
            return [], f"I couldn't write that part safely, so I didn't change the project. {_short_write_error(exc)}"
        if problems := contract_problems("CompositionBrief", brief):
            return [], f"I couldn't use that composition brief. {problems[0]}"
        constraints = brief["constraints"]
        interval = hat_interval(user_text) if source_notes and brief["role"] == "drums" else None
        phrasing = args.get("hat_phrasing") or {}
        if interval is None:
            interval = phrasing.get("interval_bars")
        if interval is not None and source_notes:
            fill = requested_ending_fill(user_text, phrasing.get("ending_fill", False))
            if constraints.get("preserve_pitch_sequence") and fill:
                return [], "Adding a fill would change the exact pitch sequence."
            instrument = next((item for item in manifest.get("instruments", [])
                               if item["instrument_id"] == constraints.get("instrument_id")), None)
            try:
                notes, changes = phrase_hats(brief, instrument, source_notes, interval, fill)
                expanded.extend(insertion_commands(brief, {}, notes, manifest))
            except ValueError as exc:
                return [], f"I couldn't apply the requested drum edit. {exc}"
            if evidence is not None:
                evidence.append({"provider": "scoped_drum_edit", "clip_id": args["clip_id"], **changes})
            continue
        if constraints.get("preserve_pitch_sequence") and (not direct_midi or not source_notes):
            return [], "Keeping the exact pitch sequence requires a Direct MIDI rewrite of an existing MIDI clip."
        if constraints.get("exact_harmony") and (not direct_midi or not brief.get("harmony") or brief["role"] == "drums"):
            return [], "Exact harmony requires a pitched Direct MIDI part and an explicit chord progression."
        if brief.get("harmony") and (problem := harmony_problem(brief["harmony"], brief["project"])):
            return [], f"I couldn't use the shared harmony. {problem}"
        if brief.get("harmony"):
            spans = harmony_spans(brief["harmony"], brief_length(brief))
            if not spans or spans[-1][1] < brief_length(brief) - 1e-6:
                return [], "The chord changes exceed the supported harmonic span count."
        try:
            brief["relationships"] = resolve_references(brief, args, snapshot)
        except ValueError as exc:
            return [], f"I couldn't use the musical references. {exc}"
        if brief.get("harmony"):
            if share_new_row:
                brief["harmony_origin"] = "approved_plan" if args.get("approved_harmony") else "plan"
            else:
                brief["harmony_origin"] = "explicit"
        brief["musical_context"] = await build_context(
            brief, snapshot, read_notes, args.get("staged_parts"), include_note_events=direct_midi,
            production_context=direct_midi and args.get("production_context") is True, read_window=read_window,
        )
        if missing := brief["musical_context"].get("missing_references"):
            return [], f"I couldn't read the requested MIDI references within the project limits: {', '.join(missing)}."
        if incomplete := brief["musical_context"].get("incomplete_required_context"):
            return [], f"The required production MIDI exceeds the context limit: {', '.join(incomplete)}."
        if not brief.get("harmony") and any(item["relation"] == "follow_harmony" for item in brief["relationships"]):
            if not brief["musical_context"]["harmony_spans"]:
                return [], "I couldn't verify the requested reference harmony within the target section."
        if args.get("variation_dimension"):
            brief["variation_dimension"] = args["variation_dimension"]
        if direct_midi:
            destination = brief["target"]["destination"]
            for part in brief["musical_context"]["parts"]:
                if not part.get("requested_relations"):
                    continue
                clip = find_clip(snapshot, part.get("clip_id")) or {}
                if clip.get("row_id") is not None:
                    reference_rows.add(clip["row_id"])
                    if destination.get("row_id") == clip["row_id"]:
                        return [], "A locked MIDI reference needs a separate destination row."
                if part.get("note_events_truncated"):
                    return [], "The locked MIDI reference exceeds the supported phrase window. Choose a shorter range."
        if args.get("operation"):
            brief["operation"] = args["operation"]
            brief["variation_kind"] = args.get("variation_kind")
            brief["variation_amount"] = args.get("variation_amount")
        controls = {key: val for key, val in (brief.get("groove") or {}).items() if key in {"swing", "humanize"}}
        if args.get("performance") is not None:
            if problems := contract_problems("Performance", args["performance"]):
                return [], f"Invalid performance controls. {problems[0]}"
            controls.update(args["performance"])
        if controls:
            brief["performance"] = controls
        brief["refinement_cycles"] = args.get("refinement_cycles", 0)
        if brief.get("song_direction") and args.get("lock_bass_to_staged_kick"):
            brief["lock_bass_to_staged_kick"] = True
        try:
            async with asyncio.timeout(max(0., deadline - time.monotonic())):
                candidate, report, rejected = await _select_candidate(
                    brief, manifest, provider, args.get("provider") is not None, writer, pattern_store, usage, deadline, provider_diagnostics,
                    repair_with_rules=repair_with_rules and not source_notes, user_request=user_text, initial_direct_draft=initial_direct_draft)
            if time.monotonic() >= deadline:
                raise TimeoutError
        except TimeoutError:
            return [], "Composition reached its deadline before the generated notes could be verified."
        if candidate is None:
            detail = "; ".join(item["message"] for item in rejected[:3])
            return [], f"I couldn't write that part safely, so I didn't change the project. {detail}"
        track = candidate.tracks[0]
        try:
            expanded.extend(insertion_commands(brief, {"instrument": {"instrument_id": track.instrument_id}},
                                               [note.model_dump() for note in track.notes], manifest, share_new_row=share_new_row))
        except ValueError as exc:
            return [], f"I couldn't place that part safely. {exc}"
        if evidence is not None:
            evidence.append({"candidate_id": candidate.candidate_id, "provider": candidate.provider,
                             "provider_revision": candidate.provider_revision, "seed": candidate.seed, "provenance": candidate.provenance,
                             "project_revision": candidate.project_revision, "generation_seconds": round(candidate.generation_seconds, 3),
                             **({"model_usage": candidate.model_usage} if candidate.model_usage else {}),
                             "evaluation": report, "rejected": rejected[:3]})
    if reference_rows and _edits_reference(expanded, snapshot, reference_rows):
        return [], "This batch would change the locked reference or its playback. Place the accompaniment on separate rows."
    limits = manifest.get("limits") or {}
    if len(expanded) > (limits.get("max_commands_per_batch") or 16):
        return [], "The generated phrases exceed the editor's atomic command capacity."
    rows = [(item.get("args", {}).get("destination") or {}).get("new_row") for item in expanded]
    added_rows = len({(row["name"], row["instrument_id"]) for row in rows if isinstance(row, dict)}) if share_new_row else sum(isinstance(row, dict) for row in rows)
    added_rows += sum(item["name"] == "row.create" for item in expanded)
    if added_rows and len(snapshot.get("rows") or []) + added_rows > (limits.get("max_rows") or 64):
        return [], "The generated phrases exceed the editor's row capacity."
    return expanded, None


def _edits_reference(commands: list[dict[str, Any]], snapshot: dict[str, Any], rows: set[int]) -> bool:
    protected = {c["clip_id"] for c in snapshot.get("clips", []) if c.get("row_id") in rows}
    groups = {r["group_id"] for r in snapshot.get("rows", []) if r.get("group_id") and r.get("row_id") in rows}
    for command in commands:
        name, args = command["name"], command["args"]
        if name in {"row.select", "project.export", "project.duplicate"} or name.startswith("transport."):
            continue
        if name.startswith("project.set_") or name == "row.set_soloed":
            return True
        target = args["target"] if isinstance(args.get("target"), dict) else {}
        if name == "mix.apply_goal" and (target.get("scope") in {"master", "project"} or target.get("group_id") in groups):
            return True
        destination = args["destination"] if isinstance(args.get("destination"), dict) else {}
        if any(row in rows for row in (args.get("row_id"), args.get("destination_row_id"), destination.get("row_id"), target.get("row_id"))):
            return True
        if name != "clip.duplicate_to" and (args.get("clip_id") in protected or protected.intersection(args.get("clip_ids") or [])):
            return True
        if rows.intersection(args.get("row_ids") or []):
            return True
    return False


async def _select_candidate(brief, manifest, provider, explicit, writer, pattern_store, usage, deadline, provider_diagnostics,
                            *, repair_with_rules=False, user_request="", initial_direct_draft=None):
    settings = get_settings()
    count = brief.get("n_candidates") or 1
    refinements = 0 if provider == "direct_midi" else min(brief.get("refinement_cycles", 0), count - 1)
    initial_count = count - refinements
    order = [provider]
    if provider == "direct_midi":
        order = [provider] * count
    elif provider == "hybrid":
        order = ["llm", "midi_llm", "rules"] if settings.composer_midi_llm_enabled else ["llm", "rules"]
    elif provider == "midi_llm" and not explicit:
        order.append("llm")
    if repair_with_rules and provider == "llm" and not explicit:
        order.append("rules")
    if count > 1 and provider in {"llm", "rules", "hybrid"}:
        order.extend(["rules"] * (count - 1))
    eligible = []
    rejected = []
    attempts: list[str] = []
    signatures = set()
    for index, kind in enumerate(order):
        if len(eligible) == initial_count or len(attempts) >= _ATTEMPTS - refinements or time.monotonic() >= deadline:
            break
        if usage is not None and usage.over_budget() and not (repair_with_rules and kind == "rules"):
            continue
        variation = {**brief, "seed": (brief.get("seed") or 0) + index}
        diagnostic = {} if kind == "midi_llm" else None
        if diagnostic is not None and provider_diagnostics is not None:
            provider_diagnostics.append(diagnostic)
        try:
            if kind == "llm":
                # Reserve an attempt for each candidate slot still ahead of this writer.
                reserved = min(len(order) - index - 1, initial_count - len(eligible) - 1)
                if repair_with_rules and "rules" in order[index + 1:]:
                    reserved = max(1, reserved)
                limit = _ATTEMPTS - refinements - len(attempts) - reserved
                candidate = await _llm_candidate(variation, manifest, writer, pattern_store, usage, attempts, limit)
            elif kind == "direct_midi":
                remaining_slots = len(order) - index - 1
                limit = min(2, _ATTEMPTS - len(attempts) - remaining_slots)
                candidate = await generate_direct_midi(variation, manifest, user_request, usage=usage, attempts=attempts, limit=limit,
                                                       **({"initial": initial_direct_draft} if initial_direct_draft is not None else {}))
            else:
                adapter = MidiLlmProvider(settings) if kind == "midi_llm" else RulesProvider()
                if isinstance(adapter, MidiLlmProvider):
                    adapter.require_supported(variation)
                attempts.append(kind)
                remaining = max(0., deadline - time.monotonic())
                if isinstance(adapter, MidiLlmProvider):
                    candidate = await adapter.generate(variation, manifest, time_budget=remaining, diagnostic=diagnostic)
                else:
                    candidate = await adapter.generate(variation, manifest, time_budget=remaining)
                track = candidate.tracks[0]
                instrument = next((item for item in manifest.get("instruments") or [] if item.get("instrument_id") == track.instrument_id), None)
                if instrument is None:
                    raise ProviderError("instrument_unavailable", "The candidate instrument is unavailable.")
                if diagnostic is not None:
                    diagnostic["stage"] = "hard_validation"
                result = validate_notes([note.model_dump() for note in track.notes], brief, manifest, instrument, pitched=not track.percussion)
                if not result.ok:
                    raise ProviderError("candidate_rejected", "; ".join(result.errors[:3]))
            if diagnostic is not None:
                diagnostic["validation"] = "valid"
            track = candidate.tracks[0]
            signature = (track.instrument_id, tuple((note.pitch, note.start_beat, note.length_beats, note.velocity)
                                                    for note in sorted(track.notes, key=lambda note: (note.start_beat, note.pitch))))
            if signature in signatures:
                raise ProviderError("duplicate_candidate", "This alternative repeats a candidate already evaluated.")
            signatures.add(signature)
            report = evaluate(candidate, brief)
            eligible.append((candidate, report))
        except (ProviderError, ValueError) as exc:
            if diagnostic is not None:
                diagnostic.update(validation="rejected", failure_code=exc.code if isinstance(exc, ProviderError) else "candidate_rejected",
                                  failure_detail=_short_write_error(exc))
            rejected.append({"provider": kind, "code": exc.code if isinstance(exc, ProviderError) else "candidate_rejected",
                             "message": _short_write_error(exc)})
    if not eligible:
        return None, {}, rejected or [{"code": "budget", "message": "The run reached its model usage limit."}]
    criteria, scores = comparable_preferences([item[1] for item in eligible], brief)
    chosen = max(range(len(eligible)), key=lambda index: scores[index])
    candidate, report = eligible[chosen]
    reasons = criteria if len(eligible) > 1 else []
    for _ in range(refinements):
        if time.monotonic() >= deadline or (usage is not None and usage.over_budget()):
            break
        track = candidate.tracks[0]
        instrument = next((item for item in manifest.get("instruments") or [] if item.get("instrument_id") == track.instrument_id), None)
        if instrument is None:
            break
        attempts.append("refinement")
        improved = align_bass_attack(candidate, brief) or reduce_strong_beat_tension(candidate, report, brief, instrument)
        if improved is None:
            break
        corrected = validate_notes([note.model_dump() for note in improved.tracks[0].notes], brief, manifest, instrument)
        if not corrected.ok:
            break
        measure = evaluate(improved, brief)
        criteria, scores = comparable_preferences([report, measure], brief)
        if scores[1] <= scores[0]:
            break
        reasons = criteria
        eligible.append((improved, measure))
        candidate, report = improved, measure
    report["alternatives"] = [{"provider": item.provider, "seed": item.seed, "metrics": other["metrics"]}
                              for item, other in eligible if item.candidate_id != candidate.candidate_id]
    report["attempts"] = attempts
    report["selection"] = {"compared": reasons, "valid_candidates": len(eligible)}
    return candidate, report, rejected


async def _llm_candidate(brief, manifest, writer, pattern_store, usage, attempts, limit) -> Candidate:
    started = time.monotonic()
    brief = await _attach_patterns(brief, pattern_store)
    spec, validation = await _write_until_valid(brief, manifest, writer, usage=usage, attempts=attempts, limit=limit)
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


async def _write_until_valid(brief: dict[str, Any], manifest: dict[str, Any], writer: Any | None, *,
                             usage: Any, attempts: list[str], limit: int):
    errors: list[str] = []
    spec = None
    validation = None
    for _ in range(limit):
        if usage is not None and usage.over_budget():
            return None, _Rejected(["The run reached its model usage limit."])
        try:
            attempts.append("llm")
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
            if brief.get("performance"):
                spec["performance"] = {**(spec.get("performance") or {}), **brief["performance"]}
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
    chain = resolved.runnable(structured_output=SpecDraft, callbacks=[usage] if usage is not None else None,
                              attempt="repair_invalid_notation" if errors else "initial")
    messages = [
        SystemMessage(content=system_prompt(brief, manifest)),
        HumanMessage(content=human_prompt(brief, errors)),
    ]
    return await chain.ainvoke(registry.prepare_messages(resolved.provider, messages))
