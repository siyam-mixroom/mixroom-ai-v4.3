"""Direct Compose preserves exact note events and existing edit boundaries."""
from __future__ import annotations

from unittest.mock import AsyncMock

import pytest

from ai_agent.composer import direct_midi, graph
from ai_agent.composer.direct_midi import DirectMidiDraft
from ai_agent.composer.models import MidiNote
from ai_agent.config import Settings, get_settings
from ai_agent.graphs.agent.tools import _compose_schema

_PIANO = "piano"
_INSTRUMENTS = [{"instrument_id": _PIANO, "name": "Piano", "playable_pitch_ranges": [[21, 108]]}]


def _draft(*notes: MidiNote, length: float = 4, instrument: str = _PIANO):
    return DirectMidiDraft(instrument_id=instrument, length_beats=length, musical_plan="A syncopated pickup.",
                           notes=list(notes)), "test:composer", {"output_tokens": 123}


def _note(pitch: int = 60, at: float = .113, length: float = .32, velocity: float = .613) -> MidiNote:
    return MidiNote(pitch=pitch, start_beat=at, length_beats=length, velocity=velocity)


def _clip(note: MidiNote, length: float = 4.) -> dict:
    return {"clip_id": "original", "row_id": 1, "kind": "midi", "length_beats": length, "start_beat": 1.,
            "midi_notes": [note.model_dump()], "note_count": 1}


async def _compose(*, args=None, clips=None, repairs=False, extra=None, limits=None, creative_provider=None, evidence=None):
    snapshot = {
        "project": {"tempo_bpm": 100, "key": "C major", "key_source": "project",
                    "meter": {"numerator": 4, "denominator": 4}},
        "rows": [{"row_id": 1, "kind": "midi", "instrument_id": _PIANO, "musical_role": "melody"}],
        "clips": clips or [],
    }
    return await graph.realize_commands(
        [*(extra or []), {"name": "compose", "args": {"role": "melody", "length_bars": 1, "start_beat": 0,
                                                     "instrument_id": _PIANO, "brief": "A pickup phrase", **(args or {})}}],
        snapshot=snapshot, manifest={"instruments": _INSTRUMENTS, "limits": limits or {}},
        user_text="Make it a little loose and jazzy.", digest="original-digest", run_id="direct",
        repair_with_rules=repairs, creative_provider=creative_provider, evidence=evidence,
    )


@pytest.fixture(autouse=True)
def direct_local(monkeypatch):
    monkeypatch.setattr(get_settings(), "env", "local")
    monkeypatch.setattr(get_settings(), "composer_provider", "direct_midi")


def test_local_defaults_and_explicit_baseline(monkeypatch):
    monkeypatch.delenv("COMPOSER_PROVIDER", raising=False)
    assert Settings(_env_file=None, env="local").composer_provider == "direct_midi"
    assert Settings(_env_file=None, env="local", composer_provider="llm").composer_provider == "llm"
    assert Settings(_env_file=None, env="staging").composer_provider == "llm"
    assert Settings(_env_file=None, env="prod").composer_provider == "llm"


async def test_keeps_exact_off_grid_notes_and_treats_density_as_guidance(monkeypatch):
    original = [_note(61 + index, index * .26 + .013, .19, .40 + index * .05) for index in range(10)]
    writer = AsyncMock(return_value=_draft(*original))
    monkeypatch.setattr(direct_midi, "_write", writer)
    evidence: list[dict] = []
    commands, error = await _compose(args={"density": "low", "performance": {"humanize": .1}}, evidence=evidence)
    assert error is None
    [command] = commands
    assert command["name"] == "midi.create_clip"
    assert command["args"]["notes"] == [note.model_dump() for note in original]
    assert evidence[0]["provider"] == "direct_midi"
    assert evidence[0]["provider_revision"] == "test:composer"
    assert evidence[0]["model_usage"] == {"output_tokens": 123}
    request = writer.await_args.args[0]
    assert request["user_request"] == "Make it a little loose and jazzy."
    assert request["part_brief"] == "A pickup phrase"
    assert request["duration_seconds"] == 2.4
    assert request["project"]["tempo_bpm"] == 100
    assert request["instruments"][0]["playable_pitch_ranges"] == [[21, 108]]


@pytest.mark.parametrize(("draft", "message"), [
    (_draft(_note(19)), "instrument range"),
    (_draft(_note(at=3.9)), "extends beyond the clip"),
    (_draft(_note(), length=8), "length of 4 beats"),
    (_draft(_note(), instrument="unavailable"), "available instrument"),
    (_draft(_note(velocity=0)), "sounding note"),
])
async def test_rejects_invalid_drafts_without_falling_back_or_returning_other_edits(monkeypatch, draft, message):
    writer = AsyncMock(return_value=draft)
    monkeypatch.setattr(direct_midi, "_write", writer)
    commands, error = await _compose(repairs=True, extra=[{"name": "project.set_tempo", "args": {"bpm": 95}}])
    assert commands == []
    assert error is not None and "Direct MIDI" in error and message in error
    assert writer.await_count == 2
    assert message in writer.await_args.args[1]


