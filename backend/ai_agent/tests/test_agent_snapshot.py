"""The editor selection the agent sees. No LangGraph."""
from __future__ import annotations

import unittest

from ai_agent.graphs.agent.snapshot import compact_snapshot

SNAP = {
    "state_digest": "d1",
    "project": {"tempo_bpm": 120, "playhead_beat": 2},
    "selection": {"row_ids": [0], "clip_ids": []},
    "rows": [{"row_id": 0, "name": "Drums", "kind": "midi"}, {"row_id": 3, "name": "Bass", "kind": "midi", "instrument_id": "bass.sub"}],
    "clips": [{"clip_id": "c-7", "row_id": 3, "kind": "midi", "name": "Bass loop", "start_beat": 0, "length_beats": 16}],
}


class SelectionTests(unittest.TestCase):
    def test_message_selection_wins_and_is_resolved(self):
        snap = compact_snapshot(SNAP, {"row_ids": [3], "clip_ids": ["c-7"], "playhead_beat": 4.5})
        self.assertEqual(snap["selection"]["rows"], [{"row_id": 3, "name": "Bass", "kind": "midi", "instrument_id": "bass.sub"}])
        self.assertEqual(snap["selection"]["clips"], [{
            "clip_id": "c-7", "row_id": 3, "row_name": "Bass", "name": "Bass loop",
            "kind": "midi", "start_beat": 0, "length_beats": 16,
        }])
        self.assertEqual(snap["selection"]["playhead_beat"], 4.5)

    def test_unknown_ids_are_dropped(self):
        snap = compact_snapshot(SNAP, {"row_ids": [99, True], "clip_ids": ["made-up"]})
        self.assertEqual(snap["selection"], {"rows": [], "clips": [], "playhead_beat": 2.0})

    def test_snapshot_selection_is_the_fallback(self):
        snap = compact_snapshot(SNAP)
        self.assertEqual([row["row_id"] for row in snap["selection"]["rows"]], [0])
        self.assertEqual(snap["selection"]["clips"], [])

    def test_missing_fields_are_marked_not_guessed(self):
        snap = compact_snapshot(SNAP)
        drums = snap["rows"][0]
        self.assertEqual(drums["pan"], "not_reported")
        self.assertEqual(drums["effects"], "not_reported")
        self.assertEqual(snap["clips"][0]["note_count"], "not_reported")
        self.assertEqual(snap["totals"], {"rows": 2, "clips": 1})

    def test_the_selection_survives_the_caps(self):
        rows = [{"row_id": i, "name": f"R{i}", "kind": "midi", "pan": 0, "effects": []} for i in range(80)]
        clips = [{"clip_id": f"c{i}", "row_id": i, "kind": "midi", "note_count": 4} for i in range(80)]
        snap = compact_snapshot({"rows": rows, "clips": clips}, {"row_ids": [], "clip_ids": ["c75"]})
        self.assertIn(75, [r["row_id"] for r in snap["rows"]])
        self.assertIn("c75", [c["clip_id"] for c in snap["clips"]])
        self.assertEqual(snap["selection"]["clips"][0]["note_count"], 4)
        self.assertEqual(snap["totals"], {"rows": 80, "clips": 80, "shown": {"rows": 65, "clips": 49}})


if __name__ == "__main__":
    unittest.main()
