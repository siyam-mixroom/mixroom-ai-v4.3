"""Private, text-only suggestions using the existing authenticated AI allowance."""
from __future__ import annotations

import base64
import json
import os
import time

from common import config
from common.ai_limits import (apply_server_output_token_cap, calculate_credit_cost,
    calculate_token_cost, estimate_reserved_tokens, get_feature_base_cost,
    get_prompt_limits, get_user_tier)
from common.ai_runtime_config import get_ai_feature_runtime
from common.auth import extract_user_id_from_event, json_response, unauthorized
from common.comment_assistance import (AssistanceError, INSTRUCTIONS, TRANSLATION_INSTRUCTIONS, REQUEST_BYTES,
    suggestion_text, validate_request)
from common.llm_contract import normalize_openai_compatible_request
from common.llm_provider import (AnthropicMessagesProvider, GeminiGenerateContentProvider,
    get_provider, is_upstream_timeout_error)
from common.secrets import get_configured_secret_string, parse_json_or_text
from common.usage_repository import AiUsageRepository

_usage_repo = AiUsageRepository()


class _AssistanceAnthropic(AnthropicMessagesProvider):
    def _normalize_success_payload(self, payload):
        if payload.get("stop_reason") != "end_turn":
            raise AssistanceError("invalid_provider_response", 502)
        return super()._normalize_success_payload(payload)


class _AssistanceGemini(GeminiGenerateContentProvider):
    def _normalize_success_payload(self, payload):
        candidates = payload.get("candidates")
        if (not isinstance(candidates, list) or len(candidates) != 1
                or not isinstance(candidates[0], dict) or candidates[0].get("finishReason") != "STOP"):
            raise AssistanceError("invalid_provider_response", 502)
        return super()._normalize_success_payload(payload)


def _text_provider(provider):
    # Shared normalization drops completion markers. Check them for assistance
    # before conversion, without changing existing chat/provider behavior.
    if isinstance(provider, AnthropicMessagesProvider):
        return _AssistanceAnthropic()
    if isinstance(provider, GeminiGenerateContentProvider):
        return _AssistanceGemini()
    return provider


def _api_key(provider):
    keys = {
        "claude": ("LLM_API_KEY", "ANTHROPIC_API_KEY", "CLAUDE_API_KEY", "api_key"),
        "gemini": ("LLM_API_KEY", "GOOGLE_API_KEY", "GEMINI_API_KEY", "api_key"),
    }.get(provider, ("LLM_API_KEY", "OPENAI_API_KEY", "api_key"))
    direct = next((os.environ[k].strip() for k in keys[:-1] if os.environ.get(k, "").strip()), "")
    if direct:
        return direct
    value = parse_json_or_text(get_configured_secret_string(
        parameter_name=os.environ.get("LLM_API_KEY_PARAMETER_NAME") or os.environ.get("OPENAI_API_KEY_PARAMETER_NAME", ""),
        secret_arn=os.environ.get("LLM_API_KEY_SECRET_ARN") or os.environ.get("OPENAI_API_KEY_SECRET_ARN", ""),
        label="LLM API key"))
    if isinstance(value, str):
        return value.strip()
    if isinstance(value, dict):
        candidates = [value.get(k) for k in keys]
        if not any(candidates):
            candidates = [v for k, v in value.items() if k.endswith("_API_KEY")]
        if not any(candidates) and len(value) == 1:
            candidates = list(value.values())
        return next((v.strip() for v in candidates if isinstance(v, str) and v.strip()), "")
    return ""


def _deadline(context):
    remaining = getattr(context, "get_remaining_time_in_millis", None)
    return min(20, max(0, int(remaining() / 1000) - 2)) if callable(remaining) else 20


def _error(code, status):
    return json_response(status, {"error": {"code": code, "message": "Comment assistance could not complete."}})