async def test_retry_keeps_valid_notes_and_negotiated_segmentation(monkeypatch):
    notes = [_note(at=.137), _note(at=1.137), _note(at=2.137), _note(at=3.137)]
    writer = AsyncMock(side_effect=[_draft(_note(at=3.9)), _draft(*notes)])
    monkeypatch.setattr(direct_midi, "_write", writer)
    commands, error = await _compose(args={"start_beat": 8}, limits={"max_notes_per_command": 2})
    assert error is None
    assert len(commands) == 2
    assert all(command["name"] == "midi.create_clip" for command in commands)
    restored = [note["start_beat"] + command["args"]["start_beat"] - 8
                for command in commands for note in command["args"]["notes"]]
    assert restored == pytest.approx([note.start_beat for note in notes])
    assert [note["velocity"] for command in commands for note in command["args"]["notes"]] == [.613] * 4


async def test_uses_complete_rewrite_or_extension_notes(monkeypatch):
    note = _note(65)
    writer = AsyncMock(return_value=_draft(note))
    monkeypatch.setattr(direct_midi, "_write", writer)

    commands, error = await _compose(args={"clip_id": "original"}, clips=[_clip(note)])
    assert error is None
    assert commands == [{"name": "midi.replace_notes", "args": {"clip_id": "original", "notes": [note.model_dump()]}}]
    assert writer.await_args.args[0]["source"]["notes"] == [[65, .113, .32, .613]]

    commands, error = await _compose(args={"start_beat": 5., "destination": {"row_id": 1}}, clips=[_clip(note)])
    assert error is None and commands[0]["args"]["destination"] == {"row_id": 1}
    [reference] = writer.await_args.args[0]["musical_context"]["parts"]
    assert reference["reference_only"] and reference["start_beat"] == 1.
    assert reference["note_events"] == [note.model_dump()]
    assert not reference["note_events_truncated"]


async def test_diatonic_only_is_enforced_through_the_direct_write(monkeypatch):
    writer = AsyncMock(return_value=_draft(_note(61)))
    monkeypatch.setattr(direct_midi, "_write", writer)
    commands, error = await _compose(args={"constraints": {"diatonic_only": True}})
    assert commands == []
    assert error is not None and "explicitly requested C major" in error


async def test_exact_pitch_sequence_rejects_added_notes_and_keeps_requested_expression(monkeypatch):
    notes = [_note(65), _note(67, at=1.), _note(65, at=2.)]
    clip = {**_clip(notes[0]), "midi_notes": [note.model_dump() for note in notes], "note_count": len(notes)}
    extra_note = _note(66, at=.75)
    expression = [_note(65, at=.13, velocity=.4), _note(67, at=1.2, length=.5), _note(65, at=2.3)]
    writer = AsyncMock(side_effect=[_draft(*notes, extra_note), _draft(*expression)])
    monkeypatch.setattr(direct_midi, "_write", writer)
    args = {"clip_id": "original", "constraints": {"preserve_pitch_sequence": True}}
    commands, error = await _compose(args=args, clips=[clip])
    assert error is None
    assert "note count" in writer.await_args.args[1]
    assert commands == [{"name": "midi.replace_notes", "args": {"clip_id": "original",
                         "notes": [note.model_dump() for note in expression]}}]

    writer.side_effect = None
    writer.return_value = _draft(_note(67), _note(65, at=1.), _note(65, at=2.))
    commands, error = await _compose(args=args, clips=[clip])
    assert commands == []
    assert error and "chronological order" in error


async def test_exact_harmony_checks_held_tones_and_complete_chord_spans(monkeypatch):
    harmony = {"harmonic_rhythm_beats": 2, "progression": [{"chord": "C"}, {"chord": "F"}]}
    args = {"role": "chords", "harmony": harmony, "constraints": {"exact_harmony": True}}
    c_major = [_note(pitch, at=0., length=2.) for pitch in (60, 64, 67)]
    f_major = [_note(pitch, at=2., length=2.) for pitch in (60, 65, 69)]
    across_change = _note(64, at=1.9, length=.2)
    writer = AsyncMock(side_effect=[_draft(*c_major, across_change, *f_major), _draft(*c_major, *f_major)])
    monkeypatch.setattr(direct_midi, "_write", writer)
    commands, error = await _compose(args=args)
    assert error is None
    assert "Use only F chord tones from beat 2 to 4" in writer.await_args.args[1]
    assert commands[0]["args"]["notes"] == [note.model_dump() for note in [*c_major, *f_major]]

    writer.side_effect = None
    writer.return_value = _draft(*c_major, *f_major[:-1])
    commands, error = await _compose(args=args)
    assert commands == []
    assert error and "Voice all tones of F from beat 2 to 4" in error


