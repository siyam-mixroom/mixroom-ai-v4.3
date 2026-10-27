"""Read-authorized annotations, independent of music-write capabilities."""
from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timezone

from . import config
from .access_period import access_period_active, parse_access_expiry
from .cloud_project_links import locator_id, matches
from .cloud_project_downloads import DownloadError
from .cloud_project_permissions import (
    resolve_cloud_project_group_access, valid_direct_grant, GRANT_FIELDS,
    workspace_project_access, same_project_scope,
)
from .cloud_upload_errors import UploadDenied
from .cloud_project_upload_sessions import snapshot_condition
from .collaboration_repository import _org_allows_read, _workspace_allows_read
from .project_comments_contract import CommentError, digest, identifier

PROJECT_FIELDS = ("entity_id", "entity_type", "project_id", "user_id", "created_at", "status",
                  "group_id", "member_kind", "workspace_id", "organization_id", "visibility")
GROUP_FIELDS = ("entity_id", "entity_type", "group_id", "owner_user_id", "user_id", "original_project_id",
                "status", "access_version", "workspace_id", "organization_id", "family_version", "content_version",
                "default_project_id", "share_link_enabled", "share_link_generation", "share_link_hash", "general_access")
WORKSPACE_FIELDS = ("entity_id", "entity_type", "workspace_id", "organization_id", "user_id", "status",
                    "visibility", "default_project_privacy")
ORGANIZATION_FIELDS = ("entity_id", "entity_type", "organization_id", "status", "plan_code",
                       "shared_workspace_enabled", "access_expires_at", "owner_user_id")
MEMBERSHIP_FIELDS = ("entity_id", "entity_type", "organization_id", "user_id", "role", "status", "access_expires_at")
ACCOUNT_FIELDS = ("user_id", "status", "deleted_at")


def denied():
    raise CommentError(403, "COMMENT_ACCESS_DENIED", "You no longer have access to this project's comments.")


def unavailable():
    raise CommentError(404, "COMMENT_PROJECT_NOT_FOUND", "This cloud project is unavailable.")


@dataclass
class CommentAccessContext:
    canonical_project_id: str
    project_id: str
    scope: str
    binding: dict
    can_moderate: bool
    can_import: bool
    checks: list
    fingerprint: str
    valid_until: datetime | None = None
    group_id: str | None = None

    def check_time(self):
        if self.valid_until is not None and datetime.now(timezone.utc) >= self.valid_until:
            denied()


