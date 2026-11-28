"""Fake client protocol semantics. Runs under pytest or `python -m unittest`."""
from __future__ import annotations

import json
import re
import unittest
import uuid
from pathlib import Path

from fake_daw import Clip, FakeDaw, MidiNote, Project, Row

_CLIENT = Path(__file__).resolve().parents[3] / "lib"


def _batch(daw: FakeDaw, cmds, **extra):
    frame = {
        "type": "command.exec_batch", "v": 1, "batch_id": str(uuid.uuid4()), "run_id": "r", "transaction_id": "t",
        "commands": [{"command_id": f"c{i}", "name": n, "args": a} for i, (n, a) in enumerate(cmds)],
        "requires_confirmation": False, **extra,
    }
    return daw.handle_frame(frame)


def _query(daw: FakeDaw, name: str, args: dict):
    return daw.handle_frame({"type": "query.exec", "v": 1, "query_id": "q", "name": name, "args": args})


TEMPO = ("project.set_tempo", {"bpm": 85, "time_stretch_audio": False, "preserve_pitch": True})


def _dart_strings(path: Path, start: str, end: str) -> list[str]:
    text = path.read_text()
    body = text[text.index(start):]
    body = body[:body.index(end)]
    return sorted(re.findall(r"'([a-z_]+\.[a-z_.]+)'", body))


class ManifestTests(unittest.TestCase):
    def test_manifest_advertises_what_the_shipping_editor_advertises(self):
        if not _CLIENT.exists():
            self.skipTest("Flutter sources are not in this checkout")
        m = FakeDaw.demo_project().manifest()
        self.assertEqual(m["schema_version"], "ai_v4_capability_manifest_1")
        contract = _CLIENT / "ai" / "v3" / "ai_v3_contract.dart"
        protocol = _CLIENT / "ai_agent" / "ai_agent_contract.g.dart"
        self.assertEqual(sorted(m["commands"]), _dart_strings(contract, "const Set<String> aiV3CommandTypes", "};"))
        self.assertEqual(sorted(m["commands"]), _dart_strings(protocol, "const Set<String> aiAgentPreparedCommands", "};"))
        self.assertEqual(sorted(m["queries"]), _dart_strings(protocol, "const List<String> aiAgentQueries", "];"))
        self.assertEqual(sorted(m["measured_queries"]), _dart_strings(protocol, "const List<String> aiAgentMeasuredQueries", "];"))
        self.assertTrue(all("playable_pitch_ranges" in i for i in m["instruments"]))

    def test_commands_the_editor_lacks_are_refused_unless_a_test_adds_them(self):
        daw = FakeDaw.demo_project()
        refused = _batch(daw, [("project.set_key", {"tonic": "C", "mode": "major"})])
        self.assertEqual(refused["error"]["code"], "unknown_command")
        daw.extra_commands.add("project.set_key")
        self.assertTrue(_batch(daw, [("project.set_key", {"tonic": "C", "mode": "major"})])["ok"])

    def test_every_catalog_command_has_a_handler(self):
        FakeDaw.demo_project()  # constructor raises if a handler is missing


