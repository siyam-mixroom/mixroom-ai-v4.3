"""Rules renderer: CompositionSpec notation becomes MIDI notes in beats.

`rules_v1` is the stand-in for the Flutter renderers. It quantizes to the
project meter, stays inside the requested bars, and never invents pitches that
the notation did not name. Swing delays off-steps by a fraction of a step.
"""
from __future__ import annotations

from typing import Any

from .context import harmony_spans
from .theory import beats_per_bar, chord_classes, midi_pitch, parse_line_token

RENDERER = "rules_v1"
_VELOCITY = {"soft": 0.55, "med": 0.8, "hard": 0.95}
_DRUM_VELOCITY = {"X": 1.0, "x": 0.8, "g": 0.45}
# General MIDI pitches used by the SFZ kits when the device catalog omits note_names.
_GM_DRUMS = {
    "kick": 36,
    "snare": 38,
    "hat_closed": 42,
    "hat_open": 46,
    "clap": 39,
    "rim": 37,
    "tom_lo": 45,
    "tom_mid": 47,
    "tom_hi": 50,
    "crash": 49,
    "ride": 51,
    "perc1": 54,
    "perc2": 56,
}
_LANE_ALIASES = {
    "bd": "kick",
    "bass_drum": "kick",
    "bassdrum": "kick",
    "kick_drum": "kick",
    "kickdrum": "kick",
    "sd": "snare",
    "hh": "hat_closed",
    "hat": "hat_closed",
    "hihat": "hat_closed",
    "hi_hat": "hat_closed",
    "closed_hat": "hat_closed",
    "closed_hihat": "hat_closed",
    "closed_hi_hat": "hat_closed",
    "ch": "hat_closed",
    "oh": "hat_open",
    "open_hat": "hat_open",
    "open_hihat": "hat_open",
    "open_hi_hat": "hat_open",
    "rs": "rim",
    "sidestick": "rim",
    "side_stick": "rim",
    "cp": "clap",
    "low_tom": "tom_lo",
    "mid_tom": "tom_mid",
    "high_tom": "tom_hi",
    "ride_cymbal": "ride",
    "crash_cymbal": "crash",
}


def render(spec: dict[str, Any], brief: dict[str, Any], instrument: dict[str, Any] | None) -> dict[str, Any]:
    project = brief["project"]
    length = (brief.get("source") or {}).get("length_beats") or int(brief["target"]["length_bars"]) * beats_per_bar(project["meter"])
    kind = (spec.get("notation") or {}).get("kind")
    if kind == "drums":
        notes = _drums(spec["notation"]["drums"], instrument or {}, length, project["meter"], spec.get("performance") or {})
    elif kind == "chords":
        chords = spec["notation"]["chords"]
        notes = _chords({**chords, "harmony": brief.get("harmony") or chords["harmony"]}, project, length, instrument, spec.get("performance") or {})
    elif kind == "line":
        notes = _line(spec["notation"]["line"], project, length, spec.get("performance") or {})
    elif kind == "arp":
        arp = spec["notation"]["arp"]
        notes = _arp({**arp, "harmony": brief.get("harmony") or arp["harmony"]}, project, length, instrument, spec.get("performance") or {})
    elif kind == "samples":
        notes = []
    else:
        raise ValueError(f"unknown notation {kind!r}")
    notes = [note for note in notes if note["start_beat"] < length - 1e-6]
    for note in notes:
        end = note["start_beat"] + note["length_beats"]
        if end > length:
            note["length_beats"] = round(length - note["start_beat"], 4)
    notes = [note for note in notes if note["length_beats"] > 0]
    return {
        "spec_id": spec.get("spec_id") or "",
        "notes": notes,
        "placements": list((spec.get("notation") or {}).get("samples") or []),
        "length_beats": length,
        "renderer": RENDERER,
        "seed": int(spec.get("seed") or brief.get("seed") or 0),
        "warnings": [],
    }