class ProjectCommentAccess:
    def __init__(self, repository, accounts):
        self.repository, self.accounts = repository, accounts
        self.table = repository._table
        if self.table is None or accounts._auth_accounts is None or accounts._auth_sessions is None:
            raise CommentError(503, "COMMENTS_UNAVAILABLE", "Comments are unavailable. Please retry.")

    @staticmethod
    def _routing(project):
        return tuple(project.get(key) for key in ("group_id", "workspace_id", "organization_id"))

    def resolve(self, caller, session_id, project_id, *, share_token=None):
        caller = identifier(caller, "account")
        session_id = identifier(session_id, "session")
        project_id = identifier(project_id, "project")
        for _ in range(3):
            link_error = None
            discovery = self.repository.get_cloud_project(project_id)
            if not discovery:
                unavailable()
            group_id, workspace_id = discovery.get("group_id"), discovery.get("workspace_id")
            organization_id = discovery.get("organization_id")
            workspace = self.repository._get_cloud_project_record("workspace#" + workspace_id) if workspace_id else {}
            organization_id = organization_id or workspace.get("organization_id")
            # All authorization records are base-table reads in one snapshot.
            references = [("project", self.table, {"entity_id": "cloud_project#" + project_id}),
                ("account", self.accounts._auth_accounts, {"user_id": caller}),
                ("session", self.accounts._auth_sessions, {"session_id": session_id})]
            if group_id:
                references.extend([("group", self.table, {"entity_id": "cloud_project_group#" + group_id}),
                    ("grant", self.table, {"entity_id": self.repository._cloud_project_grant_entity_id(group_id, caller)})])
                if share_token is not None:
                    try:
                        references.append(("link", self.table, {"entity_id": locator_id(share_token)}))
                    except DownloadError as exc:
                        link_error = exc  # A broken/stale link cannot cancel an independent direct grant.
            if workspace_id:
                if not organization_id:
                    unavailable()
                references.extend([("workspace", self.table, {"entity_id": "workspace#" + workspace_id}),
                    ("organization", self.table, {"entity_id": "organization#" + organization_id}),
                    ("membership", self.table, {"entity_id": "membership#" + organization_id + ":" + caller})])
            response = self.table.meta.client.transact_get_items(TransactItems=[
                {"Get": {"TableName": table.name, "Key": key}} for _, table, key in references])
            rows = response.get("Responses", [])
            if len(rows) != len(references):
                raise CommentError(503, "COMMENTS_UNAVAILABLE", "Project access is unavailable. Please retry.")
            records = {name: row.get("Item") or {} for (name, _, _), row in zip(references, rows)}
            project = records["project"]
            if self._routing(project) != self._routing(discovery):
                continue
            if workspace_id and records["workspace"].get("organization_id") != workspace.get("organization_id"):
                continue
            account, session = records["account"], records["session"]
            if (account.get("user_id") != caller or account.get("status", "active") != "active"
                    or account.get("deleted_at") or session.get("user_id") != caller):
                raise CommentError(401, "AUTHENTICATION_REQUIRED", "Sign in again to access comments.")
            if (project.get("entity_id") != "cloud_project#" + project_id
                    or project.get("entity_type") != "cloud_project" or project.get("project_id") != project_id
                    or project.get("status") != "active" or not isinstance(project.get("user_id"), str)
                    or not project["user_id"]):
                unavailable()
            canonical, scope, moderate = project_id, "personal", False
            expiries = []
            binding = {"owner_user_id": project["user_id"]}
            fields = {"project": PROJECT_FIELDS, "account": ACCOUNT_FIELDS, "session": tuple(session)}
            if group_id:
                group, grant = records["group"], records["grant"]
                original = group.get("original_project_id")
                if (not same_project_scope(project, group)
                        or group.get("entity_id") != "cloud_project_group#" + group_id
                        or group.get("entity_type") != "cloud_project_group" or group.get("group_id") != group_id
                        or group.get("owner_user_id") != project["user_id"] or group.get("user_id") != project["user_id"]
                        or not isinstance(original, str) or not original
                        or project.get("member_kind", "original") not in {"original", "frozen"}
                        or project.get("member_kind", "original") == "original" and project_id != original
                        or project.get("member_kind") == "frozen" and group.get("family_version") != 1):
                    unavailable()
                identifier(original, "Original project")
                if caller != project["user_id"] and not config.CLOUD_PROJECT_SHARING_ENABLED:
                    denied()
                if grant and not valid_direct_grant(grant, group_id, caller):
                    denied()
                if workspace_id:
                    try:
                        access = workspace_project_access(self.repository, caller, project, group, grant,
                            records={name: records[name] for name in ("workspace", "organization", "membership")})
                    except UploadDenied:
                        denied()
                    fields.update(workspace=WORKSPACE_FIELDS, organization=ORGANIZATION_FIELDS,
                        membership=MEMBERSHIP_FIELDS)
                    expiries = [parse_access_expiry(records[name].get("access_expires_at"))
                        for name in ("organization", "membership")]
                elif organization_id:
                    unavailable()
                else:
                    access = resolve_cloud_project_group_access(caller, group, grant)
                fields.update(group=GROUP_FIELDS, grant=GRANT_FIELDS)
                if not workspace_id and not access["can_read"] and "link" in records:
                    link = records["link"]
                    reference = {"locator_id": link.get("entity_id"), "generation": link.get("generation")}
                    if (config.CLOUD_PROJECT_INVITATION_LINKS_ENABLED and config.CLOUD_PROJECT_SHARING_ENABLED
                            and group.get("general_access") == "anyone" and matches(group, link, reference)):
                        access = {**access, "can_read": True}
                        fields["link"] = tuple(link)
                if not access["can_read"]:
                    if link_error is not None and link_error.status >= 500:
                        raise link_error
                    denied()
                canonical, scope, moderate = original, "shared", caller == project["user_id"]
                if workspace_id:
                    # Sharing keeps the existing Original discussion and its
                    # workspace binding. Family members use that same history.
                    scope = "workspace"
                    binding = {"workspace_id": workspace_id, "organization_id": organization_id}
                    moderate = caller in (project["user_id"], records["workspace"].get("user_id")) or (
                        records["membership"].get("role") in {"owner", "admin", "manager"})
            elif workspace_id:
                workspace, organization, membership = (records[name] for name in ("workspace", "organization", "membership"))
                if (workspace.get("entity_id") != "workspace#" + workspace_id or workspace.get("entity_type") != "workspace"
                        or workspace.get("workspace_id") != workspace_id or workspace.get("organization_id") != organization_id
                        or project.get("organization_id") not in (None, "", organization_id)
                        or organization.get("entity_id") != "organization#" + organization_id
                        or organization.get("entity_type") != "organization" or organization.get("organization_id") != organization_id
                        or not _org_allows_read(organization) or not _workspace_allows_read(workspace)):
                    unavailable()
                active = (membership.get("entity_id") == "membership#" + organization_id + ":" + caller
                    and membership.get("entity_type") == "membership" and membership.get("organization_id") == organization_id
                    and membership.get("user_id") == caller and membership.get("status") == "active"
                    and access_period_active(membership))
                owner = caller in (project["user_id"], workspace.get("user_id"))
                # Preserve the existing non-education owner read exception.
                if not active and (not owner or organization.get("plan_code") == "education"):
                    denied()
                if (not self.repository._workspace_visible_to_user(workspace, organization=organization, user_id=caller)
                        or not self.repository._project_visible_to_user(project, workspace=workspace, user_id=caller)):
                    denied()
                scope = "workspace"
                binding = {"workspace_id": workspace_id, "organization_id": organization_id}
                moderate = owner or active and membership.get("role") in {"owner", "admin", "manager"}
                fields.update(workspace=WORKSPACE_FIELDS, organization=ORGANIZATION_FIELDS, membership=MEMBERSHIP_FIELDS)
                expiries = [parse_access_expiry(row.get("access_expires_at"))
                            for row in ([organization, membership] if active else [organization])]
            elif organization_id or caller != project["user_id"] or "group_id" in project:
                denied()
            else:
                moderate = True
            checks, snapshots = [], []
            for name, table, key in references:
                if name not in fields:
                    continue
                selected = fields[name]
                record = records[name]
                checks.append({"ConditionCheck": {"TableName": table.name, "Key": key,
                    **snapshot_condition(record, selected)}})
                snapshots.append({"record": name, "key": key,
                    "fields": {field: record[field] for field in selected if field in record}})
            deadline = min((date for date in expiries if date is not None), default=None)
            return CommentAccessContext(canonical, project_id, scope, binding, bool(moderate),
                caller == project["user_id"], checks, digest(snapshots), deadline, group_id)
        raise CommentError(409, "COMMENT_ACCESS_CHANGED", "Project access changed. Reopen to review comments.")
