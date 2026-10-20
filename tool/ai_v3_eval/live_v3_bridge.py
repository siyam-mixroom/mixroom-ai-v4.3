#!/usr/bin/env python3
"""Run the real V3 handler and OpenAI provider behind a gated loopback bridge.

Unlike local_v3_bridge.py, this tool makes billable OpenAI requests. It keeps
authentication, usage accounting, telemetry, and project data local. The
server refuses to start without an explicit live acknowledgement and enforces
an immutable request cap for each process.
"""

from __future__ import annotations

import argparse
import io
import json
import os
import sys
import time
import urllib.request
from contextlib import redirect_stdout
from datetime import datetime, timezone
from pathlib import Path
from typing import Any


ROOT = Path(__file__).resolve().parents[2]
PROXY_SRC = ROOT / "backend" / "llm_proxy" / "src"
TOOL_DIR = Path(__file__).resolve().parent
for path in (PROXY_SRC, TOOL_DIR):
    if str(path) not in sys.path:
        sys.path.insert(0, str(path))

from common import config as proxy_config  # noqa: E402
from common.llm_provider import get_provider as get_live_provider  # noqa: E402
from common.v3_reply_validator import interpret_decision  # noqa: E402
from handlers import api_responses  # noqa: E402
from handlers import api_responses_v3_rest  # noqa: E402
from analyze_v3_production_measurement import BACKEND_ALLOWED_FIELDS  # noqa: E402
from local_v3_bridge import (  # noqa: E402
    InMemoryUsageRepository,
    LocalV3BridgeHandler,
    LocalV3BridgeServer,
    _LambdaContext,
)
from measure_v3_live_provider import _load_configured_api_key  # noqa: E402


_MAX_REQUESTS = 60
_MAX_PROVIDER_TIMEOUT_SECONDS = 105
_LOCAL_MONITOR_EVENTS_URL = "http://127.0.0.1:8799/events"


def _usage_from_provider_response(response: dict[str, Any]) -> dict[str, int] | None:
    try:
        payload = json.loads(str(response.get("body") or ""))
    except (TypeError, ValueError):
        return None
    usage = payload.get("usage") if isinstance(payload, dict) else None
    if not isinstance(usage, dict):
        return None
    input_tokens = usage.get("input_tokens")
    output_tokens = usage.get("output_tokens")
    if not isinstance(input_tokens, int) or not isinstance(output_tokens, int):
        return None
    input_details = usage.get("input_tokens_details")
    output_details = usage.get("output_tokens_details")
    cached = (
        input_details.get("cached_tokens")
        if isinstance(input_details, dict)
        else 0
    )
    cache_write = (
        input_details.get("cache_write_tokens")
        if isinstance(input_details, dict)
        else 0
    )
    reasoning = (
        output_details.get("reasoning_tokens")
        if isinstance(output_details, dict)
        else 0
    )
    total = usage.get("total_tokens")
    return {
        "input_tokens": input_tokens,
        "output_tokens": output_tokens,
        "total_tokens": total if isinstance(total, int) else input_tokens + output_tokens,
        "cached_tokens": cached if isinstance(cached, int) else 0,
        "cache_write_tokens": cache_write if isinstance(cache_write, int) else 0,
        "reasoning_tokens": reasoning if isinstance(reasoning, int) else 0,
    }


def _add_usage(total: dict[str, int], usage: dict[str, int]) -> dict[str, int]:
    for key in (
        "input_tokens",
        "output_tokens",
        "total_tokens",
        "cached_tokens",
        "cache_write_tokens",
        "reasoning_tokens",
    ):
        total[key] = int(total.get(key) or 0) + int(usage.get(key) or 0)
    return total


def _split_decision_input(raw_input: str) -> tuple[str, str, list[str]]:
    user_prompt = ""
    customer_reply = ""
    question_options: list[str] = []
    marker = "CUSTOMER_REPLY_JSON:\n"
    if raw_input.startswith("USER_PROMPT:\n") and marker in raw_input:
        head, reply_json = raw_input.split(marker, 1)
        user_prompt = head.removeprefix("USER_PROMPT:\n").strip()
        try:
            reply = json.loads(reply_json)
        except (TypeError, ValueError):
            reply = None
        if isinstance(reply, dict):
            message = reply.get("user_message")
            if isinstance(message, str):
                customer_reply = message.strip()
            options = reply.get("question_options")
            if isinstance(options, list):
                question_options = [
                    option.strip()
                    for option in options
                    if isinstance(option, str) and option.strip()
                ]
    return user_prompt, customer_reply, question_options


