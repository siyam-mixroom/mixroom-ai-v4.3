"""Fake client protocol semantics. Runs under pytest or `python -m unittest`."""
from __future__ import annotations

import json
import unittest
import uuid

from fake_daw import FakeDaw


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


class ManifestTests(unittest.TestCase):
    def test_manifest_lists_every_catalog_command_except_hosted_plugins(self):
        daw = FakeDaw.demo_project()
        m = daw.manifest()
        self.assertEqual(m["schema_version"], "ai_v4_capability_manifest_1")
        self.assertEqual(len(m["commands"]), daw.catalog["command_count"] - 1)
        self.assertNotIn("effect.ensure_hosted_plugin", m["commands"])
        self.assertEqual(len(m["queries"]), 11)
        self.assertTrue(all("playable_pitch_ranges" in i for i in m["instruments"]))

    def test_every_catalog_command_has_a_handler(self):
        FakeDaw.demo_project()  # constructor raises if a handler is missing


class BatchTests(unittest.TestCase):
    def setUp(self):
        self.daw = FakeDaw.demo_project()

    def test_happy_path_with_resource_refs(self):
        r = _batch(self.daw, [
            TEMPO,
            ("row.create", {"name": "Pad", "lane": {"kind": "midi", "instrument_id": "mixroom.warm_pad"}, "position": {"kind": "end"}}),
            ("effect.ensure_configured", {"row_ref": {"command_id": "c1", "output": "row"}, "effect_id": "mixroom.reverb", "parameters": [{"parameter_id": "mix", "value": 0.3}]}),
        ])
        self.assertTrue(r["ok"])
        self.assertEqual(self.daw.project.tempo_bpm, 85)
        new_row = r["receipts"][1]["outputs"]["row"]
        self.assertEqual(self.daw.project.rows[new_row].effects[0].effect_id, "mixroom.reverb")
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
        self.assertIn("midi_notes", _query(self.daw, "project.snapshot", {"profile": "rich"})["result"]["clips"][0])
        self.assertNotIn("midi_notes", _query(self.daw, "project.snapshot", {"profile": "essential"})["result"]["clips"][0])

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


if __name__ == "__main__":
    unittest.main()
