"""Revision-checked publication shared by internal callers and the gated boundary.

Object uploads and copies precede a single conditional database publication.
Only that transaction makes an immutable candidate discoverable as a project.
"""
from __future__ import annotations

import base64
import binascii
import hashlib
import json
import logging
import time
from datetime import datetime, timezone
from typing import Any
from uuid import uuid4

from botocore.exceptions import BotoCoreError, ClientError

from . import config
from .cloud_object_storage import (
    cloud_project_storage_mode,
    cloud_project_storage_provider,
    copy_object_extra_args,
    object_client_matches_location,
    put_object_extra_args,
    upload_headers,
)
from .cloud_project_permissions import GRANT_FIELDS, resolve_cloud_project_group_access, valid_editor_grant, workspace_project_access, same_project_scope
from .cloud_upload_errors import UploadError, UploadDenied, UploadMissing

SESSION_SECONDS = 3600
PUT_SECONDS = 900
MAX_COPY_BYTES = 5_000_000_000
CONTENT_TYPE = "application/octet-stream"
log = logging.getLogger(__name__)

# Include absence checks: a concurrent legacy upload, scope change or group
# attachment must also invalidate a snapshot that did not contain these fields.
PROJECT_STATE_FIELDS = (
    "entity_id", "entity_type", "project_id", "user_id", "status", "group_id",
    "workspace_id", "organization_id", "name", "visibility", "storage_mode",
    "storage_provider", "document_bucket", "document_key", "document_revision",
    "document_size_bytes", "document_version_id", "document_upload_session_id", "local_project_id",
    "pending_upload", "pending_upload_key", "pending_upload_size_bytes",
    "pending_upload_name", "pending_upload_started_at", "target_document_key",
    "created_at", "updated_at", "updated_by_user_id", "updated_by_email",
    "member_kind", "frozen_default_label", "display_name_override",
)
GROUP_STATE_FIELDS = (
    "entity_id", "entity_type", "group_id", "owner_user_id",
    "original_project_id", "status", "access_version", "required_frozen",
)
SESSION_STATE_FIELDS = (
    "entity_id", "entity_type", "user_id", "operation_id", "request_fingerprint",
    "status", "expires_at_epoch", "owner_user_id", "project_id", "group_id", "reserved_bytes",
    "uploader_role", "grant_snapshot",
    "source_mode", "local_project_id", "source_absent", "group_absent", "reserved_project_count",
    "member_kind", "source_project_id", "member_source_snapshot", "required_frozen", "rename_project",
    "workspace_id", "organization_id", "workspace_authorization", "management_preparation",
)
EDITOR_GROUP_FIELDS = (*GROUP_STATE_FIELDS, "user_id", "workspace_id", "organization_id")
PUBLICATION_RECEIPT_FIELDS = ("entity_id", "entity_type", "status", "owner_user_id", "user_id",
    "group_id", "project_id", "base_revision", "size_bytes", "content_md5", "published_etag",
    "result", "storage_location", "document_bucket", "storage_provider", "operation_id",
    "uploader_role", "grant_snapshot", "source_snapshot", "group_snapshot",
    "source_mode", "local_project_id", "source_absent", "group_absent", "reserved_project_count",
    "member_kind", "source_project_id", "member_source_snapshot", "required_frozen", "workspace_id", "organization_id", "workspace_authorization", "management_preparation")


def personal_cloud_project_id(owner, local_project_id):
    return "personal-" + hashlib.sha1(f"{owner}:{local_project_id}".encode("utf-8")).hexdigest()[:24]


def snapshot_condition(record: dict[str, Any], fields: tuple[str, ...]) -> dict[str, Any]:
    """DynamoDB equality/absence conditions for a strongly read snapshot."""
    clauses, names, values = [], {}, {}
    for index, field in enumerate(fields):
        alias, value = f"#f{index}", f":f{index}"
        names[alias] = field
        if field in record:
            clauses.append(f"{alias} = {value}")
            values[value] = record[field]
        else:
            clauses.append(f"attribute_not_exists({alias})")
    return {
        "ConditionExpression": " AND ".join(clauses),
        "ExpressionAttributeNames": names,
        **({"ExpressionAttributeValues": values} if values else {}),
    }


def condition_failed(exc):
    code = exc.response.get("Error", {}).get("Code")
    return code == "ConditionalCheckFailedException" or (
        code == "TransactionCanceledException"
        and any(r.get("Code") == "ConditionalCheckFailed"
                for r in (exc.response.get("CancellationReasons") or []))
    )


def _now():
    return datetime.now(timezone.utc).isoformat()


def _storage_location():
    # Record routing configuration, never credentials. R2 endpoint/account
    # changes can move an otherwise identically named bucket to another store.
    provider = cloud_project_storage_provider()
    return {
        "provider": provider, "bucket": config.CLOUD_PROJECT_DOCUMENTS_BUCKET,
        "r2_account": config.CLOUD_PROJECT_R2_ACCOUNT_ID if provider == "r2" else "",
        "r2_endpoint": config.CLOUD_PROJECT_R2_ENDPOINT_URL if provider == "r2" else "",
    }


def _text(value, field, maximum=256):
    if not isinstance(value, str) or not value.strip() or len(value) > maximum:
        raise UploadError("INVALID_REQUEST", f"{field} must be a nonempty string of at most {maximum} characters.", 400)
    return value.strip()


def _whole_number(value, field, minimum=0, maximum=None):
    if isinstance(value, bool) or not isinstance(value, int) or value < minimum:
        raise UploadError("INVALID_REQUEST", f"{field} must be a whole number of at least {minimum}.", 400)
    if maximum is not None and value > maximum:
        raise UploadError("INVALID_REQUEST", f"{field} exceeds the single-copy upload limit.", 400)
    return value


def _stored_revision(source):
    value = source.get("document_revision", 0)
    try:
        revision = int(value)
    except (TypeError, ValueError, OverflowError) as exc:
        raise UploadError("UNSUPPORTED_PROJECT", "Cloud project revision is invalid.") from exc
    # DynamoDB numbers deserialize as Decimal; do not truncate fractions or
    # reinterpret corrupt booleans/strings as an expected revision.
    if isinstance(value, bool) or value != revision or revision < 0:
        raise UploadError("UNSUPPORTED_PROJECT", "Cloud project revision is invalid.")
    return revision


