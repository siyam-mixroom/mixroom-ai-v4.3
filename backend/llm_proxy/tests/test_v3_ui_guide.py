from __future__ import annotations

import copy
import json
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "src"
if str(SRC) not in sys.path:
    sys.path.insert(0, str(SRC))

from common import v3_server_contract  # noqa: E402

_COMMAND_TYPES = frozenset({"transport.restart", "row.set_volume"})


def _core_context(*, ui_guide: bool) -> dict:
    context = {
        "schema_version": "core_context_v3_prototype_1",
        "project": {
            "row_capacity": {"current_rows": 1, "max_rows": 5, "can_create": True}
        },
        "rows": [
            {
                "row_id": 101,
                "lane_kind": "instrument",
                "instrument_id": "free-piano",
                "mix_processing_supported": True,
                "has_usable_signal": True,
                "effects": [],
            }
        ],
        "clips": [],
        "groups": [],
        "library_assets": [],
        "instruments": ["free-piano"],
        "instrument_catalog": [
            {
                "instrument_id": "free-piano",
                "name": "Free Piano",
                "playable_pitch_ranges": [{"low": 40, "high": 84}],
            }
        ],
        "effects": [],
    }
    if ui_guide:
        context["runtime_capabilities"] = [v3_server_contract.UI_GUIDE_CAPABILITY]
    return context


def _surface(*, ui_guide: bool):
    return v3_server_contract.extract_capability_surface(
        _core_context(ui_guide=ui_guide)
    )


def _payload(plan: dict) -> dict:
    return {
        "output": [
            {
                "type": "function_call",
                "name": "submit_plan_v3",
                "arguments": json.dumps(plan),
            }
        ]
    }


def _reply(outcome: str, ui_guide, message: str) -> dict:
    plan = {
        "schema_version": "plan_v3_prototype_2",
        "outcome": outcome,
        "user_message": message,
        "commands": [],
        "question_options": [],
    }
    if ui_guide is not _MISSING:
        plan["ui_guide"] = ui_guide
    return plan


_MISSING = object()


