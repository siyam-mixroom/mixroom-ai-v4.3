"""Tool results stay valid JSON, receipts come from the project, and the snapshot sits next to the request."""
from __future__ import annotations

import json
import unittest

from langchain_core.messages import AIMessage, HumanMessage, ToolMessage

from ai_agent.context.builder import prompt_messages
from ai_agent.graphs.agent.graph import truncated_reads
from ai_agent.graphs.agent.receipts import command_receipts, snapshot_changes
from ai_agent.tools.results import encode_query_result, fit_json


def _notes(n: int) -> str:
    return json.dumps({"clip_id": "c1", "length_beats": 64, "notes": [
        {"pitch": 60 + i % 12, "start_beat": i * 0.25, "length_beats": 0.25, "velocity": 0.7} for i in range(n)
    ]})


class ResultTests(unittest.TestCase):
    def test_clip_notes_become_rows_and_say_when_cut(self):
        small = json.loads(encode_query_result("clip.notes", _notes(3), 12_000))
        self.assertEqual(small["notes"][0], [60, 0.0, 0.25, 0.7])
        self.assertEqual(small["note_count"], 3)
        self.assertFalse(small["truncated"])
        big = encode_query_result("clip.notes", _notes(2000), 4_000)
        parsed = json.loads(big)
        self.assertLessEqual(len(big), 4_000)
        self.assertTrue(parsed["truncated"])
        self.assertEqual(parsed["note_count"], 2000)
        self.assertEqual(parsed["shown"], len(parsed["notes"]))

    def test_a_large_result_is_shortened_by_items_not_characters(self):
        text = fit_json({"rows": [{"row_id": i, "name": "x" * 50} for i in range(500)]}, 2_000)
        parsed = json.loads(text)
        self.assertTrue(parsed["truncated"])
        self.assertLess(len(parsed["rows"]), 500)

    def test_a_replace_after_a_truncated_read_is_known(self):
        messages = [
            AIMessage(content="", tool_calls=[{"name": "query_clip_notes", "args": {"clip_id": "c1"}, "id": "r1", "type": "tool_call"}]),
            ToolMessage(content=json.dumps({"notes": [], "truncated": True}), tool_call_id="r1"),
            AIMessage(content="", tool_calls=[{"name": "query_clip_notes", "args": {"clip_id": "c2"}, "id": "r2", "type": "tool_call"}]),
            ToolMessage(content=json.dumps({"notes": [], "truncated": False}), tool_call_id="r2"),
        ]
        self.assertEqual(truncated_reads(messages), {"c1"})


class ReceiptTests(unittest.TestCase):
    def test_changes_come_from_the_snapshot(self):
        before = {"project": {"tempo_bpm": 90}, "rows": [{"row_id": 0, "name": "Bass", "gain_db": 0, "effects": []}],
                  "clips": [{"clip_id": "c1", "row_id": 0, "note_count": 8}]}
        after = {"project": {"tempo_bpm": 100}, "rows": [{"row_id": 0, "name": "Bass", "gain_db": -3,
                                                           "effects": [{"effect_instance_id": "e1", "effect_id": "reverb", "bypassed": False}]}],
                 "clips": [{"clip_id": "c1", "row_id": 0, "note_count": 12}, {"clip_id": "c2", "row_id": 0, "note_count": 4}]}
        changes = snapshot_changes(before, after)
        self.assertIn({"project": "tempo_bpm", "from": 90, "to": 100}, changes)
        row = next(c for c in changes if c.get("row") == 0)
        self.assertEqual(row["changed"]["gain_db"], {"from": 0, "to": -3})
        self.assertEqual(row["changed"]["effects_added"], ["reverb"])
        self.assertIn({"clip": "c1", "changed": {"note_count": {"from": 8, "to": 12}}}, changes)
        self.assertTrue(any(c.get("clip") == "c2" and "added" in c for c in changes))

    def test_receipts_are_named_by_agent_tool(self):
        out = command_receipts([{"name": "midi.create_clip", "command_id": "k1"}],
                               [{"command_id": "k1", "ok": True, "outputs": {"midi_clip": "c9"}}])
        self.assertEqual(out, [{"tool": "midi_create_clip", "ok": True, "created": {"midi_clip": "c9"}}])


class PlacementTests(unittest.TestCase):
    def test_the_snapshot_sits_right_before_the_newest_request(self):
        history = [HumanMessage(content="first", id="h1"), AIMessage(content="ok", id="a1"), HumanMessage(content="second", id="h2")]
        out = prompt_messages("system", "summary", '{"rows":[]}', history)
        texts = [str(m.content) for m in out]
        self.assertEqual(texts[-1], "second")
        self.assertTrue(texts[-2].startswith("Current project state"))
        self.assertEqual(texts[2], "first")


if __name__ == "__main__":
    unittest.main()