class BatchTests(unittest.TestCase):
    def setUp(self):
        self.daw = FakeDaw.demo_project()

    def test_happy_path(self):
        r = _batch(self.daw, [
            TEMPO,
            ("row.create", {"name": "Pad", "lane": {"kind": "midi", "instrument_id": "mixroom.warm_pad"}, "position": {"kind": "end"}}),
            ("effect.ensure_configured", {"row_id": 2, "effect_id": "mixroom.reverb", "parameters": [{"parameter_id": "mix", "value": 0.3}]}),
        ])
        self.assertTrue(r["ok"])
        self.assertEqual(self.daw.project.tempo_bpm, 85)
        new_row = r["receipts"][1]["outputs"]["row"]
        self.assertEqual(self.daw.project.rows[new_row].name, "Pad")
        self.assertEqual(self.daw.project.rows[2].effects[0].effect_id, "mixroom.reverb")
        self.assertEqual(r["state_digest"], self.daw.project.state_digest())

    def test_failure_rolls_back_whole_batch(self):
        before = self.daw.project.state_digest()
        r = _batch(self.daw, [TEMPO, ("midi.append_notes", {"clip_id": "clip_bass_1", "notes": [{"pitch": 100, "start_beat": 0, "length_beats": 1}]})])
        self.assertFalse(r["ok"])
        self.assertEqual(r["failed_command_id"], "c1")
        self.assertTrue(r["rolled_back"])
        self.assertEqual(r["error"]["code"], "prepare_failed")
        self.assertEqual(self.daw.project.state_digest(), before)
        self.assertEqual(self.daw.project.tempo_bpm, 90)

    def test_invalid_args_rejected_before_apply(self):
        r = _batch(self.daw, [("row.set_gain_db", {"row_id": 0})])
        self.assertEqual(r["error"]["code"], "invalid_args")
        self.assertEqual(r["receipts"], [])

    def test_unknown_command(self):
        r = _batch(self.daw, [("row.explode", {})])
        self.assertEqual(r["error"]["code"], "unknown_command")

    def test_idempotent_replay(self):
        frame = {"type": "command.exec_batch", "v": 1, "batch_id": "same", "run_id": "r", "transaction_id": "t",
                 "commands": [{"command_id": "x", "name": "row.adjust_gain_db", "args": {"row_id": 0, "delta_db": -3}}], "requires_confirmation": False}
        r1 = self.daw.handle_frame(frame)
        r2 = self.daw.handle_frame(frame)
        self.assertTrue(r1["ok"] and r2["ok"] and r2["duplicate"])
        self.assertEqual(self.daw.project.rows[0].gain_db, -3)

    def test_destructive_batch_can_be_declined(self):
        self.daw.auto_confirm = False
        r = _batch(self.daw, [("row.delete", {"row_id": 3})], requires_confirmation=True)
        self.assertTrue(r["user_declined"])
        self.assertIn(3, self.daw.project.rows)

    def test_stale_digest_refused(self):
        r = _batch(self.daw, [("row.set_muted", {"row_id": 0, "muted": True})], expected_state_digest="sha256:nope")
        self.assertEqual(r["error"]["code"], "stale_state")
        self.assertFalse(self.daw.project.rows[0].muted)

    def test_undo_pops_one_batch(self):
        _batch(self.daw, [TEMPO])
        _batch(self.daw, [("row.set_muted", {"row_id": 0, "muted": True})])
        self.daw.undo()
        self.assertFalse(self.daw.project.rows[0].muted)
        self.assertEqual(self.daw.project.tempo_bpm, 85)
        self.daw.undo()
        self.assertEqual(self.daw.project.tempo_bpm, 90)

    def test_last_row_cannot_be_deleted(self):
        for rid in (1, 2, 3):
            self.assertTrue(_batch(self.daw, [("row.delete", {"row_id": rid})])["ok"])
        r = _batch(self.daw, [("row.delete", {"row_id": 0})])
        self.assertFalse(r["ok"])

    def test_midi_create_split_and_glue_keep_notes(self):
        r = _batch(self.daw, [("midi.create_clip", {"destination": {"row_id": 2}, "start_beat": 8, "length_beats": 4,
                                                    "notes": [{"pitch": 60, "start_beat": 0, "length_beats": 1}, {"pitch": 64, "start_beat": 2, "length_beats": 1}]})])
        cid = r["receipts"][0]["outputs"]["midi_clip"]
        r = _batch(self.daw, [("clip.split_at", {"clip_id": cid, "at_beat": 10})])
        left, right = r["receipts"][0]["outputs"]["clips"]
        self.assertEqual(len(self.daw.project.clips[left].notes), 1)
        self.assertEqual(self.daw.project.clips[right].notes[0].start_beat, 0)
        r = _batch(self.daw, [("clip.glue", {"clip_ids": [left, right], "label": "glued"})])
        self.assertTrue(r["ok"])
        self.assertEqual(len(self.daw.project.clips[left].notes), 2)

    def test_mix_goal_changes_measurable_state(self):
        before = _query(self.daw, "analysis.clip", {"clip_id": "clip_keys_1"})["result"]["spectral_centroid_hz"]
        r = _batch(self.daw, [("mix.apply_goal", {"target": {"scope": "row", "row_id": 2},
                                                  "intents": [{"kind": "eq", "direction": None, "descriptor": "air_boost"}],
                                                  "intensity": 0.8, "execution_profile": "producer_safe", "audibility": "obvious",
                                                  "style_tags": [], "reset_fx": False, "reference": None})])
        self.assertTrue(r["ok"])
        after = _query(self.daw, "analysis.clip", {"clip_id": "clip_keys_1"})["result"]["spectral_centroid_hz"]
        self.assertGreater(after, before)

    def test_staged_jobs_and_samples(self):
        r = _batch(self.daw, [("clip.separate_stems", {"clip_id": "clip_vox_1"}),
                              ("sample.place", {"destination": {"new_row": {"name": "Loops"}}, "placements": [{"asset_id": "sample:loop_lofi_85", "start_beat": 0}]})])
        self.assertTrue(r["ok"])
        self.assertEqual(len(r["receipts"][0]["outputs"]["clips"]), 2)
        job = _query(self.daw, "job.status", {"job_id": "c0"})["result"]
        self.assertEqual(job["state"], "done")


