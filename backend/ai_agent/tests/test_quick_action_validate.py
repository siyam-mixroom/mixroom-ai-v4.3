"""CommandBatch checks. No LangGraph."""
from __future__ import annotations

import unittest

from ai_agent.contracts import get_contracts
from ai_agent.graphs.agent.batch import CommandBatch, PlannedCommand, coerce_batch
from ai_agent.graphs.agent.check import can_mutate, check_batch
from ai_agent.graphs.agent.snapshot import compact_snapshot
from fake_daw import FakeDaw
from fake_daw.catalog import EFFECTS, INSTRUMENTS, LIBRARY


def _snap(daw: FakeDaw | None = None) -> tuple[FakeDaw, dict]:
    daw = daw or FakeDaw.demo_project()
    snap = compact_snapshot(daw.project.snapshot("essential", INSTRUMENTS, EFFECTS, len(LIBRARY)))
    return daw, snap


class SchemaTests(unittest.TestCase):
    def test_args_object_is_accepted_as_json(self):
        batch = CommandBatch.from_commands([{"name": "transport.restart", "args": {}}], reason="Back to the start.")
        self.assertEqual(batch.commands[0].parsed_args(), {})
        coerced = coerce_batch({"commands": [{"name": "project.set_tempo", "args": {"bpm": 90, "time_stretch_audio": False, "preserve_pitch": True}}], "reason": "Tempo."})
        self.assertIsInstance(coerced, CommandBatch)
        self.assertEqual(coerced.commands[0].parsed_args()["bpm"], 90)

    def test_bad_json_is_a_value_error(self):
        cmd = PlannedCommand(name="project.set_tempo", args_json="[1, 2]")
        with self.assertRaises(ValueError):
            cmd.parsed_args()


class CheckTests(unittest.TestCase):
    def setUp(self):
        self.contracts = get_contracts()
        self.daw, self.snap = _snap()
        self.manifest = self.daw.manifest()

    def test_tempo_batch_is_legal_and_not_destructive(self):
        batch = CommandBatch.from_commands(
            [{"name": "project.set_tempo", "args": {"bpm": 100, "time_stretch_audio": False, "preserve_pitch": True}}],
            reason="Tempo is 100.",
        )
        checked = check_batch(batch, self.manifest, self.contracts, self.snap)
        self.assertTrue(checked.ok)
        self.assertFalse(checked.destructive)
        self.assertTrue(checked.mutating)

    def test_delete_is_destructive(self):
        batch = CommandBatch.from_commands([{"name": "clip.delete", "args": {"clip_id": "clip_vox_1"}}], reason="Remove the vocal.")
        checked = check_batch(batch, self.manifest, self.contracts, self.snap)
        self.assertTrue(checked.ok and checked.destructive)

    def test_unknown_command_and_invented_row_do_not_execute(self):
        unknown = check_batch(CommandBatch.from_commands([{"name": "nope.do", "args": {}}], reason="x"), self.manifest, self.contracts, self.snap)
        self.assertFalse(unknown.ok)
        self.assertEqual(unknown.commands, [])
        invented = check_batch(
            CommandBatch.from_commands([{"name": "row.delete", "args": {"row_id": 999}}], reason="x"),
            self.manifest, self.contracts, self.snap,
        )
        self.assertFalse(invented.ok)
        self.assertIn("999", invented.errors[0])

    def test_compose_for_a_pitched_part_is_accepted(self):
        batch = CommandBatch.from_commands(
            [
                {"name": "project.set_tempo", "args": {"bpm": 100, "time_stretch_audio": False, "preserve_pitch": True}},
                {"name": "compose", "args": {"role": "bass", "length_bars": 8, "style_tags": ["lofi"]}},
            ],
            reason="Add a bassline.",
        )
        checked = check_batch(batch, self.manifest, self.contracts, self.snap)
        self.assertTrue(checked.ok)
        self.assertTrue(checked.mutating)
        self.assertFalse(checked.destructive)
        self.assertEqual([command["name"] for command in checked.commands], ["project.set_tempo", "compose"])

    def test_sample_compose_is_refused_for_the_whole_batch(self):
        batch = CommandBatch.from_commands(
            [
                {"name": "project.set_tempo", "args": {"bpm": 100, "time_stretch_audio": False, "preserve_pitch": True}},
                {"name": "compose", "args": {"role": "samples"}},
            ],
            reason="Drop a sample.",
        )
        checked = check_batch(batch, self.manifest, self.contracts, self.snap)
        self.assertTrue(any(e.startswith("composer_unavailable") for e in checked.errors))
        self.assertEqual(checked.commands, [])

    def test_batch_limit_comes_from_the_manifest(self):
        manifest = {**self.manifest, "limits": {**self.manifest["limits"], "max_commands_per_batch": 1}}
        batch = CommandBatch.from_commands(
            [
                {"name": "transport.restart", "args": {}},
                {"name": "transport.restart", "args": {}},
            ],
            reason="Twice.",
        )
        checked = check_batch(batch, manifest, self.contracts, self.snap)
        self.assertFalse(checked.ok)
        self.assertIn("too many", checked.errors[0])

    def test_midi_row_repairs_a_string_lane_and_picks_guitar(self):
        manifest = {
            **self.manifest,
            "instruments": [
                *self.manifest["instruments"],
                {"instrument_id": "sfz.guitar.clean_electric", "name": "Electric Guitar"},
            ],
        }
        batch = CommandBatch.from_commands(
            [{"name": "row.create", "args": {"name": "Guitar", "lane": "midi", "position": "end"}}],
            reason="Added a guitar row.",
        )
        checked = check_batch(batch, manifest, self.contracts, self.snap)
        self.assertTrue(checked.ok, checked.errors)
        self.assertEqual(checked.commands[0]["args"]["lane"]["instrument_id"], "sfz.guitar.clean_electric")
        self.assertEqual(checked.commands[0]["args"]["position"], {"kind": "end"})

    def test_view_only_flag(self):
        self.assertTrue(can_mutate(self.manifest))
        viewer = {**self.manifest, "access": {**self.manifest["access"], "can_mutate": False}}
        self.assertFalse(can_mutate(viewer))

