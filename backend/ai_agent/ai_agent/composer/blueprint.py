"""Bounded song intent and phrase geometry shared by production parts."""
from __future__ import annotations

import re
from typing import Any

SONG_USES = ("background", "featured", "loop", "accompaniment")


def requested_song_use(value: Any, request: str) -> str | None:
    """Retain a clear narration or underscore request across planner handoffs."""
    if re.search(r"\b(?:(?:background|bg)\s+(?:music|track|bed|musinc)|under\s+(?:speech|narration|dialogue)|underscor(?:e|ing))\b",
                 request, re.IGNORECASE) and not re.search(r"\b(?:not|no)\s+(?:as\s+)?background\b", request, re.IGNORECASE):
        return "background"
    return value if value in SONG_USES else None


def normalize_blueprint(raw: dict[str, Any], title: str) -> dict[str, Any]:
    use = raw.get("intended_use")
    constraints = raw.get("constraints")
    return {
        "objective": str(raw.get("objective") or title).strip()[:240] or title,
        "intended_use": use if use in SONG_USES else "featured",
        "theme": str(raw.get("theme") or "").strip()[:160],
        "phrase_bars": int(raw["phrase_bars"]) if raw.get("phrase_bars") in (2, 4, 8) else 4,
        "transition": str(raw.get("transition") or "").strip()[:160],
        "ending": str(raw.get("ending") or "").strip()[:160],
        **{field: raw[field].strip()[:160] for field in ("groove", "dynamics")
           if isinstance(raw.get(field), str) and raw[field].strip()},
        "constraints": [item.strip()[:120] for item in constraints[:8] if isinstance(item, str) and item.strip()]
        if isinstance(constraints, list) else [],
    }


def section_phrases(bars: int, phrase_bars: int, function: str) -> list[dict[str, Any]]:
    lengths = [min(phrase_bars, bars - at) for at in range(0, bars, phrase_bars)]
    shapes = ("theme", "repeat", "response", "variation")
    return [
        {"bars": length, "function": "cadence" if index == len(lengths) - 1 and function == "outro"
         else "rest" if function == "breakdown" and bars > 2 and index == 0 else shapes[index % len(shapes)]}
        for index, length in enumerate(lengths)
    ]


_BACKGROUND_ROLES = {
    "chords": "Set the harmonic rhythm with voiced keys and leave space between attacks.",
    "pad": "Hold a quiet texture through gaps in the keys. Use a different rhythm and register from the chords.",
    "bass": "Outline the current chord and answer the kick. Leave the remaining beats open.",
    "drums": "Establish a restrained pocket and use fills only to mark phrase boundaries.",
    "melody": "Restate a short identifiable motif, answer it and leave gaps for speech.",
    "lead": "Keep the lead brief and let accompaniment occupy the gaps.",
    "arp": "Add intermittent color and rest underneath the main motif.",
}


def part_direction(blueprint: dict[str, Any], section: dict[str, Any], role: str) -> dict[str, Any]:
    return {
        **blueprint,
        "phrases": section_phrases(section["length_bars"], blueprint["phrase_bars"], section["function"]),
        "responsibility": _BACKGROUND_ROLES.get(role, "") if blueprint["intended_use"] == "background" else "",
    }
