"""Personal cloud policy shared by the legacy API and internal accounting."""
from __future__ import annotations

from .billing_catalog import merge_capabilities, merge_limits
from .models import (
    entitlement_capabilities_for_status, entitlement_limits_for_status,
    free_entitlement, normalize_plan_code, status_has_active_access,
    subscription_effective_status,
)


def personal_cloud_entitlement(user_id, billing, catalog, *, strict=False):
    raw = (billing.get_entitlement(user_id, consistent_read=True) if strict
           else billing.get_entitlement(user_id))
    if not raw:
        raw = free_entitlement(user_id=user_id).to_dict()
        # Quota reads must never overwrite a concurrently provisioned plan.
        if not strict:
            billing.put_entitlement(raw)
    status = subscription_effective_status(raw)
    active = status_has_active_access(status)
    code = normalize_plan_code(raw.get("plan_code") or raw.get("tier") or "free") if active else "free"
    plans = (catalog.get_catalog(strict=True) if strict else catalog.get_catalog()).get("plans") or []
    plan = next((p for p in plans if str(p.get("code") or "").strip().lower() == code), {})
    if str(plan.get("group") or "").strip().lower() in {"team", "enterprise", "education"}:
        code = "free"
        plan = next((p for p in plans if str(p.get("code") or "").strip().lower() == code), {})
    capabilities = entitlement_capabilities_for_status(code, status)
    limits = entitlement_limits_for_status(code, status)
    if active:
        overrides = raw.get("limit_overrides")
        if not isinstance(overrides, dict):
            overrides = raw.get("limits") if raw.get("limits_are_overrides") is True else {}
        capabilities = merge_capabilities(plan.get("capabilities") or {}, capabilities,
                                         raw.get("capabilities") if isinstance(raw.get("capabilities"), dict) else {})
        limits = merge_limits(plan.get("limits") or {}, limits,
                              overrides if isinstance(overrides, dict) else {})
    return {"plan_code": plan.get("code") or code, "capabilities": capabilities, "limits": limits}


def project_limit(value):
    if isinstance(value, bool):
        return int(value)
    if isinstance(value, (int, float)):
        return int(value)
    normalized = str(value or "").strip().lower()
    if not normalized or normalized == "custom":
        return None
    try:
        return int(float(normalized))
    except ValueError:
        return None


def storage_limit_bytes(limits):
    raw = limits.get("storage_gb")
    if str(raw or "").strip().lower() == "custom":
        return None
    try:
        gb = float(raw)
    except (TypeError, ValueError):
        return 0
    return int(max(0.0, gb) * 1024 * 1024 * 1024)
