"""The outcome eval suite scores what happened in the fake DAW, with a scripted model."""
from __future__ import annotations

import json
from pathlib import Path

from langchain_core.messages import AIMessage

from ai_agent.evals.agent.cases import all_cases, chatbar_cases
from ai_agent.evals.agent.harness import run_case
from ai_agent.evals.agent.score import score
from fake_daw import FakeDaw

_PROMPTS = Path(__file__).resolve().parents[3] / "tools" / "live_chatbar_prompts.json"


class Scripted:
    def __init__(self, steps):
        self.steps = list(steps)

    def bind_tools(self, tools, **kwargs):
        return self

    async def ainvoke(self, messages, **kwargs):
        if not self.steps:
            raise AssertionError("the model was called more times than scripted")
        return self.steps.pop(0)


def _call(name: str, args: dict) -> AIMessage:
    return AIMessage(content="", tool_calls=[{"name": name, "args": args, "id": "c1", "type": "tool_call"}])


def _case(case_id: str):
    return next(case for case in all_cases() if case.id == case_id)


async def _scored(case_id: str, steps: list[AIMessage]) -> tuple[bool, list[str]]:
    case = _case(case_id)
    run = await run_case(case.build(), case.text, selection=case.selection, policy=case.policy,
                         meta={"chat_model": Scripted(steps)}, turn_seconds=30)
    assert run.error is None, run.error
    return score(run, case.checks)


def test_every_case_has_a_unique_id_and_every_chatbar_prompt_is_a_case():
    ids = [case.id for case in all_cases()]
    assert len(ids) == len(set(ids))
    assert len(chatbar_cases()) == len(json.loads(_PROMPTS.read_text()))


async def test_muting_the_vocal_passes():
    vocal = next(row.row_id for row in FakeDaw.demo_project().project.rows.values() if row.name == "Vocal")
    ok, failures = await _scored("mute_the_vocal", [
        _call("row_set_muted", {"row_id": vocal, "muted": True}),
        AIMessage(content="I muted the Vocal row."),
    ])
    assert ok, failures


async def test_muting_the_wrong_row_and_claiming_the_vocal_fails():
    bass = next(row.row_id for row in FakeDaw.demo_project().project.rows.values() if row.name == "Bass")
    ok, failures = await _scored("mute_the_vocal", [
        _call("row_set_muted", {"row_id": bass, "muted": True}),
        AIMessage(content="I muted the Vocal row."),
    ])
    assert not ok
    assert any("Vocal" in failure for failure in failures)
    assert any("Bass" in failure for failure in failures)


async def test_an_answer_that_changes_nothing_passes_a_how_to_question():
    ok, failures = await _scored("howto_export", [
        AIMessage(content="Open the export menu, choose WAV, and pick a sample rate."),
    ])
    assert ok, failures


async def test_claiming_a_change_that_did_not_happen_fails():
    ok, failures = await _scored("tempo_100", [AIMessage(content="I set the tempo to 100 BPM.")])
    assert not ok
    assert any("claims" in failure.lower() or "tempo" in failure.lower() for failure in failures)
