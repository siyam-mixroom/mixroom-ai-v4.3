from collections import Counter

import pytest
from pydantic import ValidationError

from ai_agent.composer.models import MidiNote
from ai_agent.composer.refinement_operators import RefinementRequest, alternatives, canonical_notes


def event(pitch, start, length=.5, velocity=.55):
    return MidiNote(pitch=pitch, start_beat=start, length_beats=length, velocity=velocity)


def melody():
    return [event((60, 64, 67, 64)[i % 4], i) for i in range(8)]


def apply(source, objective, editable, **args):
    context = {"clip_start": 4, "length": 8, "bar": 4, "pitches": set(range(128))}
    context.update({key: args.pop(key) for key in (*context, "kicks", "references") if key in args})
    request = RefinementRequest(clip_id="target", objective=objective, editable=editable, **args)
    return alternatives(request, source, **context)


def test_phrase_has_bounded_distinct_candidates_and_preserves_outside_scope_and_anchors():
    source = melody()
    choices, _ = apply(source, "phrase_development", ["onset"], phrase_range={"start_beat": 8, "end_beat": 12},
                       preservation={"anchor_attacks": [10], "locked_notes": [7]})
    assert len(choices) == 2
    assert len({tuple(n.start_beat for n in item.notes) for item in choices}) == len(choices)
    for item in choices:
        assert item.changed == (5,)
        assert list(item.notes[:5]) == source[:5] and list(item.notes[6:]) == source[6:]
        assert [note.pitch for note in item.notes] == [note.pitch for note in source]
        assert item.evidence()["improvement"] > 0


def test_phrase_contrasts_interior_accents_instead_of_gaming_repeat_count():
    source = melody()
    choices, _ = apply(source, "phrase_development", ["velocity"])
    winner = choices[0]
    assert len(winner.changed) == 2
    assert winner.notes[5].velocity < source[5].velocity < winner.notes[6].velocity
    assert all((a.start_beat, a.length_beats, a.pitch) == (b.start_beat, b.length_beats, b.pitch)
               for a, b in zip(source, winner.notes, strict=True))


def test_phrase_combined_request_keeps_accents_when_timing_would_overlap():
    source = [note.model_copy(update={"length_beats": 1.}) for note in melody()]
    context = {"clip_start": 0, "preservation": {"anchor_attacks": [6], "locked_notes": [7]}}
    velocity, _ = apply(source, "phrase_development", ["velocity"], **context)
    both, _ = apply(source, "phrase_development", ["onset", "velocity"], **context)
    assert len(velocity) == 2 and both == velocity
    assert all(item.changed == (5, 6) and item.notes[7] == source[7] for item in both)
    assert all(item.notes[6].start_beat == source[6].start_beat for item in both)
    assert not apply(source, "phrase_development", ["onset", "velocity"],
                     preservation={"intentional_repetition": True})[0]
    assert apply(source, "phrase_development", ["velocity"], clip_start=.1)[1] == "unsupported_phrase_meter_phase"


def test_bass_combined_request_keeps_accents_after_overlapping_timing_is_rejected():
    source = [event(43, *data) for data in [(0,.4,.55), (.9,.9,.55), (1.8,.4,.55), (2.8,.4,.55), (4,.4,.55), (4.5,.4,.52)]]
    context = {"clip_start": 0, "length": 10, "kicks": (0., 1., 4.), "reference_clip_ids": ["kick"]}
    velocity, _ = apply(source, "bass_kick", ["velocity"], **context)
    both, _ = apply(source, "bass_kick", ["onset", "velocity"], **context)
    assert len(velocity) == 2 and both == velocity
    assert all(choice.notes[1] == source[1] for choice in both)


@pytest.mark.parametrize("project_offset", [.1, 0])
def test_bass_metrical_grid_is_invariant_under_fractional_clip_origin(project_offset):
    results = []
    for origin in (0., .1):
        notes = [event(43, round(beat + project_offset - origin, 5)) for beat in range(1, 9)]
        candidates, _ = apply(notes, "bass_kick", ["onset"], clip_start=origin, length=10,
                              kicks=tuple(beat - origin for beat in range(1, 9)), reference_clip_ids=["kick"],
                              preservation={"anchor_attacks": [8 + project_offset]})
        results.append([(c.changed, [round(n.start_beat + origin, 5) for n in c.notes]) for c in candidates])
    assert results[0] == results[1]
    assert bool(results[0]) is bool(project_offset)
    assert all(7 not in indices for indices, _ in results[0])


@pytest.mark.parametrize(("transform", "options"), [
    (lambda source: source, {"preservation": {"intentional_repetition": True}}),
    (lambda source: source, {"preservation": {"preserve_groove": True}}),
    (lambda source: source, {"phrase_range": {"start_beat": 4.2, "end_beat": 12}}),
    (lambda source: source[:-1], {}),
])
def test_phrase_keeps_original_when_intent_or_boundaries_refuse(transform, options):
    assert not apply(transform(melody()), "phrase_development", ["onset"], **options)[0]