class QueryTests(unittest.TestCase):
    def setUp(self):
        self.daw = FakeDaw.demo_project()

    def test_snapshot_profiles_grow_and_share_digest(self):
        sizes, digests = [], set()
        for profile in ("essential", "enriched", "rich"):
            res = _query(self.daw, "project.snapshot", {"profile": profile})["result"]
            sizes.append(len(json.dumps(res)))
            digests.add(res["state_digest"])
        self.assertEqual(sizes, sorted(sizes))
        self.assertEqual(len(digests), 1)
        essential = _query(self.daw, "project.snapshot", {"profile": "essential"})["result"]
        midi = next(clip for clip in essential["clips"] if clip["kind"] == "midi")
        self.assertIn("midi_notes", midi)
        self.assertIn("automation_targets", essential["rows"][0])

    def test_library_search_filters(self):
        res = _query(self.daw, "library.search", {"role": "drums", "bpm_min": 80, "bpm_max": 90, "tags": [], "query": None, "limit": 10})["result"]
        ids = {a["asset_id"] for a in res}
        self.assertIn("sample:loop_lofi_85", ids)
        self.assertNotIn("sample:loop_trap_140", ids)

    def test_master_analysis_reacts_to_gain(self):
        a = _query(self.daw, "analysis.master", {"range": None, "upload_preview": False})["result"]["analysis"]["integrated_lufs_est"]
        _batch(self.daw, [("row.set_gain_db", {"row_id": 0, "gain_db": -12})])
        b = _query(self.daw, "analysis.master", {"range": None, "upload_preview": False})["result"]["analysis"]["integrated_lufs_est"]
        self.assertLess(b, a)

    def test_unknown_query(self):
        self.assertFalse(_query(self.daw, "nope.nope", {})["ok"])

    def test_results_say_whether_they_were_rendered_or_recorded(self):
        clip = _query(self.daw, "analysis.clip", {"clip_id": "clip_bass_1"})["result"]
        self.assertEqual(clip["source"], "render")
        self.assertEqual(clip["window_beats"], [0.0, 8.0])
        rows = _query(self.daw, "analysis.rows", {"row_ids": [1]})["result"]["rows"]
        self.assertEqual([row["analysis"]["source"] for row in rows], ["estimate", "render", "estimate", "estimate"])
        self.assertEqual(_query(self.daw, "analysis.master", {"range": None})["result"]["analysis"]["source"], "export")
        key_tempo = _query(self.daw, "analysis.key_tempo", {"clip_id": None})["result"]
        self.assertEqual((key_tempo["key"]["source"], key_tempo["tempo"]["source"]), ("project", "project"))
        roles = _query(self.daw, "analysis.roles", {})["result"]["rows"]
        self.assertEqual({row["source"] for row in roles}, {"analysis", "name"})
        snap = _query(self.daw, "project.snapshot", {"profile": "essential"})["result"]
        self.assertEqual(snap["project"]["key_source"], "project")
        self.assertTrue(all("role_source" in row for row in snap["rows"]))

    def test_a_project_without_a_key_says_so(self):
        self.daw.project.key_tonic = ""
        snap = _query(self.daw, "project.snapshot", {"profile": "essential"})["result"]
        self.assertEqual((snap["project"]["key"], snap["project"]["key_source"]), (None, "unset"))
        key = _query(self.daw, "analysis.key_tempo", {"clip_id": None})["result"]["key"]
        self.assertEqual((key["tonic"], key["source"]), (None, "unset"))

    def test_appended_notes_go_after_the_clip_end_and_grow_it(self):
        r = _batch(self.daw, [("midi.append_notes", {"clip_id": "clip_bass_1", "notes": [
            {"pitch": 45, "start_beat": 0, "length_beats": 2}, {"pitch": 48, "start_beat": 2, "length_beats": 2},
        ]})])
        self.assertTrue(r["ok"], r)
        clip = self.daw.project.clips["clip_bass_1"]
        self.assertEqual(clip.length_beats, 12.0)
        self.assertEqual([(n.pitch, n.start_beat) for n in clip.notes][-2:], [(45, 8.0), (48, 10.0)])


