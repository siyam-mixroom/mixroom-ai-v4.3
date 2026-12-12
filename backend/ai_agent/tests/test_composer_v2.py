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
    assert len(insertion_commands(brief, spec, notes(257), manifest)[0]["args"]["notes"]) == 257
    del manifest["limits"]["max_notes_per_replacement"]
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


async def test_context_finds_a_sustained_inverted_seventh_in_an_explicit_reference():
    from ai_agent.composer.context import build_context

    snapshot, manifest = world()
    snapshot["clips"] = [
        {"clip_id": f"unrelated-{i}", "kind": "midi", "row_id": 2, "start_beat": 0, "length_beats": 4,
         "note_count": 1, "midi_notes": [[72, 0, 1, .7]]} for i in range(5)
    ]
    snapshot["clips"].append({"clip_id": "reference", "kind": "midi", "row_id": 3, "start_beat": 0, "length_beats": 4,
                              "note_count": 4, "midi_notes": [[52, 0, 4, .7], [55, .02, 3.98, .7],
                                                             [60, .04, 3.96, .7], [71, .06, 3.94, .7]]})
    args = {"role": "bass", "length_bars": 1, "relationships": [
        {"target": {"clip_id": "reference"}, "relation": "follow_harmony"}]}
    brief = build_brief(args, snapshot, manifest, user_text="Follow the keys", digest=None, run_id="sustained")
    context = await build_context(brief, snapshot, None)
    assert context["parts"][0]["clip_id"] == "reference"
    assert context["harmony_source"] == "observed_voicings"
    assert context["harmony_spans"] == [{"start_beat": .06, "end_beat": 4., "chord": "Cmaj7/E"}]
    assert context["coverage"] == "bounded" and context["harmony_coverage"] == .985


@pytest.mark.parametrize("origin", [0., 8.])
async def test_direct_context_reads_the_attached_span_outside_the_generation_window(origin):
    from unittest.mock import AsyncMock

    from ai_agent.composer.context import build_context

    snapshot, manifest = world()
    snapshot["clips"] = [{"clip_id": "reference", "kind": "midi", "row_id": 3,
                          "start_beat": origin, "length_beats": 16., "note_count": 200}]
    snapshot["selection"] = {"clip_ids": ["reference"], "references": [
        {"clip_id": "reference", "role": "melody", "range": {"start_beat": origin + 8., "end_beat": origin + 12.}}]}
    brief = build_brief({"role": "melody", "start_beat": 0., "length_bars": 1,
                         "relationships": [{"target": {"clip_id": "reference"}, "relation": "complement"}]},
                        snapshot, manifest, user_text="Answer the attached phrase", digest=None, run_id="attached-span")
    reader = AsyncMock(return_value={"clip_id": "reference", "length_beats": 16.,
                                    "revision": snapshot["state_digest"], "window": [8., 12.],
                                    "truncated": False, "note_count": 1, "notes": [[64, 7., 3., .7]]})
    context = await build_context(brief, snapshot, None, include_note_events=True, read_window=reader)
    reader.assert_awaited_once_with({"clip_id": "reference", "start_beat": 8., "end_beat": 12.,
                                     "revision": snapshot["state_digest"]})
    assert not context["missing_references"] and context["unavailable_clips"] == 0
    assert context["parts"][0]["note_events"] == [
        {"pitch": 64, "start_beat": 8., "length_beats": 2., "velocity": .7}]


async def test_curated_drum_genres_have_distinct_accents_and_repeatable_seeded_fills():
    from ai_agent.evals.composer.benchmarks import GENRES, _fixture, corpus

    patterns = {}

    async def generate(case, seed):
        snapshot, manifest, args = _fixture(case)
        commands, error = await realize_commands(
            [{"name": "compose", "args": {**args, "seed": seed, "provider": "rules"}}], snapshot=snapshot,
            manifest=manifest, user_text=case["prompt"], digest=None, run_id=case["case"])
        assert commands and not error
        return [(note["pitch"], note["start_beat"]) for note in commands[0]["args"]["notes"]]

    for genre in GENRES:
        case = next(case for case in corpus() if case["genre"] == genre and case["task"] == "drums")
        one = await generate(case, 45)
        assert one == await generate(case, 45)
        if genre != "house":
            assert one != await generate(case, 46)
        patterns[genre] = tuple(note for note in one if note[1] < 4)
    assert len(set(patterns.values())) == len(GENRES)