def drum_lane_pitches(instrument: dict[str, Any] | None, *, fallback: bool = False) -> dict[str, int]:
    """Lane name to MIDI note. A kit with no map uses the General MIDI layout."""
    pitches: dict[str, int] = {}
    for raw_pitch, name in ((instrument or {}).get("note_names") or {}).items():
        try:
            pitch = int(raw_pitch)
        except (TypeError, ValueError):
            continue
        label = str(name).strip().lower().replace(" ", "_").replace("-", "_")
        if label:
            pitches.setdefault(label, pitch)
    if pitches:
        return pitches
    if fallback or _is_drum_kit(instrument):
        return dict(_GM_DRUMS)
    return {}


def _is_drum_kit(instrument: dict[str, Any] | None) -> bool:
    blob = f"{(instrument or {}).get('instrument_id') or ''} {(instrument or {}).get('name') or ''}".lower()
    return "drum" in blob or "kit" in blob


def _lane_pitch(lane: str, pitches: dict[str, int]) -> int | None:
    key = str(lane).strip().lower().replace(" ", "_").replace("-", "_")
    if key in pitches:
        return pitches[key]
    alias = _LANE_ALIASES.get(key)
    if alias and alias in pitches:
        return pitches[alias]
    return None


def _drums(grid: dict[str, Any], instrument: dict[str, Any], length: float, meter: dict, performance: dict) -> list[dict[str, Any]]:
    pitches = drum_lane_pitches(instrument, fallback=True)
    steps = int(grid["steps_per_bar"])
    step = beats_per_bar(meter) / steps
    swing = float(performance.get("swing") or 0)
    notes: list[dict[str, Any]] = []
    for lane, pattern in (grid.get("lanes") or {}).items():
        pitch = _lane_pitch(str(lane), pitches)
        if pitch is None:
            raise ValueError(f"drum lane {lane!r} is not on this kit")
        tiled = _tile(pattern, steps, length, step)
        for index, mark in enumerate(tiled):
            if mark == ".":
                continue
            start = index * step
            if index % 2 == 1:
                start += swing * step * 0.5
            notes.append(_note(pitch, start, step * 0.45, _DRUM_VELOCITY.get(mark, 0.8)))
    return notes


def _chords(chords: dict[str, Any], project: dict, length: float, instrument: dict | None, performance: dict) -> list[dict[str, Any]]:
    rhythm = chords["rhythm"]
    step = beats_per_bar(project["meter"]) / len(rhythm)
    spans = harmony_spans(chords["harmony"], length)
    ranges = _ranges(instrument)
    octave = int(chords.get("octave_center") or 4)
    velocity = _VELOCITY.get(performance.get("velocity") or "soft", 0.55)
    notes: list[dict[str, Any]] = []
    bar = 0
    while bar * beats_per_bar(project["meter"]) < length - 1e-6:
        bar_start = bar * beats_per_bar(project["meter"])
        index = 0
        while index < len(rhythm):
            if rhythm[index] != "x":
                index += 1
                continue
            end = index + 1
            while end < len(rhythm) and rhythm[end] == "-":
                end += 1
            start = bar_start + index * step
            finish = bar_start + end * step
            for chord_start, chord_end, symbol in spans:
                onset, offset = max(start, chord_start), min(finish, chord_end)
                if offset <= onset:
                    continue
                classes = chord_classes(symbol, project["key"], project["scale"])
                for pitch in _voice(classes, octave, chords.get("voicing") or "pad", ranges):
                    notes.append(_note(pitch, onset, (offset - onset) * 0.95, velocity))
            index = end
        bar += 1
    return notes