def _contract_daw() -> FakeDaw:
    """Shaped like test/fixtures/ai_v3_state_contract_cases.json with this device's instruments.

    mixroom.warm_pad plays pitch 60; mixroom.sub_bass does not play 72.
    """
    project = Project(project_id="contract", tempo_bpm=120.0)
    project.rows = {1: Row(1, "Audio", "audio"), 2: Row(2, "Instrument", "midi", "mixroom.pluck")}
    project.row_order = [1, 2]
    project._next_row_id = 3
    project.clips["audio-clip"] = Clip("audio-clip", 1, "audio", 0.0, 8.0, "Audio clip")
    project.clips["midi-clip"] = Clip("midi-clip", 2, "midi", 0.0, 8.0, "MIDI clip", instrument_id="mixroom.pluck", notes=[MidiNote(60, 0.0, 1.0, 0.8)])
    return FakeDaw(project)


def _one_note(pitch: int) -> list[dict]:
    return [{"pitch": pitch, "start_beat": 0.0, "length_beats": 1.0, "velocity": 0.8}]


class StateContractTests(unittest.TestCase):
    """The editor's state-contract fixture: a batch applies whole or not at all."""

    CASES = (
        ("instrument_swap_then_valid_rewrite", True, [
            ("row.set_instrument", {"row_id": 2, "instrument_id": "mixroom.warm_pad"}),
            ("midi.replace_notes", {"clip_id": "midi-clip", "notes": _one_note(60)}),
        ]),
        ("instrument_swap_then_invalid_pitch", False, [
            ("row.set_instrument", {"row_id": 2, "instrument_id": "mixroom.sub_bass"}),
            ("midi.replace_notes", {"clip_id": "midi-clip", "notes": _one_note(72)}),
        ]),
        ("midi_command_on_audio_clip", False, [("midi.replace_notes", {"clip_id": "audio-clip", "notes": _one_note(60)})]),
        ("instrument_command_on_audio_row", False, [("row.set_instrument", {"row_id": 1, "instrument_id": "mixroom.warm_pad"})]),
        ("delete_row_then_reuse_clip", False, [
            ("row.delete", {"row_id": 2}),
            ("midi.replace_notes", {"clip_id": "midi-clip", "notes": _one_note(60)}),
        ]),
    )

    def test_each_case_applies_whole_or_rolls_back(self):
        for case_id, accepted, commands in self.CASES:
            with self.subTest(case_id):
                daw = _contract_daw()
                before = daw.project.state_digest()
                result = _batch(daw, commands)
                self.assertEqual(result["ok"], accepted, result.get("error"))
                if accepted:
                    self.assertEqual(daw.project.rows[2].instrument_id, "mixroom.warm_pad")
                    self.assertEqual(len(daw.undo_stack), 1)
                else:
                    self.assertTrue(result["rolled_back"])
                    self.assertEqual(daw.project.state_digest(), before)
                    self.assertEqual(daw.undo_stack, [])


if __name__ == "__main__":
    unittest.main()
