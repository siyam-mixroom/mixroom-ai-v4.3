"""Original Mixroom patterns.

These grooves were written for this product. They are not transcriptions of
recordings. `license` is `mixroom-original` here. Ingest also accepts `licensed`
and `public-domain`. Anything else is rejected before it can be stored.
"""
from __future__ import annotations

import uuid
from dataclasses import dataclass
from functools import lru_cache
from typing import Any

LICENSES = frozenset({"mixroom-original", "licensed", "public-domain"})
_NAMESPACE = uuid.UUID("6ba7b811-9dad-11d1-80b4-00c04fd430c8")


def pattern_id(slug: str) -> str:
    return str(uuid.uuid5(_NAMESPACE, f"mixroom.ai_agent:pattern:{slug}"))


@dataclass(frozen=True)
class Pattern:
    pattern_id: str
    slug: str
    role: str
    genres: tuple[str, ...]
    tempo_min: float
    tempo_max: float
    meter_numerator: int
    meter_denominator: int
    energy: float
    notation: dict[str, Any]
    description: str
    license: str
    source: str
    score: float = 0.0

    def to_prompt(self) -> dict[str, Any]:
        return {
            "role": self.role,
            "genres": list(self.genres),
            "tempo_min": self.tempo_min,
            "tempo_max": self.tempo_max,
            "energy": self.energy,
            "description": self.description,
            "notation": self.notation,
        }


def embed_source(pattern: Pattern) -> str:
    return f"{pattern.role} {' '.join(pattern.genres)} {pattern.description}"


def _pattern(
    slug: str,
    role: str,
    genres: tuple[str, ...],
    tempo: tuple[float, float],
    energy: float,
    notation: dict[str, Any],
    description: str,
) -> Pattern:
    return Pattern(
        pattern_id=pattern_id(slug),
        slug=slug,
        role=role,
        genres=genres,
        tempo_min=tempo[0],
        tempo_max=tempo[1],
        meter_numerator=4,
        meter_denominator=4,
        energy=energy,
        notation=notation,
        description=description,
        license="mixroom-original",
        source="curated",
    )


def _drums(lanes: dict[str, str]) -> dict[str, Any]:
    return {"kind": "drums", "scale": "minor", "drums": {"steps_per_bar": 16, "lanes": lanes}}


def _line(tokens: str, *, scale: str, octave: int) -> dict[str, Any]:
    return {"kind": "line", "scale": scale, "line": {"tokens": tokens, "octave_center": octave}}


def _chords(symbols: list[str], *, scale: str, voicing: str = "close", rhythm: str = "x-------", beats: int = 4) -> dict[str, Any]:
    return {
        "kind": "chords",
        "scale": scale,
        "chords": {
            "harmony": {"harmonic_rhythm_beats": beats, "progression": [{"chord": symbol} for symbol in symbols]},
            "voicing": voicing,
            "rhythm": rhythm,
            "octave_center": 4,
        },
    }


def _arp(symbols: list[str], *, scale: str) -> dict[str, Any]:
    return {
        "kind": "arp",
        "scale": scale,
        "arp": {
            "harmony": {"harmonic_rhythm_beats": 4, "progression": [{"chord": symbol} for symbol in symbols]},
            "pattern": "up",
            "rate": "1/8",
            "octaves": 1,
            "gate": 0.8,
        },
    }