@pytest.mark.parametrize(("constraints", "message"), [
    ({"preserve_pitch_sequence": True}, "existing MIDI clip"),
    ({"exact_harmony": True}, "explicit chord progression"),
])
async def test_exact_constraints_require_supported_input(monkeypatch, constraints, message):
    writer = AsyncMock()
    monkeypatch.setattr(direct_midi, "_write", writer)
    commands, error = await _compose(args={"constraints": constraints})
    assert commands == []
    assert error and message in error
    writer.assert_not_awaited()


@pytest.mark.parametrize("explicit", [False, True])
async def test_notation_remains_selectable_with_direct_midi_enabled(monkeypatch, explicit):
    writer = AsyncMock(return_value=graph.SpecDraft(instrument_id=_PIANO, reason="musical part", summary="Piano",
                       notation_json='{"kind":"line","line":{"tokens":"C4/4 D4/4 E4/4 C4/4","octave_center":4}}'))
    monkeypatch.setattr(graph, "_model_writer", writer)
    commands, error = await _compose(args={"provider": "llm"} if explicit else None, creative_provider=None if explicit else "llm")
    assert error is None and commands[0]["name"] == "midi.create_clip"
    writer.assert_awaited_once()


async def test_direct_midi_is_unavailable_outside_local_compose(monkeypatch):
    assert "direct_midi" in _compose_schema({})["properties"]["provider"]["enum"]
    assert "exact_harmony" in _compose_schema({})["properties"]["constraints"]["properties"]
    monkeypatch.setattr(get_settings(), "env", "staging")
    assert "direct_midi" not in _compose_schema({})["properties"]["provider"]["enum"]
    assert "exact_harmony" not in _compose_schema({})["properties"]["constraints"]["properties"]
    commands, error = await _compose()
    assert commands == []
    assert error == "Direct MIDI is available only in local development."


@pytest.mark.parametrize("count", [905, 2048])
async def test_dense_clip_rewrite_retains_entire_performance(monkeypatch, count):
    hits = [_note(36 if i % 2 else 42, i * .125 + .0013, .0245, .43 + (i % 5) / 10) for i in range(count)]
    clip = {**_clip(hits[0], length=256.), "midi_notes": [n.model_dump() for n in hits], "note_count": count}
    updated = hits[-1].model_copy(update={"velocity": .55})
    edits = direct_midi.DenseMidiEdits(musical_plan="Soften the last hit", remove_indices=[count - 1], add_notes=[updated])
    model = AsyncMock(return_value=(edits, "fixture", {}))
    monkeypatch.setattr(direct_midi, "_structured", model)
    commands, error = await _compose(args={"clip_id": "original", "role": "drums"}, clips=[clip],
                                     limits={"max_notes_per_replacement": 2048})
    assert error is None
    assert model.await_args.args[3] is direct_midi.DenseMidiEdits
    assert len(model.await_args.args[0]["source"]["notes"]) == count
    assert commands == [{"name": "midi.replace_notes", "args": {
        "clip_id": "original", "notes": [n.model_dump() for n in [*hits[:-1], updated]]}}]


@pytest.mark.parametrize(("count", "limits"), [(905, {}), (905, {"max_notes_per_replacement": 900}),
                                                (2049, {"max_notes_per_replacement": 9999})])
async def test_replacement_bounds_are_negotiated_before_writing(monkeypatch, count, limits):
    note = _note()
    clip = {**_clip(note), "midi_notes": [note.model_dump()] * count, "note_count": count}
    model = AsyncMock()
    monkeypatch.setattr(direct_midi, "_structured", model)
    commands, error = await _compose(args={"clip_id": "original"}, clips=[clip], limits=limits)
    assert not commands and error and error.startswith("unsupported_replacement:")
    model.assert_not_called()


@pytest.mark.parametrize("indices", [[], [-1], [905], [0, 0]])
async def test_invalid_dense_edits_never_replace_source(monkeypatch, indices):
    note = _note()
    clip = {**_clip(note), "midi_notes": [note.model_dump()] * 905, "note_count": 905}
    edits = direct_midi.DenseMidiEdits(musical_plan="Invalid edit", remove_indices=indices, add_notes=[])
    monkeypatch.setattr(direct_midi, "_structured", AsyncMock(return_value=(edits, "fixture", {})))
    commands, error = await _compose(args={"clip_id": "original"}, clips=[clip], limits={"max_notes_per_replacement": 2048})
    assert not commands and error
    assert ("no change" if not indices else "source note indices") in error
