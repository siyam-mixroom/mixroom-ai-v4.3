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


def blank_sheet(pattern_ids: list[str]) -> dict[str, Any]:
    return {
        "status": "unscored",
        "criteria": [{"id": key, "prompt": text, "scale": list(SCALE)} for key, text in CRITERIA],
        "items": [{"pattern_id": pattern_id, "scores": {key: None for key, _text in CRITERIA}} for pattern_id in pattern_ids],
    }
