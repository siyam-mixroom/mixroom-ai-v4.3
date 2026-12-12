"""Bounded, revision-bound harmonic review against the approved arrangement."""
from __future__ import annotations

from dataclasses import dataclass, field
from itertools import pairwise
from typing import Any

from .context import harmony_spans
from .harmonic_fit import assess_harmony
from .models import MidiNote
from .refinement_operators import Alternative, BeatRange, Preservation
from .theory import chord_classes

_ROLES = {"bass", "melody", "chords", "pad"}
_MAX_DISPLACEMENT = 3


@dataclass(frozen=True)
class HarmonicRepair:
    clip_id: str
    row_id: int
    section: str
    role: str
    revision: str
    phrase_range: BeatRange
    project: dict[str, Any]
    spans: tuple[tuple[float, float, str], ...]
    protected_clip_ids: tuple[str, ...]
    preservation: Preservation = field(default_factory=Preservation)
    objective: str = "harmonic_repair"
    editable: tuple[str, ...] = ("pitch",)
    reference_clip_ids: tuple[str, ...] = ()
    voicing_goal: str = "low_spacing"

    def diagnose(self, notes: list[MidiNote], pitches: set[int], start: float) -> tuple[list[Alternative], dict[str, Any]]:
        local = [(left - start, right - start, chord) for left, right, chord in self.spans]
        # The clip's audible note positions can begin after the section start.
        # Keep adjacent spans to classify real anticipations and resolutions.
        fit = assess_harmony(notes, local, self.project)
        evidence: dict[str, Any] = {
            "category": "sustained_harmonic_conflict", "severity": "review",
            "uncertainty": "symbolic heuristic; extensions and deliberate tension remain possible",
            "measurements": fit, "section": self.section, "role": self.role,
            "clip_id": self.clip_id, "row_id": self.row_id, "revision": self.revision,
            "range_beats": self.phrase_range.model_dump(), "harmony_source": "approved_song_plan",
            "harmony_spans": [list(span) for span in self.spans],
            "editable": list(self.editable), "protected_clip_ids": self.protected_clip_ids,
            "protected": ["unrelated notes", "note timing, duration and velocity", "pitch contour"],
            "strategy": "audition a nearby chord tone for one unresolved sustained note",
            "acceptance": ["increased chord-tone sounding duration", "preserved pitch contour and range",
                           "matching native scope, measured headroom and loudness", "approval and exact PCM readback"],
        }
        # When agreement is already high there is too little evidence to
        # distinguish a single color tone from intentional tension.
        ratio = fit["chord_tone_duration_ratio"]
        if ratio is None or ratio >= .65 or fit["compared_note_beats"] < 4:
            return [], evidence
        left, right = self.phrase_range.start_beat - start, self.phrase_range.end_beat - start
        choices: list[tuple[int, float, Alternative]] = []
        for index, note in enumerate(notes):
            if not (left <= note.start_beat and note.end_beat <= right + 1e-6 and note.length_beats >= .75):
                continue
            # Keep chord-boundary notes, including suspensions and
            # anticipations. Allow small humanization around a chord attack.
            span = next(((lo, hi, symbol) for lo, hi, symbol in local
                         if lo - .035 <= note.start_beat < hi and note.end_beat <= hi + 1e-6), None)
            if span is None:
                continue
            lo, _hi, chord = span
            tones = set(chord_classes(chord, self.project["key"], self.project["scale"]))
            if note.pitch % 12 in tones or (self.role == "melody" and note.start_beat > lo + .12):
                continue
            earlier = next((n for n in reversed(notes[:index]) if n.start_beat < note.start_beat), None)
            later = next((n for n in notes[index + 1:] if n.start_beat > note.start_beat), None)
            neighbors = [n.pitch for n in (earlier, later) if n is not None]
            if self.role in {"bass", "melody"} and any(
                    a.end_beat > b.start_beat + .01 for a, b in pairwise(notes)):
                break
            if (earlier and later and earlier.end_beat >= note.start_beat - .15
                    and later.start_beat <= note.end_beat + .15
                    and 0 < abs(note.pitch - earlier.pitch) <= 2
                    and 0 < abs(later.pitch - note.pitch) <= 2):
                # Connected step motion can be a passing/neighbor tone even
                # when a slow tempo makes its duration substantial.
                continue
            for pitch in range(note.pitch - _MAX_DISPLACEMENT, note.pitch + _MAX_DISPLACEMENT + 1):
                if pitch not in pitches or pitch % 12 not in tones:
                    continue
                if any((pitch > adjacent) - (pitch < adjacent) != (note.pitch > adjacent) - (note.pitch < adjacent)
                       for adjacent in neighbors):
                    continue
                if any(other.pitch == pitch and other.start_beat < note.end_beat and note.start_beat < other.end_beat
                       for i, other in enumerate(notes) if i != index):
                    continue
                prior_motion = sum(abs(note.pitch - adjacent) for adjacent in neighbors)
                next_motion = sum(abs(pitch - adjacent) for adjacent in neighbors)
                if next_motion > prior_motion + 2:
                    continue
                revised = list(notes)
                revised[index] = note.model_copy(update={"pitch": pitch})
                after = assess_harmony(revised, local, self.project)["chord_tone_duration_ratio"]
                if after is not None and after > ratio:
                    choices.append((abs(pitch - note.pitch), next_motion, Alternative(
                        tuple(revised), "unmatched_chord_tone_duration_ratio", 1 - ratio, 1 - after, (index,))))
        ordered = sorted(choices, key=lambda item: (item[2].after, item[0], item[1], item[2].changed))
        return [choice for _, _, choice in ordered[:2]], evidence


def production_repairs(plan: dict[str, Any], arrangement: dict[str, Any], snapshot: dict[str, Any]) -> list[HarmonicRepair]:
    """Only consider clips with verified placement receipts from this build."""
    if not arrangement.get("complete") or not (revision := snapshot.get("state_digest")):
        return []
    project = plan["project"]
    sections = {section["name"]: section for section in plan.get("sections", [])}
    clips = {clip["clip_id"]: clip for clip in snapshot.get("clips", [])}
    requests = []
    for part in arrangement.get("parts", []):
        role = part["role"]
        section = sections.get(part["section"], {})
        harmony = section.get("harmony")
        if role not in _ROLES or not harmony:
            continue
        start, end = part["range_beats"]
        spans = tuple((start + lo, start + hi, chord) for lo, hi, chord in harmony_spans(harmony, end - start))
        if not spans or abs(spans[-1][1] - end) > 1e-6:
            continue
        for clip_id in part["clip_ids"]:
            clip = clips.get(clip_id, {})
            left, length = clip.get("start_beat"), clip.get("length_beats")
            if not isinstance(left, (int, float)) or not isinstance(length, (int, float)) or length <= 0:
                continue
            right = min(left + length, end)
            left = max(left, start)
            if right <= left:
                continue
            requests.append(HarmonicRepair(
                clip_id=clip_id, row_id=clip["row_id"], section=part["section"], role=role, revision=revision,
                project=project, spans=spans, phrase_range=BeatRange(start_beat=left, end_beat=right),
                protected_clip_ids=tuple(clip for clip in clips if clip != clip_id),
            ))
    order = {"bass": 0, "melody": 1, "chords": 2, "pad": 3}
    return sorted(requests, key=lambda request: (request.phrase_range.start_beat, order[request.role]))