def midi_bytes(*, orphan=False):
    import io

    import mido

    score = mido.MidiFile(ticks_per_beat=480)
    first = score.add_track("melody")
    first.extend([
        mido.MetaMessage("set_tempo", tempo=600_000), mido.MetaMessage("time_signature", numerator=6, denominator=8),
        mido.Message("program_change", program=0, channel=2),
        mido.Message("note_on", note=60, channel=2, velocity=61),
        mido.Message("note_on", note=64, channel=2, velocity=98, time=120),
        mido.Message("note_off", note=60 if not orphan else 50, channel=2, time=120),
        mido.Message("note_on", note=64, channel=2, velocity=0, time=240),
    ])
    drums = score.add_track("percussion")
    drums.extend([mido.Message("note_on", note=36, channel=9, velocity=105),
                  mido.Message("note_off", note=36, channel=9, time=96)])
    out = io.BytesIO()
    score.save(file=out)
    return out.getvalue()


def test_midi_import_preserves_track_program_and_expressive_polyphony():
    from ai_agent.composer.midi_adapter import parse_midi

    candidate = parse_midi(midi_bytes(), candidate_id="m", provider="fixture", project_revision="current", context_ref="ctx")
    assert candidate.tempo_events == [(0., 100.)]
    assert candidate.meter_events == [(0., 6, 8)]
    assert candidate.program_events == [(0., 0, 2, 0)]
    first, drums = candidate.tracks
    assert (first.midi_track, first.channel, first.program, first.name) == (0, 2, 0, "melody")
    assert drums.percussion and drums.channel == 9
    assert [(n.start_beat, n.length_beats, n.velocity) for n in first.notes] == [(0., .5, 61/127), (.25, .75, 98/127)]
    inventory = {}
    with pytest.raises(ValueError, match="matching note-on"):
        parse_midi(midi_bytes(orphan=True), candidate_id="m", provider="fixture", project_revision="current",
                   context_ref="ctx", inventory=inventory)
    assert inventory["raw_note_count"] == 3
    assert [track["program"] for track in inventory["raw_tracks"]] == [0, None]


async def test_composition_deadline_discards_slow_writer_output(monkeypatch):
    import asyncio

    from ai_agent.config import get_settings

    monkeypatch.setattr(get_settings(), "composer_request_timeout", .15)
    snapshot, manifest = world()
    attempts = []

    async def slow(_brief, _errors):
        attempts.append("started")
        await asyncio.sleep(2)
        attempts.append("finished")

    commands, reason = await realize_commands([{"name": "compose", "args": {"role": "bass", "length_bars": 1}}],
                                              snapshot=snapshot, manifest=manifest, user_text="Bass", digest=None,
                                              run_id="deadline", writer=slow)
    assert not commands and "deadline" in reason
    assert attempts == ["started"]