@lru_cache
def curated_patterns() -> tuple[Pattern, ...]:
    """Short original loops. The renderer tiles them to the requested length."""
    return (
        _pattern(
            "lofi-drums", "drums", ("lofi",), (70, 95), 0.3,
            _drums({"kick": "x.......x.......", "snare": "....x.......x...", "hat_closed": "x...x...x...x..."}),
            "Original Mixroom lofi drum pattern. Sparse kick on beats 1 and 3, backbeat snare, quiet hats.",
        ),
        _pattern(
            "hiphop-drums", "drums", ("hip_hop",), (80, 105), 0.55,
            _drums({"kick": "x.....x.........", "snare": "....x.......x...", "hat_closed": "x.x.x.x.x.x.x.x."}),
            "Original Mixroom hip hop drum pattern. Kick on 1 and the and of 2, snare on 2 and 4.",
        ),
        _pattern(
            "pop-drums", "drums", ("pop",), (96, 130), 0.6,
            _drums({"kick": "x...x...x...x...", "snare": "....x.......x...", "hat_closed": "x.x.x.x.x.x.x.x."}),
            "Original Mixroom pop drum pattern. Four on the floor, backbeat snare, straight hats.",
        ),
        _pattern(
            "house-drums", "drums", ("house",), (120, 128), 0.75,
            _drums({"kick": "x...x...x...x...", "clap": "....x.......x...", "hat_closed": ".x.x.x.x.x.x.x.x"}),
            "Original Mixroom house drum pattern. Four on the floor, offbeat hats, clap on 2 and 4.",
        ),
        _pattern(
            "rock-drums", "drums", ("rock",), (100, 150), 0.8,
            _drums({"kick": "x...x...x...x...", "snare": "....x.......x...", "hat_closed": "x.x.x.x.x.x.x.x."}),
            "Original Mixroom rock drum pattern. Straight kick, backbeat snare, eighth-note hats.",
        ),
        _pattern(
            "rnb-drums", "drums", ("rnb",), (65, 100), 0.4,
            _drums({"kick": "x.........x.....", "snare": "....x.......x...", "hat_closed": "x.x.x.x.x.x.x.x."}),
            "Original Mixroom rnb drum pattern. Laid-back kick, backbeat snare, soft hats.",
        ),
        _pattern(
            "lofi-bass", "bass", ("lofi",), (70, 95), 0.3,
            _line("1/4 r/4 5/4 r/4 | 1/2 1/2 5/4 r/4", scale="minor", octave=2),
            "Original Mixroom lofi bass pattern. Root and fifth in the project minor scale, long notes.",
        ),
        _pattern(
            "hiphop-bass", "bass", ("hip_hop",), (80, 105), 0.55,
            _line("1/2 r/2 1/2 r/4 5/2 r/2 | 1/4 3/2 r/2 1/4", scale="minor", octave=2),
            "Original Mixroom hip hop bass pattern. Short roots with a fifth answer, minor scale.",
        ),
        _pattern(
            "house-bass", "bass", ("house",), (120, 128), 0.75,
            _line("1/2 r/2 1/2 r/2 1/2 r/2 5/2 r/2", scale="minor", octave=2),
            "Original Mixroom house bass pattern. Offbeat roots and a fifth, minor scale.",
        ),
        _pattern(
            "pop-bass", "bass", ("pop",), (96, 130), 0.6,
            _line("1/4 5/4 6/4 4/4", scale="major", octave=2),
            "Original Mixroom pop bass pattern. Root, fifth, sixth, and fourth in the project major scale.",
        ),
        _pattern(
            "rnb-bass", "bass", ("rnb",), (65, 100), 0.4,
            _line("1/4 r/2 5/2 r/4 1/8 | r/4 3/4 1/4 r/4", scale="minor", octave=2),
            "Original Mixroom rnb bass pattern. Sparse root and fifth with a third, minor scale.",
        ),
        _pattern(
            "minor-chords", "chords", ("lofi", "hip_hop", "rnb"), (65, 105), 0.4,
            _chords(["i", "VI", "III", "VII"], scale="minor"),
            "Original Mixroom minor chord pattern. One chord per bar: i, VI, III, VII.",
        ),
        _pattern(
            "major-chords", "chords", ("pop", "rock"), (96, 150), 0.6,
            _chords(["I", "V", "vi", "IV"], scale="major"),
            "Original Mixroom major chord pattern. One chord per bar: I, V, vi, IV.",
        ),
        _pattern(
            "minor-pad", "pad", ("lofi", "rnb"), (65, 100), 0.3,
            _chords(["i", "VI"], scale="minor", voicing="pad", rhythm="x---------------", beats=8),
            "Original Mixroom pad pattern. Slow minor i to VI, held across two bars.",
        ),
        _pattern(
            "minor-melody", "melody", ("lofi", "rnb"), (65, 100), 0.35,
            _line("1/2 3/2 5/4 4/2 | 3/2 2/2 1/4 r/4", scale="minor", octave=4),
            "Original Mixroom minor melody pattern. Stepwise motion around the tonic.",
        ),
        _pattern(
            "major-melody", "melody", ("pop", "rock"), (96, 150), 0.6,
            _line("1/4 2/2 3/2 5/4 | 6/2 5/2 4/4 1/4", scale="major", octave=4),
            "Original Mixroom major melody pattern. A short rise and a step back to the tonic.",
        ),
        _pattern(
            "minor-lead", "lead", ("pop", "rnb"), (80, 120), 0.55,
            _line("5/2 5/2 6/4 5/2 | 3/4 2/2 1/2 r/4", scale="minor", octave=4),
            "Original Mixroom lead pattern. Repeated fifth, then a step down to the tonic, minor scale.",
        ),
        _pattern(
            "house-arp", "arp", ("house", "pop"), (110, 130), 0.7,
            _arp(["i", "VI"], scale="minor"),
            "Original Mixroom arp pattern. Rising eighth notes on minor i and VI.",
        ),
    )
