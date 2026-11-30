"""Song-plan checks. No LangGraph and no model."""
from __future__ import annotations

import unittest
from datetime import UTC, datetime, timedelta

from ai_agent.graphs.goal.plan import (
    arrangement_commands,
    assess,
    batch_byte_limit,
    bind_embedded_rows,
    bind_song_instruments,
    composition_jobs,
    diff_plan,
    normalize_genre,
    normalize_improve,
    normalize_plan,
    normalize_scope,
    partition_embedded_rows,
    plan_decision,
    record_part_clips,
    setup_commands,
    split_batches,
    wire_bytes,
)
from ai_agent.graphs.goal.sweeper import idle_run_ids
from fake_daw import FakeDaw
from fake_daw.catalog import EFFECTS, INSTRUMENTS


def _snap():
    daw = FakeDaw.demo_project()
    return daw, daw.project.snapshot("essential", INSTRUMENTS, EFFECTS, 0), daw.manifest()


def _raw() -> dict:
    return {
        "title": "Lo-fi loop",
        "project": {"key": "A", "scale": "minor", "meter": {"numerator": 4, "denominator": 4}, "tempo_bpm": 80},
        "style_tags": ["lofi"],
        "sections": [
            {"name": "Loop A", "function": "loop", "start_bar": 1, "length_bars": 4, "energy": 0.4, "density": "low",
             "parts": [{"role": "drums", "row_name": "Drums"}, {"role": "bass", "row_name": "Bass"}]},
            {"name": "Loop B", "function": "loop", "start_bar": 5, "length_bars": 4, "energy": 0.5, "density": "low",
             "parts": [{"role": "drums", "row_name": "Drums", "reuse_from_section": "Loop A"}, {"role": "bass", "row_name": "Bass"}]},
        ],
        "summary": "An 8-bar lo-fi loop.",
    }


def test_approval_binds_role_compatible_catalog_fallbacks():
    _, snap, manifest = _snap()
    manifest["instruments"] = [
        {"instrument_id": "guitar", "name": "Electric Guitar"},
        {"instrument_id": "synth", "name": "Basic Synth"},
        {"instrument_id": "piano", "name": "Upright Piano"},
        {"instrument_id": "dream_pad", "name": "Dream Pad"},
    ]
    raw = _raw()
    raw["sections"] = [{**raw["sections"][0], "parts": [
        {"role": "chords", "row_name": "Vlog Keys", "instrument_hint": "warm electric piano"},
        {"role": "pad", "row_name": "Airy Pad", "instrument_hint": "soft synth pad"},
    ]}]
    plan, errors = normalize_plan(raw, snapshot=snap, genre="lofi", run_id="verified-instruments")
    assert not errors and plan is not None
    bind_song_instruments(plan, manifest, snap)
    assert [(row["instrument_id"], row["instrument_name"]) for row in plan["rows"]] == [
        ("piano", "Upright Piano"), ("dream_pad", "Dream Pad"),
    ]
    assert assess(plan, manifest, snap)["ok"]
    assert [command["args"]["lane"]["instrument_id"] for command in setup_commands(plan, snap, manifest)
            if command["name"] == "row.create"] == ["piano", "dream_pad"]
    assert [job["args"]["instrument_id"] for job in composition_jobs(plan, snap)] == ["piano", "dream_pad"]
    manifest["instruments"] = [item for item in manifest["instruments"] if item["instrument_id"] != "piano"]
    assert not assess(plan, manifest, snap)["ok"]


