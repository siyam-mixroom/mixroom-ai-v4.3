"""Authenticated delivery of immutable Original publications; no download ledger."""
from __future__ import annotations

import base64
import binascii
import re
import time
from urllib.parse import quote

from botocore.exceptions import ClientError

from .app_auth_tokens import AppAuthTokenError, mint_token, verify_token
from .cloud_object_storage import object_client_matches_location
from .cloud_project_permissions import resolve_cloud_project_group_access, valid_editor_grant, same_project_scope, workspace_project_access
from .cloud_project_upload_sessions import CloudProjectUploadSessions, MAX_COPY_BYTES, _storage_location

AUDIENCE = "mixroom-cloud-project-download"
TOKEN_USE = "cloud_project_download"
TRANSFER_SECONDS = 3600
STORAGE_URL_SECONDS = 60
CONTENT_PATH = "/v1/cloud-projects/downloads/content"
_RECEIPT = re.compile(r"cloud_project_upload#[0-9a-f]{64}\Z")
_FINAL = re.compile(r"cloud-project-groups/([0-9a-f]{64})/[0-9a-f]{32}\.mixroom\Z")


class DownloadError(Exception):
    def __init__(self, status, code, message, *, headers=None):
        super().__init__(message)
        self.status, self.code, self.headers = status, code, headers or {}


def text(value, name):
    if not isinstance(value, str) or not value.strip() or len(value) > 256:
        raise DownloadError(400, "INVALID_REQUEST", f"Invalid {name}.")
    return value.strip()


def number(value):
    try:
        result = int(value)
    except (TypeError, ValueError, OverflowError):
        result = -1
    if isinstance(value, bool) or value != result or result < 0:
        raise DownloadError(409, "PUBLICATION_NOT_READY", "Publish this Original with the updated upload protocol.")
    return result


def normalize_range(value, size):
    """Return a closed single range; never forward unchecked range syntax."""
    if value is None:
        return None
    match = re.fullmatch(r"bytes=([0-9]*)-([0-9]*)", value) if isinstance(value, str) and len(value) <= 100 else None
    failure = DownloadError(416, "INVALID_RANGE", "Requested byte range is unavailable.",
        headers={"Content-Range": f"bytes */{size}"})
    if not match or not any(match.groups()) or size <= 0:
        raise failure
    left, right = match.groups()
    if not left:
        count = int(right)
        if count <= 0:
            raise failure
        start, end = max(0, size - count), size - 1
    else:
        start, end = int(left), int(right) if right else size - 1
        if start >= size or end < start:
            raise failure
        end = min(end, size - 1)
    return start, end


def etag_matches(value, etag):
    # RFC strong If-Match comparison. Dates/weak If-Range validators do not match.
    return isinstance(value, str) and (value.strip() == "*" or etag in [v.strip() for v in value.split(",")])


