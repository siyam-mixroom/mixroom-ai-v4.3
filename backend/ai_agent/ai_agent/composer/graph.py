"""Turn one CompositionBrief into MIDI commands: a new clip, or new notes for an existing clip.

    load skills → pattern search → write_spec → validate
    A failed spec is rewritten at most twice. Library patterns are examples in
    the prompt. The model still returns notation, and the renderer still expands it.
    The caller inserts the commands in the same transaction as the rest of the batch.
"""
from __future__ import annotations

import inspect
import json
from collections.abc import Awaitable, Callable
from functools import partial
from typing import Any

from pydantic import BaseModel, Field

from ..observability.logging import get_logger
from .brief import build_brief, compose_problem, find_clip
from .context import build_context, harmony_problem
from .models import contract_problems
from .patterns import retrieve_patterns
from .prompt import human_prompt, system_prompt
from .source import IncompleteSource, note_limit
from .source import source_notes as read_source_notes
from .validate import Validation, insertion_commands, validate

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
    humanize: float = 0.1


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
        brief = await _attach_patterns(brief, pattern_store)
        spec, validation = await _write_until_valid(brief, manifest, writer, usage=usage)
        if validation is None or isinstance(validation, _Rejected) or not validation.ok or spec is None:
            detail = "; ".join((validation.errors if validation else ["the part could not be written"])[:3])
            return [], f"I couldn't write that part safely, so I didn't change the project. {detail}"
        try:
            expanded.extend(insertion_commands(brief, spec, validation.notes, manifest))
        except ValueError as exc:
            return [], f"I couldn't place that part safely. {exc}"
    limits = manifest.get("limits") or {}
    if len(expanded) > (limits.get("max_commands_per_batch") or 16):
        return [], "The generated phrases exceed the editor's atomic command capacity."
    added_rows = sum("new_row" in (item.get("args", {}).get("destination") or {}) for item in expanded)
    if added_rows and len(snapshot.get("rows") or []) + added_rows > (limits.get("max_rows") or 64):
        return [], "The generated phrases exceed the editor's row capacity."
    return expanded, None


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
