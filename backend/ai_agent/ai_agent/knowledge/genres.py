"""Six genre profiles shared by Goal and the Composer (PLAN.md §3.11).

Tempos and mix targets are the same numbers the arrangement skills quote.
`mix_profile` is a One-Button Mix id: mixroom_producer, warm_spacious, punchy_energetic.
"""
from __future__ import annotations

from typing import Any


def _section(name: str, bars: int) -> dict[str, Any]:
    return {"name": name, "bars": bars}


GENRES: list[dict[str, Any]] = [
    {
        "genre": "lofi",
        "tempo_min": 70,
        "tempo_max": 95,
        "structure_templates": [[
            _section("intro", 4), _section("loop", 8), _section("loop", 8), _section("outro", 4),
        ]],
        "instrumentation": ["drums", "bass", "keys", "texture"],
        "mix_targets": {"integrated_lufs": -14, "true_peak_db": -1.0, "low_end": "soft", "width": "narrow", "mix_profile": "warm_spacious"},
    },
    {
        "genre": "hip_hop",
        "tempo_min": 80,
        "tempo_max": 105,
        "structure_templates": [[
            _section("intro", 4), _section("verse", 16), _section("hook", 8),
            _section("verse", 16), _section("hook", 8), _section("outro", 4),
        ]],
        "instrumentation": ["drums", "bass", "keys", "vocal"],
        "mix_targets": {"integrated_lufs": -10, "true_peak_db": -1.0, "low_end": "heavy", "width": "medium", "mix_profile": "punchy_energetic"},
    },
    {
        "genre": "pop",
        "tempo_min": 96,
        "tempo_max": 130,
        "structure_templates": [[
            _section("intro", 8), _section("verse", 16), _section("pre", 8), _section("chorus", 16),
            _section("verse", 16), _section("chorus", 16), _section("bridge", 8), _section("chorus", 16),
        ]],
        "instrumentation": ["drums", "bass", "chords", "lead", "vocal"],
        "mix_targets": {"integrated_lufs": -9, "true_peak_db": -1.0, "low_end": "controlled", "width": "wide", "mix_profile": "mixroom_producer"},
    },
    {
        "genre": "house",
        "tempo_min": 120,
        "tempo_max": 128,
        "structure_templates": [[
            _section("intro", 16), _section("breakdown", 16), _section("drop", 16),
            _section("breakdown", 8), _section("drop", 16), _section("outro", 16),
        ]],
        "instrumentation": ["drums", "bass", "chords", "lead"],
        "mix_targets": {"integrated_lufs": -8, "true_peak_db": -1.0, "low_end": "tight", "width": "wide", "mix_profile": "punchy_energetic"},
    },
    {
        "genre": "rock",
        "tempo_min": 100,
        "tempo_max": 150,
        "structure_templates": [[
            _section("intro", 8), _section("verse", 16), _section("chorus", 16),
            _section("verse", 16), _section("chorus", 16), _section("bridge", 8), _section("chorus", 16),
        ]],
        "instrumentation": ["drums", "bass", "guitar", "vocal"],
        "mix_targets": {"integrated_lufs": -10, "true_peak_db": -1.0, "low_end": "punchy", "width": "medium", "mix_profile": "punchy_energetic"},
    },
    {
        "genre": "rnb",
        "tempo_min": 65,
        "tempo_max": 100,
        "structure_templates": [[
            _section("intro", 4), _section("verse", 16), _section("pre", 4), _section("chorus", 8),
            _section("verse", 16), _section("chorus", 8), _section("outro", 4),
        ]],
        "instrumentation": ["drums", "bass", "keys", "vocal"],
        "mix_targets": {"integrated_lufs": -11, "true_peak_db": -1.0, "low_end": "warm", "width": "medium", "mix_profile": "warm_spacious"},
    },
]
