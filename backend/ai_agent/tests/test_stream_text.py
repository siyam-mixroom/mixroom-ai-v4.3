"""Visible stream text. Tool calls never become chat prose."""
from __future__ import annotations

import unittest
from types import SimpleNamespace

from ai_agent.graphs.common import stream_tool_name, visible_stream_text


class StreamTextTests(unittest.TestCase):
    def test_a_text_chunk_is_shown_and_a_tool_chunk_is_not(self):
        prose = SimpleNamespace(content="Hello", tool_call_chunks=[])
        self.assertEqual(visible_stream_text(prose), "Hello")
        self.assertIsNone(stream_tool_name(prose))
        tool = SimpleNamespace(content='{"query": "tempo"}', tool_call_chunks=[{"name": "docs_search", "args": ""}])
        self.assertEqual(visible_stream_text(tool), "")
        self.assertEqual(stream_tool_name(tool), "docs_search")
        blocks = SimpleNamespace(content=[{"type": "text", "text": "Next"}], tool_call_chunks=[])
        self.assertEqual(visible_stream_text(blocks), "Next")
