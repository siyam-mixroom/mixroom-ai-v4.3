"""Turn one CompositionBrief into MIDI insert commands.

    load skills → pattern search → write_spec → validate
    A failed spec is rewritten at most twice. Library patterns are examples in
    the prompt. The model still returns notation, and the renderer still expands it.
    The caller inserts the commands in the same transaction as the rest of the batch.
"""
from __future__ import annotations

import inspect
import json
from typing import Any

from pydantic import BaseModel, Field

from ..observability.logging import get_logger
from .brief import build_brief
from .patterns import retrieve_patterns
from .prompt import human_prompt, system_prompt
from .validate import insertion_commands, validate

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
) -> tuple[list[dict[str, Any]], str | None]:
    """Replace compose commands with midi.create_clip. Leave every other command as it is."""
    from ..graphs.agent.check import COMPOSE_NAMES

    expanded: list[dict[str, Any]] = []
    for command in commands:
        if command["name"] not in COMPOSE_NAMES:
            expanded.append(command)
            continue
        brief = build_brief(command["args"], snapshot, manifest, user_text=user_text, digest=digest, run_id=run_id)
        brief = await _attach_patterns(brief, pattern_store)
        spec, validation = await _write_until_valid(brief, manifest, writer)
        if validation is None or not validation.ok or spec is None:
            detail = "; ".join((validation.errors if validation else ["the part could not be written"])[:3])
            return [], f"I couldn't write that part safely, so I didn't change the project. {detail}"
        expanded.extend(insertion_commands(brief, spec, validation.notes))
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


async def _write_until_valid(brief: dict[str, Any], manifest: dict[str, Any], writer: Any | None):
    errors: list[str] = []
    spec = None
    validation = None
    for _ in range(_ATTEMPTS):
        try:
            spec = await _call(writer or _model_writer, brief, errors, manifest)
        except (TypeError, ValueError, json.JSONDecodeError) as exc:
            errors = [_short_write_error(exc)]
            continue
        except Exception as exc:
            errors = [_short_write_error(exc)]
            log.warning("composer.write_failed", error=errors[0])
            if "length limit" in errors[0]:
                break
            continue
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


async def _model_writer(brief: dict[str, Any], errors: list[str], manifest: dict[str, Any]) -> SpecDraft:
    from langchain_core.messages import HumanMessage, SystemMessage

    from ..llm.registry import get_registry

    registry = get_registry()
    resolved = registry.model("composer")
    chain = resolved.runnable(structured_output=SpecDraft)
    messages = [
        SystemMessage(content=system_prompt(brief, manifest)),
        HumanMessage(content=human_prompt(brief, errors)),
    ]
    return await chain.ainvoke(registry.prepare_messages(resolved.provider, messages))
