"""Mix and master decisions, including the fader move that reaches the loudness target."""
from __future__ import annotations

import unittest

from ai_agent.graphs.goal.mix import (
    judge,
    level_commands,
    loudness_delta_db,
    master_commands,
    measure_window,
    mix_commands,
)
from ai_agent.graphs.goal.plan import diff_plan
from fake_daw import FakeDaw


class MixDecisionTests(unittest.TestCase):
    def test_the_loudness_check_renders_the_loudest_section_or_the_busiest_bars(self):
        meter = {"numerator": 4, "denominator": 4}
        song = {"project": {"meter": meter}, "sections": [
            {"name": "Intro", "start_bar": 1, "length_bars": 8, "energy": 0.3},
            {"name": "Chorus", "start_bar": 9, "length_bars": 24, "energy": 0.9},
        ]}
        self.assertEqual(measure_window(song, {}), {"start_beat": 32.0, "end_beat": 96.0})
        snapshot = {"clips": [
            {"start_beat": 0, "length_beats": 16},
            {"start_beat": 64, "length_beats": 64},
            {"start_beat": 64, "length_beats": 64},
            {"start_beat": 0, "length_beats": 400, "muted": True},
        ]}
        self.assertEqual(measure_window({"project": {"meter": meter}, "sections": []}, snapshot), {"start_beat": 64.0, "end_beat": 128.0})
        self.assertIsNone(measure_window({"project": {"meter": meter}}, {"clips": []}))

    def test_the_first_mix_pass_uses_the_genre_profile(self):
        plan = {"mix": {"profile": "warm_spacious"}, "style_tags": ["lofi"]}
        commands = mix_commands({"rows": []}, plan, 0)
        intent = commands[0]["args"]["intents"][0]
        self.assertEqual(commands[0]["args"]["target"], {"scope": "all_rows"})
        self.assertEqual(intent["descriptor"], "warmth_boost")
        self.assertIsNone(commands[0]["args"]["reference"])
        self.assertEqual(mix_commands({"rows": []}, plan, 1), [])

    def test_a_hot_peak_adds_a_limiter_and_a_close_preview_does_not(self):
        targets = {"integrated_lufs": -14, "true_peak_dbtp": -1.0}
        estimate = {"integrated_lufs_est": -12, "true_peak_dbfs": 0.4}
        self.assertEqual(master_commands(estimate, targets), [])
        waveform = {"scope": "master", "project_revision": "revision", "loudness": {"integrated_lufs": -11.3, "true_peak_dbtp": 0.4}}
        hot = master_commands({**estimate, "waveform": waveform}, targets)
        self.assertEqual(hot[0]["args"]["target"], {"scope": "master"})
        self.assertEqual(hot[0]["args"]["intents"][0]["kind"], "limiter")
        self.assertEqual(master_commands({"integrated_lufs_est": -13.4, "true_peak_dbfs": -1.4}, targets), [])
        self.assertEqual(loudness_delta_db({"integrated_lufs_est": -11.3}, targets), -2.7)
        self.assertIsNone(loudness_delta_db({"integrated_lufs_est": -13.4}, targets))
        moved = level_commands({"rows": [{"row_id": 4}, {"row_id": 5, "muted": True}]}, -2.7)
        self.assertEqual(moved, [{"name": "row.adjust_gain_db", "args": {"row_id": 4, "delta_db": -2.7}}])
        outside = judge(
            {"analysis": {"integrated_lufs_est": -11.3, "true_peak_dbfs": -1.3, "waveform": waveform}},
            targets,
            can_mix=True,
        )
        self.assertIn("Finished.", outside)
        self.assertIn("off the target", outside)
        self.assertIn("True peak is 0.4 dBTP", outside)

    def test_the_review_quotes_the_estimate(self):
        text = judge(
            {"analysis": {"integrated_lufs_est": -13.2, "true_peak_dbfs": -1.4}, "preview_upload_id": "upl_test"},
            {"integrated_lufs": -14, "true_peak_dbtp": -1.0},
            can_mix=True,
        )
        self.assertIn("LUFS", text)
        self.assertIn("estimate", text)
        self.assertIn("upl_test", text)
        self.assertNotIn("EBU", text)

    def test_a_diff_plan_copies_only_a_restyle(self):
        snapshot = {"project": {"key": "A minor", "tempo_bpm": 90, "meter": {"numerator": 4, "denominator": 4}}}
        manifest = {"commands": ["project.duplicate", "mix.apply_goal"]}
        mixed = diff_plan(genre="lofi", scope="whole_song", snapshot=snapshot, key_tempo={}, roles={}, manifest=manifest, run_id="r")
        converted = diff_plan(genre="house", scope="restyle", snapshot=snapshot, key_tempo={}, roles={}, manifest=manifest, run_id="r")
        self.assertEqual(mixed["kind"], "diff")
        self.assertFalse(mixed["work_on_copy"])
        self.assertEqual(mixed["project"]["tempo_bpm"], 90)
        self.assertTrue(converted["work_on_copy"])
        self.assertEqual(converted["project"]["tempo_bpm"], 124)
        self.assertIn("copy", converted["summary"])

    def test_several_loud_mixes_finish_on_the_target(self):
        targets = {"integrated_lufs": -14.0, "true_peak_dbtp": -1.0}
        for start in (-12.9, -11.3, -8.0, -13.4):
            with self.subTest(start=start):
                daw = FakeDaw.demo_project()
                before = daw._master_analysis()["integrated_lufs_est"]
                shift = start - before
                starting_gains = {}
                for row in daw.project.rows.values():
                    row.gain_db += shift
                    starting_gains[row.row_id] = row.gain_db
                text = _master_like_the_worker(daw, targets)
                final = daw._master_analysis()["integrated_lufs_est"]
                self.assertLessEqual(abs(final - targets["integrated_lufs"]), 1.0)
                self.assertTrue(text.startswith("Finished."))
                self.assertIn("Estimated loudness", text)
                self.assertIn("True peak was unavailable", text)
                moved = any(abs(row.gain_db - starting_gains[row.row_id]) > 0.05 for row in daw.project.rows.values())
                self.assertEqual(moved, abs(start - targets["integrated_lufs"]) > 1.0)


def _master_like_the_worker(daw: FakeDaw, targets: dict) -> str:
    """The same two passes the goal worker uses, applied to a real project."""
    measured = {"analysis": daw._master_analysis(), "preview_upload_id": "local_test"}
    receipts = False
    for index in range(2):
        analysis = measured["analysis"]
        commands = master_commands(analysis, targets)
        delta = loudness_delta_db(analysis, targets)
        if delta is not None:
            rows = {"rows": [{"row_id": row_id} for row_id in daw.project.row_order]}
            commands.extend(level_commands(rows, delta))
        if not commands:
            break
        result = daw.exec_batch({
            "batch_id": f"master-{start_id(daw)}-{index}",
            "expected_state_digest": daw.project.state_digest(),
            "commands": [
                {"command_id": f"c{index}-{offset}", "name": command["name"], "args": command["args"]}
                for offset, command in enumerate(commands)
            ],
        })
        if not result["ok"]:
            raise AssertionError(result["error"])
        receipts = True
        measured = {"analysis": daw._master_analysis(), "preview_upload_id": "local_test"}
    if receipts:
        measured = {"analysis": daw._master_analysis(), "preview_upload_id": "local_test"}
    return judge(measured, targets, can_mix=True)


def start_id(daw: FakeDaw) -> str:
    return str(abs(hash(daw.project.state_digest())))[:6]
