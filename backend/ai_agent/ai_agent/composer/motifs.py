"""Explicit motif transformations in the existing clip's beat coordinates."""
from __future__ import annotations

import math
from typing import Any

from .models import MidiNote
from .theory import PITCH_CLASS, scale_classes

KINDS = ("rhythmic", "chromatic", "diatonic", "register", "extend", "call_response",
         "ornament", "cadence", "augment", "diminish")


def transform(notes: list[MidiNote], kind: str, project: dict[str, Any], length: float, amount: int | None) -> list[MidiNote]:
    ordered = sorted(notes, key=lambda note: (note.start_beat, note.pitch))
    if not ordered:
        raise ValueError("this motif has no source notes")
    if kind in {"chromatic", "diatonic", "register"}:
        shifted = _transpose(ordered, kind, project, 1 if amount is None else amount)
    elif kind in {"augment", "diminish", "rhythmic"}:
        start = ordered[0].start_beat
        factor = {"augment": 2., "diminish": .5, "rhythmic": 1.}[kind]
        shifted = [MidiNote(pitch=note.pitch, start_beat=start + (note.start_beat - start) * factor,
                            length_beats=note.length_beats * factor * (.8 if kind == "rhythmic" and index % 2 == 0 else 1.),
                            velocity=note.velocity) for index, note in enumerate(ordered)]
    elif kind in {"extend", "call_response"}:
        end = max(note.end_beat for note in ordered)
        if kind == "call_response":
            split = length / 2
            if end > split:
                raise ValueError("the second half has existing notes or sustain")
            motif = [note for note in ordered if note.start_beat < split]
            offset = split - motif[0].start_beat
        else:
            motif = [note for note in ordered if note.start_beat >= max(0., end - 2)]
            offset = math.ceil(end * 4) / 4 - (motif[0].start_beat if motif else 0)
        if not motif:
            raise ValueError("there is no complete ending motif to extend")
        shifted = [*ordered, *[MidiNote(pitch=note.pitch, start_beat=note.start_beat + offset,
                                         length_beats=note.length_beats, velocity=note.velocity * .9) for note in motif]]
    elif kind == "ornament":
        first = ordered[0]
        if first.length_beats < .5 or any(note.pitch == first.pitch and note.start_beat < first.end_beat for note in ordered[1:]):
            raise ValueError("ornamentation needs one clearly sustained opening note")
        neighbor = _diatonic(first.pitch, -1, project)
        shifted = [
            MidiNote(pitch=neighbor, start_beat=first.start_beat, length_beats=.125, velocity=first.velocity * .68),
            MidiNote(pitch=first.pitch, start_beat=first.start_beat + .125, length_beats=first.length_beats - .125, velocity=first.velocity),
            *ordered[1:],
        ]
    elif kind == "cadence":
        last = ordered[-1]
        if not project.get("key_known", True):
            raise ValueError("cadential variation requires a known key")
        tonic = PITCH_CLASS[project["key"]]
        nearby = [pitch for pitch in range(max(0, last.pitch - 7), min(127, last.pitch + 7) + 1) if pitch % 12 == tonic]
        pitch = min(nearby, key=lambda note: (abs(note - last.pitch), note))
        shifted = [*ordered[:-1], MidiNote(pitch=pitch, start_beat=last.start_beat, length_beats=last.length_beats, velocity=last.velocity)]
    else:
        raise ValueError("unsupported motif transformation")
    if any(note.end_beat > length + 1e-6 for note in shifted):
        raise ValueError("the variation would exceed the original clip; extend it explicitly first")
    old_overlaps = _overlaps(ordered)
    if _overlaps(shifted) > old_overlaps:
        raise ValueError("the variation would introduce overlapping notes of the same pitch")
    return sorted(shifted, key=lambda note: (note.start_beat, note.pitch))


def _transpose(notes: list[MidiNote], kind: str, project: dict[str, Any], amount: int) -> list[MidiNote]:
    pitches = []
    for note in notes:
        if kind == "diatonic":
            pitch = _diatonic(note.pitch, amount, project)
        else:
            pitch = note.pitch + amount * (12 if kind == "register" else 1)
        pitches.append(MidiNote(pitch=pitch, start_beat=note.start_beat, length_beats=note.length_beats, velocity=note.velocity))
    return pitches


def _diatonic(pitch: int, amount: int, project: dict[str, Any]) -> int:
    if not project.get("key_known", True):
        raise ValueError("diatonic transformation requires a known project key")
    tones = scale_classes(project["key"], project["scale"])
    steps = [note for note in range(128) if note % 12 in tones]
    if pitch not in steps:
        raise ValueError("diatonic transformation cannot identify the degree of a chromatic source note")
    index = steps.index(pitch) + amount
    if not 0 <= index < len(steps):
        raise ValueError("diatonic transformation would leave the MIDI pitch range")
    return steps[index]


def _overlaps(notes: list[MidiNote]) -> int:
    ends: dict[int, float] = {}
    count = 0
    for note in sorted(notes, key=lambda item: (item.start_beat, item.pitch)):
        end = ends.get(note.pitch, -1.)
        count += note.start_beat < end - 1e-6
        ends[note.pitch] = max(end, note.end_beat)
    return count
