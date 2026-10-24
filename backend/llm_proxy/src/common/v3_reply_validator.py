"""Language check for every V3 reply, including plans with commands.

The planner still owns the commands. This module only rewrites user_message
and, for a clarification, question_options.
"""

from __future__ import annotations

import copy
import json
from pathlib import Path
from typing import Any, Mapping

_ASSET_DIRECTORY = Path(__file__).with_name("v3_contract_assets")
INSTRUCTIONS = (
    _ASSET_DIRECTORY / "v3_reply_validator_instructions.txt"
).read_text(encoding="utf-8").strip()
TOOL = json.loads(
    (_ASSET_DIRECTORY / "v3_reply_validator_tool.json").read_text(encoding="utf-8")
)
TOOL_NAME = "submit_reply_check"
_CHECK_OUTCOMES = frozenset({"plan", "respond", "clarify", "unsupported"})
_FORBIDDEN_OPTIONS = frozenset({"cancel", "something else", "other"})
SAME_LANGUAGE_QUESTION = "same_language"
UNSUPPORTED_NEXT_STEP_QUESTION = "unsupported_has_next_step"
_TRUE_FALSE_CHOICES = ({"value": True}, {"value": False})


class ReplyCheckError(ValueError):
    def __init__(self, code: str) -> None:
        super().__init__(code)
        self.code = code


def build_provider_request(
    *,
    model: str,
    reasoning: Mapping[str, Any] | None,
    original_request: str,
    plan: Mapping[str, Any],
) -> dict[str, Any]:
    draft = {
        "outcome": plan.get("outcome"),
        "user_message": plan.get("user_message"),
        "question_options": plan.get("question_options") or [],
    }
    request: dict[str, Any] = {
        "model": model.strip(),
        "instructions": INSTRUCTIONS,
        "messages": [
            {
                "role": "user",
                "content": [
                    {
                        "type": "input_text",
                        "text": f"ORIGINAL_REQUEST_VERBATIM:\n{original_request}",
                    },
                    {
                        "type": "input_text",
                        "text": "DRAFT_REPLY_JSON:\n"
                        + json.dumps(
                            draft,
                            ensure_ascii=False,
                            sort_keys=True,
                            separators=(",", ":"),
                        ),
                    },
                ],
            }
        ],
        "tools": [TOOL],
        "tool_choice": {"type": "function", "name": TOOL_NAME},
        "parallel_tool_calls": False,
        "max_output_tokens": 1024,
        "prompt_cache_retention": "24h",
        "service_tier": "fast",
        "store": True,
    }
    if isinstance(reasoning, Mapping) and reasoning.get("effort"):
        request["reasoning"] = {"effort": reasoning.get("effort")}
    return request


def parse_provider_payload(payload: Mapping[str, Any]) -> dict[str, Any]:
    output = payload.get("output")
    if not isinstance(output, list):
        raise ReplyCheckError("v3_reply_validator_output_missing")
    calls = [
        item
        for item in output
        if isinstance(item, dict) and item.get("type") == "function_call"
    ]
    if len(calls) != 1 or calls[0].get("name") != TOOL_NAME:
        raise ReplyCheckError("v3_reply_validator_tool_call_missing")
    raw_arguments = calls[0].get("arguments")
    if isinstance(raw_arguments, str):
        try:
            check = json.loads(raw_arguments)
        except json.JSONDecodeError as error:
            raise ReplyCheckError("v3_reply_validator_arguments_invalid") from error
    elif isinstance(raw_arguments, dict):
        check = dict(raw_arguments)
    else:
        raise ReplyCheckError("v3_reply_validator_arguments_missing")
    if not isinstance(check, dict) or not isinstance(check.get("satisfied"), bool):
        raise ReplyCheckError("v3_reply_validator_arguments_invalid")
    if check.get("outcome") not in _CHECK_OUTCOMES:
        raise ReplyCheckError("v3_reply_validator_outcome_invalid")
    user_message = check.get("user_message")
    if not isinstance(user_message, str) or not user_message.strip():
        raise ReplyCheckError("v3_reply_validator_message_invalid")
    options = check.get("question_options")
    if not isinstance(options, list) or any(
        not isinstance(option, str) or not option.strip() for option in options
    ):
        raise ReplyCheckError("v3_reply_validator_options_invalid")
    if len(options) > 4:
        raise ReplyCheckError("v3_reply_validator_options_invalid")
    if any(option.strip().casefold() in _FORBIDDEN_OPTIONS for option in options):
        raise ReplyCheckError("v3_reply_validator_options_invalid")
    return {
        "satisfied": check["satisfied"] is True,
        "outcome": check["outcome"],
        "user_message": user_message.strip(),
        "question_options": [option.strip() for option in options],
    }