async def test_local_provider_times_out_and_can_fall_back_to_scripted_writer(monkeypatch):
    import httpx

    from ai_agent.config import get_settings

    settings = get_settings()
    monkeypatch.setattr(settings, "composer_provider", "midi_llm")
    monkeypatch.setattr(settings, "composer_midi_llm_enabled", True)
    monkeypatch.setattr(settings, "composer_midi_llm_token", type(settings.composer_midi_llm_token)("t" * 36))
    monkeypatch.setattr(settings, "composer_midi_llm_programs", {"32": "mixroom.sub_bass"})

    async def timeout(_request):
        raise httpx.ReadTimeout("fixture deadline")

    from ai_agent.composer import providers

    original_client = providers.httpx.AsyncClient
    monkeypatch.setattr(providers.httpx, "AsyncClient", lambda **options: original_client(**options, transport=httpx.MockTransport(timeout)))
    snapshot, manifest = world()
    args = {"role": "bass", "length_bars": 1}
    commands, error = await realize_commands([{"name": "compose", "args": {**args, "provider": "midi_llm"}}],
                                             snapshot=snapshot, manifest=manifest, user_text="", digest=None, run_id="deadline")
    assert not commands and error and "too long" in error
    from ai_agent.composer import graph

    async def baseline(_brief, _errors, _manifest=None):
        return {"role": "bass", "summary": "Fallback.", "instrument": {"instrument_id": "mixroom.sub_bass", "reason": "fixture"},
                "notation": {"kind": "line", "line": {"tokens": "A2/4 E2/4", "octave_center": 2}}, "performance": {}}

    monkeypatch.setattr(graph, "_model_writer", lambda brief, errors, *, usage=None: baseline(brief, errors))
    evidence = []
    commands, error = await realize_commands([{"name": "compose", "args": args}], snapshot=snapshot, manifest=manifest,
                                             user_text="", digest=None, run_id="fallback", evidence=evidence)
    assert commands and error is None
    assert evidence[0]["provider"] == "llm" and evidence[0]["rejected"][0]["code"] == "timeout"


async def test_rules_humanization_and_candidate_ranking_are_bounded():
    snapshot, manifest = world()
    initial = next(clip for clip in snapshot["clips"] if clip["clip_id"] == "clip_bass_1")
    brief = {"role": "bass", "clip_id": initial["clip_id"], "operation": "humanize", "provider": "rules",
             "seed": 31, "n_candidates": 3, "performance": {"humanize": .7, "velocity_curve": "crescendo"}}

    async def generate():
        evidence = []
        commands, reason = await realize_commands([{"name": "compose", "args": brief}], snapshot=snapshot, manifest=manifest,
                                                  user_text="Humanize the bass", digest=None, run_id="bounded", evidence=evidence)
        assert commands and reason is None
        return commands, evidence

    first, proof = await generate()
    second, _ = await generate()
    assert first == second and len(first) == 1
    report = proof[0]["evaluation"]
    assert len(report["alternatives"]) == 2
    assert report["metrics"]["source_pitch_multiset_preserved"] is True
    assert first[0]["args"]["notes"] != initial["midi_notes"]
    assert all(n["start_beat"] + n["length_beats"] <= initial["length_beats"] for n in first[0]["args"]["notes"])


def test_extended_chords_secondary_dominants_slash_bass_and_scientific_octaves():
    from ai_agent.composer.theory import chord_classes, parse_key, parse_line_token
    from ai_agent.composer.voice_leading import voice

    assert parse_key("F♯ harmonic minor") == ("F#", "harmonic_minor")
    assert parse_key("Bb minor") == ("Bb", "minor")
    assert chord_classes("Cmaj9/E", "C", "major") == [4, 0, 7, 11, 2]
    assert chord_classes("V7/V", "C", "major") == [2, 6, 9, 0]
    assert chord_classes("bVII", "C", "major") == [10, 2, 5]
    assert parse_line_token("B#3/4", "C", "major", 4) == (60, 4)
    assert parse_line_token("Cb4/8", "C", "major", 4) == (59, 8)
    with pytest.raises(ValueError, match="unsupported chord extension"):
        chord_classes("Cmaj912", "C", "major")
    first = voice(chord_classes("Cmaj9", "C", "major"), 4, "close", [(43, 87)], root_position=True)
    second = voice(chord_classes("G7/B", "C", "major"), 4, "close", [(43, 87)], first, force_bass=True)
    assert sorted(first) == first and sorted(second) == second
    assert second[0] % 12 == 11 and set(pitch % 12 for pitch in second) == {7, 11, 2, 5}
    assert {pitch % 12 for pitch in first} == {0, 4, 7, 11, 2}