class CloudProjectUploadSessions:
    """Uses the existing repository's table, strict reads and object adapter."""

    def __init__(self, repository, *, authorization_checks=None, allow_editor=False, management_preparation=False):
        self.authorization_checks = authorization_checks
        self.allow_editor = allow_editor
        self.management_preparation = management_preparation
        self.repository = repository
        self.table = repository._table
        if self.table is None:
            raise RuntimeError("Collaboration table is not configured.")

    @staticmethod
    def _session_id(user_id, operation_id):
        pair = json.dumps([user_id, operation_id], separators=(",", ":"))
        return "cloud_project_upload#" + hashlib.sha256(pair.encode()).hexdigest()

    def _read(self, user_id, operation_id):
        entity_id = self._session_id(user_id, operation_id)
        session = self.repository._get_cloud_project_record(entity_id)
        if session and (
            session.get("entity_id") != entity_id
            or session.get("entity_type") != "cloud_project_upload"
            or session.get("user_id") != user_id
            or session.get("operation_id") != operation_id
        ):
            raise UploadDenied("OWNER_REQUIRED", "Cloud upload session identity does not match.")
        return session

    def _owner_context(self, user_id, project_id, group_id):
        source, group, _, _ = self._publication_context(user_id, project_id, group_id)
        return source, group

    def _publication_context(self, user_id, project_id, group_id, *, allow_editor=False, check_routing=True, management_preparation=False):
        source = self.repository.get_cloud_project(project_id)
        group = self.repository.get_cloud_project_group(group_id)
        if not source:
            raise UploadMissing("PROJECT_NOT_FOUND", "Cloud project not found.")
        if (
            source.get("entity_id") != self.repository._entity_id("cloud_project", project_id)
            or source.get("entity_type") != "cloud_project"
            or source.get("project_id") != project_id
            or not isinstance(source.get("user_id"), str) or not source["user_id"]
            or source["user_id"] != source["user_id"].strip()
            or source.get("status") != "active"
            or (source.get("organization_id") and not source.get("workspace_id"))
            or source.get("storage_mode") not in ("s3_mixroom", "blob_mixroom")
            or not source.get("document_key")
            or source.get("member_kind", "original") not in {"original", "frozen"}
            or ("group_id" in source and source["group_id"] != group_id)
        ):
            raise UploadError("UNSUPPORTED_PROJECT", "This protocol requires an existing personal cloud Original.")
        if (
            group.get("entity_id") != self.repository._entity_id("cloud_project_group", group_id)
            or group.get("group_id") != group_id
            or (source.get("member_kind", "original") == "original" and group.get("original_project_id") != project_id)
            or (source.get("member_kind") == "frozen" and group.get("family_version") != 1)
            or group.get("user_id") != group.get("owner_user_id")
            or source.get("user_id") != group.get("owner_user_id")
            or not same_project_scope(source, group)
        ):
            raise UploadDenied("ACCESS_CHANGED", "Cloud project ownership or scope changed.")
        if "family_version" in group:
            from .cloud_project_family import family_counters
            family_counters(group)
        if source.get("member_kind") == "frozen":
            from .cloud_project_downloads import CloudProjectDownloads, DownloadError
            try:
                frozen_receipt_id = source.get("document_upload_session_id")
                if not isinstance(frozen_receipt_id, str):
                    raise DownloadError(409, "PUBLICATION_NOT_READY", "The Frozen member has no verified publication.")
                frozen_receipt = self.repository._get_cloud_project_record(frozen_receipt_id)
                CloudProjectDownloads._validate_receipt(frozen_receipt, frozen_receipt_id, group, source,
                    current=True, check_routing=check_routing)
            except DownloadError as exc:
                raise UploadError(exc.code, str(exc), exc.status) from exc
        if source.get("workspace_id"):
            grant = self.repository.get_cloud_project_group_grant(group_id, user_id)
            access = workspace_project_access(self.repository, user_id, source, group, grant)
            if not access["can_write"] and not (management_preparation and access["can_manage_access"]):
                raise UploadDenied("ACCESS_DENIED", "Workspace project is read-only.")
            return source, group, grant, {}
        if resolve_cloud_project_group_access(user_id, group)["role"] == "owner":
            return source, group, {}, {}
        if not allow_editor:
            raise UploadDenied("OWNER_REQUIRED", "Only the existing group owner can publish its Original.")
        grant = self.repository.get_cloud_project_group_grant(group_id, user_id)
        if (group.get("status") != "active" or source.get("group_id") != group_id
                or source.get("member_kind") not in {"original", "frozen"}
                or not valid_editor_grant(grant, group_id, user_id)
                or resolve_cloud_project_group_access(user_id, group, grant)["role"] != "editor"):
            raise UploadDenied("ACCESS_DENIED", "Current direct Edit access is required to publish this Original.")
        from .cloud_project_downloads import CloudProjectDownloads, DownloadError, number
        receipt_id = source.get("document_upload_session_id")
        if not isinstance(receipt_id, str) or not receipt_id.startswith("cloud_project_upload#"):
            raise UploadError("PUBLICATION_NOT_READY", "The owner must publish this Original before Editor saves are available.")
        receipt = self.repository._get_cloud_project_record(receipt_id)
        try:
            number(group.get("access_version"))
            CloudProjectDownloads._validate_receipt(receipt, receipt_id, group, source,
                current=True, check_routing=check_routing)
        except DownloadError as exc:
            raise UploadError(exc.code, str(exc), exc.status) from exc
        return source, group, grant, receipt

    @staticmethod
    def _workspace_receipt_editor(session):
        records = session.get("workspace_authorization") or {}
        workspace, organization, membership = (records.get(key) or {} for key in ("workspace", "organization", "membership"))
        caller = session.get("user_id")
        group = session.get("group_snapshot") or {}
        source = session.get("member_source_snapshot") or session.get("source_snapshot") or {}
        return bool(session.get("workspace_id")
            and same_project_scope(session, source) and same_project_scope(session, group)
            and workspace.get("entity_id") == "workspace#" + session["workspace_id"]
            and workspace.get("entity_type") == "workspace"
            and workspace.get("workspace_id") == session["workspace_id"]
            and workspace.get("organization_id") == session.get("organization_id")
            and workspace.get("status", "active") == "active"
            and organization.get("entity_id") == "organization#" + session["organization_id"]
            and organization.get("entity_type") == "organization"
            and organization.get("organization_id") == session["organization_id"]
            and organization.get("status", "active") in {"active", "past_due"}
            and membership.get("entity_id") == "membership#" + session["organization_id"] + ":" + str(caller)
            and membership.get("entity_type") == "membership"
            and membership.get("organization_id") == session["organization_id"]
            and membership.get("user_id") == caller and membership.get("status") == "active"
            and (membership.get("role") in {"owner", "admin", "manager", "member"}
                or session.get("management_preparation") is True and (
                    workspace.get("user_id") == caller or organization.get("owner_user_id") == caller
                    or membership.get("role") == "teacher" and organization.get("plan_code") == "education")
                or valid_editor_grant(session.get("grant_snapshot"), session.get("group_id"), caller)))

    @staticmethod
    def _role(session):
        role = session.get("uploader_role", "owner")
        if (role not in {"owner", "editor"}
                or (role == "owner") != (session.get("user_id") == session.get("owner_user_id"))
                or (role == "editor" and not valid_editor_grant(
                    session.get("grant_snapshot"), session.get("group_id"), session.get("user_id"))
                    and not CloudProjectUploadSessions._workspace_receipt_editor(session))):
            raise UploadError("INVALID_SESSION", "Cloud upload authorization metadata is invalid.", 503)
        CloudProjectUploadSessions._creation(session)
        return role

    @staticmethod
    def _creation(session):
        mode = session.get("source_mode", "replace")
        if mode == "create_member":
            CloudProjectUploadSessions._member_creation(session)
            return False
        if mode == "replace" and session.get("reserved_project_count", 0) == 0:
            return False
        if (mode != "create_original" or session.get("uploader_role") != "owner"
                or session.get("user_id") != session.get("owner_user_id")
                or session.get("base_revision") != 0
                or isinstance(session.get("base_revision"), bool)
                or not isinstance(session.get("local_project_id"), str) or not session["local_project_id"]
                or session.get("project_id") != personal_cloud_project_id(session["user_id"], session["local_project_id"])
                or session.get("group_id") != session.get("project_id")
                or session.get("source_absent") is not True or session.get("group_absent") is not True
                or session.get("reserved_project_count") != 1
                or isinstance(session.get("reserved_project_count"), bool)
                or session.get("reserved_bytes") != session.get("size_bytes")
                or session.get("source_snapshot") != {} or session.get("group_snapshot") != {}):
            raise UploadError("INVALID_SESSION", "Cloud creation metadata is invalid.", 503)
        return True

    @staticmethod
    def _member_creation(session):
        if session.get("source_mode") != "create_member":
            return False
        from .cloud_project_family import frozen_cloud_project_id
        if (session.get("member_kind") != "frozen" or session.get("base_revision") != 0
                or isinstance(session.get("base_revision"), bool)
                or session.get("source_absent") is not True or session.get("group_absent") is not False
                or session.get("reserved_project_count") != 0 or isinstance(session.get("reserved_project_count"), bool)
                or session.get("source_snapshot") != {} or session.get("reserved_bytes") != session.get("size_bytes")
                or not isinstance(session.get("local_project_id"), str) or not session["local_project_id"]
                or not isinstance(session.get("member_source_snapshot"), dict)
                or session["member_source_snapshot"].get("entity_type") != "cloud_project"
                or session["member_source_snapshot"].get("status") != "active"
                or session["member_source_snapshot"].get("member_kind") not in {"original", "frozen"}
                or not same_project_scope(session["member_source_snapshot"], session)
                or session["member_source_snapshot"].get("project_id") != session.get("source_project_id")
                or session["member_source_snapshot"].get("group_id") != session.get("group_id")
                or session["member_source_snapshot"].get("user_id") != session.get("owner_user_id")
                or session.get("project_id") != frozen_cloud_project_id(session.get("owner_user_id"),
                    session.get("group_id"), session.get("user_id"), session["local_project_id"])):
            raise UploadError("INVALID_SESSION", "Cloud member creation metadata is invalid.", 503)
        snapshot = session.get("group_snapshot")
        if (not isinstance(snapshot, dict) or snapshot.get("group_id") != session["group_id"]
                or snapshot.get("entity_id") != "cloud_project_group#" + session["group_id"]
                or snapshot.get("entity_type") != "cloud_project_group"
                or snapshot.get("owner_user_id") != session["owner_user_id"]
                or snapshot.get("user_id") != session["owner_user_id"]
                or snapshot.get("status") not in {"preparing", "active"}
                or not same_project_scope(snapshot, session)):
            raise UploadError("INVALID_SESSION", "Cloud member group metadata is invalid.", 503)
        return True

    def _member_context(self, caller, project_id, group_id, source_project_id, *, check_routing=True):
        from .cloud_project_family import family_counters
        if self.repository.get_cloud_project(project_id):
            raise UploadError("SOURCE_ALREADY_EXISTS", "This cloud member identity is already in use.")
        source, group, grant, receipt = self._publication_context(caller, source_project_id, group_id,
            allow_editor=self.allow_editor, check_routing=check_routing)
        family_counters(group)
        if (group.get("status") == "preparing" and
                (caller != group["owner_user_id"] or project_id not in group["remaining_frozen"])):
            raise UploadDenied("ACCESS_DENIED", "Only the Owner may fulfill the declared preparation inventory.")
        from .cloud_project_downloads import CloudProjectDownloads
        if not receipt:
            receipt = self.repository._get_cloud_project_record(source.get("document_upload_session_id", ""))
            CloudProjectDownloads._validate_receipt(receipt, source.get("document_upload_session_id", ""), group, source,
                current=True, check_routing=check_routing)
        return source, group, grant, receipt

    def _creation_context(self, project_id):
        # Read the actual keys, including tombstones and malformed records.
        source = self.repository.get_cloud_project(project_id)
        group = self.repository.get_cloud_project_group(project_id)
        if source or group:
            raise UploadError("SOURCE_ALREADY_EXISTS", "This cloud identity is already in use. Keep your local project and open its existing cloud version.")
        return {}, {}, {}, {}

    def _source_checks(self, session, source, group):
        if self._member_creation(session):
            return [
                {"ConditionCheck": {"TableName": self.table.name, "Key": {"entity_id": "cloud_project#" + session["project_id"]},
                    "ConditionExpression": "attribute_not_exists(entity_id)"}},
                {"ConditionCheck": {"TableName": self.table.name, "Key": {"entity_id": source["entity_id"]},
                    **snapshot_condition(source, PROJECT_STATE_FIELDS)}},
                {"ConditionCheck": {"TableName": self.table.name, "Key": {"entity_id": group["entity_id"]},
                    **snapshot_condition(group, self._group_fields(session))}},
            ]
        if self._creation(session):
            return [{"ConditionCheck": {"TableName": self.table.name,
                "Key": {"entity_id": self.repository._entity_id(kind, session["project_id"])},
                "ConditionExpression": "attribute_not_exists(entity_id)"}}
                for kind in ("cloud_project", "cloud_project_group")]
        return [{"ConditionCheck": {"TableName": self.table.name,
            "Key": {"entity_id": record["entity_id"]}, **snapshot_condition(record, fields)}}
            for record, fields in ((source, PROJECT_STATE_FIELDS), (group, self._group_fields(session)))]

    def _session_context(self, session):
        role = self._role(session)
        if self._creation(session):
            return self._creation_context(session["project_id"])
        if self._member_creation(session):
            return self._member_context(session["user_id"], session["project_id"], session["group_id"], session["source_project_id"], check_routing=False)
        context = self._publication_context(session["user_id"], session["project_id"],
            session["group_id"], allow_editor=role == "editor" and self.allow_editor, check_routing=False,
            management_preparation=session.get("management_preparation") is True)
        if (context[1]["owner_user_id"] != session["owner_user_id"]
                or (role == "owner") != (session["user_id"] == context[1]["owner_user_id"])):
            raise UploadDenied("ACCESS_CHANGED", "Cloud upload ownership changed.")
        return context

    @staticmethod
    def _group_fields(session):
        # Older Owner sessions retain their captured field set. New sessions
        # also fence group scope/identity, without changing old retry inputs.
        return EDITOR_GROUP_FIELDS if "uploader_role" in session else GROUP_STATE_FIELDS

    def _editor_checks(self, grant, receipt):
        return [{"ConditionCheck": {"TableName": self.table.name,
            "Key": {"entity_id": record["entity_id"]}, **snapshot_condition(record, fields)}}
            for record, fields in ((grant, GRANT_FIELDS), (receipt, PUBLICATION_RECEIPT_FIELDS)) if record]

    def _storage(self, session):
        if session["storage_location"] != _storage_location():
            raise UploadError("STORAGE_CONFIGURATION_CHANGED", "Cloud storage configuration changed. Start a new upload operation.", 503)
        client = self.repository._object_client()
        if not session["document_bucket"] or client is None:
            raise UploadError("UPLOAD_UNAVAILABLE", "Cloud project documents bucket is not configured.", 503)
        if not object_client_matches_location(client, session["storage_location"]):
            raise UploadError("STORAGE_CONFIGURATION_CHANGED", "Cloud storage configuration changed. Start a new upload operation.", 503)
        return client

    def initialize(self, user_id: str, payload: dict[str, Any]) -> dict[str, Any]:
        from .cloud_project_quota import CloudQuotaContention
        caller = _text(user_id, "user_id")
        operation_id = _text(payload.get("operation_id"), "operation_id")
        request = {
            "project_id": _text(payload.get("project_id"), "project_id"),
            "expected_revision": _whole_number(payload.get("expected_revision"), "expected_revision"),
            "name": _text(payload.get("name"), "name", 512),
            "size_bytes": _whole_number(payload.get("size_bytes"), "size_bytes", 1, MAX_COPY_BYTES),
            "content_md5": _text(payload.get("content_md5"), "content_md5", 24),
        }
        if not isinstance(payload.get("rename_project", False), bool):
            raise UploadError("INVALID_REQUEST", "Invalid project rename intent.", 400)
        if payload.get("rename_project"):
            request["rename_project"] = True
        creation = payload.get("source_mode") == "create_original"
        member_creation = payload.get("source_mode") == "create_member"
        if "source_mode" in payload and not (creation or member_creation):
            raise UploadError("INVALID_REQUEST", "Unsupported source mode.", 400)
        if creation:
            local_id = _text(payload.get("local_project_id"), "local_project_id")
            if request["expected_revision"] != 0 or request["project_id"] != personal_cloud_project_id(caller, local_id):
                raise UploadError("INVALID_REQUEST", "First publication requires the account's stable project identity and base revision zero.", 400)
            request.update(source_mode="create_original", local_project_id=local_id)
        elif member_creation:
            if request["expected_revision"] != 0 or payload.get("member_kind") != "frozen":
                raise UploadError("INVALID_REQUEST", "Frozen creation requires base zero and an explicit member kind.", 400)
            request.update(source_mode="create_member", member_kind="frozen",
                local_project_id=_text(payload.get("local_project_id"), "local_project_id"),
                group_id=_text(payload.get("group_id"), "group_id"),
                source_project_id=_text(payload.get("source_project_id"), "source_project_id"))
        elif "local_project_id" in payload:
            raise UploadError("INVALID_REQUEST", "local_project_id requires explicit creation mode.", 400)
        if not member_creation and any(field in payload for field in ("member_kind", "group_id", "source_project_id")):
            raise UploadError("INVALID_REQUEST", "Member identities require explicit member creation.", 400)
        if payload.get("workspace_id"):
            request.update(workspace_id=_text(payload["workspace_id"], "workspace_id"),
                organization_id=_text(payload.get("organization_id"), "organization_id"))
        elif payload.get("organization_id"):
            raise UploadError("INVALID_REQUEST", "Organization requires a workspace.", 400)
        if "required_frozen" in payload:
            from .cloud_project_family import preparation_inventory
            if member_creation:
                raise UploadError("INVALID_REQUEST", "Declare the family inventory on Original preparation.", 400)
            request["required_frozen"] = preparation_inventory(payload["required_frozen"], caller,
                request["project_id"] if creation else self.repository.get_cloud_project(request["project_id"]).get("group_id", request["project_id"]))
        try:
            digest = base64.b64decode(request["content_md5"], validate=True)
        except (ValueError, binascii.Error) as exc:
            raise UploadError("INVALID_REQUEST", "content_md5 must be a base64-encoded MD5 checksum.", 400) from exc
        if len(digest) != 16 or base64.b64encode(digest).decode() != request["content_md5"]:
            raise UploadError("INVALID_REQUEST", "content_md5 must be a base64-encoded MD5 checksum.", 400)
        if self.management_preparation:
            request["management_preparation"] = True
        fingerprint = hashlib.sha256(json.dumps(request, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
        existing = self._read(caller, operation_id)
        if existing:
            if existing["request_fingerprint"] != fingerprint:
                raise UploadError("OPERATION_ID_CONFLICT", "Cloud upload operation ID conflict: inputs have changed.")
            self._role(existing)
            if existing["status"] == "pending":
                if existing.get("uploader_role") == "editor" and not self.allow_editor:
                    raise UploadDenied("OWNER_REQUIRED", "This internal entry point supports Owner publication only.")
                try:
                    source, group, grant, _ = self._session_context(existing)
                except (ValueError, PermissionError, FileNotFoundError) as exc:
                    if getattr(exc, "status", 409) < 500:
                        self._close(existing, "conflicted")
                    raise
                self._check_snapshot(existing, source, group, grant)
            if existing["status"] == "pending" and "reserved_bytes" not in existing:
                raise UploadError("SESSION_RESTART_REQUIRED", "Abort this older internal upload and start a new operation with owner accounting.")
            return self._initialization_result(existing)

        source = self.repository.get_cloud_project(request["project_id"])
        if not source and not (creation or member_creation):
            raise UploadMissing("PROJECT_NOT_FOUND", "Cloud project not found.")
        if source and request.get("workspace_id") and not same_project_scope(request, source):
            raise UploadDenied("ACCESS_CHANGED", "Project workspace changed.")
        role = "owner" if creation or source.get("user_id") == caller else "editor"
        if request.get("rename_project") and role != "owner":
            raise UploadDenied("OWNER_REQUIRED", "Only the Owner can rename a cloud project.")
        if member_creation:
            from .cloud_project_family import frozen_cloud_project_id, prepare_existing
            group_id = request["group_id"]
            member_group = self.repository.get_cloud_project_group(group_id)
            if request["project_id"] != frozen_cloud_project_id(member_group.get("owner_user_id"), group_id, caller, request["local_project_id"]):
                raise UploadError("INVALID_REQUEST", "Use the stable cloud member identity.", 400)
            if member_group.get("owner_user_id") == caller and "family_version" not in member_group:
                # This is an explicit family operation. Verify the retained
                # Original receipt rather than discovering or scanning siblings.
                required = []
                if member_group.get("required_frozen"):
                    # The initialization inventory retains local identities in
                    # the Original's receipt, never infer them from names.
                    anchor = self.repository.get_cloud_project(member_group["original_project_id"])
                    anchor_receipt = self.repository._get_cloud_project_record(anchor.get("document_upload_session_id", ""))
                    required = anchor_receipt.get("required_frozen", [])
                prepare_existing(self.repository, caller, group_id, required, authorization_checks=self.authorization_checks)
            source, group, grant, receipt = self._member_context(caller, request["project_id"], group_id, request["source_project_id"])
            owner = group["owner_user_id"]
            role = "owner" if owner == caller else "editor"
            if request["project_id"] != frozen_cloud_project_id(owner, group_id, caller, request["local_project_id"]):
                raise UploadError("INVALID_REQUEST", "Use the stable cloud member identity.", 400)
        elif creation:
            source, group, grant, receipt = self._creation_context(request["project_id"])
            group_id, owner = request["project_id"], caller
        elif role == "owner" or source.get("workspace_id"):
            if source.get("member_kind") == "frozen" and not source.get("group_id"):
                raise UploadError("UNSUPPORTED_PROJECT", "Frozen publication requires verified cloud membership.")
            if not source.get("workspace_id") and self.authorization_checks and self.repository._cloud_quota().usage(caller) is None:
                raise UploadError("ACCOUNTING_NOT_READY", "Cloud owner accounting is not ready. Reconcile it before starting an upload.", 503)
            group = (self.repository.get_cloud_project_group(source["group_id"]) if source.get("member_kind") == "frozen" or source.get("workspace_id") and source.get("group_id")
                else self.repository.ensure_cloud_project_group(caller, request["project_id"],
                    **({"authorization_checks": self.authorization_checks, "require_ready_accounting": True} if self.authorization_checks else {})))
            group_id = group["group_id"]
        else:
            if not self.allow_editor:
                # Preserve the trusted internal Owner-only lookup contract.
                raise UploadMissing("PROJECT_NOT_FOUND", "Cloud project not found.")
            group_id = source.get("group_id")
            if not isinstance(group_id, str) or not group_id:
                raise UploadDenied("ACCESS_DENIED", "The owner must prepare this Original before Editor saves are available.")
        if not (creation or member_creation):
            source, group, grant, receipt = self._publication_context(caller, request["project_id"],
                group_id, allow_editor=self.allow_editor, management_preparation=self.management_preparation)
            owner = group["owner_user_id"]
        if "required_frozen" in request and not creation:
            from .cloud_project_family import declare_preparation
            # Existing ungrouped Originals predate the member-kind field. The
            # publication context already validates that legacy Owner source;
            # attachment adds the explicit kind only on successful completion.
            if role != "owner" or source.get("member_kind", "original") != "original":
                raise UploadDenied("OWNER_REQUIRED", "Only the Owner can declare Original family preparation.")
            group = declare_preparation(self.repository, caller, group, request["required_frozen"], authorization_checks=self.authorization_checks)
        if not member_creation and _stored_revision(source) != request["expected_revision"]:
            raise UploadError("REVISION_CONFLICT", "Cloud project revision conflict.")
        if source.get("pending_upload") or source.get("pending_upload_key"):
            raise UploadError("LEGACY_UPLOAD_PENDING", "Finish or abort the existing legacy cloud upload first.")
        if not source.get("workspace_id") and not request.get("workspace_id") and self.repository._cloud_quota().usage(owner) is None:
            raise UploadError("ACCOUNTING_NOT_READY", "Cloud owner accounting is not ready. Reconcile it before starting an upload.", 503)
        timestamp = _now()
        entity_id = self._session_id(caller, operation_id)
        session = {
            "entity_id": entity_id, "entity_type": "cloud_project_upload",
            "user_id": caller, "owner_user_id": owner, "uploader_role": role,
            **{key: (request if creation else group)[key] for key in ("workspace_id", "organization_id") if key in (request if creation else group)},
            **({"management_preparation": True} if self.management_preparation else {}),
            "operation_id": operation_id, "request_fingerprint": fingerprint,
            "project_id": request["project_id"], "group_id": group_id,
            "base_revision": request["expected_revision"], "name": request["name"],
            **({"rename_project": True} if request.get("rename_project") else {}),
            "size_bytes": request["size_bytes"], "content_md5": request["content_md5"],
            "source_snapshot": {} if member_creation else source,
            "group_snapshot": {f: group[f] for f in EDITOR_GROUP_FIELDS if f in group},
            **({"grant_snapshot": {f: grant[f] for f in GRANT_FIELDS if f in grant}} if role == "editor" else {}),
            "access_version": group.get("access_version", 0),
            **({"source_mode": "create_original", "local_project_id": request["local_project_id"],
                "source_absent": True, "group_absent": True, "reserved_project_count": 1} if creation else {}),
            **({"source_mode": "create_member", "local_project_id": request["local_project_id"],
                "member_kind": "frozen", "source_project_id": request["source_project_id"],
                "member_source_snapshot": source, "source_absent": True, "group_absent": False,
                "reserved_project_count": 0} if member_creation else {}),
            **({"required_frozen": request["required_frozen"]} if "required_frozen" in request else {}),
            "storage_provider": cloud_project_storage_provider(),
            "storage_location": _storage_location(),
            "document_bucket": config.CLOUD_PROJECT_DOCUMENTS_BUCKET,
            "staging_key": f"pending-uploads/sessions/{entity_id.split('#')[1]}.mixroom",
            "expires_at_epoch": int(time.time()) + SESSION_SECONDS,
            "status": "pending", "created_at": timestamp, "updated_at": timestamp,
            "reserved_bytes": request["size_bytes"] if member_creation else max(0, request["size_bytes"] - self._published_size(source)),
        }
        if session.get("workspace_id"):
            access = workspace_project_access(self.repository, caller,
                source or {"user_id": owner, **{key: session[key] for key in ("workspace_id", "organization_id")}},
                group or None, grant)
            if not access["can_write"] and not (self.management_preparation and access["can_manage_access"]):
                raise UploadDenied("ACCESS_DENIED", "Workspace project is read-only.")
            session["workspace_authorization"] = {key: access[key] for key in ("workspace", "organization", "membership")}
        self._storage(session)
        try:
            self._quota(session).transact([
                *self._source_checks(session, source, group),
                {"Put": {"TableName": self.table.name, "Item": session,
                    "ConditionExpression": "attribute_not_exists(entity_id)"}},
                *self._editor_checks(grant, receipt),
            ], {owner: (1 if creation else 0, 0, session["reserved_bytes"])}, admit=(owner,),
                growth=(owner,) if session["reserved_bytes"] else (), require_ready=True,
                authorization_checks=lambda: self._scope_authorization(session))
        except (ClientError, ValueError, PermissionError, CloudQuotaContention) as exc:
            if isinstance(exc, ClientError) and not condition_failed(exc):
                raise
            existing = self._read(caller, operation_id)
            if existing and existing["request_fingerprint"] != fingerprint:
                raise UploadError("OPERATION_ID_CONFLICT", "Cloud upload operation ID conflict: inputs have changed.") from exc
            if existing and existing["request_fingerprint"] == fingerprint:
                if existing["status"] == "pending":
                    source, group, grant, _ = self._session_context(existing)
                    self._check_snapshot(existing, source, group, grant)
                return self._initialization_result(existing)
            if not isinstance(exc, ClientError):
                raise
            if creation:
                self._creation_context(request["project_id"])
            raise UploadError("REVISION_CONFLICT", "Cloud project revision or upload operation conflict. Please retry.") from exc
        return self._initialization_result(session)

    def _quota(self, session):
        if not session.get("workspace_id"):
            return self.repository._cloud_quota()
        from .cloud_project_workspace_quota import scoped_quota
        return scoped_quota(self.repository, session)

    def _scope_authorization(self, session):
        checks = self.authorization_checks() if self.authorization_checks else []
        if session.get("workspace_id"):
            project = (session.get("member_source_snapshot") or session.get("source_snapshot") or
                {"user_id": session["owner_user_id"], "workspace_id": session["workspace_id"], "organization_id": session["organization_id"]})
            grant = self.repository.get_cloud_project_group_grant(session["group_id"], session["user_id"])
            access = workspace_project_access(self.repository, session["user_id"], project,
                None if self._creation(session) else self.repository.get_cloud_project_group(session["group_id"]), grant)
            if not access["can_write"] and not (session.get("management_preparation") is True and access["can_manage_access"]):
                raise UploadDenied("ACCESS_DENIED", "Workspace project is read-only.")
            checks.extend(access["checks"])
        return checks

    def _initialization_result(self, session):
        if session["status"] == "completed":
            return {"status": "completed", "result": session["result"]}
        if session["status"] != "pending":
            raise UploadError("SESSION_" + session["status"].upper(), f"Cloud upload session is {session['status']}. Start a new operation.")
        remaining = int(session["expires_at_epoch"]) - int(time.time())
        if remaining <= 0:
            closed = self._close(session, "expired")
            if closed["status"] == "completed":
                return {"status": "completed", "result": closed["result"]}
            raise UploadError("SESSION_EXPIRED", "Cloud upload session expired. Start a new operation.", 410)
        client = self._storage(session)
        url = client.generate_presigned_url("put_object", Params={
            "Bucket": session["document_bucket"], "Key": session["staging_key"],
            "ContentType": CONTENT_TYPE, "ContentMD5": session["content_md5"],
            **put_object_extra_args(),
        }, ExpiresIn=min(PUT_SECONDS, remaining))
        return {
            "status": "pending", "operation_id": session["operation_id"],
            "project_id": session["project_id"], "group_id": session["group_id"],
            "base_revision": session["base_revision"], "expires_at_epoch": session["expires_at_epoch"],
            "upload_url": url,
            "upload_headers": {**upload_headers(CONTENT_TYPE), "content-md5": session["content_md5"]},
        }

    def _close(self, session, status):
        from .cloud_project_quota import CloudQuotaContention
        creation = self._creation(session)
        record = {**session, "status": status, "updated_at": _now(), "closed_at_epoch": int(time.time())}
        guard = snapshot_condition(session, SESSION_STATE_FIELDS)
        if status == "expired":
            guard["ConditionExpression"] += " AND #expiry <= :now"
            guard["ExpressionAttributeNames"]["#expiry"] = "expires_at_epoch"
            guard["ExpressionAttributeValues"][":now"] = int(time.time())
        try:
            self._quota(session).transact([
                {"Put": {"TableName": self.table.name, "Item": record, **guard}}],
                {session["owner_user_id"]: (-1 if creation else 0, 0, -int(session["reserved_bytes"]))}
                if "reserved_bytes" in session else {}, require_ready="reserved_bytes" in session,
                authorization_checks=self.authorization_checks)
        except (ClientError, ValueError, CloudQuotaContention) as exc:
            if isinstance(exc, ClientError) and not condition_failed(exc):
                raise
            current = self._read(session["user_id"], session["operation_id"])
            if current and current["status"] != "pending":
                return current
            if not isinstance(exc, ClientError):
                raise
            raise UploadError("ACCESS_CHANGED", "Cloud upload session changed. Please retry.") from exc
        log.info("cloud_upload_reservation_released", extra={"session_id": session["entity_id"],
                 "released_bytes": int(session.get("reserved_bytes", 0)), "terminal_status": status})
        # A reused PUT may recreate staging bytes, but can never change a final
        # object. Lifecycle/orphan reconciliation before activation handles it.
        if session["storage_location"] == _storage_location():
            client = self.repository._object_client()
            if object_client_matches_location(client, session["storage_location"]):
                self._discard(client, session["document_bucket"], session["staging_key"])
        return record

    @staticmethod
    def _published_size(source):
        from .cloud_project_quota import whole_bytes
        return whole_bytes(source.get("document_size_bytes"))

    @staticmethod
    def _discard(client, bucket, key):
        if client is not None:
            try:
                client.delete_object(Bucket=bucket, Key=key)
            except (BotoCoreError, ClientError):
                pass

    def abort(self, user_id: str, operation_id: str) -> dict[str, Any]:
        caller, operation = _text(user_id, "user_id"), _text(operation_id, "operation_id")
        session = self._read(caller, operation)
        if not session:
            raise UploadMissing("SESSION_NOT_FOUND", "Cloud upload session not found.")
        if session["status"] == "pending":
            session = self._close(session, "aborted")
        return {"status": session["status"], **({"result": session["result"]} if session["status"] == "completed" else {})}

    def complete(self, user_id: str, operation_id: str) -> dict[str, Any]:
        from .cloud_project_quota import CloudQuotaContention
        caller, operation = _text(user_id, "user_id"), _text(operation_id, "operation_id")
        try:
            return self._complete(caller, operation)
        except (ClientError, BotoCoreError, ValueError, FileNotFoundError, PermissionError, CloudQuotaContention) as exc:
            # Another invocation may have committed and removed staging while
            # this one was reading/copying, or this request lost its response.
            current = self._read(caller, operation)
            if current.get("status") == "completed":
                self._role(current)
                return current["result"]
            if current.get("status") in ("aborted", "expired", "conflicted") and not hasattr(exc, "code"):
                raise UploadError("SESSION_" + current["status"].upper(), f"Cloud upload session is {current['status']}.")
            raise

    def _check_snapshot(self, session, source, group, grant=None):
        if self._creation(session):
            if source or group:
                self._close(session, "conflicted")
                raise UploadError("SOURCE_ALREADY_EXISTS", "The cloud identity is already in use.")
            return
        captured_source = session.get("member_source_snapshot", {}) if self._member_creation(session) else session["source_snapshot"]
        if any(source.get(f) != captured_source.get(f)
               or (f in source) != (f in captured_source) for f in PROJECT_STATE_FIELDS):
            self._close(session, "conflicted")
            raise UploadError("REVISION_CONFLICT", "Cloud project revision conflict.")
        if any(group.get(f) != session["group_snapshot"].get(f)
               or (f in group) != (f in session["group_snapshot"]) for f in self._group_fields(session)):
            self._close(session, "conflicted")
            raise UploadError("ACCESS_CHANGED", "Cloud project access changed. Start a new upload operation.")
        if session.get("uploader_role") == "editor" and any(
                (grant or {}).get(f) != session["grant_snapshot"].get(f)
                or (f in (grant or {})) != (f in session["grant_snapshot"]) for f in GRANT_FIELDS):
            self._close(session, "conflicted")
            raise UploadError("ACCESS_CHANGED", "Your Edit grant changed. Start a new upload operation.")

    def _complete(self, caller, operation):
        session = self._read(caller, operation)
        if not session:
            raise UploadMissing("SESSION_NOT_FOUND", "Cloud upload session not found.")
        self._role(session)
        if session["status"] == "completed":
            return session["result"]
        if session["status"] != "pending":
            raise UploadError("SESSION_" + session["status"].upper(), f"Cloud upload session is {session['status']}.")
        if session.get("uploader_role") == "editor" and not self.allow_editor:
            raise UploadDenied("OWNER_REQUIRED", "This internal entry point supports Owner publication only.")
        try:
            source, group, grant, receipt = self._session_context(session)
        except (FileNotFoundError, PermissionError, ValueError) as exc:
            if getattr(exc, "status", 409) >= 500:
                raise
            if session["status"] == "pending":
                self._close(session, "conflicted")
            raise
        if "reserved_bytes" not in session:
            raise UploadError("SESSION_RESTART_REQUIRED", "Abort this older internal upload and start a new operation with owner accounting.")
        if int(session["expires_at_epoch"]) <= int(time.time()):
            self._close(session, "expired")
            raise UploadError("SESSION_EXPIRED", "Cloud upload session expired. Start a new operation.", 410)
        self._check_snapshot(session, source, group, grant)
        client = self._storage(session)
        bucket, staging = session["document_bucket"], session["staging_key"]
        try:
            head = client.head_object(Bucket=bucket, Key=staging)
        except ClientError as exc:
            if exc.response.get("Error", {}).get("Code") in ("404", "NoSuchKey", "NotFound"):
                raise UploadMissing("UPLOAD_INCOMPLETE", "Cloud project upload not found.", 409) from exc
            raise
        if int(head.get("ContentLength") or 0) != session["size_bytes"]:
            raise UploadError("UPLOAD_INTEGRITY_FAILED", "Cloud project upload size did not match the reserved size.", 422)
        etag = head.get("ETag")
        if not isinstance(etag, str) or not etag:
            raise UploadError("UPLOAD_INTEGRITY_FAILED", "Cloud project upload has no storage integrity token.", 422)
        # ETag is opaque. The signed MD5 validated the PUT body; IfMatch ties
        # this copy to the exact object inspected above, including R2 uploads.
        candidate = f"cloud-project-groups/{session['entity_id'].split('#')[1]}/{uuid4().hex}.mixroom"
        copied = client.copy_object(Bucket=bucket, Key=candidate,
            CopySource={"Bucket": bucket, "Key": staging}, CopySourceIfMatch=etag,
            ContentType=CONTENT_TYPE, MetadataDirective="REPLACE", **copy_object_extra_args())
        final = client.head_object(Bucket=bucket, Key=candidate)
        copied_etag = (copied.get("CopyObjectResult") or {}).get("ETag")
        if (int(final.get("ContentLength") or 0) != session["size_bytes"]
                or not copied_etag or final.get("ETag") != copied_etag):
            self._discard(client, bucket, candidate)
            raise UploadError("UPLOAD_INTEGRITY_FAILED", "Cloud project copied object verification failed.", 422)
        self._storage(session)
        timestamp = _now()
        creation = self._creation(session)
        member_creation = self._member_creation(session)
        before_bytes = 0 if creation or member_creation else self._published_size(source)
        member_source = source if member_creation else {}
        member_kind = "frozen" if member_creation else source.get("member_kind", "original")
        if creation:
            source = {"entity_id": self.repository._entity_id("cloud_project", session["project_id"]),
                "entity_type": "cloud_project", "project_id": session["project_id"],
                "user_id": session["owner_user_id"], "status": "active", "visibility": "private",
                "local_project_id": session["local_project_id"], "created_at": timestamp,
                **{key: session[key] for key in ("workspace_id", "organization_id") if key in session}}
            group = {"entity_id": self.repository._entity_id("cloud_project_group", session["group_id"]),
                "entity_type": "cloud_project_group", "group_id": session["group_id"],
                "owner_user_id": session["owner_user_id"], "user_id": session["owner_user_id"],
                "original_project_id": session["project_id"], "name": session["name"],
                "status": "preparing", "access_version": 0, "created_at": timestamp, "updated_at": timestamp,
                **{key: session[key] for key in ("workspace_id", "organization_id") if key in session}}
        elif member_creation:
            source = {"entity_id": self.repository._entity_id("cloud_project", session["project_id"]),
                "entity_type": "cloud_project", "project_id": session["project_id"],
                "user_id": session["owner_user_id"], "status": "active", "visibility": "private",
                "local_project_id": session["local_project_id"], "source_project_id": session["source_project_id"],
                "created_at": timestamp,
                **{key: group[key] for key in ("workspace_id", "organization_id") if key in group}}
        record = {
            **source, "group_id": group["group_id"], "member_kind": member_kind,
            **{key: session[key] for key in ("workspace_id", "organization_id") if key in session},
            "name": session["name"], "document_bucket": bucket, "document_key": candidate,
            "document_size_bytes": session["size_bytes"],
            "document_revision": session["base_revision"] + 1,
            "document_version_id": copied.get("VersionId") or "",
            "document_upload_session_id": session["entity_id"],
            "storage_mode": cloud_project_storage_mode(), "storage_provider": session["storage_provider"],
            "updated_at": timestamp, "updated_by_user_id": caller, "updated_by_email": "",
        }
        if session.get("rename_project"):
            record["display_name_override"] = session["name"]
        if member_kind == "frozen":
            from .cloud_project_family import frozen_default_label
            label = (source.get("frozen_default_label") if not member_creation and source.get("name") == session["name"]
                     else frozen_default_label(session["name"], group.get("name", "")))
            record.pop("frozen_default_label", None)
            if label is not None:
                record["frozen_default_label"] = label
        result = {**record, "can_write": True}
        completed = {**session, "status": "completed", "updated_at": timestamp,
                     "closed_at_epoch": int(time.time()), "published_etag": final["ETag"], "result": result}
        group_condition = snapshot_condition(session["group_snapshot"], self._group_fields(session))
        group_condition["ExpressionAttributeNames"].update({"#title": "name", "#updated": "updated_at"})
        group_condition.setdefault("ExpressionAttributeValues", {}).update({
            ":title": session["name"] if session.get("rename_project") else group.get("display_name_override") or session["name"],
            ":updated": timestamp})
        group_update = "SET #title = :title, #updated = :updated"
        if session.get("rename_project"):
            group_condition["ExpressionAttributeNames"]["#title_override"] = "display_name_override"
            group_update += ", #title_override = :title"
        session_condition = snapshot_condition(session, SESSION_STATE_FIELDS)
        session_condition["ConditionExpression"] += " AND #expiry > :now"
        session_condition["ExpressionAttributeNames"]["#expiry"] = "expires_at_epoch"
        session_condition["ExpressionAttributeValues"][":now"] = int(time.time())
        def refresh_expiry():
            # Accounting contention may outlive the remaining session lifetime.
            session_condition["ExpressionAttributeValues"][":now"] = int(time.time())
        operations = [
            {"Put": {"TableName": self.table.name, "Item": record,
                **({"ConditionExpression": "attribute_not_exists(entity_id)"} if creation or member_creation
                   else snapshot_condition(session["source_snapshot"], PROJECT_STATE_FIELDS))}},
            ({"Put": {"TableName": self.table.name, "Item": group,
                "ConditionExpression": "attribute_not_exists(entity_id)"}} if creation else
             {"Update": {"TableName": self.table.name, "Key": {"entity_id": group["entity_id"]},
                "UpdateExpression": group_update, **group_condition}}),
            {"Put": {"TableName": self.table.name, "Item": completed, **session_condition}},
            *self._editor_checks(session.get("grant_snapshot", {}), receipt),
        ]
        if member_creation:
            operations.append({"ConditionCheck": {"TableName": self.table.name,
                "Key": {"entity_id": member_source["entity_id"]},
                **snapshot_condition(session["member_source_snapshot"], PROJECT_STATE_FIELDS)}})

        def prepare_group_write():
            refresh_expiry()
            from .cloud_project_family import FAMILY_GROUP_FIELDS, published_group
            latest = group if creation else self.repository.get_cloud_project_group(session["group_id"])
            if not creation:
                self._check_snapshot(session, member_source if member_creation else source, latest,
                    session.get("grant_snapshot", {}))
            if "family_version" in latest:
                updated = published_group(latest, project_id=session["project_id"], member_kind=member_kind,
                    before_bytes=before_bytes, size_bytes=session["size_bytes"], created=member_creation)
            elif "required_frozen" in session or "required_frozen" in latest:
                required = [item["project_id"] for item in session["required_frozen"]] if "required_frozen" in session else latest["required_frozen"]
                updated = {**latest, "family_version": 1, "default_project_id": session["project_id"],
                    "published_member_count": 1, "published_bytes": session["size_bytes"], "content_version": 1,
                    "required_frozen": required, "remaining_frozen": required}
            else:
                return
            updated["updated_at"] = timestamp
            if member_kind == "original":
                if session.get("rename_project"):
                    updated["display_name_override"] = session["name"]
                updated["name"] = updated.get("display_name_override") or session["name"]
            operations[1] = {"Put": {"TableName": self.table.name, "Item": updated,
                **({"ConditionExpression": "attribute_not_exists(entity_id)"} if creation
                   else snapshot_condition(latest, FAMILY_GROUP_FIELDS))}}
        try:
            self._quota(session).transact(operations,
                {session["owner_user_id"]: (0, session["size_bytes"] - before_bytes, -int(session["reserved_bytes"]))},
                admit=(session["owner_user_id"],), growth=(session["owner_user_id"],) if session["size_bytes"] > before_bytes else (),
                require_ready=True, check_slots=(session["owner_user_id"],) if creation else (),
                before_attempt=prepare_group_write, authorization_checks=lambda: self._scope_authorization(session))
        except (ValueError, PermissionError) as exc:
            # Admission failed before a transaction was sent. This candidate
            # cannot be the winner of another invocation (keys are per attempt).
            self._discard(client, bucket, candidate)
            current = self._read(caller, operation)
            if current.get("status") == "completed":
                return current["result"]
            if current.get("status") in ("aborted", "expired", "conflicted"):
                raise UploadError("SESSION_" + current["status"].upper(), f"Cloud upload session is {current['status']}.") from exc
            if current.get("status") == "pending":
                try:
                    latest_source, latest_group, latest_grant, _ = self._session_context(session)
                except (FileNotFoundError, PermissionError, ValueError) as changed:
                    if getattr(changed, "status", 409) >= 500:
                        raise
                    self._close(session, "conflicted")
                    raise
                # A concurrent shrinking save can make this attempt's obsolete
                # accounting delta negative before its project CAS is sent.
                # Report the original revision/access conflict, not ledger drift.
                self._check_snapshot(session, latest_source, latest_group, latest_grant)
            raise
        except ClientError as exc:
            if not condition_failed(exc):
                # A timeout/service failure may follow a successful commit.
                # Retain candidate bytes until reconciliation knows the outcome.
                raise
            current = self._read(caller, operation)
            # Conditional cancellation proves THIS transaction did not commit.
            self._discard(client, bucket, candidate)
            if current.get("status") == "completed":
                return current["result"]
            if current.get("status") in ("aborted", "expired"):
                raise UploadError("SESSION_" + current["status"].upper(), f"Cloud upload session is {current['status']}.") from exc
            if int(session["expires_at_epoch"]) <= int(time.time()):
                self._close(session, "expired")
                raise UploadError("SESSION_EXPIRED", "Cloud upload session expired.", 410) from exc
            # Determine which fixed guard failed. A transaction can lose to a
            # grant or auth change while source content remains unchanged.
            try:
                latest_source, latest_group, latest_grant, _ = self._session_context(session)
            except (FileNotFoundError, PermissionError, ValueError) as changed:
                if getattr(changed, "status", 409) >= 500:
                    raise
                self._close(session, "conflicted")
                if session.get("uploader_role", "owner") == "owner":
                    raise UploadError("REVISION_CONFLICT", "Cloud project revision or access conflict. Start a new upload operation.") from changed
                raise
            self._check_snapshot(session, latest_source, latest_group, latest_grant)
            if self.authorization_checks:
                self.authorization_checks()
            self._close(session, "conflicted")
            raise UploadError("REVISION_CONFLICT", "Cloud project revision or access conflict. Start a new upload operation.") from exc
        self._discard(client, bucket, staging)
        return result
