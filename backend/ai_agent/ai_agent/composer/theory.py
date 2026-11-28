"""Chord symbols, scale degrees, and pitch numbers for the composer.

The same rules will be ported to the Flutter theory helper. Until then this
module is the one the validator and the rules renderer share.
"""
from __future__ import annotations

import re
from typing import Any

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
_QUALITIES = {
    "": (0, 4, 7), "maj": (0, 4, 7), "m": (0, 3, 7), "min": (0, 3, 7),
    "5": (0, 7), "6": (0, 4, 7, 9), "m6": (0, 3, 7, 9),
    "7": (0, 4, 7, 10), "maj7": (0, 4, 7, 11), "m7": (0, 3, 7, 10), "mmaj7": (0, 3, 7, 11),
    "sus": (0, 5, 7), "sus4": (0, 5, 7), "sus2": (0, 2, 7), "7sus4": (0, 5, 7, 10),
    "dim": (0, 3, 6), "dim7": (0, 3, 6, 9), "m7b5": (0, 3, 6, 10), "aug": (0, 4, 8),
    "add9": (0, 4, 7, 14), "madd9": (0, 3, 7, 14), "9": (0, 4, 7, 10, 14),
    "maj9": (0, 4, 7, 11, 14), "m9": (0, 3, 7, 10, 14), "11": (0, 4, 7, 10, 14, 17),
    "m11": (0, 3, 7, 10, 14, 17), "13": (0, 4, 7, 10, 14, 21),
    "7b9": (0, 4, 7, 10, 13), "7#9": (0, 4, 7, 10, 15), "7#5": (0, 4, 8, 10), "7b5": (0, 4, 6, 10),
}
_ALIASES = {"min7": "m7", "min9": "m9", "min11": "m11", "-": "m", "+": "aug", "o": "dim", "°": "dim",
            "o7": "dim7", "°7": "dim7", "ø": "m7b5", "ø7": "m7b5", "Δ7": "maj7", "M7": "maj7", "M9": "maj9"}
_ROMAN = {"i": 1, "ii": 2, "iii": 3, "iv": 4, "v": 5, "vi": 6, "vii": 7}
_NOTE = re.compile(r"^([A-Ga-g])([#b]?)(-?\d)?(?:/(\d+))?$")
_DEGREE = re.compile(r"^([b#]?)([1-7])(-?\d)?(?:/(\d+))?$")
_ROMANS = r"vii|iii|vi|iv|ii|v|i"
_ROMAN_CHORD = re.compile(rf"^([b#]?)({_ROMANS})([^/]*)(?:/([b#]?(?:{_ROMANS})))?$", re.IGNORECASE)
_ABSOLUTE_CHORD = re.compile(r"^([A-Ga-g])([#b]?)([^/]*)(?:/([A-Ga-g][#b]?))?$")


def parse_key(label: str) -> tuple[str, str]:
    """'A minor' → ('A', 'minor'). A bare tonic is major."""
    parts = _ascii(label).replace("-", " ").replace("_", " ").split()
    tonic = _tonic(parts[0]) if parts else "C"
    mode = "_".join(parts[1:]).lower() or "major"
    if mode in {"min", "minor", "natural_minor", "aeolian"}:
        return tonic, "minor"
    if mode in {"maj", "major", "ionian"}:
        return tonic, "major"
    scale = {"major_pentatonic": "pentatonic_major", "minor_pentatonic": "pentatonic_minor"}.get(mode, mode)
    if scale not in SCALES:
        raise ValueError(f"unsupported scale {mode!r}")
    return tonic, scale