def _tool_name(request_body: dict[str, Any]) -> str:
    tools = request_body.get("tools")
    if isinstance(tools, list) and tools and isinstance(tools[0], dict):
        return str(tools[0].get("name") or "")
    return ""


def _draft_from_reply_request(request_body: dict[str, Any]) -> dict[str, Any] | None:
    messages = request_body.get("messages")
    if not isinstance(messages, list):
        return None
    for message in messages:
        content = message.get("content") if isinstance(message, dict) else None
        if not isinstance(content, list):
            continue
        for block in content:
            text = block.get("text") if isinstance(block, dict) else None
            if not isinstance(text, str) or not text.startswith("DRAFT_REPLY_JSON:\n"):
                continue
            try:
                draft = json.loads(text.split("\n", 1)[1])
            except (IndexError, TypeError, ValueError):
                return None
            if not isinstance(draft, dict):
                return None
            return {
                "outcome": draft.get("outcome"),
                "user_message": draft.get("user_message"),
            }
    return None


def _reply_check_result(response: dict[str, Any]) -> dict[str, Any] | None:
    try:
        payload = json.loads(str(response.get("body") or ""))
    except (TypeError, ValueError):
        return None
    output = payload.get("output") if isinstance(payload, dict) else None
    if not isinstance(output, list):
        return None
    for item in output:
        if (
            not isinstance(item, dict)
            or item.get("type") != "function_call"
            or item.get("name") != "submit_reply_check"
        ):
            continue
        raw_arguments = item.get("arguments")
        try:
            arguments = (
                json.loads(raw_arguments)
                if isinstance(raw_arguments, str)
                else raw_arguments
            )
        except (TypeError, ValueError):
            return None
        if not isinstance(arguments, dict):
            return None
        return {
            "satisfied": arguments.get("satisfied") is True,
            "outcome": arguments.get("outcome"),
            "user_message": arguments.get("user_message"),
        }
    return None


def _usage_fields(usage: dict[str, int] | None) -> dict[str, Any] | None:
    if usage is None:
        return None
    return {
        "input_tokens": usage.get("input_tokens", 0),
        "output_tokens": usage.get("output_tokens", 0),
        "total_tokens": usage.get("total_tokens", 0),
        "input_tokens_details": {
            "cached_tokens": usage.get("cached_tokens", 0),
            "cache_write_tokens": usage.get("cache_write_tokens", 0),
        },
        "output_tokens_details": {
            "reasoning_tokens": usage.get("reasoning_tokens", 0),
        },
    }


