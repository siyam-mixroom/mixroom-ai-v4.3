"""The Soft Focus notes are reduced slices of the reproduced failure."""
from __future__ import annotations

import pytest

from ai_agent.composer.harmonic_repair import HarmonicRepair, production_repairs
from ai_agent.composer.models import MidiNote
from ai_agent.composer.refinement_operators import BeatRange


def _note(pitch: int, event: float, duration: float) -> MidiNote:
    return MidiNote(pitch=pitch, start_beat=event, length_beats=duration, velocity=.65)


@pytest.mark.parametrize("role, notes", [
    ("bass", [_note(pitch, beat, 3.8) for beat, pitch in zip(range(0, 16, 4), [43, 36, 45, 41], strict=True)]),
    ("melody", [_note(pitch, beat, .95) for beat, pitch in zip([0, 1, 4, 5, 8, 9, 12, 13],
                                                              [60, 64, 69, 60, 65, 69, 67, 62], strict=True)]),
])
def test_soft_focus_harmony_conflicts_have_local_pitch_only_repair(role, notes):
    chords = tuple((float(i * 4), float(i * 4 + 4), chord) for i, chord in enumerate(("D", "Bm", "G", "A")))
    repair = HarmonicRepair("generated", 2, "Main Theme", role, "revision", BeatRange(start_beat=0., end_beat=16.),
                            {"key": "D", "scale": "major"}, chords, ("user_melody",))
    options, finding = repair.diagnose(notes, set(range(32, 81)), 0.)
    assert options and finding["measurements"]["chord_tone_duration_ratio"] == 0.
    assert finding["protected_clip_ids"] == ("user_melody",)
    for option in options:
        index, = option.changed
        assert option.after < option.before
        assert option.notes[index].model_copy(update={"pitch": notes[index].pitch}) == notes[index]
        assert all(old == new for i, (old, new) in enumerate(zip(notes, option.notes, strict=True)) if i != index)


def test_diagnosis_needs_complete_arrangement_and_approved_chords():
    snapshot = {"state_digest": "revision", "clips": [
        {"clip_id": "generated", "row_id": 2, "start_beat": 60., "length_beats": 8.},
        {"clip_id": "user_melody", "row_id": 1, "start_beat": 60., "length_beats": 8.},
    ]}
    section = {"name": "Main"}
    plan = {"project": {"key": "C", "scale": "major"}, "sections": [section]}
    arrangement = {"complete": True, "parts": [
        {"section": "Main", "role": "melody", "clip_ids": ["generated"], "range_beats": [60., 68.]},
    ]}
    assert not production_repairs(plan, arrangement, snapshot)
    section["harmony"] = {"harmonic_rhythm_beats": 4., "progression": [{"chord": "C"}]}
    bound, = production_repairs(plan, arrangement, snapshot)
    assert bound.clip_id == "generated" and bound.protected_clip_ids == ("user_melody",)
    assert bound.revision == "revision" and bound.spans == ((60., 64., "C"), (64., 68., "C"))
    assert not production_repairs(plan, {**arrangement, "complete": False}, snapshot)


def test_ornaments_and_resolved_suspensions_are_retained():
    repair = HarmonicRepair("melody", 2, "Main", "melody", "revision", BeatRange(start_beat=0., end_beat=8.),
                            {"key": "C", "scale": "major"}, ((0., 4., "C"), (4., 8., "G")), ())
    notes = [_note(64, 0, 1), _note(66, 1, 1), _note(67, 2, 1), _note(60, 3, 1.5), _note(59, 4.5, 2)]
    candidates, finding = repair.diagnose(notes, set(range(55, 71)), 0.)
    assert not candidates
    assert any(event["kind"] == "resolved_suspension" for event in finding["measurements"]["tensions"])
