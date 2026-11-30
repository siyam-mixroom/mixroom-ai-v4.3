"""Rules renderer: CompositionSpec notation becomes MIDI notes in beats.

`rules_v1` is the stand-in for the Flutter renderers. It quantizes to the
project meter, stays inside the requested bars, and never invents pitches that
the notation did not name. Swing delays off-steps by a fraction of a step.
"""
from __future__ import annotations

import random
from typing import Any

from .context import harmony_spans
from .models import MidiNote
from .performance import humanize
from .theory import beats_per_bar, chord_classes, parse_line_token
from .voice_leading import pitch_ranges, voice

RENDERER = "rules_v2"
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
_KIT_DEFAULT_LABELS = {
    "kick": ("bass_drum_default", "bass_drum_1", "acoustic_bass_drum", "basic_kick", "house_kick", "bass_drum"),
    "snare": ("snare_drum_default", "acoustic_snare", "hip_hop_snare", "punch_snare", "snare_drum"),
    "hat_closed": ("closed_hi_hat", "closed_hihat"),
    "hat_open": ("open_hi_hat_default", "open_hi_hat", "open_hihat"),
    "clap": ("hand_clap", "hand_clap_(snare_off_center)", "layered_clap"),
    "rim": ("side_stick", "rimshot", "rim_shot"),
    "tom_lo": ("low_tom_default", "low_tom", "synth_low_tom"),
    "tom_mid": ("mid_tom_default", "low_mid_tom", "synth_mid_tom_1"),
    "tom_hi": ("high_tom_default", "high_tom", "synth_high_tom"),
    "crash": ("crash_cymbal_1", "synth_crash"),
    "ride": ("ride_cymbal_1", "cymbal_default", "synth_ride"),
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
    if kind == "phrases":
        notes = _phrases(spec, brief, instrument, length)
    elif kind == "drums":
        notes = _drums(spec["notation"]["drums"], instrument or {}, length, project["meter"], spec.get("performance") or {})
    elif kind == "chords":
        chords = spec["notation"]["chords"]
        observed = None
        if not brief.get("harmony") and any(item["relation"] == "follow_harmony" for item in brief.get("relationships") or []):
            observed = [(span["start_beat"], span["end_beat"], span["chord"])
                        for span in (brief.get("musical_context") or {}).get("harmony_spans") or []]
        notes = _chords({**chords, "harmony": brief.get("harmony") or chords["harmony"]}, project, length, instrument,
                        spec.get("performance") or {}, observed=observed)
    elif kind == "line":
        notes = _line(spec["notation"]["line"], project, length, spec.get("performance") or {}, once=brief.get("single_phrase", False))
    elif kind == "arp":
        arp = spec["notation"]["arp"]
        notes = _arp({**arp, "seed": spec.get("seed") or brief.get("seed"), "harmony": brief.get("harmony") or arp["harmony"]}, project, length, instrument, spec.get("performance") or {})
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
    performance = spec.get("performance") or {}
    seed = int(spec.get("seed") or brief.get("seed") or 0)
    if any(performance.get(key) for key in ("humanize", "swing", "velocity_curve", "timing_offset_ms", "strum_ms")):
        notes = [note.model_dump() for note in humanize(
            [MidiNote.model_validate(note) for note in notes], length=length, beat_seconds=60 / project["tempo_bpm"],
            bar_beats=beats_per_bar(project["meter"]), seed=seed, controls=performance, percussion=brief["role"] == "drums",
        )]
    return {
        "spec_id": spec.get("spec_id") or "",
        "notes": notes,
        "placements": list((spec.get("notation") or {}).get("samples") or []),
        "length_beats": length,
        "renderer": RENDERER,
        "seed": int(spec.get("seed") or brief.get("seed") or 0),
        "warnings": [],
    }


def _phrases(spec: dict[str, Any], brief: dict[str, Any], instrument: dict[str, Any] | None, length: float) -> list[dict[str, Any]]:
    bar = beats_per_bar(brief["project"]["meter"])
    phrases = spec["notation"]["phrases"]
    if abs(sum(item["bars"] for item in phrases) * bar - length) > 1e-6:
        raise ValueError("phrase bars must cover the complete requested length")
    harmony = harmony_spans(brief["harmony"], length) if brief.get("harmony") else []
    performance = spec.get("performance") or {}
    written: list[dict[str, Any]] = []
    notes: list[dict[str, Any]] = []
    offset = 0.
    for item in phrases:
        duration = item["bars"] * bar
        if "repeat_of" in item:
            source = item["repeat_of"]
            if not 0 <= source < len(written) or written[source]["bars"] != item["bars"]:
                raise ValueError("a repeat needs an earlier equal-length phrase")
            item = {**written[source], **item}
        written.append(item)
        notation = item["notation"]
        if notation["kind"] != "rest":
            direction = {**brief, "source": None, "single_phrase": True,
                         "target": {**brief["target"], "length_bars": item["bars"]}}
            if harmony:
                spans = [{"chord": chord, "duration_beats": min(end, offset + duration) - max(start, offset)}
                         for start, end, chord in harmony if start < offset + duration - 1e-6 and end > offset + 1e-6]
                direction["harmony"] = {"harmonic_rhythm_beats": bar, "progression": spans}
            drums = notation.get("drums") or {}
            if drums and (any(len(pattern) > item["bars"] * drums["steps_per_bar"] for pattern in drums["lanes"].values())
                          or any(fill["bar"] > item["bars"] for fill in drums.get("fills", []))):
                raise ValueError("the written drum grid extends beyond its phrase")
            if len((notation.get("chords") or {}).get("rhythm") or "") > item["bars"] * 16:
                raise ValueError("the written chord rhythm extends beyond its phrase")
            # Apply timing and articulation across the entire part in render().
            controls = {"velocity": performance["velocity"]} if "velocity" in performance else {}
            if "velocity" in item:
                controls["velocity"] = item["velocity"]
            phrase = render({**spec, "notation": notation, "performance": controls}, direction, instrument)
            notes.extend({**note, "start_beat": round(note["start_beat"] + offset, 4)} for note in phrase["notes"])
        offset += duration
    return notes


def drum_lane_pitches(instrument: dict[str, Any] | None, *, fallback: bool = False) -> dict[str, int]:
    """Keep exact kit labels and add canonical names for verified default sounds."""
    ranges = pitch_ranges(instrument) or [(0, 127)]
    names = (instrument or {}).get("note_names") or {}
    pitches: dict[str, int] = {}
    for raw_pitch, name in names.items():
        try:
            pitch = int(raw_pitch)
        except (TypeError, ValueError):
            continue
        label = str(name).strip().lower().replace(" ", "_").replace("-", "_")
        if label and 0 <= pitch <= 127 and any(low <= pitch <= high for low, high in ranges):
            pitches.setdefault(label, pitch)
    if names:
        for lane, labels in _KIT_DEFAULT_LABELS.items():
            if lane not in pitches:
                match = next((pitches[label] for label in labels if label in pitches), None)
                if match is not None:
                    pitches[lane] = match
        for label, lane in _LANE_ALIASES.items():
            if label in pitches:
                pitches.setdefault(lane, pitches[label])
        return pitches
    if fallback or _is_drum_kit(instrument):
        return {lane: pitch for lane, pitch in _GM_DRUMS.items() if any(low <= pitch <= high for low, high in ranges)}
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
    velocity_factor = {"soft": .78, "hard": 1.16}.get(performance.get("velocity") or "", 1.)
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
            notes.append(_note(pitch, start, step * 0.45, min(1., _DRUM_VELOCITY.get(mark, 0.8) * velocity_factor)))
    return _fill_drums(notes, grid.get("fills") or [], pitches, beats_per_bar(meter), length)


def _fill_drums(notes: list[dict[str, Any]], fills: list[dict[str, Any]], pitches: dict[str, int],
                bar_length: float, length: float) -> list[dict[str, Any]]:
    for fill in fills:
        end = min(length, fill["bar"] * bar_length)
        if (fill["bar"] - 1) * bar_length >= length:
            raise ValueError("a drum fill lies outside the target bars")
        span = min(bar_length, fill.get("length_beats") or 1.)
        start = end - span
        style = fill["kind"]
        if style in {"drop_out", "stutter"}:
            notes = [note for note in notes if not start <= note["start_beat"] < end]
        lanes = {"snare_roll": ("snare",), "tom_run": ("tom_hi", "tom_mid", "tom_lo"),
                 "crash_in": ("crash",), "stutter": ("kick", "snare"), "drop_out": ()}[style]
        voices = [pitches[lane] for lane in lanes if lane in pitches]
        if lanes and not voices:
            raise ValueError(f"drum fill {style!r} has no playable lane on this kit")
        if not voices:
            continue
        count = 1 if style == "crash_in" else max(2, min(8, round(span / .125)))
        for index in range(count):
            pitch, beat = voices[index % len(voices)], start + index * span / count
            if any(note["pitch"] == pitch and note["start_beat"] <= beat < note["start_beat"] + note["length_beats"] for note in notes):
                continue
            notes.append(_note(pitch, beat, span / count * .5, .43 + .44 * (index + 1) / count))
    return notes


def _chords(chords: dict[str, Any], project: dict, length: float, instrument: dict | None, performance: dict,
            *, observed: list[tuple[float, float, str]] | None = None) -> list[dict[str, Any]]:
    rhythm = chords["rhythm"]
    step = beats_per_bar(project["meter"]) / len(rhythm)
    spans = harmony_spans(chords["harmony"], length) if observed is None else observed
    ranges = pitch_ranges(instrument)
    octave = int(chords.get("octave_center") or 4)
    velocity = _VELOCITY.get(performance.get("velocity") or "soft", 0.55)
    notes: list[dict[str, Any]] = []
    bar = 0
    previous: list[int] = []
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
                bass = symbol.rsplit("/", 1)[-1]
                slash_bass = "/" in symbol and len(bass) <= 2 and bass[0].upper() in "ABCDEFG"
                policy = chords.get("inversion_policy", "smooth")
                previous = voice(classes, octave, chords.get("voicing") or "pad", ranges, previous if policy == "smooth" else None,
                                 force_bass=slash_bass, root_position=policy == "root")
                for pitch in previous:
                    notes.append(_note(pitch, onset, (offset - onset) * 0.95, velocity))
            index = end
        bar += 1
    return notes


def _line(line: dict[str, Any], project: dict, length: float, performance: dict, *, once: bool = False) -> list[dict[str, Any]]:
    sixteenth = .25
    gate = {"staccato": .55, "legato": 1.0, "normal": .95}[line.get("articulation", "normal")]
    octave = int(line.get("octave_center") or 3)
    velocity = _VELOCITY.get(performance.get("velocity") or "med", 0.8)
    cycle: list[dict[str, Any]] = []
    cursor = 0.0
    tied = False
    for index, bar in enumerate(line["tokens"].split("|")):
        cursor = max(cursor, index * beats_per_bar(project["meter"]))
        for token in bar.replace("~", " ~ ").split():
            if token == "~":
                if not cycle or tied:
                    raise ValueError("tie must connect two notes of the same pitch")
                tied = True
                continue
            pitch, sixteenths = parse_line_token(token, project["key"], project["scale"], octave)
            span = sixteenths * sixteenth
            if tied:
                if pitch != cycle[-1]["pitch"]:
                    raise ValueError("tie must connect two notes of the same pitch")
                cycle[-1]["length_beats"] = round(cursor + span * gate - cycle[-1]["start_beat"], 4)
                tied = False
            elif pitch is not None:
                cycle.append(_note(pitch, cursor, span * gate, velocity))
            cursor += span
    if tied:
        raise ValueError("the phrase ends on an unresolved tie")
    if cursor <= 0:
        raise ValueError("line has no timing")
    if once:
        if cursor > length + 1e-6:
            raise ValueError("the written line extends beyond its phrase")
        return cycle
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
    step = .25 * rate
    ranges = pitch_ranges(instrument)
    octave = 4
    velocity = _VELOCITY.get(performance.get("velocity") or "med", 0.8)
    gate = float(arp.get("gate") or 0.8)
    notes: list[dict[str, Any]] = []
    start = 0.0
    index = 0
    randomizer = random.Random(arp.get("seed", 0))
    while start < length - 1e-6:
        classes = _chord_at(arp["harmony"], start, project)
        voiced = voice(classes, octave, "close", ranges, root_position=True)
        order = [pitch + octave_offset * 12 for octave_offset in range(int(arp.get("octaves") or 1))
                 for pitch in voiced if 0 <= pitch + octave_offset * 12 <= 127
                 and (not ranges or any(lo <= pitch + octave_offset * 12 <= hi for lo, hi in ranges))]
        if not order:
            start += step
            continue
        pattern = arp.get("pattern") or "up"
        if pattern == "down":
            order = list(reversed(order))
        elif pattern == "up_down":
            order = order + list(reversed(order[1:-1]))
        pitch = randomizer.choice(order) if pattern == "random" else order[index % len(order)]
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
