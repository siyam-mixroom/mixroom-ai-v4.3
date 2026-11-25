"""Score a Quick Action plan against a seeded case. No model and no client."""
from __future__ import annotations

from typing import Any

from .cases import ROWS_BY_ID


def score_commands(case: dict[str, Any], commands: list[dict[str, Any]]) -> tuple[bool, str]:
    expect = case["expect"]
    match = expect["match"]
    if match == "none":
        if commands:
            return False, f"expected no commands, got {[c['name'] for c in commands]}"
        return True, "no mutation"
    if match == "exact":
        if commands == case["reference"]:
            return True, "exact"
        return False, f"expected {case['reference']}, got {commands}"
    if match == "mix_goal":
        return _mix_goal(expect, commands)
    return False, f"unknown match {match}"


def _mix_goal(expect: dict[str, Any], commands: list[dict[str, Any]]) -> tuple[bool, str]:
    if len(commands) != 1 or commands[0].get("name") != "mix.apply_goal":
        return False, f"expected one mix.apply_goal, got {[c.get('name') for c in commands]}"
    args = commands[0].get("args") or {}
    target = args.get("target") or {}
    if expect.get("scope") and target.get("scope") != expect["scope"]:
        return False, f"scope {target.get('scope')} != {expect['scope']}"
    if expect.get("row_name"):
        row_id = target.get("row_id")
        if target.get("scope") != "row" or ROWS_BY_ID.get(row_id) != expect["row_name"]:
            return False, f"row {row_id} is not {expect['row_name']}"
    intent = expect.get("intent")
    if intent:
        intents = args.get("intents") or []
        if not any(_intent_ok(item, intent) for item in intents if isinstance(item, dict)):
            return False, f"intents {intents} missing {intent}"
    if expect.get("style_tags"):
        tags = args.get("style_tags") or []
        if not tags or not all(isinstance(tag, str) and tag for tag in tags):
            return False, "style_tags empty"
    return True, "mix_goal"


def _intent_ok(actual: dict[str, Any], expected: dict[str, Any]) -> bool:
    if actual.get("kind") != expected.get("kind"):
        return False
    if "direction" in expected and actual.get("direction") != expected["direction"]:
        return False
    if "descriptor" in expected and actual.get("descriptor") != expected["descriptor"]:
        return False
    return True
