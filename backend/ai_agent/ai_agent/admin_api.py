"""Admin limits, prompt grants, and per-role runtime overrides (PLAN.md §3.9).

Local development accepts any signed session. Everywhere else the editor's
email must be on ADMIN_EDITOR_EMAILS.
"""
from __future__ import annotations

from typing import Any

ROLES = ("agent", "summarizer", "goal_planner", "composer")
LIMIT_FIELDS = ("ai_prompts_daily", "ai_prompts_weekly", "ai_goal_runs_daily", "goal_budget_usd")


class AdminError(ValueError):
    pass


def editor_emails(raw: str) -> set[str]:
    return {part.strip().lower() for part in raw.split(",") if part.strip()}


def editor_allowed(email: str | None, allowlist: set[str], *, local: bool) -> bool:
    if local:
        return True
    return bool(email) and email.strip().lower() in allowlist


def clean_limit_patch(body: dict[str, Any]) -> dict[str, Any]:
    """Accept the agent field names and the admin site's free-tier prompt fields."""
    patch: dict[str, Any] = {}
    if "free_daily_prompt_limit" in body:
        patch["ai_prompts_daily"] = body["free_daily_prompt_limit"]
    if "free_weekly_prompt_limit" in body:
        patch["ai_prompts_weekly"] = body["free_weekly_prompt_limit"]
    for field in LIMIT_FIELDS:
        if field in body:
            patch[field] = body[field]
    tier = str(body.get("tier") or "free")
    if not patch:
        raise AdminError("No limit fields to update.")
    for key, value in patch.items():
        if key == "goal_budget_usd":
            if not isinstance(value, (int, float)) or value < 0:
                raise AdminError("goal_budget_usd must be a non-negative number.")
        elif value is not None and (not isinstance(value, int) or isinstance(value, bool) or value < 0):
            raise AdminError(f"{key} must be a non-negative integer or null.")
    return {"tier": tier, "patch": patch}


def grant_count(raw: Any) -> int:
    if isinstance(raw, bool) or not isinstance(raw, int) or not 1 <= raw <= 10_000:
        raise AdminError("prompt_count must be an integer from 1 to 10000.")
    return raw


def runtime_patch(body: dict[str, Any]) -> dict[str, Any]:
    role = str(body.get("role") or body.get("feature") or "").strip()
    if role not in ROLES:
        raise AdminError(f"role must be one of {', '.join(ROLES)}.")
    value = {
        "role": role,
        "model_override": str(body.get("model_override") or "").strip(),
        "system_prompt_override": str(body.get("system_prompt_override") or ""),
        "max_output_tokens_override": _optional_int(body.get("max_output_tokens_override"), "max_output_tokens_override"),
        "temperature_override": _optional_float(body.get("temperature_override"), "temperature_override"),
        "reasoning_effort_override": str(body.get("reasoning_effort_override") or "").strip(),
        "prompt_cache_retention_override": str(body.get("prompt_cache_retention_override") or "").strip(),
    }
    return value


def runtime_feature(role: str, stored: dict[str, Any] | None) -> dict[str, Any]:
    stored = stored or {}
    return {
        "feature": role,
        "source": "remote" if stored else "default",
        "model_override": stored.get("model_override") or "",
        "system_prompt_override": stored.get("system_prompt_override") or "",
        "max_output_tokens_override": stored.get("max_output_tokens_override"),
        "temperature_override": stored.get("temperature_override"),
        "reasoning_effort_override": stored.get("reasoning_effort_override") or "",
        "prompt_cache_retention_override": stored.get("prompt_cache_retention_override") or "",
        "default_runtime": {},
        "updated_by_email": stored.get("updated_by_email") or "",
    }


def _optional_int(raw: Any, name: str) -> int | None:
    if raw is None or raw == "":
        return None
    if isinstance(raw, bool) or not isinstance(raw, int):
        if isinstance(raw, str) and raw.strip().isdigit():
            return int(raw.strip())
        raise AdminError(f"{name} must be an integer.")
    return raw


def _optional_float(raw: Any, name: str) -> float | None:
    if raw is None or raw == "":
        return None
    if isinstance(raw, bool) or not isinstance(raw, (int, float, str)):
        raise AdminError(f"{name} must be a number.")
    try:
        return float(raw)
    except (TypeError, ValueError) as exc:
        raise AdminError(f"{name} must be a number.") from exc
