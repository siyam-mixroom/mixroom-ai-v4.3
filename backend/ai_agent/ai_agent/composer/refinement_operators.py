"""Constrained edits to complete, clip-local source notes.

Operators propose small changes from one immutable baseline. Each objective owns
its metric and eligibility rules. Scores are never compared across objectives.
"""
from __future__ import annotations

from dataclasses import dataclass
from itertools import pairwise
from typing import Annotated, Literal

from pydantic import BaseModel, ConfigDict, Field, model_validator

from .models import MidiNote
from .refine import repeated_phrase_pairs

Dimension = Literal["onset", "velocity", "octave"]
Identifier = Annotated[str, Field(min_length=1, max_length=128)]
Beat = Annotated[float, Field(ge=0, le=100_000)]
ReferenceNote = tuple[int, float, float] | tuple[int, float, float, float]


class BeatRange(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True, allow_inf_nan=False)

    start_beat: Beat
    end_beat: Beat

    @model_validator(mode="after")
    def increasing(self) -> BeatRange:
        if self.end_beat <= self.start_beat:
            raise ValueError("The phrase range must increase.")
        return self


class Preservation(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True, allow_inf_nan=False)

    anchor_attacks: list[Beat] = Field(default_factory=list, max_length=32)
    locked_notes: list[Annotated[int, Field(ge=0, le=127)]] = Field(default_factory=list, max_length=32)
    preserve_groove: bool = False
    intentional_repetition: bool = False
    lock_bass_voice: bool = False
    lock_top_voice: bool = False


class RefinementRequest(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True, allow_inf_nan=False)

    clip_id: Identifier
    objective: Literal["phrase_development", "bass_kick", "chord_voicing"]
    editable: list[Dimension] = Field(min_length=1, max_length=2)
    phrase_range: BeatRange | None = None
    preservation: Preservation = Field(default_factory=Preservation)
    reference_clip_ids: list[Identifier] = Field(default_factory=list, max_length=4)
    voicing_goal: Literal["low_spacing", "voice_leading", "reference_register"] = "low_spacing"

    @model_validator(mode="after")
    def valid_dimensions(self) -> RefinementRequest:
        allowed = {"octave"} if self.objective == "chord_voicing" else {"onset", "velocity"}
        if not set(self.editable) <= allowed or len(set(self.editable)) != len(self.editable):
            raise ValueError("The objective does not support those editable dimensions.")
        if self.clip_id in self.reference_clip_ids or len(set(self.reference_clip_ids)) != len(self.reference_clip_ids):
            raise ValueError("Use distinct read-only reference clips.")
        if self.objective == "bass_kick" and not self.reference_clip_ids:
            raise ValueError("Select a read-only kick reference.")
        if self.voicing_goal == "reference_register" and (self.objective != "chord_voicing" or not self.reference_clip_ids):
            raise ValueError("Register separation requires chord voicing and at least one read-only pitched reference.")
        return self


@dataclass(frozen=True)
class Alternative:
    notes: tuple[MidiNote, ...]
    measurement: str
    before: float
    after: float
    changed: tuple[int, ...]

    def evidence(self) -> dict:
        return {"criterion": self.measurement, "baseline": self.before, "candidate": self.after,
                "improvement": round(self.before - self.after, 5), "changed_note_indices": list(self.changed),
                "confidence": "heuristic"}


def canonical_notes(notes: list[MidiNote] | tuple[MidiNote, ...]) -> list[MidiNote]:
    return sorted(notes, key=lambda note: (note.start_beat, note.pitch, note.length_beats, note.velocity))


