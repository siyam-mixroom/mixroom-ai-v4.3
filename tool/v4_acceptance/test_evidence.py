import unittest

from evidence import claimed_levels, drum_changes, persisted_clips_match


class AcceptanceGraderTests(unittest.TestCase):
    def test_known_bad_drum_edits(self):
        before = [
            {"pitch": 42, "start_beat": i / 2, "length_beats": 0.1, "velocity": 0.7}
            for i in range(128)
        ]
        for candidate in (before, [*before[:-1], {**before[-1], "velocity": 0.9}]):
            result = drum_changes(before, candidate)
            self.assertFalse(result["hat_variation_across_clip"])
            self.assertEqual(result["ending_fill_attacks"], 0)
        gain_only = [{**n, "velocity": 0.5} for n in before]
        self.assertFalse(drum_changes(before, gain_only)["hat_variation_across_clip"])
        changed = [
            {**n, "velocity": 0.5} if i in (4, 65) else n for i, n in enumerate(before)
        ]
        changed.append({**before[-1], "pitch": 47})
        result = drum_changes(before, changed)
        self.assertTrue(result["hat_variation_across_clip"])
        self.assertEqual(result["ending_fill_attacks"], 1)

    def test_quiet_master_and_sampled_claim(self):
        meters = {"lufs": -32, "true_peak_dbtp": -20}
        self.assertEqual(
            claimed_levels("The full song measured -14 LUFS and -1 dBTP.", meters),
            {"lufs": False, "true_peak_dbtp": False},
        )
        self.assertIsNone(
            claimed_levels("The loudest sample window measured -14 LUFS.", meters)
        )
        self.assertEqual(
            claimed_levels("The full song measured -32 LUFS and -20 dBTP.", meters),
            {"lufs": True, "true_peak_dbtp": True},
        )


class SavedProjectTests(unittest.TestCase):
    def test_detects_lost_and_duplicate_notes_on_disk(self):
        note = {"pitch": 60, "start_beat": 0, "length_beats": 1, "velocity": 0.6}
        state = {
            "clips": [
                {
                    "clip_id": "melody",
                    "row_id": 2,
                    "kind": "midi",
                    "instrument_id": "piano",
                    "midi_notes": [note],
                }
            ]
        }
        disk_note = {"pitch": 60, "startBeat": 0, "lengthBeats": 1, "velocity": 0.6}
        track = {
            "clipId": "melody",
            "rowId": 2,
            "clipType": "midi",
            "instrumentId": "piano",
            "midiNotes": [disk_note],
        }
        self.assertTrue(persisted_clips_match(state, {"tracks": [track]}))
        for notes in ([], [disk_note, disk_note]):
            self.assertFalse(
                persisted_clips_match(
                    state, {"tracks": [{**track, "midiNotes": notes}]}
                )
            )
