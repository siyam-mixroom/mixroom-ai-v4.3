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
    context = {key: args.pop(key) for key in ("kicks", "pitches") if key in args}
    context.setdefault("pitches", set(range(128)))
    request = RefinementRequest(clip_id="target", objective=objective, editable=editable, **args)
    return alternatives(request, source, clip_start=4, length=8, bar=4, **context)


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
