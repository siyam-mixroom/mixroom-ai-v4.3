"""Tool descriptions are capability cards the agent can act on: no V3 planner wording, limits stated, agent tool names."""
from __future__ import annotations

import re
import unittest
from collections.abc import Iterator
from pathlib import Path
from typing import Any

from ai_agent.contracts import get_contracts
from ai_agent.tools.specs import build_tool_specs, tool_name_for
from fake_daw import FakeDaw

BANNED = (
    "clip_ref",
    "output port",
    "typed output",
    "this plan",
    "retrieved",
    "supplied project context",
    "return an empty command list",
    "before planning",
)
SKILLS = Path(__file__).resolve().parent.parent / "ai_agent" / "skills"


def descriptions(schema: Any, path: str = "") -> Iterator[tuple[str, str]]:
    if isinstance(schema, dict):
        if isinstance(schema.get("description"), str):
            yield path, schema["description"]
        for key, value in schema.items():
            if key != "description":
                yield from descriptions(value, f"{path}/{key}")
    elif isinstance(schema, list):
        for value in schema:
            yield from descriptions(value, path)


class ToolCardTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.c = get_contracts()
        cls.dotted = sorted(set(cls.c.commands) | set(cls.c.queries), key=len, reverse=True)

    def _texts(self):
        for name, cmd in self.c.commands.items():
            yield name, cmd.description
            for path, text in descriptions(cmd.params):
                yield f"{name}{path}", text
        for name, q in self.c.queries.items():
            yield name, f"{q.description} {q.when_estimated}"
            for path, text in descriptions(q.params):
                yield f"{name}{path}", text

    def test_no_planner_wording(self):
        for where, text in self._texts():
            for term in BANNED:
                self.assertNotIn(term, text.lower(), f"{where}: {text}")

    def test_cross_references_use_agent_tool_names(self):
        for where, text in self._texts():
            for name in self.dotted:
                self.assertIsNone(re.search(rf"(?<![\w.]){re.escape(name)}(?!\w)", text), f"{where} names {name}")

    def test_referenced_tools_exist(self):
        known = {tool_name_for(n, "command") for n in self.c.commands} | {tool_name_for(n, "query") for n in self.c.queries}
        fields: set[str] = {"automation_targets", "note_count"}

        def collect(node: Any) -> None:
            if isinstance(node, dict):
                fields.update(node.get("properties") or {})
                for value in node.values():
                    collect(value)
            elif isinstance(node, list):
                for value in node:
                    collect(value)
        for spec in [*self.c.commands.values(), *self.c.queries.values()]:
            collect(spec.params)
        prefixes = {n.split(".", 1)[0] for n in self.c.commands} | {"query"}
        for where, text in self._texts():
            for word in re.findall(r"\b[a-z]+_[a-z_]+\b", text):
                if word.split("_", 1)[0] in prefixes and word not in known and word not in fields:
                    self.fail(f"{where} mentions unknown tool {word}")

    def test_limits_are_stated(self):
        for name, cmd in self.c.commands.items():
            props = (cmd.params.get("properties") or {}) if isinstance(cmd.params, dict) else {}
            for key, field in props.items():
                limit = field.get("maxItems") if isinstance(field, dict) else None
                if not limit or limit < 4:
                    continue
                text = f"{cmd.description} {field.get('description') or ''}"
                self.assertIn(str(limit), text, f"{name}.{key} caps at {limit} but the card doesn't say so")

    def test_no_typed_reference_fields(self):
        for name, cmd in self.c.commands.items():
            self.assertNotIn("row_ref", str(cmd.params), name)

    def test_estimate_wording_follows_the_manifest(self):
        manifest = FakeDaw.demo_project().manifest()
        plain = {s.target: s.description for s in build_tool_specs(self.c, dict(manifest, measured_queries=[]))}
        measured = {s.target: s.description for s in build_tool_specs(self.c, dict(manifest, measured_queries=["analysis.clip"]))}
        if "analysis.clip" in plain:
            self.assertIn("estimate", plain["analysis.clip"].split("source:")[-1].lower())
            self.assertNotIn(self.c.queries["analysis.clip"].when_estimated, measured["analysis.clip"])

    def test_skills_use_agent_tool_names(self):
        for path in SKILLS.rglob("*.md"):
            text = path.read_text()
            for name in self.dotted:
                self.assertIsNone(re.search(rf"(?<![\w.]){re.escape(name)}(?!\w)", text), f"{path.name} names {name}")


if __name__ == "__main__":
    unittest.main()
