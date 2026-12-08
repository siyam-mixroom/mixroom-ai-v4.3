"""Direct Compose preserves exact note events and existing edit boundaries."""
from __future__ import annotations

from unittest.mock import AsyncMock

import pytest

from ai_agent.composer import direct_midi, graph
from ai_agent.composer.direct_midi import DirectMidiDraft
from ai_agent.composer.models import MidiNote
from ai_agent.config import get_settings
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


async def _compose(*, args=None, clips=None, repairs=False, extra=None, limits=None, allow_direct_midi=True, evidence=None):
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
        repair_with_rules=repairs, allow_direct_midi=allow_direct_midi, evidence=evidence,
    )


@pytest.fixture(autouse=True)
def direct_local(monkeypatch):
    monkeypatch.setattr(get_settings(), "env", "local")
    monkeypatch.setattr(get_settings(), "composer_provider", "direct_midi")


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


async def test_produce_uses_existing_notation_provider_with_direct_midi_enabled(monkeypatch):
    writer = AsyncMock(return_value=graph.SpecDraft(instrument_id=_PIANO, reason="musical part", summary="Piano",
                       notation_json='{"kind":"line","line":{"tokens":"C4/4 D4/4 E4/4 C4/4","octave_center":4}}'))
    monkeypatch.setattr(graph, "_model_writer", writer)
    commands, error = await _compose(allow_direct_midi=False)
    assert error is None and commands[0]["name"] == "midi.create_clip"
    writer.assert_awaited_once()


async def test_direct_midi_is_unavailable_outside_local_compose(monkeypatch):
    assert "direct_midi" in _compose_schema({})["properties"]["provider"]["enum"]
    monkeypatch.setattr(get_settings(), "env", "staging")
    assert "direct_midi" not in _compose_schema({})["properties"]["provider"]["enum"]
    commands, error = await _compose()
    assert commands == []
    assert error == "Direct MIDI is available only for Compose in local development."
