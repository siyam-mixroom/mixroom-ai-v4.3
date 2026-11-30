"""Reduce demonstrable repetition in new model output under a fixed loss budget."""
from __future__ import annotations

from collections import defaultdict
from itertools import pairwise
from typing import Any

from .models import MidiTrack
from .theory import beats_per_bar, meter_pulses
from .validate import density_note_limit


def adapt_density(track: MidiTrack, brief: dict[str, Any], instrument: dict[str, Any]) -> tuple[MidiTrack, dict[str, Any]]:
    notes = track.notes
    limit = density_note_limit(brief)
    loss: dict[str, Any] = {"before": len(notes), "after": len(notes), "note_limit": limit, "removed_note_beats": 0.}
    excess = len(notes) - limit
    if excess <= 0 or brief.get("source"):
        return track, loss
    if excess > len(notes) * .42:
        return track, {**loss, "reason": "would_exceed_removal_budget"}
    meter = brief["project"]["meter"]
    bar, pulses = beats_per_bar(meter), meter_pulses(meter)
    onsets: dict[int, dict[float, list[int]]] = defaultdict(lambda: defaultdict(list))
    for index, note in enumerate(notes):
        onsets[int(note.start_beat / bar)][round(note.start_beat, 5)].append(index)
    removable: list[tuple[float, float, tuple[int, ...]]] = []
    names = instrument.get("note_names") or {}
    secondary = {int(pitch) for pitch, lane in names.items() if str(pitch).isdigit()
                 and (str(lane).lower().startswith(("hat", "ride", "perc")) or str(lane).lower() in {"shaker", "tambourine", "cowbell"})}
    for measure, pitched_events in onsets.items():
        events = sorted(pitched_events.items())
        # Protect each bar's first/last attack and all metrical pulses.
        protected = {events[0][0], events[-1][0]}
        for beat, _indices in events[1:-1]:
            if any(abs((beat - measure * bar) - pulse) <= .045 for pulse in pulses):
                protected.add(beat)
        if track.percussion:
            lanes: dict[int, list[int]] = defaultdict(list)
            for _, indices in events:
                for idx in indices:
                    if notes[idx].pitch in secondary:
                        lanes[notes[idx].pitch].append(idx)
            for hits in lanes.values():
                for left, right in pairwise(hits):
                    note = notes[right]
                    if right == hits[-1] or round(note.start_beat, 5) in protected:
                        continue
                    if note.start_beat - notes[left].start_beat <= .5:
                        removable.append((note.velocity, note.length_beats, (right,)))
            continue
        for (left_beat, left), (beat, indices) in pairwise(events):
            if beat in protected or beat - left_beat > .5:
                continue
            pitches = sorted(notes[idx].pitch for idx in indices)
            prior = sorted(notes[idx].pitch for idx in left)
            if pitches != prior or (len(pitches) > 1 and track.role not in {"chords", "pad"}):
                continue
            velocity = max(notes[idx].velocity for idx in indices)
            duration = sum(notes[idx].length_beats for idx in indices)
            if velocity <= max(notes[idx].velocity for idx in left) + .001 and duration <= sum(notes[idx].length_beats for idx in left) + .001:
                removable.append((velocity, duration, tuple(indices)))
    chosen: set[int] = set()
    total_time = sum(note.length_beats for note in notes)
    removed_time = 0.
    for _, _, group in sorted(removable):
        removed = sum(notes[index].length_beats for index in group)
        if len(chosen) + len(group) > len(notes) * .42 or removed_time + removed > total_time * .30:
            continue
        chosen.update(group)
        removed_time += removed
        if len(chosen) >= excess:
            kept = [note for index, note in enumerate(notes) if index not in chosen]
            strategy = "secondary_percussion" if track.percussion else "repeated_voicing" if track.role in {"chords", "pad"} else "repeated_pitch"
            return track.model_copy(update={"notes": kept}), {**loss, "after": len(kept), "strategy": strategy,
                                                               "removed_note_beats": round(removed_time, 4),
                                                               "removed_duration_fraction": round(removed_time / total_time, 4)}
    return track, {**loss, "reason": "insufficient_redundant_attacks"}
