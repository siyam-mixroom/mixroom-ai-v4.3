"""Chord symbols, scale degrees, and pitch numbers for the composer.

The same rules will be ported to the Flutter theory helper. Until then this
module is the one the validator and the rules renderer share.
"""
from __future__ import annotations

import re

TONICS = ("C", "C#", "Db", "D", "D#", "Eb", "E", "F", "F#", "Gb", "G", "G#", "Ab", "A", "A#", "Bb", "B")
PITCH_CLASS = {
    "C": 0, "B#": 0, "C#": 1, "Db": 1, "D": 2, "D#": 3, "Eb": 3, "E": 4, "Fb": 4, "F": 5,
    "E#": 5, "F#": 6, "Gb": 6, "G": 7, "G#": 8, "Ab": 8, "A": 9, "A#": 10, "Bb": 10, "B": 11, "Cb": 11,
}
SCALES: dict[str, tuple[int, ...]] = {
    "major": (0, 2, 4, 5, 7, 9, 11),
    "minor": (0, 2, 3, 5, 7, 8, 10),
    "dorian": (0, 2, 3, 5, 7, 9, 10),
    "mixolydian": (0, 2, 4, 5, 7, 9, 10),
    "lydian": (0, 2, 4, 6, 7, 9, 11),
    "phrygian": (0, 1, 3, 5, 7, 8, 10),
    "harmonic_minor": (0, 2, 3, 5, 7, 8, 11),
    "melodic_minor": (0, 2, 3, 5, 7, 9, 11),
    "pentatonic_major": (0, 2, 4, 7, 9),
    "pentatonic_minor": (0, 3, 5, 7, 10),
    "blues": (0, 3, 5, 6, 7, 10),
}
_QUALITIES: tuple[tuple[str, tuple[int, ...]], ...] = (
    ("maj7", (0, 4, 7, 11)),
    ("min7", (0, 3, 7, 10)),
    ("m7", (0, 3, 7, 10)),
    ("sus4", (0, 5, 7)),
    ("sus2", (0, 2, 7)),
    ("dim", (0, 3, 6)),
    ("aug", (0, 4, 8)),
    ("m", (0, 3, 7)),
    ("7", (0, 4, 7, 10)),
    ("", (0, 4, 7)),
)
_ROMAN = {"i": 1, "ii": 2, "iii": 3, "iv": 4, "v": 5, "vi": 6, "vii": 7}
_NOTE = re.compile(r"^([A-Ga-g])([#b]?)(\d)?(?:/(\d+))?$")
_DEGREE = re.compile(r"^([b#]?)([1-7])(\d)?(?:/(\d+))?$")
_ROMAN_CHORD = re.compile(r"^([b#]?)(vii|vi|iv|iii|ii|i|v)(.*)$", re.IGNORECASE)


def parse_key(label: str) -> tuple[str, str]:
    """'A minor' → ('A', 'minor'). A bare tonic is major."""
    parts = [part for part in label.replace("-", " ").replace("_", " ").split() if part]
    tonic = _tonic(parts[0]) if parts else "C"
    mode = parts[1].lower() if len(parts) > 1 else "major"
    if mode in {"min", "minor", "aeolian"}:
        return tonic, "minor"
    if mode in {"maj", "major", "ionian"}:
        return tonic, "major"
    scale = mode.replace(" ", "_")
    return tonic, scale if scale in SCALES else "major"


def scale_classes(tonic: str, scale: str) -> set[int]:
    root = PITCH_CLASS[_tonic(tonic)]
    steps = SCALES.get(scale, SCALES["major"])
    return {(root + step) % 12 for step in steps}


def midi_pitch(pitch_class: int, octave: int) -> int:
    """Scientific octave: C4 is MIDI 60."""
    return 12 * (octave + 1) + (pitch_class % 12)


def degree_class(degree: int, accidental: str, tonic: str, scale: str) -> int:
    steps = SCALES.get(scale, SCALES["major"])
    if len(steps) < 7:
        steps = SCALES["minor"] if "minor" in scale or scale == "blues" else SCALES["major"]
    root = PITCH_CLASS[_tonic(tonic)]
    pc = (root + steps[max(1, min(7, degree)) - 1]) % 12
    if accidental == "b":
        pc = (pc - 1) % 12
    elif accidental == "#":
        pc = (pc + 1) % 12
    return pc


def chord_classes(symbol: str, tonic: str, scale: str) -> list[int]:
    """Pitch classes, root first. Absolute symbols (Am7) or roman numerals (iv, bVII)."""
    text = symbol.strip()
    roman = _ROMAN_CHORD.match(text)
    if roman and not re.match(r"^[A-Ga-g][#b]?", text):
        accidental, numeral, suffix = roman.groups()
        degree = _ROMAN[numeral.lower()]
        root = degree_class(degree, accidental, tonic, scale)
        quality = _quality(suffix, minor=numeral.islower() and not suffix)
        return [(root + interval) % 12 for interval in quality]
    match = re.match(r"^([A-Ga-g])([#b]?)(.*)$", text)
    if not match:
        raise ValueError(f"unreadable chord {symbol!r}")
    letter, accidental, suffix = match.groups()
    root = PITCH_CLASS[_tonic(letter.upper() + accidental)]
    return [(root + interval) % 12 for interval in _quality(suffix, minor=False)]


def parse_line_token(token: str, tonic: str, scale: str, octave_center: int) -> tuple[int | None, int]:
    """Return (midi pitch or None for a rest, duration in sixteenth notes)."""
    text = token.strip()
    if not text or text == "|":
        raise ValueError("empty token")
    if text[0] in {"r", "R"}:
        match = re.match(r"^[rR](\d)?(?:/(\d+))?$", text)
        if not match:
            raise ValueError(f"unreadable rest {token!r}")
        return None, int(match.group(2) or 4)
    degree = _DEGREE.match(text)
    if degree:
        accidental, number, octave, duration = degree.groups()
        pc = degree_class(int(number), accidental, tonic, scale)
        return midi_pitch(pc, int(octave) if octave else octave_center), int(duration or 4)
    note = _NOTE.match(text)
    if note:
        letter, accidental, octave, duration = note.groups()
        pc = PITCH_CLASS[_tonic(letter.upper() + accidental)]
        return midi_pitch(pc, int(octave) if octave else octave_center), int(duration or 4)
    raise ValueError(f"unreadable token {token!r}")


def beats_per_bar(meter: dict) -> float:
    numerator = int(meter.get("numerator") or 4)
    denominator = int(meter.get("denominator") or 4)
    return numerator * (4.0 / denominator)


def _quality(suffix: str, *, minor: bool) -> tuple[int, ...]:
    text = suffix.strip().lower()
    for name, intervals in _QUALITIES:
        if name and (text == name or text.startswith(name)):
            return intervals
    if minor:
        return (0, 3, 7)
    return (0, 4, 7)


def _tonic(text: str) -> str:
    cleaned = text.strip()
    if len(cleaned) >= 2 and cleaned[1] in {"#", "b"}:
        name = cleaned[0].upper() + cleaned[1]
    else:
        name = cleaned[0].upper() if cleaned else "C"
    if name not in PITCH_CLASS:
        raise ValueError(f"unknown tonic {text!r}")
    for tonic in TONICS:
        if PITCH_CLASS[tonic] == PITCH_CLASS[name] and tonic[0] == name[0]:
            return tonic
    return next(tonic for tonic in TONICS if PITCH_CLASS[tonic] == PITCH_CLASS[name])