def test_bass_aligns_nearby_attacks_without_changing_pitches_or_locked_attacks():
    bass = [event(43, beat + .1) for beat in range(8)]
    kicks = tuple(float(beat) for beat in range(8))
    choices, _ = apply(bass, "bass_kick", ["onset"], reference_clip_ids=["kick"], kicks=kicks,
                       preservation={"anchor_attacks": [4.1], "locked_notes": [7]})
    assert choices
    winner = choices[0]
    assert winner.notes[0] == bass[0] and winner.notes[-1] == bass[-1]
    assert all(winner.notes[i].start_beat in kicks for i in winner.changed)
    assert len(winner.changed) <= 2
    assert [n.pitch for n in winner.notes] == [n.pitch for n in bass]
    assert not apply(bass, "bass_kick", ["onset"], reference_clip_ids=["kick"], kicks=())[0]
    assert not apply(bass, "bass_kick", ["onset"], reference_clip_ids=["kick"], kicks=kicks,
                     preservation={"preserve_groove": True})[0]
    assert not apply([event(43, beat) for beat in kicks], "bass_kick", ["onset"], reference_clip_ids=["kick"], kicks=kicks)[0]


def chord_data():
    return [event(pitch, start, 2.) for start, pitches in ((0., (40, 43, 47)), (4., (45, 49, 52)))
            for pitch in pitches]


def test_voicing_handles_polyphony_and_keeps_chord_identity_and_locked_bass():
    notes = chord_data()
    choices, _ = apply(notes, "chord_voicing", ["octave"], preservation={"lock_bass_voice": True})
    assert choices
    winner = choices[0]
    assert winner.notes[0] == notes[0]
    def identity(items):
        return Counter((n.pitch % 12, n.start_beat, n.length_beats, n.velocity) for n in items)
    assert identity(winner.notes) == identity(notes)
    assert all(abs(notes[i].pitch - winner.notes[i].pitch) == 12 for i in winner.changed)
    assert not apply(notes, "chord_voicing", ["octave"], pitches={n.pitch for n in notes}, preservation={"lock_bass_voice": True})[0]
    assert not apply(notes[:-1], "chord_voicing", ["octave"])[0]
    assert not apply([event(p, b, 2) for b in (0, 4) for p in (55, 60, 64)], "chord_voicing", ["octave"])[0]
    assert canonical_notes(list(winner.notes))[0].pitch == 40


def test_contract_rejects_malformed_range_dimensions_and_references():
    with pytest.raises(ValidationError, match="phrase range"):
        apply(melody(), "phrase_development", ["onset"], phrase_range={"start_beat": 9, "end_beat": 8})
    with pytest.raises(ValidationError, match="editable dimensions"):
        apply(chord_data(), "chord_voicing", ["onset"])
    with pytest.raises(ValidationError, match="read-only kick"):
        apply(melody(), "bass_kick", ["onset"])
    with pytest.raises(ValidationError, match="distinct read-only"):
        apply(melody(), "phrase_development", ["onset"], reference_clip_ids=["target"])


def test_register_separation_requires_simultaneous_pitch_conflicts_and_keeps_chord_content():
    notes = chord_data()
    request = {"voicing_goal": "reference_register", "reference_clip_ids": ["pad"],
               "preservation": {"lock_bass_voice": True}}
    choices, _ = apply(notes, "chord_voicing", ["octave"], references=((47, 0., 2.),), **request)
    chosen, = choices
    assert chosen.changed == (2,)
    assert chosen.measurement == "simultaneous_register_overlap_semitone_beats"
    assert (chosen.before, chosen.after) == (6., 0.)
    assert chosen.notes[2] == notes[2].model_copy(update={"pitch": 59})
    assert all(edited == original for i, (edited, original) in enumerate(zip(chosen.notes, notes, strict=True)) if i != 2)
    assert not apply(notes, "chord_voicing", ["octave"], references=((47, 2., 4.),), **request)[0]
    assert not apply(notes, "chord_voicing", ["octave"], references=((47, 0., 2.), (59, 0., 2.)), **request)[0]
    with pytest.raises(ValidationError, match="pitched reference"):
        apply(notes, "chord_voicing", ["octave"], voicing_goal="reference_register")


def test_register_separation_uses_relative_fader_gain_with_seventh_chords():
    notes = canonical_notes([
        *chord_data(), event(62, 0., 2.), event(56, 4., 2.),
    ])
    choices, _ = apply(notes, "chord_voicing", ["octave"], voicing_goal="reference_register",
                       reference_clip_ids=["pad"], references=((47, 0., 2., .5),),
                       preservation={"lock_bass_voice": True, "lock_top_voice": True})
    chosen, = choices
    assert (chosen.before, chosen.after) == (3., 0.)
    changed, = chosen.changed
    assert notes[changed].pitch == 47 and chosen.notes[changed].pitch == 59
    assert sorted(note.pitch % 12 for note in chosen.notes) == sorted(note.pitch % 12 for note in notes)
