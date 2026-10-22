from __future__ import annotations

import json
import re
from contextvars import ContextVar, Token
from typing import Any

from common.monitoring import _redact_strings, _redact_text, sentry_is_active

try:
    import sentry_sdk
except ModuleNotFoundError:  # pragma: no cover - local dev/test fallback
    sentry_sdk = None

try:
    from sentry_sdk.tracing import SpanStatus
except Exception:  # pragma: no cover - optional with the SDK
    SpanStatus = None

_MAX_TEXT_CHARS = 8000
_MAX_TOOLS = 8
_SLOW_MODEL_MS = 10_000
_REPORT_REASONS = (
    "failed",
    "max_repair",
    "slow",
    "server_rejected_plan",
    "ai_rejected",
)
_UNSAFE_CONVERSATION_CHARS = re.compile(r"[^A-Za-z0-9_-]")
_turn: ContextVar[dict[str, Any] | None] = ContextVar(
    "mixroom_ai_turn",
    default=None,
)


def sanitize_conversation_id(value: str) -> str:
    """Keep the id in the shape Sentry uses to group a conversation."""
    return _UNSAFE_CONVERSATION_CHARS.sub("", (value or "").strip())[:128]


def agent_name_for_feature(feature: str) -> str:
    if "video" in (feature or "").strip().lower():
        return "Mixroom video"
    return "Mixroom chat"


def user_text_from_request(*, v3_request: Any, body: Any) -> str:
    if isinstance(v3_request, dict):
        text = str(v3_request.get("original_request") or "").strip()
        if text:
            return _clip(text)
    if isinstance(body, dict):
        text = str(body.get("user_text") or body.get("original_request") or "").strip()
        if text:
            return _clip(text)
    return ""


def bind_mixroom_ai_turn(
    *,
    user_id: str,
    conversation_id: str,
    agent_name: str,
    user_text: str,
    ai_feature: str,
) -> Token[dict[str, Any] | None]:
    if _turn.get() is not None:
        finish_ai_turn()
    safe_id = sanitize_conversation_id(conversation_id) or "mixroom_chat"
    return _turn.set(
        {
            "user_id": (user_id or "").strip()[:128],
            "conversation_id": safe_id,
            "agent_name": (agent_name or "Mixroom chat").strip() or "Mixroom chat",
            "user_text": _clip(_redact_text(user_text)),
            "ai_feature": (ai_feature or "").strip()[:64],
            "roundtrips": [],
            "reasons": [],
        }
    )


def reset_mixroom_ai_turn(token: Token[dict[str, Any] | None] | None) -> None:
    finish_ai_turn()
    if token is None:
        return
    try:
        _turn.reset(token)
    except Exception:
        _turn.set(None)


def note_ai_turn_reason(reason: str) -> None:
    """Remember why this chat may be worth sending. Ignored until a turn is bound."""
    turn = _turn.get()
    if turn is None:
        return
    _remember(turn.setdefault("reasons", []), reason)


def record_openai_roundtrip(
    *,
    request_model: str,
    status_code: int,
    response_body: str,
    error_name: str = "",
    elapsed_ms: int = 0,
) -> None:
    """Hold one OpenAI Responses call until the request finishes.

    A normal short success is dropped. No-op until Sentry is initialized.
    """
    if sentry_sdk is None or not sentry_is_active():
        return
    turn = _turn.get()
    if turn is None:
        return

    payload = _parse_object(response_body)
    usage = payload.get("usage") if isinstance(payload.get("usage"), dict) else {}
    tools = _tool_calls(payload)
    try:
        measured_ms = max(0, int(elapsed_ms))
    except (TypeError, ValueError):
        measured_ms = 0
    turn.setdefault("roundtrips", []).append(
        {
            "request_model": request_model,
            "status_code": status_code,
            "error_name": error_name,
            "elapsed_ms": measured_ms,
            "response_model": str(payload.get("model") or request_model or "").strip(),
            "response_id": str(payload.get("id") or ""),
            "usage": usage,
            "tools": tools,
            "assistant_text": _assistant_text(
                payload,
                tools=tools,
                error_name=error_name,
                status_code=status_code,
                response_body=response_body,
            ),
            "failed": bool(error_name) or status_code >= 400,
        }
    )


def finish_ai_turn() -> None:
    """Send the held chat when it is a problem, then clear it."""
    turn = _turn.get()
    if turn is None:
        return
    try:
        if sentry_sdk is not None and sentry_is_active():
            reasons = _report_reasons(turn)
            if reasons:
                _send_turn(turn, reasons)
    finally:
        _turn.set(None)