class V3UiGuideTests(unittest.TestCase):
    def _parse(self, plan: dict, *, ui_guide: bool = True, request: str = "How do I export?"):
        return v3_server_contract.parse_and_validate_provider_plan(
            _payload(plan),
            command_types=_COMMAND_TYPES,
            resource_refs_enabled=False,
            capability_surface=_surface(ui_guide=ui_guide),
            original_request=request,
        )

    def _error_code(self, plan: dict, **kwargs) -> str:
        with self.assertRaises(v3_server_contract.V3ContractError) as caught:
            self._parse(plan, **kwargs)
        return caught.exception.code

    def test_without_the_capability_nothing_changes(self) -> None:
        legacy = _surface(ui_guide=False)
        for refs in (False, True):
            with self.subTest(resource_refs_enabled=refs):
                tool = v3_server_contract.build_submit_plan_tool(
                    command_types=_COMMAND_TYPES,
                    resource_refs_enabled=refs,
                    capability_surface=legacy,
                )
                self.assertNotIn("ui_guide", tool["parameters"]["properties"])
                self.assertNotIn("ui_guide", tool["parameters"]["required"])
                self.assertEqual(
                    sorted(tool["parameters"]["properties"]),
                    sorted(v3_server_contract._TOOLS[refs]["parameters"]["properties"]),
                )
                self.assertNotIn(
                    "ui_guide",
                    v3_server_contract._budgeted_instructions(legacy, refs),
                )
        self.assertEqual(
            self._error_code(
                _reply("respond", {"goal": "export", "row_id": None}, "Use Export."),
                ui_guide=False,
            ),
            "v3_plan_schema_invalid",
        )

    def test_the_capability_adds_a_required_nullable_field(self) -> None:
        capable = _surface(ui_guide=True)
        tool = v3_server_contract.build_submit_plan_tool(
            command_types=_COMMAND_TYPES,
            resource_refs_enabled=False,
            capability_surface=capable,
        )
        schema = tool["parameters"]["properties"]["ui_guide"]
        self.assertIn("ui_guide", tool["parameters"]["required"])
        self.assertEqual(
            schema["anyOf"][0]["properties"]["goal"]["enum"],
            list(v3_server_contract.UI_GUIDE_GOALS),
        )
        self.assertEqual(schema["anyOf"][1], {"type": "null"})
        self.assertIn(
            "ui_guide", v3_server_contract._budgeted_instructions(capable, False)
        )
        self.assertNotIn(
            "ui_guide",
            v3_server_contract._TOOLS[False]["parameters"]["properties"],
        )

    def test_the_fingerprint_changes_only_with_the_capability(self) -> None:
        def fingerprint(ui_guide: bool) -> str:
            return v3_server_contract.contract_fingerprint(
                command_types=_COMMAND_TYPES,
                resource_refs_enabled=False,
                capability_surface=_surface(ui_guide=ui_guide),
            )

        self.assertEqual(fingerprint(False), fingerprint(False))
        self.assertNotEqual(fingerprint(False), fingerprint(True))

    def test_respond_and_unsupported_keep_the_guide(self) -> None:
        how_to = self._parse(
            _reply("respond", {"goal": "export", "row_id": None}, "Tap Export at the top."),
        )
        self.assertEqual(
            how_to["ui_guide"],
            {"goal": "export", "row_id": None, "effect_id": None, "parameter_id": None},
        )

        cannot = self._parse(
            _reply(
                "unsupported",
                {"goal": "export", "row_id": None},
                "I can't export from chat. Tap Export at the top and choose MP3.",
            ),
            request="Export my song as MP3.",
        )
        self.assertEqual(cannot["outcome"], "unsupported")
        self.assertEqual(cannot["ui_guide"]["goal"], "export")

        track = self._parse(
            _reply(
                "respond",
                {"goal": "track_effects", "row_id": 101},
                "Open the track, then tap Effects.",
            ),
            request="How do I add effects to my track?",
        )
        self.assertEqual(
            track["ui_guide"],
            {
                "goal": "track_effects",
                "row_id": 101,
                "effect_id": None,
                "parameter_id": None,
            },
        )

    def test_a_null_guide_is_a_plain_reply(self) -> None:
        plain = self._parse(
            _reply("respond", None, "Start with a strong hook."),
            request="How do I write a good chorus?",
        )
        self.assertIsNone(plain["ui_guide"])

    def test_the_guide_is_required_when_the_capability_is_on(self) -> None:
        self.assertEqual(
            self._error_code(_reply("respond", _MISSING, "Tap Export.")),
            "v3_plan_schema_invalid",
        )

    def test_a_guide_on_plan_or_clarify_is_dropped_not_fatal(self) -> None:
        clarify = _reply("clarify", {"goal": "track_volume", "row_id": None}, "Which track is the bass?")
        clarify["question_options"] = ["Track 1", "Track 2"]
        parsed = self._parse(clarify, request="Make the bass louder.")
        self.assertEqual(parsed["outcome"], "clarify")
        self.assertIsNone(parsed["ui_guide"])

        plan = _reply("plan", {"goal": "track_volume", "row_id": 101}, "Raised it.")
        plan["commands"] = [{"command_id": "restart", "type": "transport.restart", "arguments": {}}]
        parsed = self._parse(plan, request="Restart playback.")
        self.assertEqual(parsed["outcome"], "plan")
        self.assertIsNone(parsed["ui_guide"])

    def test_an_unknown_row_falls_back_to_no_row(self) -> None:
        parsed = self._parse(
            _reply("respond", {"goal": "track_effects", "row_id": 999}, "Open it."),
            request="How do I add effects?",
        )
        self.assertEqual(
            parsed["ui_guide"],
            {
                "goal": "track_effects",
                "row_id": None,
                "effect_id": None,
                "parameter_id": None,
            },
        )

    def test_effect_parameter_targets_survive_and_other_goals_drop_them(self) -> None:
        parsed = self._parse(
            _reply(
                "respond",
                {
                    "goal": "track_effect_parameter",
                    "row_id": 101,
                    "effect_id": "Reverb",
                    "parameter_id": "Mix",
                },
                "The mix knob is on Reverb.",
            ),
            request="Where is the reverb mix?",
        )
        self.assertEqual(
            parsed["ui_guide"],
            {
                "goal": "track_effect_parameter",
                "row_id": 101,
                "effect_id": "Reverb",
                "parameter_id": "Mix",
            },
        )
        cleared = self._parse(
            _reply(
                "respond",
                {
                    "goal": "export",
                    "row_id": None,
                    "effect_id": "Reverb",
                    "parameter_id": "Mix",
                },
                "Tap Export.",
            ),
        )
        self.assertEqual(cleared["ui_guide"]["effect_id"], None)
        self.assertEqual(cleared["ui_guide"]["parameter_id"], None)

    def test_malformed_guides_are_rejected(self) -> None:
        self.assertEqual(
            self._error_code(
                _reply("respond", {"goal": "open_settings", "row_id": None}, "Open it.")
            ),
            "v3_plan_schema_invalid",
        )
        self.assertEqual(
            self._error_code(
                _reply("respond", {"goal": "export", "row_id": None, "steps": []}, "Tap it.")
            ),
            "v3_plan_schema_invalid",
        )

    def test_an_already_validated_plan_parses_again(self) -> None:
        first = self._parse(
            _reply("respond", {"goal": "record", "row_id": None}, "Tap the record button."),
            request="How do I record?",
        )
        second = self._parse(copy.deepcopy(first), request="How do I record?")
        self.assertEqual(first, second)


if __name__ == "__main__":
    unittest.main()
