from __future__ import annotations

import json
import sys
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "src"
TESTS = Path(__file__).resolve().parent
for path in (SRC, TESTS):
    if str(path) not in sys.path:
        sys.path.insert(0, str(path))

from common import ai_trace, monitoring, v3_server_contract  # noqa: E402


class _Span:
    def __init__(self, **kwargs):
        self.kwargs = kwargs
        self.data = {}
        self.tags = {}
        self.status = None

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc, tb):
        return False

    def set_data(self, key, value):
        self.data[key] = value

    def set_tag(self, key, value):
        self.tags[key] = value

    def set_status(self, status):
        self.status = status


class _Sdk:
    def __init__(self):
        self.spans = []
        self.user = None

    def set_user(self, user):
        self.user = user

    def start_transaction(self, **kwargs):
        span = _Span(**kwargs)
        self.spans.append(span)
        return span

    def start_span(self, **kwargs):
        span = _Span(**kwargs)
        self.spans.append(span)
        return span


class AiTraceTests(unittest.TestCase):
    def test_conversation_id_keeps_only_safe_characters(self) -> None:
        self.assertEqual(
            ai_trace.sanitize_conversation_id(" assistant_chat_12_ab "),
            "assistant_chat_12_ab",
        )
        self.assertEqual(
            ai_trace.sanitize_conversation_id("bad id/with spaces"),
            "badidwithspaces",
        )
        self.assertEqual(ai_trace.sanitize_conversation_id("x" * 200), "x" * 128)

    def test_agent_names_stay_broad(self) -> None:
        self.assertEqual(ai_trace.agent_name_for_feature("ai_chat"), "Mixroom chat")
        self.assertEqual(ai_trace.agent_name_for_feature("ai_chat_v3"), "Mixroom chat")
        self.assertEqual(
            ai_trace.agent_name_for_feature("video_editor_chat"),
            "Mixroom video",
        )

    def test_user_text_uses_the_request_not_the_project(self) -> None:
        text = ai_trace.user_text_from_request(
            v3_request={"original_request": " Make the drums quieter "},
            body={"user_text": "other", "project_snapshot": "secret project"},
        )
        self.assertEqual(text, "Make the drums quieter")
        self.assertNotIn("secret", text)

    def test_record_is_a_noop_until_sentry_is_on(self) -> None:
        sdk = _Sdk()
        with mock.patch.object(ai_trace, "sentry_sdk", sdk), mock.patch.object(
            ai_trace, "sentry_is_active", return_value=False
        ):
            ai_trace.record_openai_roundtrip(
                request_model="gpt-test",
                status_code=200,
                response_body="{}",
            )
        self.assertEqual(sdk.spans, [])

    def test_record_groups_the_reply_tokens_and_tool(self) -> None:
        sdk = _Sdk()
        response = {
            "id": "resp_123",
            "model": "gpt-test",
            "usage": {
                "input_tokens": 11,
                "output_tokens": 7,
                "total_tokens": 18,
                "input_tokens_details": {"cached_tokens": 3},
                "output_tokens_details": {"reasoning_tokens": 2},
            },
            "output": [
                {
                    "type": "function_call",
                    "name": "submit_plan_v3",
                    "arguments": json.dumps(
                        {"user_message": "I turned the drums down."}
                    ),
                }
            ],
        }
        token = ai_trace.bind_mixroom_ai_turn(
            user_id="user-1",
            conversation_id="assistant_chat_99_abc",
            agent_name="Mixroom chat",
            user_text="Turn the drums down",
            ai_feature="ai_chat_v3",
        )
        try:
            with mock.patch.object(ai_trace, "sentry_sdk", sdk), mock.patch.object(
                ai_trace, "sentry_is_active", return_value=True
            ), mock.patch.object(ai_trace, "SpanStatus", "internal_error"):
                ai_trace.record_openai_roundtrip(
                    request_model="gpt-test",
                    status_code=200,
                    response_body=json.dumps(response),
                    elapsed_ms=10_000,
                )
        finally:
            with mock.patch.object(ai_trace, "sentry_sdk", sdk), mock.patch.object(
                ai_trace, "sentry_is_active", return_value=True
            ):
                ai_trace.reset_mixroom_ai_turn(token)

        self.assertEqual(sdk.user, {"id": "user-1"})
        self.assertEqual(sdk.spans[0].kwargs["op"], "gen_ai.invoke_agent")
        self.assertEqual(sdk.spans[0].kwargs["name"], "invoke_agent Mixroom chat")
        self.assertEqual(sdk.spans[0].data["gen_ai.conversation.id"], "assistant_chat_99_abc")
        self.assertEqual(sdk.spans[0].tags["ai_feature"], "ai_chat_v3")
        self.assertEqual(sdk.spans[0].tags["ai_report_reason"], "slow")
        user_messages = json.loads(sdk.spans[0].data["gen_ai.input.messages"])
        self.assertEqual(user_messages[0]["parts"][0]["content"], "Turn the drums down")
        self.assertNotIn("instructions", sdk.spans[0].data)

        response_span = sdk.spans[1]
        self.assertEqual(response_span.kwargs["op"], "gen_ai.responses")
        self.assertEqual(response_span.data["gen_ai.usage.input_tokens"], 11)
        self.assertEqual(response_span.data["gen_ai.usage.output_tokens"], 7)
        self.assertEqual(response_span.data["gen_ai.usage.total_tokens"], 18)
        self.assertEqual(response_span.data["gen_ai.usage.input_tokens.cached"], 3)
        self.assertEqual(response_span.data["gen_ai.usage.output_tokens.reasoning"], 2)
        assistant_messages = json.loads(response_span.data["gen_ai.output.messages"])
        self.assertEqual(
            assistant_messages[0]["parts"][0]["content"],
            "I turned the drums down.",
        )

        tool_span = sdk.spans[2]
        self.assertEqual(tool_span.kwargs["op"], "gen_ai.execute_tool")
        self.assertEqual(tool_span.data["gen_ai.tool.name"], "submit_plan_v3")
        self.assertIn("user_message", tool_span.data["gen_ai.tool.call.arguments"])

    def test_a_normal_short_plan_is_not_sent(self) -> None:
        sdk = self._finish_turn(status_code=200, arguments={"outcome": "plan", "user_message": "Done."})
        self.assertEqual(sdk.spans, [])

    def test_a_failed_model_call_is_sent(self) -> None:
        sdk = self._finish_turn(status_code=500, error_name="TimeoutError")
        self.assertEqual(sdk.spans[0].tags["ai_report_reason"], "failed")

    def test_the_repair_retry_is_sent(self) -> None:
        sdk = self._finish_turn(status_code=200, reason="max_repair")
        self.assertEqual(sdk.spans[0].tags["ai_report_reason"], "max_repair")

    def test_a_slow_reply_is_sent(self) -> None:
        sdk = self._finish_turn(status_code=200, elapsed_ms=10_000)
        self.assertEqual(sdk.spans[0].tags["ai_report_reason"], "slow")

    def test_a_server_rejected_plan_is_sent(self) -> None:
        sdk = self._finish_turn(status_code=200, reason="server_rejected_plan")
        self.assertEqual(sdk.spans[0].tags["ai_report_reason"], "server_rejected_plan")

    def test_an_unsupported_request_is_sent(self) -> None:
        sdk = self._finish_turn(
            status_code=200,
            arguments={"outcome": "unsupported", "user_message": "I can't do that."},
        )
        self.assertEqual(sdk.spans[0].tags["ai_report_reason"], "ai_rejected")

    def test_tool_arguments_drop_the_project_and_the_key(self) -> None:
        sdk = self._finish_turn(
            status_code=500,
            arguments={
                "outcome": "plan",
                "user_message": "Done. sk-supersecretkey123",
                "project_snapshot": "the whole song",
                "instructions": "hidden system prompt",
                "password": "hunter2",
            },
        )
        tool = sdk.spans[2].data["gen_ai.tool.call.arguments"]
        self.assertNotIn("the whole song", tool)
        self.assertNotIn("hidden system prompt", tool)
        self.assertNotIn("sk-supersecretkey123", tool)
        self.assertNotIn("hunter2", tool)
        self.assertIn("Done.", tool)

    def _finish_turn(
        self,
        *,
        status_code: int,
        elapsed_ms: int = 0,
        error_name: str = "",
        reason: str = "",
        arguments: dict | None = None,
    ) -> _Sdk:
        sdk = _Sdk()
        body = {
            "id": "resp_1",
            "model": "gpt-test",
            "output": [
                {
                    "type": "function_call",
                    "name": "submit_plan_v3",
                    "arguments": json.dumps(arguments or {"outcome": "plan", "user_message": "Done."}),
                }
            ],
        }
        token = ai_trace.bind_mixroom_ai_turn(
            user_id="user-1",
            conversation_id="assistant_chat_1",
            agent_name="Mixroom chat",
            user_text="Make it louder",
            ai_feature="ai_chat_v3",
        )
        try:
            with mock.patch.object(ai_trace, "sentry_sdk", sdk), mock.patch.object(
                ai_trace, "sentry_is_active", return_value=True
            ):
                ai_trace.record_openai_roundtrip(
                    request_model="gpt-test",
                    status_code=status_code,
                    response_body=json.dumps(body),
                    error_name=error_name,
                    elapsed_ms=elapsed_ms,
                )
                if reason:
                    ai_trace.note_ai_turn_reason(reason)
                ai_trace.finish_ai_turn()
        finally:
            ai_trace.reset_mixroom_ai_turn(token)
        return sdk

    def test_sampler_keeps_only_ai_chats(self) -> None:
        self.assertEqual(
            monitoring._ai_trace_sampler(
                {"transaction_context": {"op": "gen_ai.invoke_agent", "name": "invoke_agent Mixroom chat"}}
            ),
            1.0,
        )
        self.assertEqual(
            monitoring._ai_trace_sampler(
                {"transaction_context": {"op": "http.server", "name": "POST /v1/llm/v3/responses"}}
            ),
            0.0,
        )

    def test_v3_accepts_a_conversation_id_without_giving_it_to_the_model(self) -> None:
        from test_v3_server_contract import V3ServerContractTests

        context = V3ServerContractTests()._core_context()
        body = {
            "request_contract": "mixroom_v3_context_v2",
            "original_request": "Turn the drums down.",
            "conversation": [],
            "core_context": context,
            "plan_schema_version": "plan_v3_prototype_2",
            "supported_command_types": ["transport.restart"],
            "resource_refs_enabled": False,
            "conversation_session_id": "assistant_chat_1_abc",
        }
        validated = v3_server_contract.validate_context_request(
            body,
            raw_body_bytes=len(json.dumps(body).encode()),
        )
        self.assertNotIn("conversation_session_id", validated)

        body["conversation_session_id"] = "x" * 129
        with self.assertRaises(v3_server_contract.V3ContractError) as caught:
            v3_server_contract.validate_context_request(
                body,
                raw_body_bytes=len(json.dumps(body).encode()),
            )
        self.assertEqual(caught.exception.code, "v3_context_request_limit")


if __name__ == "__main__":
    unittest.main()