def _line(line: dict[str, Any], project: dict, length: float, performance: dict) -> list[dict[str, Any]]:
    sixteenth = beats_per_bar(project["meter"]) / 16.0
    octave = int(line.get("octave_center") or 3)
    velocity = _VELOCITY.get(performance.get("velocity") or "med", 0.8)
    cycle: list[dict[str, Any]] = []
    cursor = 0.0
    for bar in line["tokens"].split("|"):
        for token in bar.split():
            pitch, sixteenths = parse_line_token(token, project["key"], project["scale"], octave)
            span = sixteenths * sixteenth
            if pitch is not None:
                cycle.append(_note(pitch, cursor, span * 0.95, velocity))
            cursor += span
    if cursor <= 0:
        raise ValueError("line has no timing")
    notes: list[dict[str, Any]] = []
    start = 0.0
    while start < length - 1e-6:
        for note in cycle:
            placed = _note(note["pitch"], start + note["start_beat"], note["length_beats"], note["velocity"])
            if placed["start_beat"] < length:
                notes.append(placed)
        start += cursor
    return notes


def _arp(arp: dict[str, Any], project: dict, length: float, instrument: dict | None, performance: dict) -> list[dict[str, Any]]:
    rate = {"1/4": 4, "1/8": 2, "1/8T": 4 / 3, "1/16": 1, "1/16T": 2 / 3, "1/32": 0.5}[arp["rate"]]
    step = beats_per_bar(project["meter"]) / 16.0 * rate
    ranges = _ranges(instrument)
    octave = 4
    velocity = _VELOCITY.get(performance.get("velocity") or "med", 0.8)
    gate = float(arp.get("gate") or 0.8)
    notes: list[dict[str, Any]] = []
    start = 0.0
    index = 0
    while start < length - 1e-6:
        classes = _chord_at(arp["harmony"], start, project)
        voiced = _voice(classes, octave, "close", ranges)
        if not voiced:
            start += step
            continue
        order = list(voiced)
        pattern = arp.get("pattern") or "up"
        if pattern == "down":
            order = list(reversed(order))
        elif pattern == "up_down":
            order = order + list(reversed(order[1:-1]))
        pitch = order[index % len(order)]
        notes.append(_note(pitch, start, step * gate, velocity))
        index += 1
        start += step
    return notes


def _chord_at(harmony: dict[str, Any], beat: float, project: dict) -> list[int]:
    default = float(harmony["harmonic_rhythm_beats"])
    spans = [(float(entry.get("duration_beats") or default), entry["chord"]) for entry in harmony["progression"]]
    total = sum(span for span, _ in spans) or default
    local = beat % total
    cursor = 0.0
    chosen = spans[-1][1]
    for span, chord in spans:
        if cursor <= local < cursor + span:
            chosen = chord
            break
        cursor += span
    return chord_classes(chosen, project["key"], project["scale"])


def _voice(classes: list[int], octave: int, voicing: str, ranges: list[list[int]]) -> list[int]:
    if not classes:
        return []
    pitches = []
    for pc in classes:
        midi = midi_pitch(pc, octave)
        midi = _fit(midi, ranges)
        if midi is not None:
            pitches.append(midi)
    pitches = sorted(set(pitches))
    if voicing == "pad" and pitches:
        below = _fit(pitches[0] - 12, ranges)
        if below is not None:
            pitches.insert(0, below)
    return pitches[:4]


def _fit(midi: int, ranges: list[list[int]]) -> int | None:
    if not ranges:
        return midi if 0 <= midi <= 127 else None
    for _ in range(8):
        if any(lo <= midi <= hi for lo, hi in ranges):
            return midi
        if midi < ranges[0][0]:
            midi += 12
        else:
            midi -= 12
    return midi if any(lo <= midi <= hi for lo, hi in ranges) else None


def _ranges(instrument: dict | None) -> list[list[int]]:
    if not instrument:
        return []
    return [list(pair) for pair in instrument.get("playable_pitch_ranges") or []]


def _tile(pattern: str, steps: int, length: float, step: float) -> str:
    if not pattern:
        return ""
    needed = int(round(length / step))
    times = max(1, (needed + len(pattern) - 1) // len(pattern))
    return (pattern * times)[:needed]


def _note(pitch: int, start: float, length: float, velocity: float) -> dict[str, Any]:
    return {
        "pitch": int(pitch),
        "start_beat": round(max(0.0, start), 4),
        "length_beats": round(max(0.05, length), 4),
        "velocity": round(min(1.0, max(0.05, velocity)), 3),
    }