def _report_reasons(turn: dict[str, Any]) -> list[str]:
    reasons: list[str] = []
    for reason in turn.get("reasons") or []:
        _remember(reasons, str(reason))
    roundtrips = turn.get("roundtrips") or []
    if any(item.get("failed") for item in roundtrips):
        _remember(reasons, "failed")
    elapsed_ms = sum(int(item.get("elapsed_ms") or 0) for item in roundtrips)
    if elapsed_ms >= _SLOW_MODEL_MS:
        _remember(reasons, "slow")
    if any(_tool_outcome_is(item.get("tools") or [], "unsupported") for item in roundtrips):
        _remember(reasons, "ai_rejected")
    return [reason for reason in _REPORT_REASONS if reason in reasons]


def _remember(reasons: list[str], reason: str) -> None:
    if reason in _REPORT_REASONS and reason not in reasons:
        reasons.append(reason)


def _tool_outcome_is(tools: list[dict[str, str]], outcome: str) -> bool:
    for tool in tools:
        try:
            parsed = json.loads(tool.get("arguments") or "")
        except json.JSONDecodeError:
            continue
        if isinstance(parsed, dict) and parsed.get("outcome") == outcome:
            return True
    return False


def _send_turn(turn: dict[str, Any], reasons: list[str]) -> None:
    agent_name = turn.get("agent_name") or "Mixroom chat"
    conversation_id = turn.get("conversation_id") or "mixroom_chat"
    user_id = turn.get("user_id") or ""
    if user_id:
        sentry_sdk.set_user({"id": user_id})
    roundtrips = list(turn.get("roundtrips") or [])
    last = roundtrips[-1] if roundtrips else {}
    request_model = str(last.get("request_model") or "")

    with sentry_sdk.start_transaction(
        op="gen_ai.invoke_agent",
        name=f"invoke_agent {agent_name}",
    ) as transaction:
        _set(transaction, "gen_ai.operation.name", "invoke_agent")
        _set(transaction, "gen_ai.agent.name", agent_name)
        _set(transaction, "gen_ai.provider.name", "openai")
        _set(transaction, "gen_ai.conversation.id", conversation_id)
        _set(transaction, "gen_ai.request.model", request_model)
        _set(
            transaction,
            "gen_ai.input.messages",
            _message_json("user", turn.get("user_text") or "(no user text)"),
        )
        if last.get("assistant_text"):
            _set(
                transaction,
                "gen_ai.output.messages",
                _message_json("assistant", str(last.get("assistant_text") or "")),
            )
        if turn.get("ai_feature"):
            _tag(transaction, "ai_feature", turn["ai_feature"])
        _tag(transaction, "ai_report_reason", ",".join(reasons))
        if "failed" in reasons or "server_rejected_plan" in reasons:
            _mark_error(transaction)

        for item in roundtrips:
            failed = bool(item.get("failed"))
            response_model = str(item.get("response_model") or "")
            with sentry_sdk.start_span(
                op="gen_ai.responses",
                name=f"responses {response_model or 'openai'}",
            ) as span:
                _set(span, "gen_ai.operation.name", "responses")
                _set(span, "gen_ai.agent.name", agent_name)
                _set(span, "gen_ai.provider.name", "openai")
                _set(span, "gen_ai.conversation.id", conversation_id)
                _set(span, "gen_ai.request.model", str(item.get("request_model") or ""))
                _set(span, "gen_ai.response.model", response_model)
                _set(span, "gen_ai.response.id", str(item.get("response_id") or ""))
                _set_usage(span, item.get("usage") if isinstance(item.get("usage"), dict) else {})
                _set(
                    span,
                    "gen_ai.output.messages",
                    _message_json("assistant", str(item.get("assistant_text") or "")),
                )
                if failed:
                    _mark_error(span)
                    _set(
                        span,
                        "gen_ai.response.error",
                        str(item.get("error_name") or item.get("status_code") or ""),
                    )
                for tool in item.get("tools") or []:
                    with sentry_sdk.start_span(
                        op="gen_ai.execute_tool",
                        name=f"execute_tool {tool['name']}",
                    ) as tool_span:
                        _set(tool_span, "gen_ai.operation.name", "execute_tool")
                        _set(tool_span, "gen_ai.tool.name", tool["name"])
                        _set(tool_span, "gen_ai.tool.call.arguments", tool["arguments"])
                        _set(tool_span, "gen_ai.conversation.id", conversation_id)


def _set_usage(span: Any, usage: dict[str, Any]) -> None:
    input_tokens = _as_int(usage.get("input_tokens"))
    output_tokens = _as_int(usage.get("output_tokens"))
    total_tokens = _as_int(usage.get("total_tokens"))
    if total_tokens is None and input_tokens is not None and output_tokens is not None:
        total_tokens = input_tokens + output_tokens
    _set(span, "gen_ai.usage.input_tokens", input_tokens)
    _set(span, "gen_ai.usage.output_tokens", output_tokens)
    _set(span, "gen_ai.usage.total_tokens", total_tokens)

    input_details = usage.get("input_tokens_details")
    if isinstance(input_details, dict):
        _set(
            span,
            "gen_ai.usage.input_tokens.cached",
            _as_int(input_details.get("cached_tokens")),
        )
    output_details = usage.get("output_tokens_details")
    if isinstance(output_details, dict):
        _set(
            span,
            "gen_ai.usage.output_tokens.reasoning",
            _as_int(output_details.get("reasoning_tokens")),
        )