def test_quarter_beats_in_compound_meter_and_seeded_timing_stay_in_clip():
    from ai_agent.composer.performance import humanize
    from ai_agent.composer.render import render
    from ai_agent.composer.theory import beats_per_bar

    snap, manifest = world()
    snap["project"]["meter"] = {"numerator": 6, "denominator": 8}
    brief = build_brief({"role": "melody", "length_bars": 1}, snap, manifest,
                        user_text="Sparse phrase", digest=None, run_id="phrasing")
    spec = {"notation": {"kind": "line", "line": {"tokens": "C4/4 r/8", "articulation": "staccato"}}, "performance": {}}
    material = render(spec, brief, None)
    assert beats_per_bar(brief["project"]["meter"]) == 3.0
    assert material["notes"] == [{"pitch": 60, "start_beat": 0., "length_beats": .55, "velocity": .8}]
    base = [MidiNote(pitch=60, start_beat=.2, length_beats=.5, velocity=.7),
            MidiNote(pitch=60, start_beat=.74, length_beats=.5, velocity=.52),
            MidiNote(pitch=63, start_beat=2.98, length_beats=.02, velocity=.8)]
    def apply(seed):
        return humanize(base, length=3., beat_seconds=.5, bar_beats=3., seed=seed,
                        controls={"humanize": 1, "swing": .3, "timing_offset_ms": 12})

    first = apply(7)
    assert first == apply(7) and first != apply(8)
    assert [note.pitch for note in first] == [60, 60, 63]
    assert first[0].end_beat <= first[1].start_beat
    assert max(note.end_beat for note in first) <= 3


async def test_in_memory_refinement_changes_only_improving_candidates():
    snapshot, manifest = world()
    snapshot["project"]["key"] = "C major"
    commands, proof = [], []

    def writer(brief, errors):
        return {"role": "melody", "instrument": {"instrument_id": "sfz.vsco_piano", "reason": "fixture"},
                "notation": {"kind": "line", "line": {"tokens": "F#4/4 F#4/4 E4/4 C4/4"}},
                "performance": {"swing": 0}, "summary": "Test chromatic accents."}

    commands, error = await realize_commands(
        [{"name": "compose", "args": {"role": "melody", "instrument_id": "sfz.vsco_piano",
                                      "length_bars": 1, "n_candidates": 3, "refinement_cycles": 2,
                                      "harmony": {"harmonic_rhythm_beats": 4, "progression": [{"chord": "C"}]}}}],
        snapshot=snapshot, manifest=manifest, user_text="Refine the accent pitches", digest=None, run_id="refinement",
        writer=writer, evidence=proof,
    )
    assert error is None and len(commands) == 1
    evaluated = proof[0]["evaluation"]
    assert evaluated["metrics"]["strong_beat_chord_tone_rate"] == 1
    assert len(evaluated["alternatives"]) == 2
    assert [note["pitch"] for note in commands[0]["args"]["notes"]][2:] == [64, 60]


async def test_refinement_can_align_an_attack_to_a_measured_kick():
    snapshot, manifest = world()
    snapshot["project"]["tempo_bpm"] = 120
    snapshot["clips"] = [{"clip_id": "kick", "kind": "midi", "row_id": 1, "start_beat": 0,
                          "length_beats": 4, "note_count": 2, "midi_notes": [[36, 0, .25, .8], [36, 2, .25, .8]]}]
    snapshot["rows"].append({"row_id": 1, "kind": "midi", "role": "drums"})
    evidence = []

    def writer(_brief, _errors):
        return {"role": "bass", "instrument": {"instrument_id": "mixroom.sub_bass", "reason": "fixture"},
                "notation": {"kind": "line", "line": {"tokens": "A2/4 r/4 A2/4 r/4"}},
                "performance": {"timing_offset_ms": 40}, "summary": "Bass near the kicks."}

    commands, error = await realize_commands([{"name": "compose", "args": {
        "role": "bass", "length_bars": 1, "n_candidates": 2, "refinement_cycles": 1,
        "relationships": [{"target": {"clip_id": "kick"}, "relation": "lock_to_groove"}],
    }}], snapshot=snapshot, manifest=manifest, user_text="Keep the bass lock with the kicks", digest=None,
        run_id="refine-kick", writer=writer, evidence=evidence)
    assert not error and commands[0]["args"]["notes"][0]["start_beat"] == 0
    report = evidence[0]["evaluation"]
    assert report["metrics"]["bass_kick_alignment"] == .5
    assert report["attempts"] == ["llm", "refinement"]
    assert "refined_bass_kick_alignment" in {item["code"] for item in report["findings"]}


