"""One optional, measured revision of a newly written production part."""
from __future__ import annotations

import asyncio
import json
from typing import Any

from langchain_core.messages import HumanMessage, SystemMessage
from pydantic import BaseModel, Field

from ...composer.models import MidiNote
from ...composer.section_evaluation import section_review
from ...llm.registry import get_registry
from ...observability.logging import get_logger

log = get_logger("goal")
_REVIEWABLE_ROLES = {"pad", "arp", "melody", "lead"}
_STRONG_FINDINGS = {"sustained_harmonic_mismatch", "possible_redundant_doubling", "continuous_shared_pitches"}


class PartCritique(BaseModel):
    revise: bool = Field(description="Whether the evidence justifies revising the indicated part.")
    direction: str = Field(max_length=360, description="A precise musical revision, preserving approved constraints.")


async def critique(finding: dict[str, Any], job: dict[str, Any], section: dict[str, Any], usage: Any) -> PartCritique | None:
    registry = get_registry()
    model = registry.model("composer")
    chain = model.runnable(structured_output=PartCritique, callbacks=[usage] if usage is not None else None,
                           attempt="production_section_critique")
    messages = [
        SystemMessage(content=(
            "Assess one observed issue in an editable song before placement. Recommend a revision only if it serves the "
            "approved musical direction. Intentional doubling or tension may be kept. You can change only the target part, "
            "within the approved range, role, instrument, duration and harmony. Keep the original motif when possible."
        )),
        HumanMessage(content=json.dumps({"finding": finding, "target": job["row_name"], "section": section,
                                         "direction": job["args"]["song_direction"]}, ensure_ascii=False)),
    ]
    try:
        async with asyncio.timeout(18):
            return await chain.ainvoke(registry.prepare_messages(model.provider, messages))
    except Exception as exc:
        log.info("goal.section_critique_unavailable", error_type=type(exc).__name__)
        return None


def refinement_target(
    sections: list[dict[str, Any]], plan: dict[str, Any], core_name: str,
) -> tuple[dict[str, Any], dict[str, Any], str] | None:
    """Keep the core and all sources of approved reuse fixed."""
    sources = {(part.get("reuse_from_section"), part["row_name"]) for section in plan["sections"] for part in section["parts"]}
    report = section_review(sections, plan["project"], plan["blueprint"]["phrase_bars"])
    for section, observed in zip(sections, report["sections"], strict=True):
        if section["name"] == core_name or observed["coverage"] != "complete":
            continue
        for finding in observed["findings"]:
            if finding["code"] not in _STRONG_FINDINGS:
                continue
            for name in finding["tracks"]:
                part = next(item for item in section["parts"] if item["row_name"] == name)
                if (part["role"] in _REVIEWABLE_ROLES and not part.get("reuse_from_section")
                        and not part.get("exact_harmony") and (section["name"], name) not in sources):
                    return section, finding, name
    return None


def improves_finding(
    section: dict[str, Any], plan: dict[str, Any], finding: dict[str, Any], target: str, notes: list[MidiNote],
) -> bool:
    """Keep a revision only if the finding disappears without creating a new finding."""
    tracks = section["tracks"]
    changed = {**section, "tracks": {**tracks, target: (tracks[target][0], notes)}}
    reports = [section_review([item], plan["project"], plan["blueprint"]["phrase_bars"])["sections"][0]
               for item in (section, changed)]
    original, revised = ({(item["code"], tuple(item["tracks"])) for item in report["findings"]} for report in reports)
    return (finding["code"], tuple(finding["tracks"])) not in revised and revised <= original