class CloudProjectDownloads:
    def __init__(self, repository):
        self.repository = repository
        self.table = repository._table
        if self.table is None:
            raise DownloadError(503, "DOWNLOAD_UNAVAILABLE", "Cloud downloads are unavailable. Please retry.")

    def _snapshot(self, caller, group_id, project_id, receipt_id, link_locator_id=None):
        ids = [self.repository._entity_id("cloud_project_group", group_id),
            self.repository._entity_id("cloud_project", project_id),
            self.repository._cloud_project_grant_entity_id(group_id, caller), receipt_id]
        if link_locator_id is not None:
            ids.append(link_locator_id)
        response = self.table.meta.client.transact_get_items(TransactItems=[
            {"Get": {"TableName": self.table.name, "Key": {"entity_id": key}}} for key in ids])
        rows = response.get("Responses", [])
        if len(rows) != len(ids):
            raise DownloadError(503, "DOWNLOAD_UNAVAILABLE", "Cloud downloads are unavailable. Please retry.")
        return [row.get("Item") or {} for row in rows]

    @staticmethod
    def _retryable(exc):
        code = exc.response.get("Error", {}).get("Code")
        if code in {"TransactionConflictException", "TransactionInProgressException", "ProvisionedThroughputExceededException", "ThrottlingException"}:
            return True
        if code == "TransactionCanceledException":
            reasons = exc.response.get("CancellationReasons") or []
            return all(r.get("Code") in {"None", "TransactionConflict", "ProvisionedThroughputExceeded", "ThrottlingError"} for r in reasons)
        return False

    def _context(self, caller, group_id, project_id, receipt_id=None, *, share_token=None, reference=None):
        from .cloud_project_links import locator_id, matches, valid_reference
        link_error = None
        if share_token is not None:
            try:
                key = locator_id(share_token)
                record = self.repository._get_cloud_project_record(key)
                reference = {"locator_id": key, "generation": number(record.get("generation"))} if record else None
                if reference is None:
                    raise DownloadError(404, "INVALID_LINK", "This project link is no longer available.")
            except DownloadError as exc:
                link_error = exc
                reference = None
        if reference is not None and not valid_reference(reference):
            raise DownloadError(403, "INVALID_TRANSFER", "Invalid project link reference.")
        for attempt in range(3):
            try:
                if receipt_id is None:
                    project = self.repository.get_cloud_project(project_id)
                    if not project:
                        raise DownloadError(404, "PROJECT_NOT_FOUND", "Cloud project is unavailable.")
                    locator = project.get("document_upload_session_id")
                    if not isinstance(locator, str) or not _RECEIPT.fullmatch(locator):
                        # Check access before exposing preparation status.
                        locator = "cloud_project_upload#" + "0" * 64
                else:
                    locator = receipt_id
                rows = self._snapshot(caller, group_id, project_id, locator, reference["locator_id"] if reference else None)
                group, project, grant, receipt = rows[:4]
                if group.get("status") == "deleted":
                    raise DownloadError(404, "GROUP_NOT_FOUND", "This cloud project was deleted.")
                if "family_version" in group:
                    from .cloud_project_family import family_counters
                    from .cloud_upload_errors import UploadError, UploadDenied, UploadMissing
                    try:
                        family_counters(group)
                    except (UploadError, ValueError) as exc:
                        raise DownloadError(503, "FAMILY_STATE_INVALID", "Cloud family metadata is unavailable.") from exc
                link_record = rows[4] if reference else {}
                if (group.get("entity_id") != self.repository._entity_id("cloud_project_group", group_id)
                        or group.get("group_id") != group_id
                        or (project.get("member_kind") == "original" and group.get("original_project_id") != project_id)
                        or (project.get("member_kind") == "frozen" and group.get("family_version") != 1)
                        or not same_project_scope(group, project)
                        or project.get("entity_id") != self.repository._entity_id("cloud_project", project_id)
                        or project.get("entity_type") != "cloud_project" or project.get("project_id") != project_id
                        or project.get("status") != "active" or project.get("group_id") != group_id
                        or project.get("user_id") != group.get("owner_user_id")
                        or project.get("storage_mode") not in {"s3_mixroom", "blob_mixroom"}
                        ):
                    raise DownloadError(404, "PROJECT_NOT_FOUND", "Cloud project is unavailable.")
                from .cloud_project_permissions import valid_direct_grant
                if caller != group.get("owner_user_id") and grant and not valid_direct_grant(grant, group_id, caller):
                    raise DownloadError(409 if reference or share_token is not None else 403,
                        "ACCESS_STATE_INVALID" if reference or share_token is not None else "ACCESS_DENIED",
                        "Project access metadata is invalid.")
                access = resolve_cloud_project_group_access(caller, group, grant)
                if project.get("workspace_id"):
                    from .cloud_upload_errors import UploadError, UploadDenied, UploadMissing
                    try:
                        access = workspace_project_access(self.repository, caller, project, group, grant)
                    except (UploadError, UploadDenied, UploadMissing) as exc:
                        raise DownloadError(exc.status, exc.code, str(exc)) from exc
                    if share_token is not None or reference is not None:
                        raise DownloadError(403, "ACCESS_DENIED", "Workspace projects require member access.")
                link_valid = bool(reference and matches(group, link_record, reference))
                if not access["can_read"] and link_valid and group.get("general_access") == "anyone":
                    from . import config
                    if config.CLOUD_PROJECT_SHARING_ENABLED and config.CLOUD_PROJECT_INVITATION_LINKS_ENABLED:
                        access = {**access, "role": "viewer", "can_read": True, "access_source": "link"}
                if link_valid:
                    access["link_reference"] = reference
                if not access["can_read"] and link_error is not None and link_error.status >= 500:
                    raise link_error
                if not access["can_read"]:
                    raise DownloadError(403, "ACCESS_DENIED", "You no longer have access to this cloud project.")
                if project.get("member_kind") not in {"original", "frozen"}:
                    raise DownloadError(409, "PUBLICATION_NOT_READY", "This cloud member kind is unsupported.")
                number(group.get("access_version"))
                if not isinstance(project.get("document_upload_session_id"), str) or not _RECEIPT.fullmatch(project["document_upload_session_id"]):
                    raise DownloadError(409, "PUBLICATION_NOT_READY", "Publish this Original with the updated upload protocol.")
                if receipt_id is None and project.get("document_upload_session_id") != locator:
                    current_locator = project.get("document_upload_session_id")
                    if isinstance(current_locator, str) and _RECEIPT.fullmatch(current_locator):
                        continue  # Publication moved between discovery and the snapshot.
                    raise DownloadError(409, "PUBLICATION_NOT_READY", "Publish this Original with the updated upload protocol.")
                self._validate_receipt(receipt, locator, group, project, current=receipt_id is None)
                return group, project, access, receipt
            except ClientError as exc:
                if not self._retryable(exc):
                    raise
        raise DownloadError(503, "DOWNLOAD_CONTENTION", "Cloud project changed during authorization. Please retry.")

    @staticmethod
    def _validate_receipt(receipt, receipt_id, group, project, *, current, check_routing=True):
        result = receipt.get("result") or {}
        location = receipt.get("storage_location") or {}
        if not isinstance(result, dict) or not isinstance(location, dict):
            raise DownloadError(409, "PUBLICATION_NOT_READY", "The cloud publication metadata is invalid.")
        key = result.get("document_key")
        final = _FINAL.fullmatch(key) if isinstance(key, str) else None
        etag = receipt.get("published_etag")
        uploader, role = receipt.get("user_id"), receipt.get("uploader_role", "owner")
        owner = group["owner_user_id"]
        valid_uploader = role == "owner" and uploader == owner
        try:
            creation = CloudProjectUploadSessions._creation(receipt)
            member_creation = CloudProjectUploadSessions._member_creation(receipt)
        except ValueError as exc:
            raise DownloadError(409, "PUBLICATION_NOT_READY", "The cloud creation receipt is invalid.") from exc
        if creation:
            valid_uploader = (valid_uploader and result.get("local_project_id") == receipt["local_project_id"]
                and isinstance(receipt.get("operation_id"), str)
                and CloudProjectUploadSessions._session_id(uploader, receipt["operation_id"]) == receipt_id)
        if role == "editor" and uploader != owner:
            operation = receipt.get("operation_id")
            source_snapshot = receipt.get("member_source_snapshot") if member_creation else receipt.get("source_snapshot")
            group_snapshot = receipt.get("group_snapshot")
            source_id = receipt.get("source_project_id") if member_creation else project["project_id"]
            valid_uploader = (isinstance(uploader, str) and uploader and isinstance(operation, str) and operation
                and CloudProjectUploadSessions._session_id(uploader, operation) == receipt_id
                and (valid_editor_grant(receipt.get("grant_snapshot"), group["group_id"], uploader)
                     or project.get("workspace_id") and CloudProjectUploadSessions._workspace_receipt_editor(receipt))
                and isinstance(source_snapshot, dict) and isinstance(group_snapshot, dict)
                and source_snapshot.get("user_id") == owner
                and source_snapshot.get("entity_id") == "cloud_project#" + source_id
                and source_snapshot.get("entity_type") == "cloud_project"
                and source_snapshot.get("status") == "active"
                and source_snapshot.get("project_id") == source_id
                and (source_snapshot.get("group_id") == group["group_id"]
                     or project.get("workspace_id") and not source_snapshot.get("group_id") and group_snapshot.get("status") == "preparing")
                and source_snapshot.get("member_kind", "original") in {"original", "frozen"}
                and same_project_scope(source_snapshot, group)
                and (member_creation or source_snapshot.get("document_revision") == receipt.get("base_revision"))
                and group_snapshot.get("owner_user_id") == owner
                and group_snapshot.get("user_id") == owner
                and group_snapshot.get("entity_id") == "cloud_project_group#" + group["group_id"]
                and group_snapshot.get("entity_type") == "cloud_project_group"
                and group_snapshot.get("group_id") == group["group_id"]
                and isinstance(group_snapshot.get("original_project_id"), str)
                and (project.get("member_kind") == "frozen" or group_snapshot.get("original_project_id") == project["project_id"])
                and group_snapshot.get("status") in ({"active", "preparing"} if project.get("workspace_id") else {"active"})
                and same_project_scope(group_snapshot, group)
                and result.get("updated_by_user_id") == uploader)
        invalid = (receipt.get("entity_id") != receipt_id or not _RECEIPT.fullmatch(receipt_id)
            or receipt.get("entity_type") != "cloud_project_upload" or receipt.get("status") != "completed"
            or receipt.get("owner_user_id") != group["owner_user_id"]
            or not valid_uploader
            or receipt.get("group_id") != group["group_id"] or receipt.get("project_id") != project["project_id"]
            or result.get("user_id") != group["owner_user_id"] or result.get("group_id") != group["group_id"]
            or result.get("project_id") != project["project_id"] or result.get("member_kind") not in {"original", "frozen"}
            or result.get("member_kind") != project.get("member_kind")
            or (member_creation and (result.get("member_kind") != "frozen"
                or result.get("local_project_id") != receipt.get("local_project_id")
                or result.get("source_project_id") != receipt.get("source_project_id")))
            or result.get("entity_id") != project["entity_id"] or result.get("entity_type") != "cloud_project"
            or result.get("status") != "active"
            or result.get("document_upload_session_id") != receipt_id
            or not same_project_scope(result, project) or not same_project_scope(project, group) or not same_project_scope(result, group)
            or not final or final.group(1) != receipt_id.split("#")[1]
            or not isinstance(etag, str) or not re.fullmatch(r'"[^"\r\n]+"', etag)
            or result.get("document_bucket") != receipt.get("document_bucket")
            or receipt.get("document_bucket") != location.get("bucket")
            or result.get("storage_provider") != receipt.get("storage_provider")
            or receipt.get("storage_provider") != location.get("provider"))
        if invalid:
            raise DownloadError(409, "PUBLICATION_NOT_READY", "The cloud publication is not ready for authenticated downloads.")
        if not 0 < number(receipt.get("size_bytes")) <= MAX_COPY_BYTES or number(result.get("document_size_bytes")) != number(receipt.get("size_bytes")) or number(result.get("document_revision")) != number(receipt.get("base_revision")) + 1:
            raise DownloadError(409, "PUBLICATION_NOT_READY", "The cloud publication metadata is inconsistent.")
        if current and any(result.get(field) != project.get(field) for field in (
            "document_key", "document_bucket", "document_revision", "document_size_bytes", "document_version_id", "storage_provider")):
            raise DownloadError(409, "PUBLICATION_NOT_READY", "The current cloud publication does not match its receipt.")
        checksum = receipt.get("content_md5")
        try:
            digest = base64.b64decode(checksum, validate=True)
            valid_checksum = len(digest) == 16 and base64.b64encode(digest).decode() == checksum
        except (TypeError, ValueError, binascii.Error):
            valid_checksum = False
        if not valid_checksum:
            raise DownloadError(409, "PUBLICATION_NOT_READY", "The cloud publication has no verified checksum.")
        if check_routing and receipt.get("storage_location") != _storage_location():
            raise DownloadError(503, "STORAGE_CONFIGURATION_CHANGED", "Cloud storage routing changed. Downloads are temporarily unavailable.")

    @staticmethod
    def _manifest(group, access, receipt):
        result = receipt["result"]
        return {"group_id": group["group_id"], "project_id": receipt["project_id"],
            "owner_user_id": group["owner_user_id"], "role": access["role"],
            **{key: result[key] for key in ("workspace_id", "organization_id") if key in result},
            **({"can_manage_access": access["can_manage_access"], "workspace_can_write": access["can_write"]} if result.get("workspace_id") else {}),
            "member_kind": result["member_kind"],
            "revision": number(result["document_revision"]), "size_bytes": number(receipt["size_bytes"]),
            "content_md5": receipt["content_md5"], "etag": receipt["published_etag"]}

    def initialize(self, caller, group_id, project_id, *, share_token=None):
        caller, group_id, project_id = text(caller, "account"), text(group_id, "group_id"), text(project_id, "project_id")
        group, source, access, receipt = self._context(caller, group_id, project_id, share_token=share_token)
        expires = int(time.time()) + TRANSFER_SECONDS
        token = mint_token({"sub": caller, "aud": AUDIENCE, "group_id": group_id, "project_id": project_id,
            "publication_session_id": receipt["entity_id"], "exp": expires,
            **({"link_reference": access["link_reference"]} if "link_reference" in access else {})}, ttl_seconds=TRANSFER_SECONDS, token_use=TOKEN_USE)
        from .cloud_project_family import member_display_name
        return {**self._manifest(group, access, receipt), "account_user_id": caller,
            **({"display_name": member_display_name(source, group, receipt)} if source.get("display_name_override") else {}),
            **({"access_source": access.get("access_source", "direct"), "link_reference": access["link_reference"]} if "link_reference" in access else {}), "expires_at_epoch": expires,
            "download_path": CONTENT_PATH, "transfer_token": token}

    def authorize(self, caller, payload):
        token = payload.get("transfer_token")
        if not isinstance(token, str) or len(token) > 8192 or not token.isascii():
            raise DownloadError(403, "INVALID_TRANSFER", "Invalid cloud transfer token.")
        try:
            claims = verify_token(token, expected_audience=AUDIENCE)
        except AppAuthTokenError as exc:
            expired = "expired" in str(exc).lower()
            raise DownloadError(410 if expired else 403, "TRANSFER_EXPIRED" if expired else "INVALID_TRANSFER",
                "Start a new cloud download." if expired else "Invalid cloud transfer token.") from exc
        if claims.get("token_use") != TOKEN_USE or claims.get("sub") != caller:
            raise DownloadError(403, "INVALID_TRANSFER", "This transfer belongs to another account or purpose.")
        group_id, project_id = text(claims.get("group_id"), "group_id"), text(claims.get("project_id"), "project_id")
        receipt_id = claims.get("publication_session_id")
        if not isinstance(receipt_id, str) or not _RECEIPT.fullmatch(receipt_id):
            raise DownloadError(403, "INVALID_TRANSFER", "Invalid publication reference.")
        group, _, access, receipt = self._context(caller, group_id, project_id, receipt_id, reference=claims.get("link_reference"))
        method = payload.get("method")
        if method not in {"GET", "HEAD"}:
            raise DownloadError(400, "INVALID_REQUEST", "Invalid download method.")
        size, etag = number(receipt["size_bytes"]), receipt["published_etag"]
        if payload.get("if_match") is not None and not etag_matches(payload["if_match"], etag):
            raise DownloadError(412, "OBJECT_PRECONDITION_FAILED", "The requested object validator does not match.")
        byte_range = normalize_range(payload.get("range"), size) if method == "GET" else None
        if byte_range and payload.get("if_range") is not None and payload["if_range"] != etag:
            byte_range = None
        result = receipt["result"]
        params = {"Bucket": result["document_bucket"], "Key": result["document_key"], "IfMatch": etag}
        headers = {"If-Match": etag, "Accept-Encoding": "identity"}
        if receipt["storage_provider"] == "s3" and result.get("document_version_id"):
            params["VersionId"] = result["document_version_id"]
        length, status = size, 200
        response_headers = {"Content-Type": "application/octet-stream", "Cache-Control": "private, no-store",
            "Accept-Ranges": "bytes", "ETag": etag, "X-Content-Type-Options": "nosniff",
            "X-Mixroom-Revision": str(number(result["document_revision"])), "X-Mixroom-Content-MD5": receipt["content_md5"]}
        # RFC 5987 filename avoids header injection and filesystem separators.
        name = str(result.get("name") or "mixroom-project").replace("/", "_").replace("\\", "_")[:512]
        response_headers["Content-Disposition"] = "attachment; filename=\"mixroom-project.mixroom\"; filename*=UTF-8''" + quote(name + ".mixroom", safe="")
        if byte_range:
            start, end = byte_range
            params["Range"] = headers["Range"] = f"bytes={start}-{end}"
            length, status = end - start + 1, 206
            response_headers["Content-Range"] = f"bytes {start}-{end}/{size}"
        response_headers["Content-Length"] = str(length)
        client = self.repository._object_client()
        if client is None:
            raise DownloadError(503, "DOWNLOAD_UNAVAILABLE", "Cloud storage is unavailable. Please retry.")
        if not object_client_matches_location(client, receipt["storage_location"]):
            raise DownloadError(503, "STORAGE_CONFIGURATION_CHANGED", "Cloud storage routing changed. Downloads are temporarily unavailable.")
        upstream_url = client.generate_presigned_url("head_object" if method == "HEAD" else "get_object",
            Params=params, ExpiresIn=STORAGE_URL_SECONDS)
        return {"status": status, "response_headers": response_headers, "upstream_url": upstream_url,
            "upstream_headers": headers, "manifest": self._manifest(group, access, receipt)}