def alternatives(request: RefinementRequest, source: list[MidiNote], *, clip_start: float, length: float, bar: float,
                 pitches: set[int], kicks: tuple[float, ...] = (),
                 references: tuple[ReferenceNote, ...] = ()) -> tuple[list[Alternative], str]:
    original = canonical_notes(source)
    left, right = ((request.phrase_range.start_beat - clip_start, request.phrase_range.end_beat - clip_start)
                   if request.phrase_range else (0., length))
    if not (0 <= left < right <= length) or not pitches or any(note.pitch not in pitches for note in original):
        return [], "unsupported_bounds_or_range"
    if any(index >= len(original) for index in request.preservation.locked_notes):
        return [], "invalid_locked_note"
    selected = {index for index, note in enumerate(original) if left <= note.start_beat < right and note.end_beat <= right + 1e-6}
    crossing = any(note.start_beat < boundary < note.end_beat - 1e-6 for note in original for boundary in (left, right))
    if not selected or crossing:
        return [], "unsupported_phrase_boundary"
    locked = set(request.preservation.locked_notes)
    anchors = request.preservation.anchor_attacks
    movable = selected - locked
    attacks = {index for index in movable if not any(abs(original[index].start_beat + clip_start - beat) < 1e-5 for beat in anchors)}
    # Limit edits against both the full source and the selected phrase. An
    # accent contrast requires two notes even in a four-note phrase.
    max_changes = min(4, max(1, len(original) // 4), max(1, len(selected) // 2))
    if request.objective == "chord_voicing":
        choices, reason = _voicing(request, original, movable, pitches, references)
    elif any(a.end_beat > b.start_beat + 1e-6 for a, b in pairwise(original)):
        return [], "unsupported_polyphonic_line"
    elif request.objective == "phrase_development":
        if bar <= 0 or abs(clip_start - round(clip_start / bar) * bar) > 1e-6:
            return [], "unsupported_phrase_meter_phase"
        choices, reason = _phrase(request, original, selected, movable, attacks, bar, length)
    else:
        choices, reason = _bass(request, original, movable, attacks, kicks, clip_start)
    accepted = []
    seen = set()
    for edits, description, before, after in choices:
        changes = tuple(sorted(edits))
        revised = tuple(edits.get(i, note) for i, note in enumerate(original))
        identity = tuple((note.pitch, note.start_beat, note.length_beats, note.velocity) for note in revised)
        if not changes or len(changes) > max_changes or identity in seen or before - after <= 1e-5:
            continue
        if any(revised[i].start_beat < left or revised[i].end_beat > right + 1e-6 for i in changes):
            continue
        if request.objective != "chord_voicing" and any(a.end_beat > b.start_beat + 1e-6 for a, b in pairwise(revised)):
            continue
        seen.add(identity)
        accepted.append(Alternative(revised, description, round(before, 5), round(after, 5), changes))
    # Prefer eligible timing changes when both dimensions are requested. The
    # measurements use different units, so a search considers one criterion.
    timing = [item for item in accepted if item.measurement in {
        "distance_to_displaced_pickup", "near_kick_onset_error_beats",
    }]
    return sorted(timing or accepted, key=lambda item: (item.after - item.before, len(item.changed), item.changed))[:3], reason


def _phrase(request, notes, selected, movable, attacks, bar, length):
    if request.preservation.intentional_repetition:
        return [], "intentional_repetition"
    repeats = repeated_phrase_pairs(notes, bar, length)
    if not repeats:
        return [], "no_exact_phrase_to_develop"
    # Only vary a complete repeat with a flat accent profile. Off-beat
    # anticipations stay within their metrical quarter and preserve attack order.
    choices = []
    for start in reversed(repeats[-4:]):
        phrase = [(i, note) for i, note in enumerate(notes) if start <= note.start_beat < start + bar]
        if not all(i in selected for i, _ in phrase) or len(phrase) < 4:
            continue
        if max(n.velocity for _, n in phrase) - min(n.velocity for _, n in phrase) > .12:
            continue
        interior = [i for i, _ in phrase[1:-1] if i in movable]
        if "velocity" in request.editable and len(interior) >= 2:
            for first, second in (interior[:2], interior[-2:]):
                p, q = notes[first], notes[second]
                if not (.18 <= p.velocity <= .88 and .18 <= q.velocity <= .88):
                    continue
                before = max(0., .16 - abs(q.velocity - p.velocity))
                for delta in (.08, .055):
                    shifted = {first: p.model_copy(update={"velocity": round(p.velocity - delta, 5)}),
                               second: q.model_copy(update={"velocity": round(q.velocity + delta, 5)})}
                    after = max(0., .16 - abs(shifted[second].velocity - shifted[first].velocity))
                    if before - after >= .06:
                        choices.append((shifted, "interior_accent_contrast_gap", before, after))
        # A lifted pickup with a matching counter-accent is audible and avoids
        # treating a last-note length or tiny jitter as rhythmic development.
        if "onset" in request.editable and not request.preservation.preserve_groove:
            for index in reversed(interior):
                note = notes[index]
                if index not in attacks or abs(note.start_beat - round(note.start_beat)) > 1e-6:
                    continue
                for delay in (.125, .1875):
                    shifted = note.model_copy(update={"start_beat": round(note.start_beat + delay, 5)})
                    choices.append(({index: shifted}, "distance_to_displaced_pickup", .125, abs(.125 - delay)))
        if choices:
            break
    return choices, "no_meaningful_phrase_development"


def _bass(request, notes, movable, attacks, kicks, clip_start):
    if not kicks:
        return [], "missing_reliable_kick_reference"
    if request.preservation.preserve_groove:
        return [], "existing_groove_locked"
    choices = []
    nearby = []
    for index, note in enumerate(notes):
        kick = min(kicks, key=lambda beat: abs(beat - note.start_beat))
        distance = round(abs(kick - note.start_beat), 5)
        if .035 <= distance <= .125 and index in attacks:
            # Automatic anchors are project quarter-note beats. The candidate
            # still uses the supplied clip-local kick position.
            project_beat = clip_start + note.start_beat
            if abs(project_beat - round(project_beat)) < 1e-6:
                continue
            nearby.append((distance, index, kick))
    if "onset" in request.editable and nearby:
        nearby.sort(reverse=True)
        for count in range(min(3, len(nearby)), 0, -1):
            selected = nearby[:count]
            edits = {i: notes[i].model_copy(update={"start_beat": round(kick, 5)}) for _, i, kick in selected}
            choices.append((edits, "near_kick_onset_error_beats", sum(distance for distance, _, _ in selected), 0.))
    if "velocity" in request.editable:
        for i in sorted(movable):
            note = notes[i]
            if min(abs(beat - note.start_beat) for beat in kicks) > .025:
                continue
            neighbors = [n.velocity for n in notes if 0 < abs(n.start_beat - note.start_beat) <= 1.0
                         and all(abs(beat - n.start_beat) > .06 for beat in kicks)]
            if not neighbors:
                continue
            target = min(.95, min(neighbors) + .09)
            deficit = target - note.velocity
            if .045 <= deficit <= .095:
                choices.append(({i: note.model_copy(update={"velocity": round(target, 5)})},
                                "kick_accent_deficit", deficit, 0.))
    return choices, "already_aligned_or_locked"


def _voicing(request, notes, movable, pitches, references: tuple[ReferenceNote, ...]):
    goal = request.voicing_goal
    if goal == "reference_register" and not references:
        return [], "unsupported_register_reference"
    groups: dict[float, list[int]] = {}
    for i, note in enumerate(notes):
        groups.setdefault(note.start_beat, []).append(i)
    chords = list(groups.values())
    sizes = {len(group) for group in chords}
    if (len(chords) < 2 or len(sizes) != 1 or not sizes <= ({3, 4} if goal == "reference_register" else {3})
            or any(len({notes[i].pitch % 12 for i in indices}) != len(indices)
                   or len({notes[i].length_beats for i in indices}) != 1 for indices in chords)):
        return [], "uncertain_chord_context"
    if any(notes[left[0]].end_beat > notes[right[0]].start_beat + 1e-6 for left, right in pairwise(chords)):
        return [], "uncertain_overlapping_chords"

    def cost(pitch_set, previous, following, start, end):
        if goal == "reference_register":
            # Simultaneous pitch pairs contribute only inside three semitones.
            # Score the entire chord so a shifted voice cannot hide new clashes.
            return sum(max(0, 3 - abs(pitch - note[0])) * max(0., min(end, note[2]) - max(start, note[1]))
                       * (note[3] if len(note) == 4 else 1.)
                       for pitch in pitch_set for note in references)
        if goal == "low_spacing":
            return sum(max(0, 5 - (b - a)) for a, b in pairwise(pitch_set) if a < 48 and b < 55)
        return sum(abs(a - b) for neighbor in (previous, following) if neighbor
                   for a, b in zip(pitch_set, neighbor, strict=True))

    measurement = {"low_spacing": "low_register_spacing_penalty", "voice_leading": "adjacent_voice_motion_semitones",
                   "reference_register": "simultaneous_register_overlap_semitone_beats"}[goal]
    choices = []
    for group_index, group in enumerate(chords):
        pitches_before = [notes[i].pitch for i in group]
        previous = [notes[i].pitch for i in chords[group_index - 1]] if group_index else []
        following = [notes[i].pitch for i in chords[group_index + 1]] if group_index + 1 < len(chords) else []
        start, end = notes[group[0]].start_beat, notes[group[0]].end_beat
        before = cost(pitches_before, previous, following, start, end)
        for voice, i in enumerate(group):
            if i not in movable or (voice == 0 and request.preservation.lock_bass_voice) or (voice == len(group) - 1 and request.preservation.lock_top_voice):
                continue
            for shift in (-12, 12):
                pitch = notes[i].pitch + shift
                revised = sorted(pitch if index == voice else note_pitch for index, note_pitch in enumerate(pitches_before))
                if (pitch not in pitches or revised[-1] - revised[0] > 24 or len(set(revised)) != len(group)
                        or (request.preservation.lock_bass_voice and revised[0] != pitches_before[0])
                        or (request.preservation.lock_top_voice and revised[-1] != pitches_before[-1])):
                    continue
                after = cost(revised, previous, following, start, end)
                if before - after >= 2:
                    choices.append(({i: notes[i].model_copy(update={"pitch": pitch})}, measurement, float(before), float(after)))
    return choices, "no_supported_voicing_improvement"
