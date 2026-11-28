"""Deterministic grounding checks. A judge model is not required for these cases."""
from __future__ import annotations

from typing import Any


def score_retrieval(case: dict[str, Any], hits: list[Any]) -> tuple[bool, str]:
    blob = "\n".join(f"{hit.to_json()['heading']}\n{hit.to_json()['text']}" for hit in hits)
    missing = [fact for fact in case["must_retrieve"] if fact not in blob]
    if missing:
        return False, "missing " + ", ".join(missing)
    return True, "cited"


def score_answer(case: dict[str, Any], answer: str) -> tuple[bool, str]:
    folded = answer.lower()
    forbidden = [fact for fact in case.get("must_not_claim", []) if fact.lower() in folded]
    if forbidden:
        return False, "claimed " + ", ".join(forbidden)
    return True, "grounded"