def _choice_question(name: str, instructions: str) -> dict[str, Any]:
    return {
        "type": "choice",
        "name": name,
        "instructions": instructions,
        "choices": [dict(choice) for choice in _TRUE_FALSE_CHOICES],
    }


def build_decision_request(
    *,
    model: str,
    original_request: str,
    plan: Mapping[str, Any],
) -> dict[str, Any]:
    """Ask whether the visible reply matches the user prompt.

    The decision model only classifies. It does not receive commands or project context.
    Each question is a true/false choice, not a probability.
    """
    visible = {
        "user_message": plan.get("user_message") or "",
        "question_options": plan.get("question_options") or [],
    }
    evidence = (
        "USER_PROMPT:\n"
        f"{original_request}\n\n"
        "CUSTOMER_REPLY_JSON:\n"
        + json.dumps(
            visible,
            ensure_ascii=False,
            sort_keys=True,
            separators=(",", ":"),
        )
    )
    questions = [
        _choice_question(
            SAME_LANGUAGE_QUESTION,
            (
                "Does the customer-facing reply use the same language as the user prompt? "
                "If the prompt is too short to show a language, English is the required language. "
                "Ignore product names and music terms. "
                "Choose true only when the language matches. Otherwise choose false."
            ),
        )
    ]
    if plan.get("outcome") == "unsupported":
        questions.append(
            _choice_question(
                UNSUPPORTED_NEXT_STEP_QUESTION,
                (
                    "Does the reply say this chat cannot do the action and give one short "
                    "practical next step? Choose true only when both are present. "
                    "Otherwise choose false."
                ),
            )
        )
    return {
        "model": model.strip(),
        "input": [
            {
                "role": "user",
                "content": [{"type": "input_text", "text": evidence}],
            }
        ],
        "questions": questions,
    }


def interpret_decision(
    payload: Mapping[str, Any],
    *,
    require_unsupported_next_step: bool,
) -> dict[str, bool]:
    """Read each choice answer as true or false.

    The selected choice is the result. A probability list on the same answer
    is ignored. Any false means the visible reply should be rewritten.
    """
    answers = payload.get("answers")
    if not isinstance(answers, list):
        return {"failed": True, "matched": False, "needs_translation": False}
    by_name: dict[str, dict[str, Any]] = {}
    for answer in answers:
        if isinstance(answer, dict) and isinstance(answer.get("name"), str):
            by_name[answer["name"]] = answer
    required = [SAME_LANGUAGE_QUESTION]
    if require_unsupported_next_step:
        required.append(UNSUPPORTED_NEXT_STEP_QUESTION)
    selected: list[bool] = []
    for name in required:
        answer = by_name.get(name)
        if answer is None or answer.get("type") == "refusal":
            return {"failed": True, "matched": False, "needs_translation": False}
        if answer.get("type") != "choice":
            return {"failed": True, "matched": False, "needs_translation": False}
        choice = answer.get("choice")
        if not isinstance(choice, bool):
            return {"failed": True, "matched": False, "needs_translation": False}
        selected.append(choice)
    if not selected:
        return {"failed": True, "matched": False, "needs_translation": False}
    return {
        "failed": False,
        "matched": all(selected),
        "needs_translation": not all(selected),
    }


def replacement_plan(plan: Mapping[str, Any], check: Mapping[str, Any]) -> dict[str, Any]:
    """Copy the plan and replace only the visible words."""
    updated = copy.deepcopy(dict(plan))
    updated["user_message"] = check.get("user_message")
    if plan.get("outcome") == "clarify":
        options = check.get("question_options") or []
        updated["question_options"] = list(options) if isinstance(options, list) else []
    return updated