def project_key(project: dict[str, Any]) -> tuple[str, str, bool]:
    label = project.get("key")
    if not isinstance(label, str) or not label.strip() or project.get("key_source") in {"unknown", "unset"}:
        return "C", "major", False
    try:
        key, scale = parse_key(label)
    except ValueError:
        return "C", "major", False
    return key, scale, True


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
    """Pitch classes with the requested bass first, including non-chord slash bass."""
    text = _ascii(symbol)
    roman = _ROMAN_CHORD.fullmatch(text)
    if roman:
        accidental, numeral, suffix, secondary = roman.groups()
        if secondary:
            alter = secondary[0] if secondary[0] in "b#" else ""
            target = degree_class(_ROMAN[secondary[len(alter):].lower()], alter, tonic, scale)
            tonic, scale = next(name for name in TONICS if PITCH_CLASS[name] == target), "major"
        root = degree_class(_ROMAN[numeral.lower()], accidental, tonic, scale)
        if numeral.islower() and suffix in {"", "6", "7", "9", "11"}:
            suffix = "m" + suffix
        return [(root + interval) % 12 for interval in _quality(suffix)]
    match = _ABSOLUTE_CHORD.fullmatch(text)
    if not match:
        raise ValueError(f"unreadable chord {symbol!r}")
    letter, accidental, suffix, inversion = match.groups()
    root = PITCH_CLASS[letter.upper() + accidental]
    notes = [(root + interval) % 12 for interval in _quality(suffix)]
    if not inversion:
        return notes
    bass = PITCH_CLASS[inversion[0].upper() + inversion[1:]]
    return [bass, *(pc for pc in notes if pc != bass)]


def parse_line_token(token: str, tonic: str, scale: str, octave_center: int) -> tuple[int | None, int]:
    """Return (midi pitch or None for a rest, duration in sixteenth notes)."""
    text = _ascii(token)
    if not text or text == "|":
        raise ValueError("empty token")
    if text[0] in {"r", "R"}:
        match = re.match(r"^[rR](\d)?(?:/(\d+))?$", text)
        if not match:
            raise ValueError(f"unreadable rest {token!r}")
        return None, _duration(match.group(2))
    degree = _DEGREE.match(text)
    if degree:
        accidental, number, octave, duration = degree.groups()
        pc = degree_class(int(number), accidental, tonic, scale)
        return midi_pitch(pc, int(octave) if octave else octave_center), _duration(duration)
    note = _NOTE.match(text)
    if note:
        letter, accidental, octave, duration = note.groups()
        pc = PITCH_CLASS[letter.upper()]
        pitch = midi_pitch(pc, int(octave) if octave else octave_center) + (1 if accidental == "#" else -1 if accidental == "b" else 0)
        return pitch, _duration(duration)
    raise ValueError(f"unreadable token {token!r}")


def beats_per_bar(meter: dict) -> float:
    numerator = int(meter.get("numerator") or 4)
    denominator = int(meter.get("denominator") or 4)
    return numerator * (4.0 / denominator)


def meter_pulses(meter: dict[str, Any]) -> tuple[float, ...]:
    """Quarter-note beat locations for simple and common grouped meters."""
    numerator, denominator = meter["numerator"], meter["denominator"]
    unit = 4 / denominator
    if denominator >= 8 and numerator > 3 and numerator % 3 == 0:
        return tuple(index * unit for index in range(0, numerator, 3))
    if denominator >= 8 and numerator in {5, 7}:
        return tuple(index * unit for index in range(0, numerator - 1, 2))
    return tuple(index * unit for index in range(numerator))


def _duration(text: str | None) -> int:
    value = int(text or 4)
    if not 1 <= value <= 512:
        raise ValueError("note duration must be 1 to 512 sixteenth notes")
    return value


def _quality(suffix: str) -> tuple[int, ...]:
    suffix = suffix.strip()
    intervals = _QUALITIES.get(_ALIASES.get(suffix, suffix.lower()))
    if intervals is None:
        raise ValueError(f"unsupported chord extension {suffix!r}")
    return intervals


def _ascii(text: str) -> str:
    return text.strip().replace("♯", "#").replace("♭", "b")


def _tonic(text: str) -> str:
    cleaned = _ascii(text)
    if not re.fullmatch(r"[A-Ga-g][#b]?", cleaned):
        raise ValueError(f"unknown tonic {text!r}")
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