def _tool_calls(payload: dict[str, Any]) -> list[dict[str, str]]:
    output = payload.get("output")
    if not isinstance(output, list):
        return []
    tools: list[dict[str, str]] = []
    for item in output:
        if not isinstance(item, dict) or item.get("type") != "function_call":
            continue
        name = str(item.get("name") or "").strip()
        if not name:
            continue
        arguments = item.get("arguments")
        if isinstance(arguments, str):
            rendered = arguments
        else:
            rendered = json.dumps(arguments if arguments is not None else {}, ensure_ascii=False)
        tools.append({"name": name[:128], "arguments": _scrub_tool_arguments(rendered)})
        if len(tools) >= _MAX_TOOLS:
            break
    return tools


def _scrub_tool_arguments(arguments: str) -> str:
    """Drop project data and secrets hidden inside a tool's JSON."""
    try:
        parsed = json.loads(arguments)
    except json.JSONDecodeError:
        return _clip(_redact_text(arguments))
    cleaned = _redact_strings(parsed)
    if isinstance(cleaned, (dict, list)):
        rendered = json.dumps(cleaned, ensure_ascii=False)
    else:
        rendered = "" if cleaned is None else str(cleaned)
    return _clip(_redact_text(rendered))


def _assistant_text(
    payload: dict[str, Any],
    *,
    tools: list[dict[str, str]],
    error_name: str,
    status_code: int,
    response_body: str,
) -> str:
    if error_name:
        return f"The model call failed ({error_name})."
    if status_code >= 400:
        return _error_text(payload, response_body, status_code)

    parts: list[str] = []
    output = payload.get("output")
    if isinstance(output, list):
        for item in output:
            if not isinstance(item, dict) or item.get("type") != "message":
                continue
            content = item.get("content")
            if not isinstance(content, list):
                continue
            for block in content:
                if not isinstance(block, dict):
                    continue
                text = block.get("text")
                if isinstance(text, str) and text.strip():
                    parts.append(text.strip())
    if parts:
        return _clip("\n".join(parts))

    for tool in tools:
        preview = _message_from_tool_arguments(tool["arguments"])
        if preview:
            return _clip(preview)
    if tools:
        names = ", ".join(tool["name"] for tool in tools)
        return f"Called {names}."
    return "(The model did not return any text.)"


def _message_from_tool_arguments(arguments: str) -> str:
    try:
        parsed = json.loads(arguments)
    except json.JSONDecodeError:
        return ""
    if not isinstance(parsed, dict):
        return ""
    for key in ("user_message", "message", "reply"):
        value = parsed.get(key)
        if isinstance(value, str) and value.strip():
            return value.strip()
    return ""


def _error_text(payload: dict[str, Any], response_body: str, status_code: int) -> str:
    error = payload.get("error")
    if isinstance(error, dict):
        message = str(error.get("message") or "").strip()
        if message:
            return _clip(message, 500)
    if isinstance(error, str) and error.strip():
        return _clip(error.strip(), 500)
    if response_body.strip():
        return _clip(response_body.strip(), 500)
    return f"The model call failed (HTTP {status_code})."


def _message_json(role: str, text: str) -> str:
    return json.dumps(
        [
            {
                "role": role,
                "parts": [{"type": "text", "content": text or ""}],
            }
        ],
        ensure_ascii=False,
    )


def _parse_object(raw: str) -> dict[str, Any]:
    if not raw:
        return {}
    try:
        parsed = json.loads(raw)
    except json.JSONDecodeError:
        return {}
    return parsed if isinstance(parsed, dict) else {}


def _as_int(value: Any) -> int | None:
    if isinstance(value, bool) or value is None:
        return None
    if isinstance(value, int):
        return value
    if isinstance(value, float) and value.is_integer():
        return int(value)
    return None


def _clip(value: str, limit: int = _MAX_TEXT_CHARS) -> str:
    text = value or ""
    if len(text) <= limit:
        return text
    return text[: limit - 1] + "…"


def _set(span: Any, key: str, value: Any) -> None:
    if value is None or value == "":
        return
    setter = getattr(span, "set_data", None)
    if callable(setter):
        setter(key, value)


def _tag(span: Any, key: str, value: str) -> None:
    setter = getattr(span, "set_tag", None)
    if callable(setter) and value:
        setter(key, value)


def _mark_error(span: Any) -> None:
    if SpanStatus is None:
        return
    setter = getattr(span, "set_status", None)
    if callable(setter):
        setter(SpanStatus.INTERNAL_ERROR)
