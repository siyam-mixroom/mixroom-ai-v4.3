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


SCOPE_FIELDS = ("workspace_id", "organization_id")
WORKSPACE_FIELDS = ("entity_id", "entity_type", "workspace_id", "organization_id", "user_id", "status", "visibility", "default_project_privacy")
ORGANIZATION_FIELDS = ("entity_id", "entity_type", "organization_id", "owner_user_id", "status", "plan_code", "shared_workspace_enabled", "access_expires_at")
MEMBERSHIP_FIELDS = ("entity_id", "entity_type", "organization_id", "user_id", "role", "status", "access_expires_at")


def same_project_scope(left, right):
    if left.get("workspace_id") and left.get("workspace_id") == right.get("workspace_id"):
        return (not left.get("organization_id") or not right.get("organization_id")
            or left["organization_id"] == right["organization_id"])
    return all(left.get(key, "") == right.get(key, "") for key in SCOPE_FIELDS)


def workspace_project_access(repository, caller, project, group=None, grant=None, *, records=None):
    """Resolve current workspace policy and return transaction fences with access.

    Explicit grants cap ordinary membership rights. Administrators retain policy
    authority, but lifecycle read-only state always caps content writes.
    """
    from .access_period import access_period_active
    from .collaboration_repository import _org_allows_read, _org_allows_write, _workspace_allows_read, _workspace_allows_write, _WRITE_ACCESS_ROLES
    from .cloud_project_upload_sessions import snapshot_condition
    from .cloud_upload_errors import UploadDenied
    workspace_id = _text(project.get("workspace_id"))
    if not workspace_id:
        raise UploadDenied("ACCESS_DENIED", "A workspace project is required.")
    workspace = records["workspace"] if records is not None else repository._get_cloud_project_record(repository._entity_id("workspace", workspace_id))
    organization_id = _text(workspace.get("organization_id"))
    organization = records["organization"] if records is not None else repository._get_cloud_project_record(repository._entity_id("organization", organization_id)) if organization_id else {}
    membership = records["membership"] if records is not None else repository._get_cloud_project_record(repository._entity_id("membership", f"{organization_id}:{caller}")) if organization_id else {}
    if (not workspace or not organization
            or workspace.get("entity_id") != repository._entity_id("workspace", workspace_id)
            or workspace.get("entity_type") != "workspace" or workspace.get("workspace_id") != workspace_id
            or organization.get("entity_id") != repository._entity_id("organization", organization_id)
            or organization.get("entity_type") != "organization" or organization.get("organization_id") != organization_id
            or membership.get("entity_id") != repository._entity_id("membership", f"{organization_id}:{caller}")
            or membership.get("entity_type") != "membership" or project.get("organization_id") not in (None, "", organization_id)
            or (group is not None and (not same_project_scope(project, group)
                or group.get("organization_id") not in (None, "", organization_id)
                or not group.get("group_id") or group.get("entity_type") != "cloud_project_group"
                or group.get("entity_id") != repository._entity_id("cloud_project_group", group["group_id"])
                or group.get("status") not in {"preparing", "active"}
                or group.get("owner_user_id") != project.get("user_id")
                or group.get("user_id") != group.get("owner_user_id")))
            or membership.get("user_id") != caller or membership.get("organization_id") != organization_id
            or membership.get("status") != "active" or not access_period_active(membership)
            or not _org_allows_read(organization) or not _workspace_allows_read(workspace)
            or not repository._workspace_visible_to_user(workspace, organization=organization, user_id=caller)):
        raise UploadDenied("ACCESS_DENIED", "Workspace access is no longer available.")
    role = membership.get("role")
    owner = project.get("user_id") == caller
    admin = (workspace.get("user_id") == caller or role in {"owner", "admin", "manager"}
        or organization.get("owner_user_id") == caller
        or organization.get("plan_code") == "education" and role == "teacher")
    visible = repository._project_visible_to_user(project, workspace=workspace, user_id=caller)
    can_read = owner or admin or visible
    can_write = owner or role in _WRITE_ACCESS_ROLES
    effective_role = "owner" if owner else ("editor" if can_write else "viewer")
    if not owner and not admin and grant:
        if not valid_direct_grant(grant, group.get("group_id") if group else project.get("group_id"), caller):
            raise UploadDenied("ACCESS_DENIED", "Project access metadata is invalid.")
        can_read = grant.get("status") == "active"
        can_write = can_read and grant.get("role") == "editor"
        effective_role = grant.get("role") if can_read else "none"
    elif not can_read:
        effective_role = "none"
    writable = _org_allows_write(organization) and _workspace_allows_write(workspace)
    if admin and grant and valid_editor_grant(grant, group.get("group_id") if group else project.get("group_id"), caller):
        can_write = True
        effective_role = "editor"
    if not writable and not owner and can_read:
        effective_role = "viewer"
    checks = [{"ConditionCheck": {"TableName": repository._table.name,
        "Key": {"entity_id": record["entity_id"]}, **snapshot_condition(record, fields)}}
        for record, fields in ((workspace, WORKSPACE_FIELDS), (organization, ORGANIZATION_FIELDS), (membership, MEMBERSHIP_FIELDS))]
    return {"role": effective_role, "can_read": can_read, "can_write": can_read and can_write and writable,
        "can_delete": owner and writable, "can_manage_access": (owner or admin) and writable,
        "checks": checks, "workspace": workspace, "organization": organization, "membership": membership}