def _post_monitor_event(event: dict[str, Any]) -> None:
    request = urllib.request.Request(
        _LOCAL_MONITOR_EVENTS_URL,
        data=json.dumps(event).encode("utf-8"),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(request, timeout=1) as response:
            response.read()
    except Exception:
        return


def _publish_local_monitor(provider: "CountingLiveProvider", raw_body: str) -> None:
    """Tell the local monitor page about each OpenAI call.

    The app never receives the prompts or token counts. This stays on this
    computer and never changes the plan returned to the app.
    """
    if not provider.calls:
        return
    try:
        incoming = json.loads(raw_body)
    except (TypeError, ValueError):
        incoming = None
    prompt_trace_id = (
        str(incoming.get("prompt_trace_id") or "").strip()
        if isinstance(incoming, dict)
        else ""
    )
    if not prompt_trace_id:
        return
    for call in provider.calls:
        kind = {
            "reply_check": "reply_check",
            "decision": "language_decision",
        }.get(call["role"], "provider_response")
        fields: dict[str, Any] = {
            "prompt_trace_id": prompt_trace_id,
            "elapsed_ms": call["elapsed_ms"],
            "model": call["model"],
            "call_role": call["role"],
        }
        if call.get("round"):
            fields["round"] = call["round"]
        if call.get("verdict"):
            fields["verdict"] = call["verdict"]
        if call.get("probabilities"):
            fields["probabilities"] = call["probabilities"]
        if call.get("input_excerpt"):
            fields["input_excerpt"] = call["input_excerpt"]
        if call.get("decision_request"):
            fields["decision_request"] = call["decision_request"]
        if call.get("decision_response"):
            fields["decision_response"] = call["decision_response"]
        if call["system_prompt"]:
            fields["system_prompt"] = call["system_prompt"]
        usage = _usage_fields(call["usage"])
        if usage is not None:
            fields["usage"] = usage
        if call["result"] is not None:
            fields["result"] = call["result"]
        if call.get("draft") is not None:
            fields["draft"] = call["draft"]
        if call["status_code"] >= 300:
            fields["http_status"] = call["status_code"]
        _post_monitor_event(
            {
                "run_id": f"provider-{prompt_trace_id}",
                "kind": kind,
                "at": datetime.now(timezone.utc).isoformat(),
                "mono_ms": call["elapsed_ms"],
                "fields": fields,
            }
        )


class CountingLiveProvider:
    """Count calls while delegating unchanged requests to the real provider."""

    name = "openai"

    def __init__(self) -> None:
        self._provider = get_live_provider("openai")
        self.attempt_count = 0
        self.timeout_seconds: list[int] = []
        self.request_body_bytes: list[int] = []
        self.last_rejection: dict[str, Any] | None = None
        self.last_exception: dict[str, str] | None = None
        self.system_prompt = ""
        self.model = ""
        self.elapsed_ms = 0
        self.usage: dict[str, int] | None = None
        self.calls: list[dict[str, Any]] = []

    def forward_request(
        self,
        *,
        api_key: str,
        request_body: dict[str, Any],
        timeout_seconds: int,
    ) -> dict[str, Any]:
        self.attempt_count += 1
        self.timeout_seconds.append(timeout_seconds)
        self.request_body_bytes.append(
            len(
                json.dumps(
                    request_body,
                    ensure_ascii=False,
                    separators=(",", ":"),
                    sort_keys=True,
                ).encode("utf-8")
            )
        )
        try:
            response = self._provider.forward_request(
                api_key=api_key,
                request_body=request_body,
                timeout_seconds=timeout_seconds,
            )
        except Exception as error:
            self.last_exception = {
                "exception_type": type(error).__name__,
                "cause_type": type(error.__cause__).__name__
                if error.__cause__ is not None
                else "",
                "context_type": type(error.__context__).__name__
                if error.__context__ is not None
                else "",
            }
            raise
        status_code = int(response.get("statusCode") or 500)
        if not 200 <= status_code < 300:
            error_type = ""
            error_code = ""
            error_param = ""
            try:
                payload = json.loads(str(response.get("body") or "{}"))
                error = payload.get("error") if isinstance(payload, dict) else None
                if isinstance(error, dict):
                    error_type = str(error.get("type") or "")
                    error_code = str(error.get("code") or "")
                    error_param = str(error.get("param") or "")
            except (TypeError, ValueError):
                pass
            self.last_rejection = {
                "status_code": status_code,
                "error_type": error_type,
                "error_code": error_code,
                "error_param": error_param,
            }
            self._record_call(request_body, response, ok=False)
            return response
        self._record_call(request_body, response, ok=True)
        return response

    def forward_decision(
        self,
        *,
        api_key: str,
        request_body: dict[str, Any],
        timeout_seconds: int,
    ) -> dict[str, Any]:
        self.attempt_count += 1
        self.timeout_seconds.append(timeout_seconds)
        started_at = time.perf_counter()
        try:
            response = self._provider.forward_decision(
                api_key=api_key,
                request_body=request_body,
                timeout_seconds=timeout_seconds,
            )
        except Exception as error:
            self.last_exception = {
                "exception_type": type(error).__name__,
                "cause_type": type(error.__cause__).__name__
                if error.__cause__ is not None
                else "",
                "context_type": type(error.__context__).__name__
                if error.__context__ is not None
                else "",
            }
            self._record_decision(
                request_body,
                {},
                ok=False,
                elapsed_ms=int((time.perf_counter() - started_at) * 1000),
            )
            raise
        elapsed_ms = int((time.perf_counter() - started_at) * 1000)
        observability = response.get("observability")
        if isinstance(observability, dict) and isinstance(
            observability.get("provider_roundtrip_ms"), int
        ):
            elapsed_ms = observability["provider_roundtrip_ms"]
        status_code = int(response.get("statusCode") or 500)
        self._record_decision(
            request_body,
            response,
            ok=200 <= status_code < 300,
            elapsed_ms=elapsed_ms,
        )
        return response

    def _record_decision(
        self,
        request_body: dict[str, Any],
        response: dict[str, Any],
        *,
        ok: bool,
        elapsed_ms: int,
    ) -> None:
        model = request_body.get("model")
        model_name = model.strip() if isinstance(model, str) else ""
        usage = _usage_from_provider_response(response) if ok else None
        if usage is not None:
            if self.usage is None:
                self.usage = dict(usage)
            else:
                _add_usage(self.usage, usage)
        questions = request_body.get("questions")
        asked_unsupported = isinstance(questions, list) and any(
            isinstance(question, dict)
            and question.get("name") == "unsupported_has_next_step"
            for question in questions
        )
        probabilities: dict[str, float] = {}
        verdict = "failed"
        decision_payload = None
        if ok:
            try:
                decision_payload = json.loads(str(response.get("body") or ""))
            except (TypeError, ValueError):
                decision_payload = None
            payload = decision_payload
            if isinstance(payload, dict):
                answers = payload.get("answers")
                if isinstance(answers, list):
                    for answer in answers:
                        if (
                            isinstance(answer, dict)
                            and isinstance(answer.get("name"), str)
                            and isinstance(answer.get("probability"), (int, float))
                            and not isinstance(answer.get("probability"), bool)
                        ):
                            probabilities[answer["name"]] = float(answer["probability"])
                interpreted = interpret_decision(
                    payload,
                    require_unsupported_next_step=asked_unsupported,
                )
                if interpreted["failed"]:
                    verdict = "failed"
                elif interpreted["matched"]:
                    verdict = "match"
                elif interpreted["needs_translation"]:
                    verdict = "translate"
                else:
                    verdict = "unsure"
        raw_input = str(request_body.get("input") or "").strip()
        user_prompt, customer_reply, question_options = _split_decision_input(raw_input)
        question_rows = []
        if isinstance(questions, list):
            for question in questions:
                if not isinstance(question, dict):
                    continue
                instructions = str(question.get("instructions") or "").strip()
                name = str(question.get("name") or "").strip()
                if name or instructions:
                    question_rows.append(
                        {"name": name, "instructions": instructions}
                    )
        answer_rows = []
        if isinstance(decision_payload, dict):
            answers = decision_payload.get("answers")
            if isinstance(answers, list):
                for answer in answers:
                    if not isinstance(answer, dict):
                        continue
                    answer_rows.append(
                        {
                            "name": answer.get("name"),
                            "type": answer.get("type"),
                            "probability": answer.get("probability"),
                        }
                    )
        self.calls.append(
            {
                "role": "decision",
                "system_prompt": "",
                "model": model_name,
                "elapsed_ms": elapsed_ms,
                "usage": dict(usage) if usage is not None else None,
                "result": None,
                "draft": None,
                "status_code": int(response.get("statusCode") or 500),
                "round": sum(1 for call in self.calls if call["role"] == "decision") + 1,
                "verdict": verdict,
                "probabilities": probabilities,
                "input_excerpt": raw_input[:400],
                "decision_request": {
                    "model": model_name,
                    "user_prompt": user_prompt,
                    "customer_reply": customer_reply,
                    "question_options": question_options,
                    "questions": question_rows,
                },
                "decision_response": {"answers": answer_rows, "verdict": verdict},
            }
        )

    def _record_call(
        self,
        request_body: dict[str, Any],
        response: dict[str, Any],
        *,
        ok: bool,
    ) -> None:
        instructions = request_body.get("instructions")
        system_prompt = instructions.strip() if isinstance(instructions, str) else ""
        model = request_body.get("model")
        model_name = model.strip() if isinstance(model, str) else ""
        elapsed_ms = 0
        observability = response.get("observability")
        if isinstance(observability, dict):
            elapsed = observability.get("provider_roundtrip_ms")
            if isinstance(elapsed, int):
                elapsed_ms = elapsed
                self.elapsed_ms += elapsed
        usage = _usage_from_provider_response(response) if ok else None
        recorded_usage = dict(usage) if usage is not None else None
        if usage is not None:
            if self.usage is None:
                self.usage = dict(usage)
            else:
                _add_usage(self.usage, usage)
        role = "reply_check" if _tool_name(request_body) == "submit_reply_check" else "planner"
        if role == "planner" and system_prompt and not self.system_prompt:
            self.system_prompt = system_prompt
        if model_name:
            self.model = model_name
        self.calls.append(
            {
                "role": role,
                "system_prompt": system_prompt,
                "model": model_name or self.model,
                "elapsed_ms": elapsed_ms,
                "usage": recorded_usage,
                "result": _reply_check_result(response) if role == "reply_check" and ok else None,
                "draft": _draft_from_reply_request(request_body) if role == "reply_check" else None,
                "status_code": int(response.get("statusCode") or 500),
            }
        )


class LiveLocalBackend:
    """Invoke the real handler with only external state seams replaced."""

    scenario = "live_provider"
    transport_mode = "long"
    provider_timeout_seconds = _MAX_PROVIDER_TIMEOUT_SECONDS
    lambda_timeout_seconds = 115

    def __init__(self, *, api_key: str) -> None:
        if not api_key.strip():
            raise ValueError("A non-empty API key is required.")
        self._api_key = api_key
        self.pitch_repair_counts = dict(selected=0, applied=0, ineligible=0, failure=0)
        self.usage = InMemoryUsageRepository()
        self.providers: list[CountingLiveProvider] = []

    def invoke(
        self,
        raw_body: str,
        *,
        request_number: int,
    ) -> tuple[dict[str, Any], dict[str, Any]]:
        provider = CountingLiveProvider()
        self.providers.append(provider)
        claims = {
            "iss": proxy_config.APP_AUTH_ISSUER,
            "aud": proxy_config.APP_AUTH_AUDIENCE,
            "sub": "local-v3-language-eval-user",
            "sid": "local-v3-language-eval-session",
            "token_use": "access",
        }
        request_id = f"local-live-language-{request_number}"
        event = {
            "resource": "/v1/llm/v3/responses",
            "path": "/v1/llm/v3/responses",
            "httpMethod": "POST",
            "requestContext": {
                "requestId": request_id,
                "httpMethod": "POST",
                "authorizer": {"claims": claims},
            },
            "headers": {"Authorization": "Bearer local-live-eval-token"},
            "body": raw_body,
            "isBase64Encoded": False,
        }
        replacements: dict[str, Any] = {
            "_usage_repo": self.usage,
            "get_provider": lambda _name: provider,
            "_load_api_key": lambda _name="openai": self._api_key,
            "get_ai_feature_runtime": lambda _feature, fallback_model: {
                "model": fallback_model,
                "source": "local_live_eval",
            },
            "capture_event": lambda *args, **kwargs: None,
            "capture_exception": lambda *args, **kwargs: None,
        }
        originals = {name: getattr(api_responses, name) for name in replacements}
        environment = {
            "AI_V3_ENABLED": "true",
            "AI_V3_SERVER_CONTRACT_ENABLED": "true",
            "AI_V3_LEGACY_CLIENT_CONTRACT_ENABLED": "false",
            "AI_V3_TIMEOUT_SECONDS": str(_MAX_PROVIDER_TIMEOUT_SECONDS),
            "AI_V3_MAX_PROVIDER_TIMEOUT_SECONDS": str(
                _MAX_PROVIDER_TIMEOUT_SECONDS
            ),
            "AI_V3_MODEL": "gpt-5.6-luna",
            "AI_V3_DECISION_MODEL": "gpt-6-luna",
            "LLM_PROVIDER": "openai",
        }
        original_environment = {key: os.environ.get(key) for key in environment}
        output = io.StringIO()
        try:
            for name, replacement in replacements.items():
                setattr(api_responses, name, replacement)
            os.environ.update(environment)
            with redirect_stdout(output):
                response = api_responses_v3_rest.handler(
                    event,
                    _LambdaContext(self.lambda_timeout_seconds),
                )
        finally:
            for name, original in originals.items():
                setattr(api_responses, name, original)
            for key, original in original_environment.items():
                if original is None:
                    os.environ.pop(key, None)
                else:
                    os.environ[key] = original
            _publish_local_monitor(provider, raw_body)

        log_lines = output.getvalue().strip().splitlines()
        if not log_lines:
            raise RuntimeError("The local handler produced no final structured log.")
        final_log = json.loads(log_lines[-1])
        for key in self.pitch_repair_counts:
            self.pitch_repair_counts[key] += bool(final_log.get(f"v3_pitch_repair_{key}"))
        safe_measurement = {
            key: value
            for key, value in final_log.items()
            if key in BACKEND_ALLOWED_FIELDS and key not in {"@ptr", "prompt_trace_id"}
        }
        safe_measurement["@timestamp"] = datetime.now(timezone.utc).isoformat()
        print(
            json.dumps(
                {"message": "Local live V3 backend measurement", **safe_measurement},
                sort_keys=True,
            ),
            flush=True,
        )
        if provider.last_rejection is not None:
            print(
                json.dumps(
                    {
                        "message": "Local live provider rejected request",
                        **provider.last_rejection,
                    },
                    sort_keys=True,
                ),
                flush=True,
            )
        if provider.last_exception is not None:
            print(
                json.dumps(
                    {
                        "message": "Local live provider raised exception",
                        **provider.last_exception,
                    },
                    sort_keys=True,
                ),
                flush=True,
            )
        return response, safe_measurement


class CappedLiveServer(LocalV3BridgeServer):
    def __init__(self, *args: Any, max_requests: int, **kwargs: Any) -> None:
        super().__init__(*args, **kwargs)
        self.max_requests = max_requests


class CappedLiveHandler(LocalV3BridgeHandler):
    server: CappedLiveServer

    def do_GET(self) -> None:  # noqa: N802
        if self.path == "/_local/health":
            self._write_json(
                200,
                {
                    "ok": True,
                    "network_mode": "loopback_only",
                    "provider_mode": "live_openai",
                    "request_count": len(self.server.measurements),
                    "max_requests": self.server.max_requests,
                    "provider_attempt_count": sum(
                        provider.attempt_count
                        for provider in self.server.backend.providers
                    ),
                    "pitch_repair_counts": self.server.backend.pitch_repair_counts,
                },
            )
            return
        super().do_GET()

    def do_POST(self) -> None:  # noqa: N802
        if len(self.server.measurements) >= self.server.max_requests:
            self._write_json(429, {"error": "local_live_request_cap_reached"})
            return
        super().do_POST()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--execute-live",
        action="store_true",
        help="Acknowledge billable OpenAI requests from the local app.",
    )
    parser.add_argument("--port", type=int, default=8766)
    parser.add_argument("--max-requests", type=int, required=True)
    args = parser.parse_args()
    if not args.execute_live:
        parser.error("refusing live requests without --execute-live")
    if not 1 <= args.max_requests <= _MAX_REQUESTS:
        parser.error(f"--max-requests must be between 1 and {_MAX_REQUESTS}")
    if not 1 <= args.port <= 65_535:
        parser.error("--port must be between 1 and 65535")

    if not os.environ.get("SSL_CERT_FILE"):
        try:
            import certifi

            ca_bundle = Path(certifi.where())
            if ca_bundle.is_file():
                os.environ["SSL_CERT_FILE"] = str(ca_bundle)
        except ImportError:
            pass

    api_key = _load_configured_api_key()
    if not api_key:
        parser.error("No OpenAI API key is configured.")
    backend = LiveLocalBackend(api_key=api_key)
    del api_key
    server = CappedLiveServer(
        ("127.0.0.1", args.port),
        CappedLiveHandler,
        backend=backend,
        max_requests=args.max_requests,
    )
    print(
        json.dumps(
            {
                "message": "Local live V3 bridge ready",
                "url": f"http://127.0.0.1:{server.server_port}",
                "provider_mode": "live_openai",
                "max_requests": args.max_requests,
                "external_calls": ["OpenAI"],
                "persistent_external_writes": False,
            },
            sort_keys=True,
        ),
        flush=True,
    )
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
