from __future__ import annotations

import hashlib
import json
from typing import Any

GRANT_FIELDS = ("entity_id", "entity_type", "group_id", "user_id", "status", "role",
    "created_at", "updated_at", "updated_by_user_id", "invitation_id", "access_change_id")


def valid_direct_grant(grant, group_id, user_id):
    if not isinstance(grant, dict):
        return False
    pair = json.dumps([group_id, user_id], separators=(",", ":"))
    return (grant.get("entity_id") == "cloud_project_grant#" + hashlib.sha256(pair.encode()).hexdigest()
        and grant.get("entity_type") == "cloud_project_grant" and grant.get("group_id") == group_id
        and grant.get("user_id") == user_id and grant.get("role") in {"viewer", "editor"}
        and grant.get("status") in {"active", "revoked"}
        and all(isinstance(grant.get(k), str) and grant[k] for k in ("created_at", "updated_at")))


def valid_editor_grant(grant, group_id, user_id):
    """Validate a direct grant, including a retained publication's grant snapshot."""
    if not isinstance(grant, dict) or not all(
            isinstance(value, str) and value and value == value.strip()
            for value in (group_id, user_id)):
        return False
    pair = json.dumps([group_id, user_id], separators=(",", ":"))
    identity = "cloud_project_grant#" + hashlib.sha256(pair.encode()).hexdigest()
    return (grant.get("entity_id") == identity
        and grant.get("entity_type") == "cloud_project_grant"
        and grant.get("group_id") == group_id and grant.get("user_id") == user_id
        and grant.get("role") == "editor" and grant.get("status") == "active"
        and all(isinstance(grant.get(key), str) and grant[key]
                for key in ("created_at", "updated_at")))


def _text(value: Any) -> str:
    return value.strip() if isinstance(value, str) else ""


def resolve_cloud_project_group_access(
    user_id: str,
    group: dict[str, Any],
    grant: dict[str, Any] | None = None,
) -> dict[str, Any]:
    """Resolve trusted server records; a group ID or workspace role is not a grant.

    Link capabilities are deliberately not supported until link resolution and
    revocable downloads are implemented. Content publication readiness is a
    separate gate from these permissions.
    """
    caller = _text(user_id)
    group_id = _text(group.get("group_id"))
    owner = _text(group.get("owner_user_id"))
    status = group.get("status")
    role = "none"
    if (
        caller
        and group_id
        and owner
        and group.get("entity_type") == "cloud_project_group"
        and status in ("preparing", "active")
    ):
        if caller == owner:
            role = "owner"
        elif status == "active" and grant:
            if (
                grant.get("entity_type") == "cloud_project_grant"
                and _text(grant.get("group_id")) == group_id
                and _text(grant.get("user_id")) == caller
                and grant.get("status") == "active"
                and grant.get("role") in ("editor", "viewer")
            ):
                role = grant["role"]
    return {
        "role": role,
        "can_read": role != "none",
        "can_write": role in {"owner", "editor"},
        "can_delete": role == "owner",
        "can_manage_access": role == "owner",
    }
