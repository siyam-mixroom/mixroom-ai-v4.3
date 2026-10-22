from __future__ import annotations

import os
import re
from typing import Any, Dict

from . import config

try:
    import sentry_sdk
    from sentry_sdk.integrations.aws_lambda import AwsLambdaIntegration
except ModuleNotFoundError:  # pragma: no cover - local dev/test fallback
    sentry_sdk = None
    AwsLambdaIntegration = None

_initialized = False
_service_name = ""
_SENSITIVE_HEADERS = {
    "authorization",
    "cookie",
    "proxy-authorization",
    "set-cookie",
    "x-amz-security-token",
    "x-amz-token",
    "x-api-key",
    "x-auth-token",
    "x-csrf-token",
    "x-signature",
}
_SENSITIVE_CONTEXT_KEYS = {
    "access_token",
    "api_key",
    "apikey",
    "authorization",
    "billing_key",
    "body",
    "card",
    "cookie",
    "cookies",
    "core_context",
    "cvv",
    "email",
    "headers",
    "id_token",
    "image_data",
    "imagedata",
    "input",
    "instructions",
    "password",
    "project_snapshot",
    "prompt",
    "refresh_token",
    "request_body",
    "response_body",
    "secret",
    "token",
}
_SECRET_TEXT = re.compile(
    r"sk-[A-Za-z0-9_\-]{8,}"
    r"|AKIA[0-9A-Z]{16}"
    r"|(?i:bearer\s+[A-Za-z0-9._\-+/=]{8,})"
    r"|(?i:(?:api[_-]?key|password|secret|token|authorization)\s*[:=]\s*\S+)"
)


def sentry_is_active() -> bool:
    return _initialized and sentry_sdk is not None


def _production_lambda() -> bool:
    return (
        config.ENVIRONMENT == "prod"
        and bool(os.environ.get("AWS_LAMBDA_FUNCTION_NAME", "").strip())
        and bool(config.SENTRY_DSN)
    )


def _release_name(service_name: str) -> str:
    configured = os.environ.get("SENTRY_RELEASE", "").strip()
    return (configured or service_name)[:200]


def _ai_trace_sampler(sampling_context: Dict[str, Any]) -> float:
    """Keep normal API traffic unsampled. AI chats are opened only when we send one."""
    transaction_context: Any = {}
    if isinstance(sampling_context, dict):
        transaction_context = sampling_context.get("transaction_context") or {}
    if isinstance(transaction_context, dict):
        operation = str(transaction_context.get("op") or "")
        name = str(transaction_context.get("name") or "")
    else:
        operation = str(getattr(transaction_context, "op", "") or "")
        name = str(getattr(transaction_context, "name", "") or "")
    if operation == "gen_ai.invoke_agent" or name.startswith("invoke_agent"):
        return 1.0
    return 0.0


def init_sentry(service_name: str) -> None:
    global _initialized, _service_name
    if _initialized:
        return
    if sentry_sdk is None or not _production_lambda():
        return

    _service_name = service_name.strip() or "mixroom-llm-proxy"
    integrations = []
    if AwsLambdaIntegration is not None:
        integrations.append(AwsLambdaIntegration(timeout_warning=True))
    try:
        sentry_sdk.init(
            dsn=config.SENTRY_DSN,
            environment="prod",
            release=_release_name(_service_name),
            server_name=_service_name,
            send_default_pii=False,
            include_local_variables=False,
            max_request_body_size="never",
            traces_sample_rate=0.0,
            traces_sampler=_ai_trace_sampler,
            profiles_sample_rate=0.0,
            integrations=integrations,
            before_send=_before_send,
            before_send_transaction=_before_send_transaction,
        )
    except Exception:
        return
    _initialized = True


def bind_account_id(user_id: str) -> None:
    """Attach the account id for this invocation, or clear a stale one."""
    if sentry_sdk is None or not sentry_is_active():
        return
    safe_id = str(user_id or "").strip()[:128]
    sentry_sdk.set_user({"id": safe_id} if safe_id else None)


def bind_account(event: Any) -> None:
    bind_account_id(account_id_from_event(event))


def account_id_from_event(event: Any) -> str:
    if not isinstance(event, dict):
        return ""
    request_context = event.get("requestContext") or {}
    if not isinstance(request_context, dict):
        return ""
    authorizer = request_context.get("authorizer") or {}
    if not isinstance(authorizer, dict):
        return ""
    jwt_data = authorizer.get("jwt") or {}
    claims = jwt_data.get("claims") if isinstance(jwt_data, dict) else None
    if not isinstance(claims, dict) or not claims:
        claims = authorizer.get("claims")
    if not isinstance(claims, dict):
        return ""
    return str(claims.get("sub") or "").strip()[:128]


def capture_exception(
    error: BaseException,
    *,
    context: Dict[str, Any] | None = None,
    tags: Dict[str, str] | None = None,
    request_context: Dict[str, Any] | None = None,
) -> None:
    if sentry_sdk is None or not sentry_is_active():
        return

    merged = context if context is not None else request_context
    safe_context = _public_context(merged)
    user_id = ""
    if isinstance(merged, dict):
        user_id = str(merged.get("user_id") or "").strip()[:128]

    with sentry_sdk.push_scope() as scope:
        if _service_name:
            scope.set_tag("server_name", _service_name)
        for key, value in (tags or {}).items():
            if value:
                scope.set_tag(str(key)[:64], str(value)[:200])
        if safe_context:
            scope.set_context("mixroom", safe_context)
        if user_id:
            scope.set_user({"id": user_id})
        sentry_sdk.capture_exception(error)


