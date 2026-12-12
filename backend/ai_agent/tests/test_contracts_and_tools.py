"""Contract loading, manifest validation and tool-spec building (stdlib + jsonschema)."""
from __future__ import annotations

import json
import unittest

from ai_agent.contracts import Contracts, get_contracts
from ai_agent.tools.specs import build_tool_specs, specs_by_name, tool_name_for
from fake_daw import FakeDaw


class ContractTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.c = get_contracts()
        cls.manifest = FakeDaw.demo_project().manifest()

    def test_catalog_loaded(self):
        self.assertEqual(len(self.c.commands), 62)
        self.assertEqual(self.c.commands["project.duplicate"].execution, "transactional")
        self.assertEqual(len(self.c.queries), 16)
        self.assertIn("clip.reference_notes", self.c.queries)
        self.assertIn("analysis.overlap", self.c.queries)
        self.assertIn("analysis.peak_trial", self.c.queries)
        self.assertIn("analysis.midi_trial", self.c.queries)
        self.assertIn("analysis.whole_song_peak", self.c.queries)
        self.assertEqual(self.c.commands["project.set_master_gain_db"].execution, "transactional")
        self.assertTrue(self.c.commands["row.delete"].destructive)
        self.assertEqual(self.c.commands["clip.separate_stems"].execution, "staged_job")
        self.assertEqual(self.c.commands["row.create"].output, "row")

    def test_manifest_valid_and_hash_stable(self):
        self.assertEqual(self.c.validate_manifest(self.manifest), [])
        self.assertEqual(self.c.manifest_hash(self.manifest), self.c.manifest_hash(json.loads(json.dumps(self.manifest))))

    def test_manifest_unknown_command_rejected(self):
        bad = dict(self.manifest, commands=self.manifest["commands"] + ["row.explode"])
        self.assertTrue(any("unknown commands" in e for e in self.c.validate_manifest(bad)))

    def test_manifest_schema_errors(self):
        bad = dict(self.manifest)
        bad.pop("limits")
        self.assertTrue(self.c.validate_manifest(bad))

    def test_arg_validation(self):
        self.assertEqual(self.c.validate_args("project.set_tempo", {"bpm": 120, "time_stretch_audio": False, "preserve_pitch": True}), [])
        self.assertTrue(self.c.validate_args("project.set_tempo", {"bpm": 5000, "time_stretch_audio": False, "preserve_pitch": True}))
        self.assertTrue(self.c.validate_args("nope.nope", {}))

    def test_frame_validation(self):
        self.assertEqual(self.c.validate_frame({"type": "ping", "v": 1}), [])
        self.assertTrue(self.c.validate_frame({"type": "user.message", "v": 1, "mode": "goal"}))

    def test_native_query_failure_stays_scoped_to_the_query(self):
        frame = {"type": "query.result", "v": 1, "query_id": "render", "ok": False,
                 "project_id": "project", "run_id": "run"}
        for code in ("unsupported_midi_profile", "unsupported_whole_song_profile", "render_stopped", "render_unavailable"):
            with self.subTest(code=code):
                self.assertEqual(self.c.validate_frame({**frame, "error": {
                    "code": code, "message": "Native comparison unavailable.",
                }}), [])

    def test_fresh_instance_matches_cached(self):
        self.assertEqual(set(Contracts().commands), set(self.c.commands))


class ToolSpecTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.c = get_contracts()
        cls.manifest = FakeDaw.demo_project().manifest()
        cls.specs = build_tool_specs(cls.c, cls.manifest)
        cls.by_name = specs_by_name(cls.specs)

    def test_counts_follow_manifest(self):
        self.assertEqual(sum(s.kind == "command" for s in self.specs), len(self.manifest["commands"]))
        self.assertEqual(sum(s.kind == "query" for s in self.specs), len(self.manifest["queries"]))

    def test_names_are_valid_tool_identifiers(self):
        for s in self.specs:
            self.assertRegex(s.name, r"^[a-z_]+$")
        self.assertEqual(tool_name_for("project.snapshot", "query"), "query_project_snapshot")

    def test_device_enums_injected(self):
        lane = json.dumps(self.by_name["row_create"].parameters)
        self.assertIn("mixroom.warm_pad", lane)
        eff = json.dumps(self.by_name["effect_ensure_configured"].parameters)
        self.assertIn("mixroom.reverb", eff)
        self.assertNotIn("mixroom.nonexistent", eff)

    def test_destructive_flag_and_description_marker(self):
        d = self.by_name["row_delete"]
        self.assertTrue(d.destructive)
        self.assertIn("destructive", d.description)
        self.assertIn("background job", self.by_name["clip_separate_stems"].description)

    def test_filters(self):
        only = build_tool_specs(self.c, self.manifest, include_queries=False, command_filter={"row.create", "midi.create_clip"})
        self.assertEqual({s.target for s in only}, {"row.create", "midi.create_clip"})

    def test_hosted_plugin_tool_absent_without_plugins(self):
        self.assertNotIn("effect_ensure_hosted_plugin", self.by_name)

    def test_peak_trial_is_advertised_without_exposing_the_raw_query(self):
        from ai_agent.graphs.agent.tools import agent_tools

        manifest = {**self.manifest, "queries": [*self.manifest["queries"], "analysis.peak_trial"]}
        self.assertEqual(self.c.validate_manifest(manifest), [])
        self.assertNotIn("query_analysis_peak_trial", specs_by_name(build_tool_specs(self.c, manifest)))
        def tool_names(capabilities):
            return {tool.name for tool in agent_tools(capabilities, self.c, None, None, language=None, app_version=None).tools}
        self.assertIn("refine_true_peak", tool_names(manifest))
        read_only = {**manifest, "access": {**manifest["access"], "can_mutate": False}}
        self.assertNotIn("refine_true_peak", tool_names(read_only))


if __name__ == "__main__":
    unittest.main()