def handler(event, context):
    started = time.perf_counter()
    user_id = extract_user_id_from_event(event)
    if not user_id:
        return unauthorized()
    method = ((event.get("requestContext") or {}).get("http") or {}).get("method") or event.get("httpMethod", "POST")
    if method != "POST":
        return _error("method_not_allowed", 405)
    try:
        raw = event.get("body") or ""
        if not isinstance(raw, str):
            raise AssistanceError()
        if len(raw.encode("utf-8")) > (REQUEST_BYTES * 4 // 3 + 8 if event.get("isBase64Encoded") else REQUEST_BYTES):
            raise AssistanceError("request_too_large", 413)
        if event.get("isBase64Encoded"):
            raw = base64.b64decode(raw, validate=True).decode("utf-8")
        if len(raw.encode("utf-8")) > REQUEST_BYTES:
            raise AssistanceError("request_too_large", 413)
        body = validate_request(json.loads(raw))
    except AssistanceError as error:
        return _error(error.code, error.status)
    except (ValueError, TypeError, UnicodeError):
        return _error("invalid_request", 400)

    request_id = body["request_id"]
    reservation = None
    settled = False
    tier, model, provider_name = "", "", ""
    reserved_tokens = reserved_credits = 0
    status, code = 500, "assistance_unavailable"
    prompt_tokens = completion_tokens = total_tokens = credits = 0

    def quota():
        try:
            return _usage_repo.get_prompt_limit_status(user_id, subscription_tier=tier,
                daily_prompt_limit=limits["daily_prompts"], weekly_prompt_limit=limits["weekly_prompts"])
        except Exception:
            return None

    def settlement_args():
        return dict(subscription_tier=tier, reserved_credits=reserved_credits,
            reserved_tokens=reserved_tokens, reserved_prompts=1,
            reserved_quota_prompts=reservation.reserved_quota_prompts,
            reserved_grant_prompts=reservation.reserved_grant_prompts)

    try:
        user = _usage_repo.load_user_context(user_id)
        tier = get_user_tier(user)
        limits = get_prompt_limits(tier, user.get("limit_overrides"))
        runtime = get_ai_feature_runtime("ai_chat", fallback_model=config.AI_RUNTIME_DEFAULT_MODEL)
        model = runtime["model"]
        provider = _text_provider(get_provider(os.environ.get("LLM_PROVIDER") or os.environ.get("OPENAI_PROVIDER") or "openai"))
        provider_name = provider.name
        key = _api_key(provider_name)
        if not key:
            raise AssistanceError("assistance_unavailable", 503)
        request = normalize_openai_compatible_request({
            "model": model, "instructions": TRANSLATION_INSTRUCTIONS if body["task"] == "translate" else INSTRUCTIONS,
            "input": [{"role": "user", "content": json.dumps(body, ensure_ascii=False, allow_nan=False)}],
            "max_output_tokens": min(2048, runtime.get("max_output_tokens") or 2048),
            "store": False,
            **({"reasoning": runtime["reasoning"]} if runtime.get("reasoning") else {}),
        }, default_model=model)
        apply_server_output_token_cap(request)
        if _deadline(context) <= 0:
            raise AssistanceError("assistance_timeout", 504)
        reserved_tokens = estimate_reserved_tokens(request)
        reserved_credits = get_feature_base_cost("ai_chat") + calculate_token_cost(reserved_tokens)
        reservation = _usage_repo.reserve_usage(user_id, subscription_tier=tier,
            reserved_credits=reserved_credits, reserved_tokens=reserved_tokens, reserved_prompts=1,
            daily_credit_limit=0, monthly_token_limit=0,
            daily_prompt_limit=limits["daily_prompts"], weekly_prompt_limit=limits["weekly_prompts"])
        if not reservation.allowed:
            reservation = None
            status, code = 429, "ai_usage_limit_hit"
            result = {"error": {"code": code, "message": "AI prompt allowance reached."}}
            remaining = quota()
            if remaining is not None:
                result["prompt_rate_limit"] = remaining
            return json_response(status, result)
        timeout = _deadline(context)
        if timeout <= 0:
            raise AssistanceError("assistance_timeout", 504)
        # Exactly one provider attempt. No conversation creation or tool routing.
        response = provider.forward_request(api_key=key, request_body=request, timeout_seconds=timeout)
        upstream = response.get("statusCode")
        if not isinstance(upstream, int) or not 200 <= upstream < 300:
            raise AssistanceError("assistance_timeout" if upstream in {408, 504} else "assistance_unavailable",
                                  504 if upstream in {408, 504} else 502)
        payload = response.get("body")
        if not isinstance(payload, str) or len(payload.encode("utf-8")) > 256 * 1024:
            raise AssistanceError("invalid_provider_response", 502)
        try:
            payload = json.loads(payload)
        except (ValueError, TypeError):
            raise AssistanceError("invalid_provider_response", 502) from None
        text = suggestion_text(payload)
        usage = payload.get("usage") or {}
        for field in ("input_tokens", "output_tokens", "total_tokens"):
            value = usage.get(field, 0) if isinstance(usage, dict) else None
            if type(value) is not int or not 0 <= value <= 9007199254740991:
                raise AssistanceError("invalid_provider_response", 502)
        prompt_tokens, completion_tokens = usage.get("input_tokens", 0), usage.get("output_tokens", 0)
        total_tokens = max(usage.get("total_tokens", 0), prompt_tokens + completion_tokens)
        credits = calculate_credit_cost(feature="ai_chat", promptTokens=prompt_tokens, completionTokens=completion_tokens)
        # Mark settlement before calling the repository: a failed settlement is
        # retained as a reservation, never refunded after a possibly committed write.
        settled = True
        try:
            _usage_repo.finalize_usage(user_id, **settlement_args(), actual_credits=credits,
                actual_tokens=total_tokens, actual_prompts=1)
        except Exception:
            print(json.dumps({"route": "comment_assistance", "request_id": request_id, "code": "usage_settlement_failed"}))
        result = {"schema_version": 1, "task": body["task"], "request_id": request_id, "text": text}
        remaining = quota()
        if remaining is not None:
            result["prompt_rate_limit"] = remaining
        status, code = 200, ""
        return json_response(200, result)
    except AssistanceError as error:
        status, code = error.status, error.code
    except Exception as error:
        status, code = (504, "assistance_timeout") if is_upstream_timeout_error(error) else (503, "assistance_unavailable")
    finally:
        if reservation is not None and not settled:
            try:
                _usage_repo.release_usage(user_id, **settlement_args())
            except Exception:
                print(json.dumps({"route": "comment_assistance", "request_id": request_id, "code": "usage_release_failed"}))
        try:
            _usage_repo.log_usage_event(user_id=user_id, prompt_trace_id=request_id,
                feature="ai_chat", model=model, provider=provider_name,
                prompt_tokens=prompt_tokens, completion_tokens=completion_tokens,
                total_tokens=total_tokens, credits_charged=credits if status == 200 else 0,
                status="ok" if status == 200 else "error", error_code=code,
                proxy_handler_ms_total=int((time.perf_counter() - started) * 1000))
        except Exception:
            pass
        print(json.dumps({"route": "comment_assistance", "request_id": request_id,
            "status_code": status, "code": code, "duration_ms": int((time.perf_counter() - started) * 1000)}))
    return _error(code, status)