def _before_send(event: Any, _hint: Any) -> Any:
    if not isinstance(event, dict):
        return None
    try:
        _stamp_server(event)
        _scrub_request(event)
        _scrub_frames(event)
        _scrub_exception_text(event)
        _scrub_breadcrumbs(event)
        _scrub_tags(event)
        _scrub_mapping(event.get("extra"))
        contexts = event.get("contexts")
        if isinstance(contexts, dict) and isinstance(contexts.get("mixroom"), dict):
            contexts["mixroom"] = _public_context(contexts["mixroom"])
        _keep_account_id_only(event)
    except Exception:
        return None
    return event


def _before_send_transaction(event: Any, _hint: Any) -> Any:
    """Keep the chat text, but drop request secrets before a trace is sent."""
    if not isinstance(event, dict):
        return None
    try:
        _stamp_server(event)
        _scrub_request(event)
        _scrub_tags(event)
        _redact_strings(event.get("spans"))
        _redact_strings(event.get("contexts"))
        _keep_account_id_only(event)
    except Exception:
        return None
    return event


def _stamp_server(event: Dict[str, Any]) -> None:
    if not _service_name:
        return
    tags = event.get("tags")
    if not isinstance(tags, dict):
        tags = {}
        event["tags"] = tags
    tags["server_name"] = _service_name


def _scrub_request(event: Dict[str, Any]) -> None:
    request = event.get("request")
    if not isinstance(request, dict):
        return
    request.pop("data", None)
    request.pop("cookies", None)
    request.pop("query_string", None)
    url = request.get("url")
    if isinstance(url, str):
        request["url"] = _redact_text(url.split("?", 1)[0].split("#", 1)[0])
    headers = request.get("headers")
    if not isinstance(headers, dict):
        return
    for key in list(headers):
        if str(key).lower() in _SENSITIVE_HEADERS:
            headers.pop(key, None)


def _scrub_exception_text(event: Dict[str, Any]) -> None:
    exception = event.get("exception")
    if not isinstance(exception, dict):
        return
    for value in exception.get("values") or []:
        if isinstance(value, dict) and isinstance(value.get("value"), str):
            value["value"] = _redact_text(value["value"])


def _scrub_breadcrumbs(event: Dict[str, Any]) -> None:
    crumbs = event.get("breadcrumbs")
    values = crumbs.get("values") if isinstance(crumbs, dict) else None
    if not isinstance(values, list):
        return
    for crumb in values:
        if not isinstance(crumb, dict):
            continue
        if isinstance(crumb.get("message"), str):
            crumb["message"] = _redact_text(crumb["message"])
        data = crumb.get("data")
        if isinstance(data, dict):
            _scrub_mapping(data)
            for key, value in list(data.items()):
                if not isinstance(value, str):
                    continue
                if str(key).lower() in {"url", "request_url"}:
                    value = value.split("?", 1)[0].split("#", 1)[0]
                data[key] = _redact_text(value)


def _scrub_tags(event: Dict[str, Any]) -> None:
    tags = event.get("tags")
    if not isinstance(tags, dict):
        return
    for key in list(tags):
        if str(key).lower() in _SENSITIVE_CONTEXT_KEYS:
            tags.pop(key, None)
            continue
        value = tags.get(key)
        if isinstance(value, str):
            tags[key] = _redact_text(value)[:200]


def _redact_text(value: str) -> str:
    return _SECRET_TEXT.sub("[redacted]", value)


def _redact_strings(value: Any) -> Any:
    if isinstance(value, str):
        return _redact_text(value)
    if isinstance(value, dict):
        for key in list(value):
            if str(key).lower() in _SENSITIVE_CONTEXT_KEYS:
                value.pop(key, None)
            else:
                value[key] = _redact_strings(value[key])
        return value
    if isinstance(value, list):
        for index, item in enumerate(value):
            value[index] = _redact_strings(item)
    return value


def _scrub_frames(event: Dict[str, Any]) -> None:
    exception = event.get("exception")
    if not isinstance(exception, dict):
        return
    for value in exception.get("values") or []:
        if not isinstance(value, dict):
            continue
        stacktrace = value.get("stacktrace") or {}
        if not isinstance(stacktrace, dict):
            continue
        for frame in stacktrace.get("frames") or []:
            if isinstance(frame, dict):
                frame.pop("vars", None)


def _scrub_mapping(value: Any) -> None:
    if not isinstance(value, dict):
        return
    for key in list(value):
        if str(key).lower() in _SENSITIVE_CONTEXT_KEYS:
            value.pop(key, None)


def _keep_account_id_only(event: Dict[str, Any]) -> None:
    user = event.get("user")
    if not isinstance(user, dict):
        return
    user_id = str(user.get("id") or "").strip()[:128]
    if user_id:
        event["user"] = {"id": user_id}
    else:
        event.pop("user", None)


def _public_context(context: Dict[str, Any] | None) -> Dict[str, Any]:
    if not isinstance(context, dict):
        return {}
    safe: Dict[str, Any] = {}
    for key, value in context.items():
        name = str(key).strip()
        if not name or name.lower() in _SENSITIVE_CONTEXT_KEYS:
            continue
        if isinstance(value, bool) or isinstance(value, int):
            safe[name] = value
        elif isinstance(value, float) and value == value:
            safe[name] = value
        elif isinstance(value, str):
            text = value.strip()
            if text:
                safe[name] = text[:200]
    return safe
