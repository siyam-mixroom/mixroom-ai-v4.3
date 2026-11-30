"""Blank score sheet for a later blind listening session.

The criteria are fixed so two listeners can score the same way. Nothing here
records a score. A session is scored only when a person fills the sheet.
"""
from __future__ import annotations

from typing import Any

CRITERIA: tuple[tuple[str, str], ...] = (
    ("in_key", "The notes belong to the project key."),
    ("groove", "The part fits the genre's feel."),
    ("range", "The pitches sit in the instrument."),
    ("density", "The part is no busier than the request."),
    ("original", "The part does not copy a recording."),
)
SCALE = (1, 2, 3, 4, 5)
PAIR_CRITERIA = (
    ("coherence", "The parts relate musically and serve the same phrase."),
    ("groove", "The rhythm fits the intended feel."),
    ("expression", "Timing and dynamics suit the instrument and style."),
    ("development", "The melodic or rhythmic idea develops where the brief calls for it."),
    ("arrangement", "The part serves its section and leaves room for the remainder."),
    ("alignment", "The candidate delivers the stated objective."),
)


def blank_sheet(pattern_ids: list[str]) -> dict[str, Any]:
    return {
        "status": "unscored",
        "criteria": [{"id": key, "prompt": text, "scale": list(SCALE)} for key, text in CRITERIA],
        "items": [{"pattern_id": pattern_id, "scores": {key: None for key, _text in CRITERIA}} for pattern_id in pattern_ids],
    }


def blank_pairs(pairs: list[dict[str, str]]) -> dict[str, Any]:
    return {
        "status": "unscored",
        "criteria": [{"id": key, "prompt": text, "scale": list(SCALE)} for key, text in PAIR_CRITERIA],
        "pairs": [
            {"pair": pair["pair"], "brief": pair["brief"],
             "scores": {letter: {key: None for key, _ in PAIR_CRITERIA} for letter in ("A", "B")},
             "overall_preference": None, "comments": None} for pair in pairs
        ],
    }
