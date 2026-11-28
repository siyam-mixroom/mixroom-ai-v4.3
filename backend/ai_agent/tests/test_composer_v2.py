"""Deterministic acceptance cases for Composer V2 boundaries."""
from __future__ import annotations

import pytest

from ai_agent.composer.brief import build_brief
from ai_agent.composer.graph import realize_commands
from ai_agent.composer.models import MidiNote, contract_problems
from ai_agent.composer.source import IncompleteSource, source_notes
from ai_agent.composer.validate import insertion_commands
from fake_daw import FakeDaw
from fake_daw.catalog import EFFECTS, INSTRUMENTS


def world():
    daw = FakeDaw.demo_project()
    return daw.project.snapshot("essential", INSTRUMENTS, EFFECTS, 0), daw.manifest()


def notes(count):
    return [MidiNote(pitch=48, start_beat=i * .25, length_beats=.2, velocity=.73).model_dump() for i in range(count)]


@pytest.mark.parametrize("failure", ["truncated", "wrong_id", "wrong_count", "failed", "invalid_note"])
async def test_full_rewrite_requires_complete_source(failure):
    snapshot, manifest = world()
    clip = next(item for item in snapshot["clips"] if item["clip_id"] == "clip_bass_1")
    clip.pop("midi_notes", None)
    clip["note_count"] = 1

    async def reader(clip_id):
        if failure == "failed":
            raise OSError("lost source query")
        return {"clip_id": "other" if failure == "wrong_id" else clip_id,
                "truncated": failure == "truncated", "length_beats": clip["length_beats"],
                "notes": [] if failure == "wrong_count" else [[48, 0, 1, float("nan") if failure == "invalid_note" else .77]]}

    def unexpected_writer(*_args):
        pytest.fail("A failed source read must stop before generation")

    commands, error = await realize_commands(
        [{"name": "compose", "args": {"role": "bass", "clip_id": clip["clip_id"]}}],
        snapshot=snapshot, manifest=manifest, user_text="Rewrite the bass", digest=None, run_id="rewrite",
        writer=unexpected_writer, read_notes=reader,
    )
    assert not commands and error and error.startswith("incomplete_source:")


async def test_source_note_rows_keep_precise_time_and_velocity():
    async def reader(clip_id):
        return {"clip_id": clip_id, "length_beats": 4, "notes": [[61, .1259, .3333, .7062]]}

    result = await source_notes({"clip_id": "existing", "length_beats": 4, "note_count": 1}, reader)
    assert result == [MidiNote(pitch=61, start_beat=.1259, length_beats=.3333, velocity=.7062)]
    with pytest.raises(IncompleteSource):
        await source_notes({"clip_id": "missing", "length_beats": 4}, None)


def test_256_note_boundary_preserves_every_note_and_inserts_phrase_clips():
    snapshot, manifest = world()
    brief = build_brief({"role": "bass", "length_bars": 20, "destination": {"row_id": 1}, "start_beat": 3},
                        snapshot, manifest, user_text="Long bass part", digest=None, run_id="long")
    spec = {"instrument": {"instrument_id": "mixroom.sub_bass"}}
    assert len(insertion_commands(brief, spec, notes(256), manifest)) == 1
    expanded = insertion_commands(brief, spec, notes(257), manifest)
    assert [len(command["args"]["notes"]) for command in expanded] == [256, 1]
    restored = [{**note, "start_beat": note["start_beat"] + command["args"]["start_beat"] - 3}
                for command in expanded for note in command["args"]["notes"]]
    assert restored == notes(257)
    brief["target"]["destination"]["clip_id"] = "source"
    with pytest.raises(ValueError, match="full-clip replacement"):
        insertion_commands(brief, spec, notes(257), manifest)


def test_phrase_boundary_refuses_to_cut_a_held_note():
    snapshot, manifest = world()
    manifest["limits"]["max_notes_per_command"] = 2
    brief = build_brief({"role": "bass", "length_bars": 2}, snapshot, manifest, user_text="Bass", digest=None, run_id="held")
    held = [{**note, "length_beats": 2} for note in notes(3)]
    with pytest.raises(ValueError, match="preserves held notes"):
        insertion_commands(brief, {"instrument": {"instrument_id": "bass"}}, held, manifest)


def test_runtime_schema_distinguishes_unknown_key_and_rejects_nonfinite_values():
    snapshot, manifest = world()
    snapshot["project"]["key"] = None
    brief = build_brief({"role": "bass"}, snapshot, manifest, user_text="Bass", digest=None, run_id="key")
    assert brief["project"]["key"] == "C" and not brief["project"]["key_known"]
    assert not contract_problems("CompositionBrief", brief)
    brief["energy"] = float("nan")
    assert "nonfinite" in contract_problems("CompositionBrief", brief)[0]


async def test_shared_harmony_uses_clip_local_beats_and_observed_inversions():
    from ai_agent.composer.context import build_context

    snapshot, manifest = world()
    snapshot["clips"] = [{"clip_id": "existing-chords", "kind": "midi", "row_id": 1, "start_beat": 6,
                          "length_beats": 4, "note_count": 3,
                          "midi_notes": [[52, 0, 2, .7], [55, 0, 2, .7], [60, 0, 2, .7]]}]
    brief = build_brief({"role": "melody", "length_bars": 2, "start_beat": 4}, snapshot, manifest,
                        user_text="Accompany the chords", digest=None, run_id="observed")
    context = await build_context(brief, snapshot, None)
    assert context["harmony_source"] == "observed_triads"
    assert context["harmony_spans"] == [{"start_beat": 2, "end_beat": 4, "chord": "C/E"}]
    snapshot["clips"][0]["note_count"] += 1
    bounded = await build_context(brief, snapshot, None)
    assert bounded["coverage"] == "bounded" and not bounded["harmony_spans"]