class PlanTests(unittest.TestCase):
    def test_the_genre_arg_becomes_a_genre_id_and_free_styles_pass_through(self):
        self.assertEqual(normalize_genre("Lo-Fi"), "lofi")
        self.assertEqual(normalize_genre("hip hop"), "hip_hop")
        self.assertEqual(normalize_genre("R&B"), "rnb")
        self.assertEqual(normalize_genre("Synthwave"), "synthwave")
        self.assertEqual(normalize_genre(None), "")
        self.assertEqual(normalize_scope("restyle"), "restyle")
        self.assertEqual(normalize_scope("everything"), "whole_song")
        self.assertEqual(plan_decision({"kind": "approval", "approved": False, "edits": "slower"}), ("edited", "slower"))

    def test_without_a_genre_the_open_song_gets_neutral_targets(self):
        _, snap, manifest = _snap()
        plan = diff_plan(genre="", scope="whole_song", snapshot=snap, key_tempo={}, roles={}, manifest=manifest, run_id="run-better")
        self.assertEqual(plan["kind"], "diff")
        self.assertNotIn("pop", plan["summary"].lower())
        self.assertEqual(plan["mix"]["targets"]["integrated_lufs"], -14.0)
        self.assertEqual(plan["style_tags"], [])

    def test_the_analysis_summary_says_what_is_missing_or_estimated(self):
        _, snap, manifest = _snap()
        unset = diff_plan(genre="", scope="whole_song", snapshot=snap, key_tempo={"key": {"tonic": None, "mode": None, "source": "unset"}},
                          roles={}, manifest=manifest, run_id="r")
        self.assertIn("No key is set", unset["analysis_summary"])
        guessed = diff_plan(genre="", scope="whole_song", snapshot=snap, key_tempo={"key": {"tonic": "A", "mode": "minor", "source": "estimate"}, "tempo": {"bpm": 90}},
                            roles={}, manifest=manifest, run_id="r")
        self.assertIn("looks like A minor (estimate)", guessed["analysis_summary"])
        self.assertIn("90 BPM", guessed["analysis_summary"])

    def test_an_improve_plan_rewrites_named_midi_clips(self):
        _, snap, manifest = _snap()
        base = diff_plan(genre="lofi", scope="whole_song", snapshot=snap, key_tempo={}, roles={}, manifest=manifest, run_id="r")
        midi = next(clip for clip in snap["clips"] if clip.get("kind") == "midi")
        raw = {
            "summary": "I'll loosen the groove and mix it.",
            "tempo_bpm": None,
            "changes": [
                {"kind": "replace_part", "targets": [{"clip_id": midi["clip_id"]}], "role": "bass", "brief": "Push every other note off the beat."},
                {"kind": "mix", "description": "Let the bass carry the low end."},
            ],
        }
        plan, errors = normalize_improve(raw, base=base, snapshot=snap, manifest=manifest, run_id="r")
        self.assertEqual(errors, [])
        assert plan is not None
        self.assertEqual([change["kind"] for change in plan["changes"]], ["replace_part", "mix", "master"])
        self.assertEqual(plan["changes"][1]["description"], "Let the bass carry the low end.")
        self.assertEqual(plan["summary"], "I'll loosen the groove and mix it.")
        jobs = composition_jobs(plan, snap)
        self.assertEqual(len(jobs), 1)
        self.assertEqual(jobs[0]["args"]["clip_id"], midi["clip_id"])
        self.assertEqual(jobs[0]["args"]["brief"], "Push every other note off the beat.")

    def test_an_improve_plan_with_unknown_clips_or_kinds_is_sent_back(self):
        _, snap, manifest = _snap()
        base = diff_plan(genre="", scope="whole_song", snapshot=snap, key_tempo={}, roles={}, manifest=manifest, run_id="r")
        raw = {"tempo_bpm": 999, "changes": [
            {"kind": "replace_part", "targets": [{"clip_id": "nope"}], "role": "bass", "brief": "x"},
            {"kind": "stems", "description": "split it"},
        ]}
        plan, errors = normalize_improve(raw, base=base, snapshot=snap, manifest=manifest, run_id="r")
        self.assertIsNone(plan)
        self.assertTrue(any("tempo_bpm" in error for error in errors))
        self.assertTrue(any("nope" in error for error in errors))
        self.assertTrue(any("stems" in error for error in errors))

    def test_setup_reuses_rows_and_only_changes_tempo(self):
        _, snap, manifest = _snap()
        plan, errors = normalize_plan(_raw(), snapshot=snap, genre="lofi", run_id="run-1")
        self.assertEqual(errors, [])
        assert plan is not None
        commands = setup_commands(plan, snap, manifest)
        self.assertEqual([command["name"] for command in commands], ["project.set_tempo"])
        self.assertEqual(commands[0]["args"]["bpm"], 80)

    def test_a_new_row_is_created_and_copies_are_arranged(self):
        _, snap, manifest = _snap()
        raw = _raw()
        raw["sections"][0]["parts"].append({"role": "pad", "row_name": "Pad"})
        plan, errors = normalize_plan(raw, snapshot=snap, genre="lofi", run_id="run-2")
        assert plan is not None and not errors
        created = [command for command in setup_commands(plan, snap, manifest) if command["name"] == "row.create"]
        self.assertEqual(created[0]["args"]["name"], "Pad")
        self.assertTrue(created[0]["args"]["lane"]["instrument_id"])
        jobs = composition_jobs(plan, snap)
        self.assertEqual([(job["section"], job["role"]) for job in jobs], [("Loop A", "drums"), ("Loop A", "bass"), ("Loop B", "bass"), ("Loop A", "pad")])
        made = {"Loop A\ndrums": {"clip_id": "clip_new", "row_id": 0}}
        copies = arrangement_commands(plan, made, manifest)
        self.assertEqual(copies[0]["args"], {"clip_id": "clip_new", "destination_row_id": 0, "start_beat": 16})

    def test_setup_picks_a_guitar_when_the_catalog_has_no_categories(self):
        _, snap, manifest = _snap()
        manifest = {**manifest, "instruments": [
            {"instrument_id": "sfz.guitar.clean_electric", "name": "Electric Guitar"},
            {"instrument_id": "sfz.vsco.upright_piano", "name": "Upright Piano"},
        ]}
        raw = _raw()
        raw["sections"] = [raw["sections"][0]]
        raw["sections"][0]["parts"] = [{"role": "melody", "row_name": "Guitar Riff"}]
        plan, errors = normalize_plan(raw, snapshot=snap, genre="lofi", run_id="run-guitar")
        assert plan is not None and not errors
        created = [command for command in setup_commands(plan, snap, manifest) if command["name"] == "row.create"]
        self.assertEqual(created[0]["args"]["name"], "Guitar Riff")
        self.assertEqual(created[0]["args"]["lane"]["instrument_id"], "sfz.guitar.clean_electric")

    def test_a_repeated_new_row_waits_until_that_row_exists(self):
        riff = {"name": "midi.create_clip", "args": {"destination": {"new_row": {"name": "Guitar Riff", "instrument_id": "sfz.guitar.clean_electric"}}, "start_beat": 0}}
        again = {"name": "midi.create_clip", "args": {"destination": {"new_row": {"name": "Guitar Riff", "instrument_id": "sfz.guitar.clean_electric"}}, "start_beat": 64}}
        lead = {"name": "midi.create_clip", "args": {"destination": {"new_row": {"name": "Guitar Lead", "instrument_id": "mixroom.figbug_wavetable"}}, "start_beat": 64}}
        now, later = partition_embedded_rows([({}, riff), ({}, again), ({}, lead)])
        self.assertEqual([pair[1]["args"]["destination"]["new_row"]["name"] for pair in now], ["Guitar Riff", "Guitar Lead"])
        self.assertEqual(later[0][1]["args"]["start_beat"], 64)
        row = {"row_id": 7, "name": "Guitar Riff", "kind": "midi", "instrument_id": "sfz.guitar.clean_electric"}
        bound = bind_embedded_rows([later[0][1]], {"rows": [row]})
        self.assertEqual(bound[0]["args"]["destination"], {"row_id": 7})
        wrong = bind_embedded_rows([later[0][1]], {"rows": [{**row, "instrument_id": "unrelated"}]})
        self.assertEqual(wrong, [again])
        job = {"section": "Loop B", "role": "lead", "start_beat": 64}
        command = {"name": "midi.create_clip", "args": {**bound[0]["args"], "length_beats": 4, "notes": [{}]}}
        clips = [
            {"clip_id": identity, "row_id": 7, "kind": "midi", "start_beat": 64, "length_beats": 4, "note_count": 1}
            for identity in ("old", "new")
        ]
        made = record_part_clips([(job, command)], [(job, command, {"ok": True})],
                                 {"rows": [row], "clips": clips}, previous={"old"})
        self.assertEqual(made["Loop B\nlead"], {"length_beats": 4, "expected_clips": 1, "clips": [
            {"clip_id": "new", "row_id": 7, "offset_beats": 0, "length_beats": 4},
        ]})

    def test_samples_are_dropped_and_an_empty_plan_is_rejected(self):
        _, snap, _ = _snap()
        raw = _raw()
        raw["sections"] = [{"name": "FX", "function": "intro", "start_bar": 1, "length_bars": 4, "parts": [{"role": "samples", "row_name": "FX"}]}]
        plan, errors = normalize_plan(raw, snapshot=snap, genre="pop", run_id="run-3")
        self.assertIsNone(plan)
        self.assertTrue(errors)

    def test_each_role_keeps_one_row_across_sections(self):
        _, snap, _ = _snap()
        raw = _raw()
        raw["sections"][1]["parts"] = [{"role": "drums", "row_name": "Big Kit"}, {"role": "bass", "row_name": "Bass 2"}, {"role": "bass", "row_name": "Sub"}]
        plan, errors = normalize_plan(raw, snapshot=snap, genre="lofi", run_id="run-rows")
        self.assertEqual(errors, [])
        self.assertEqual([part["row_name"] for part in plan["sections"][1]["parts"]], ["Drums", "Bass", "Sub"])
        self.assertEqual([row["row_name"] for row in plan["rows"]], ["Drums", "Bass", "Sub"])

    def test_a_target_length_repeats_sections_and_keeps_the_outro_last(self):
        _, snap, _ = _snap()
        raw = _raw()
        raw["project"]["tempo_bpm"] = 120
        raw["sections"].append({"name": "End", "function": "outro", "start_bar": 9, "length_bars": 4, "parts": [{"role": "bass", "row_name": "Bass"}]})
        plan, _ = normalize_plan(raw, snapshot=snap, genre="lofi", run_id="run-long", length_seconds=60)
        sections = plan["sections"]
        self.assertEqual(plan["project"]["length_bars"], 30)
        self.assertEqual([s["name"] for s in sections], ["Loop A", "Loop B", "Loop A 2", "Loop B 2", "Loop A 3", "Loop B 3", "Loop A 4", "End"])
        self.assertEqual(sections[-1]["start_bar"] + sections[-1]["length_bars"] - 1, 30)
        self.assertEqual(sections[3]["parts"][0]["reuse_from_section"], "Loop A")
        self.assertEqual(sections[3]["parts"][1]["reuse_from_section"], "Loop B")
        self.assertIn("30-bar lo-fi song", plan["summary"])
        self.assertIn("about 1:00", plan["summary"])

    def test_parts_over_the_cap_are_rejected_before_approval(self):
        _, snap, manifest = _snap()
        raw = _raw()
        roles = ["drums", "bass", "chords", "pad", "lead"]
        raw["sections"] = [
            {"name": name, "function": "verse", "start_bar": 1 + index * 8, "length_bars": 8, "parts": [{"role": role, "row_name": role.title()} for role in roles]}
            for index, name in enumerate(["Intro", "Verse", "Chorus", "Bridge"])
        ]
        plan, _ = normalize_plan(raw, snapshot=snap, genre="rock", run_id="run-cap")
        feasibility = assess(plan, manifest)
        self.assertFalse(feasibility["ok"])
        self.assertIn("Use at most 16 new parts. Reuse compatible material for the other required parts.", feasibility["notes"])
        self.assertEqual(len(composition_jobs(plan, snap)), 20)

    def test_batches_split_on_the_editor_byte_limit(self):
        note = {"pitch": 60, "start_beat": 0.0, "length_beats": 0.5}
        part = {"name": "midi.create_clip", "args": {"destination": {"row_id": 1}, "start_beat": 0.0, "length_beats": 64.0, "notes": [note] * 200}}
        tempo = {"name": "project.set_tempo", "args": {"bpm": 120.0}}
        self.assertEqual(batch_byte_limit({"limits": {}}), 57600)
        self.assertEqual(batch_byte_limit({"limits": {"max_batch_bytes": 512000}}), 460800)
        self.assertGreater(wire_bytes(part), 200 * len('{"velocity":0.8,"pitch":60,"start_beat":0.0,"length_beats":0.5},'))
        chunks = split_batches([tempo] + [part] * 6, max_commands=16, max_bytes=57600)
        self.assertEqual([len(chunk) for chunk in chunks], [5, 2])
        self.assertTrue(all(sum(wire_bytes(command) for command in chunk) <= 57600 for chunk in chunks))
        self.assertEqual([len(chunk) for chunk in split_batches([tempo] * 20, max_commands=16, max_bytes=57600)], [16, 4])

    def test_idle_waiting_runs_are_abandoned(self):
        now = datetime(2026, 11, 23, tzinfo=UTC)
        old = now - timedelta(hours=25)
        fresh = now - timedelta(hours=1)
        ids = idle_run_ids([("old", "waiting_user", old), ("fresh", "waiting_user", fresh), ("done", "done", old), ("quiet", "waiting_user", None)], now=now)
        self.assertEqual(ids, ["old"])