def test_audio_findings_only_use_overlapping_rendered_evidence():
    from ai_agent.composer.audio_evidence import audio_findings

    assert not audio_findings("analysis.master", {"analysis": {"source": "estimate", "full_scale_sample_ratio": 1}})
    assert audio_findings("analysis.master", {"analysis": {"source": "export", "full_scale_sample_ratio": .02}})[0]["code"] == "full_scale_samples"
    rows = {"rows": [
        {"row_id": 1, "analysis": {"source": "render", "window_beats": [0, 4], "low": .6}},
        {"row_id": 2, "analysis": {"source": "render", "window_beats": [2, 6], "low": .5}},
        {"row_id": 3, "analysis": {"source": "render", "window_beats": [6, 10], "low": .7}},
        {"row_id": 4, "analysis": {"source": "estimate", "window_beats": [0, 4], "low": .8}},
    ]}
    assert audio_findings("analysis.rows", rows) == [{"code": "possible_band_competition", "rows": [1, 2],
                                                     "bands": ["low"], "confidence": "heuristic", "source": "overlapping_row_renders"}]


def test_blinded_listening_sheet_keeps_preferences_empty_and_hides_provider():
    from ai_agent.evals.composer.listening import blank_pairs

    sheet = blank_pairs([{"pair": "pair-01", "brief": "Write a sparse example.", "A": "private_key"}])
    pair = sheet["pairs"][0]
    assert sheet["status"] == "unscored"
    assert pair["overall_preference"] is None
    assert all(value is None for part in pair["scores"].values() for value in part.values())
    assert "private_key" not in str(sheet)


def test_bounded_motif_development_refuses_occupied_or_out_of_range_space():
    from ai_agent.composer.motifs import transform

    project = {"key": "C", "scale": "major", "key_known": True}
    motif = [MidiNote(pitch=60, start_beat=0, length_beats=1, velocity=.7),
             MidiNote(pitch=64, start_beat=1, length_beats=.5, velocity=.8)]
    assert [n.pitch for n in transform(motif, "diatonic", project, 4, 1)] == [62, 65]
    assert [n.pitch for n in transform(motif, "register", project, 4, 1)] == [72, 76]
    assert [n.pitch for n in transform(motif, "chromatic", project, 4, -1)] == [59, 63]
    response = transform(motif, "call_response", project, 4, None)
    assert [n.start_beat for n in response] == [0, 1, 2, 3]
    assert response[:2] == motif
    assert [n.pitch for n in transform(motif, "ornament", project, 4, None)][:2] == [59, 60]
    assert transform(motif, "cadence", project, 4, None)[-1].pitch == 60
    assert [n.length_beats for n in transform(motif, "augment", project, 4, None)] == [2, 1]
    assert [n.length_beats for n in transform(motif, "diminish", project, 4, None)] == [.5, .25]
    assert len(transform(motif, "extend", project, 4, None)) == 4
    with pytest.raises(ValueError, match="would exceed"):
        transform(motif, "augment", project, 2, None)
    with pytest.raises(ValueError, match="second half"):
        transform(motif, "call_response", project, 2, None)
