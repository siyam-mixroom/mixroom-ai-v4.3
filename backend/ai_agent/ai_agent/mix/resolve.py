"""`mix_refine_v1` for POST /v1/ai/mix/resolve.

The learned models stay in llm_proxy's resolver. This module checks the
request, calls that resolver when it can be imported, and otherwise returns
the candidate actions unchanged so a missing ONNX bundle does not fail the mix.
"""
from __future__ import annotations

import sys
from importlib import import_module
from pathlib import Path
from types import EllipsisType
from typing import Any, Protocol

CONTRACT = "mix_refine_v1"


class MixResolveError(ValueError):
    pass


class Resolver(Protocol):
    def resolve(self, *, project: dict[str, Any], goal: dict[str, Any], actions: list[dict[str, Any]], strict: bool) -> dict[str, Any]: ...


def parse_request(body: Any) -> dict[str, Any]:
    if not isinstance(body, dict):
        raise MixResolveError("Request body must be an object.")
    project = body.get("project_state")
    if not isinstance(project, dict):
        project = body.get("project")
    goal = body.get("goal")
    actions = body.get("actions")
    strict = body.get("strict")
    version = str(body.get("mix_feature_contract_version") or body.get("feature_contract_version") or "").strip()
    if not isinstance(project, dict):
        raise MixResolveError("'project' must be an object.")
    if not isinstance(goal, dict):
        raise MixResolveError("'goal' must be an object.")
    if not isinstance(actions, list):
        raise MixResolveError("'actions' must be a list.")
    if not isinstance(strict, bool):
        raise MixResolveError("'strict' must be a boolean.")
    if version and version != CONTRACT:
        raise MixResolveError(f"mix_feature_contract_version_mismatch: expected {CONTRACT}, received {version}")
    normalized = []
    for raw in actions:
        if not isinstance(raw, dict):
            raise MixResolveError("Each action must be an object.")
        action_type = str(raw.get("type") or "").strip()
        data = raw.get("data")
        if not action_type:
            raise MixResolveError("Each action must include a non-empty type.")
        if not isinstance(data, dict):
            raise MixResolveError("Each action must include a data object.")
        normalized.append({"type": action_type, "data": dict(data)})
    return {"project": project, "goal": goal, "actions": normalized, "strict": strict}


def fallback(actions: list[dict[str, Any]], reason: str) -> dict[str, Any]:
    return {
        "actions": actions,
        "debug_entries": [],
        "fallback_used": True,
        "fallback_reason": reason,
        "observability": {"contract": CONTRACT, "source": "unavailable"},
    }


def llm_proxy_src() -> Path | None:
    for parent in Path(__file__).resolve().parents:
        for src in (parent / "backend" / "llm_proxy" / "src", parent / "llm_proxy" / "src"):
            if (src / "common" / "mix_resolve.py").is_file():
                return src
    return None


def load_resolver() -> Resolver | None:
    try:
        return import_module("common.mix_resolve").MixResolveService()
    except Exception:
        pass
    src = llm_proxy_src()
    if src is None:
        return None
    if str(src) not in sys.path:
        sys.path.insert(0, str(src))
    try:
        service = import_module("common.mix_resolve").MixResolveService
    except Exception:
        return None
    return service()


def resolve(body: Any, resolver: Resolver | None | EllipsisType = ...) -> dict[str, Any]:
    parsed = parse_request(body)
    service = load_resolver() if isinstance(resolver, EllipsisType) else resolver
    if service is None:
        return fallback(parsed["actions"], "model_unavailable")
    try:
        result = service.resolve(project=parsed["project"], goal=parsed["goal"], actions=parsed["actions"], strict=parsed["strict"])
    except Exception as exc:
        if exc.__class__.__name__ == "MixResolveValidationError":
            raise MixResolveError(str(exc)) from exc
        return fallback(parsed["actions"], "mix_refine_failed")
    result.setdefault("fallback_used", False)
    result.setdefault("fallback_reason", "")
    result.setdefault("debug_entries", [])
    result.setdefault("observability", {})
    return result
