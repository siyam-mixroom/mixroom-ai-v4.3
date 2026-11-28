"""Notes the agent writes itself are checked against the clip, the instrument, and the key."""
from __future__ import annotations

import unittest

from ai_agent.contracts import get_contracts
from ai_agent.graphs.agent.batch import CommandBatch
from ai_agent.graphs.agent.check import check_batch
from fake_daw import FakeDaw
from fake_daw.catalog import EFFECTS, INSTRUMENTS, LIBRARY


def _note(pitch: int, start: float, length: float = 1.0, velocity: float = 0.8) -> dict:
    return {"pitch": pitch, "start_beat": start, "length_beats": length, "velocity": velocity}


class NotesCheckTests(unittest.TestCase):
    def setUp(self):
        self.contracts = get_contracts()
        self.daw = FakeDaw.demo_project()
        self.manifest = self.daw.manifest()
        self.snap = self.daw.project.snapshot("essential", INSTRUMENTS, EFFECTS, len(LIBRARY))

    def _check(self, *commands: dict):
        return check_batch(CommandBatch.from_commands(list(commands), reason="test"), self.manifest, self.contracts, self.snap)

    def test_replace_in_key_and_range_passes(self):
        notes = [_note(p, i, 1.0, 0.5 + 0.05 * i) for i, p in enumerate((57, 60, 64, 62, 60, 59, 57, 55))]
        checked = self._check({"name": "midi.replace_notes", "args": {"clip_id": "clip_keys_1", "notes": notes}})
        self.assertTrue(checked.ok, checked.errors)
        self.assertEqual(checked.warnings, [])

    def test_pitch_below_range_names_the_note_and_range(self):
        notes = [_note(60, 0), _note(10, 1)]
        checked = self._check({"name": "midi.replace_notes", "args": {"clip_id": "clip_keys_1", "notes": notes}})
        self.assertFalse(checked.ok)
        self.assertIn("midi_replace_notes notes[1]: pitch 10 is below Electric Piano range 28-103", checked.errors[0])

    def test_note_past_clip_end_is_rejected(self):
        checked = self._check({"name": "midi.replace_notes", "args": {"clip_id": "clip_keys_1", "notes": [_note(60, 7.5, 2.0)]}})
        self.assertFalse(checked.ok)
        self.assertIn("the clip is 8 beats", checked.errors[0])

    def test_audio_clip_is_rejected(self):
        checked = self._check({"name": "midi.transpose", "args": {"clip_id": "clip_vox_1", "semitones": 2}})
        self.assertFalse(checked.ok)
        self.assertIn("audio clip", checked.errors[0])

    def test_transpose_out_of_range_is_rejected(self):
        checked = self._check({"name": "midi.transpose", "args": {"clip_id": "clip_bass_1", "semitones": 24}})
        self.assertFalse(checked.ok)
        self.assertIn("Sub Bass range 24-60", checked.errors[0])

    def test_out_of_key_and_flat_velocity_warn_but_pass(self):
        notes = [_note(p, i * 0.5, 0.5) for i, p in enumerate((61, 63, 66, 68, 70, 61, 63, 66))]
        checked = self._check({"name": "midi.replace_notes", "args": {"clip_id": "clip_keys_1", "notes": notes}})
        self.assertTrue(checked.ok, checked.errors)
        self.assertTrue(any("outside A minor" in w for w in checked.warnings), checked.warnings)
        self.assertTrue(any("same velocity" in w for w in checked.warnings), checked.warnings)

    def test_drum_kits_skip_the_key_check(self):
        notes = [_note(p, i * 0.5, 0.25, 0.6 + (i % 2) * 0.2) for i, p in enumerate((36, 42, 38, 42, 36, 42, 38, 42))]
        checked = self._check({"name": "midi.replace_notes", "args": {"clip_id": "clip_drums_1", "notes": notes}})
        self.assertTrue(checked.ok, checked.errors)
        self.assertEqual(checked.warnings, [])

    def test_create_clip_accepts_optional_velocity(self):
        args = {"destination": {"row_id": 2}, "start_beat": 8, "length_beats": 4, "notes": [{"pitch": 60, "start_beat": 0, "length_beats": 1, "velocity": 0.4}]}
        checked = self._check({"name": "midi.create_clip", "args": args})
        self.assertTrue(checked.ok, checked.errors)

    def test_create_clip_on_audio_row_is_rejected(self):
        args = {"destination": {"row_id": 3}, "start_beat": 0, "length_beats": 4, "notes": [{"pitch": 60, "start_beat": 0, "length_beats": 1}]}
        checked = self._check({"name": "midi.create_clip", "args": args})
        self.assertFalse(checked.ok)
        self.assertIn("audio row", checked.errors[0])

    def test_instrument_change_warns_about_unplayable_notes(self):
        checked = self._check({"name": "row.set_instrument", "args": {"row_id": 2, "instrument_id": "mixroom.sub_bass"}})
        self.assertTrue(checked.ok, checked.errors)
        self.assertTrue(any("won't sound" in w for w in checked.warnings))

    def test_unknown_instrument_is_an_error_with_choices(self):
        args = {"name": "Lead", "lane": {"kind": "midi", "instrument_id": "nope"}, "position": {"kind": "end"}}
        checked = self._check({"name": "row.create", "args": args})
        self.assertFalse(checked.ok)
        self.assertIn("pick one of this device's instruments", checked.errors[0])


if __name__ == "__main__":
    unittest.main()
