"""Authenticated, safe serialization around the existing upload protocol."""
from . import config
from .auth import verify_app_bearer
from .app_auth_tokens import AppAuthTokenError
from .cloud_project_downloads import CloudProjectDownloads, number
from .cloud_project_permissions import workspace_project_access
from .cloud_project_upload_sessions import CloudProjectUploadSessions, snapshot_condition
from .cloud_upload_errors import UploadError, UploadDenied, UploadMissing

PUBLIC_MAX_BYTES = 512 * 1024 * 1024
PROJECT_FIELDS = ("project_id", "user_id", "name", "group_id", "member_kind", "status",
    "storage_mode", "document_revision", "document_size_bytes", "document_upload_session_id",
    "created_at", "updated_at", "local_project_id", "source_project_id", "workspace_id", "organization_id")


class CloudProjectOwnerUploads:
    def __init__(self, repository, accounts, bearer):
        self.repository, self.accounts, self.bearer = repository, accounts, bearer
        self.claims = verify_app_bearer(bearer)
        self.caller = self.claims["sub"]
        self.sessions = CloudProjectUploadSessions(repository, authorization_checks=self._authorization,
            allow_editor=config.CLOUD_PROJECT_EDITOR_UPLOADS_ENABLED)

    def _authorization(self):
        claims = verify_app_bearer(self.bearer)
        if (claims["sub"], claims["sid"]) != (self.caller, self.claims["sid"]):
            raise AppAuthTokenError("Account session changed.")
        account = self.accounts._auth_accounts.get_item(
            Key={"user_id": self.caller}, ConsistentRead=True).get("Item") or {}
        if (account.get("user_id") != self.caller or account.get("status", "active") != "active"
                or account.get("deleted_at")):
            raise AppAuthTokenError("Account is no longer active.")
        return [
            {"ConditionCheck": {"TableName": self.accounts._auth_accounts.name,
                "Key": {"user_id": self.caller},
                **snapshot_condition(account, ("user_id", "status", "deleted_at"))}},
            {"ConditionCheck": {"TableName": self.accounts._auth_sessions.name,
                "Key": {"session_id": claims["sid"]},
                **snapshot_condition({"user_id": self.caller}, ("user_id",))}},
        ]

    def _session(self, project_id, operation_id):
        record = self.sessions._read(self.caller, operation_id)
        if not record:
            raise UploadMissing("SESSION_NOT_FOUND", "This upload has not been initialized.")
        if record.get("project_id") != project_id:
            raise UploadDenied("OWNER_REQUIRED", "This upload belongs to another project.")
        if record.get("status") not in {"pending", "completed", "aborted", "expired", "conflicted"}:
            raise UploadError("INVALID_SESSION", "Cloud upload metadata is unavailable.", 503)
        self.sessions._role(record)
        return record

    def _editor_gate(self):
        if not config.CLOUD_PROJECT_EDITOR_UPLOADS_ENABLED:
            raise UploadError("EDITOR_PUBLICATION_DISABLED", "Editor cloud publication is temporarily disabled. Your local work is kept.", 503)

    @staticmethod
    def _owner_quota_error(exc):
        if exc.code in {"STORAGE_QUOTA_EXCEEDED", "PROJECT_QUOTA_EXCEEDED", "CLOUD_CAPABILITY_REQUIRED", "ACCOUNTING_NOT_READY"}:
            raise type(exc)(exc.code, "The project owner's cloud capacity or accounting prevents this save. Your local work is kept.", exc.status) from exc
        raise exc

    def initialize(self, project_id, payload):
        allowed = {"project_id", "operation_id", "expected_revision", "name", "size_bytes", "content_md5", "source_mode", "local_project_id",
            "group_id", "source_project_id", "member_kind", "required_frozen", "workspace_id", "organization_id"}
        if not isinstance(payload, dict) or set(payload) - allowed or payload.get("project_id", project_id) != project_id:
            raise UploadError("INVALID_REQUEST", "Use the selected project and supported upload fields.", 400)
        size = payload.get("size_bytes")
        if isinstance(size, bool) or not isinstance(size, int) or not 0 < size <= PUBLIC_MAX_BYTES:
            raise UploadError("INVALID_REQUEST", "The project bundle exceeds the supported upload size.", 400)
        source = self.repository.get_cloud_project(project_id)
        existing = self.sessions._read(self.caller, payload.get("operation_id")) if isinstance(payload.get("operation_id"), str) else {}
        creation = payload.get("source_mode") == "create_original"
        member_creation = payload.get("source_mode") == "create_member"
        if not source and not existing and not (creation or member_creation):
            raise UploadMissing("PROJECT_NOT_FOUND", "The cloud project is no longer available.")
        owner = self.repository.get_cloud_project_group(payload.get("group_id", "")).get("owner_user_id") if member_creation else source.get("user_id")
        editor = existing.get("uploader_role") == "editor" if existing else not creation and owner != self.caller
        if editor:
            if not existing and not member_creation and not source.get("workspace_id"):
                group_id = source.get("group_id")
                if not isinstance(group_id, str) or not group_id:
                    raise UploadDenied("OWNER_REQUIRED", "Only the owner can prepare an ungrouped Original.")
                self.sessions._publication_context(self.caller, project_id, group_id, allow_editor=True)
            self._editor_gate()
        if not existing and not (creation or member_creation) and ((source.get("organization_id") and not source.get("workspace_id"))
                or source.get("member_kind", "original") not in {"original", "frozen"} or source.get("status") != "active"
                or source.get("entity_type") != "cloud_project" or not source.get("document_key")
                or source.get("storage_mode") not in {"s3_mixroom", "blob_mixroom"}):
            raise UploadError("UNSUPPORTED_PROJECT", "This upload requires an existing personal cloud Original.")
        try:
            result = self.sessions.initialize(self.caller, {**payload, "project_id": project_id})
        except (UploadError, UploadDenied) as exc:
            if editor:
                self._owner_quota_error(exc)
            raise
        response = self.status(project_id, payload["operation_id"])
        if result["status"] == "pending":
            response.update(upload_url=result["upload_url"], upload_headers=result["upload_headers"])
        return response

    def status(self, project_id, operation_id):
        record = self._session(project_id, operation_id)
        response = {"status": record["status"], "operation_id": operation_id,
            "owner_user_id": record["owner_user_id"], "uploader_user_id": self.caller,
            "uploader_role": record.get("uploader_role", "owner"),
            "project_id": project_id, "group_id": record["group_id"],
            "base_revision": number(record["base_revision"]), "size_bytes": number(record["size_bytes"]),
            "content_md5": record["content_md5"], "name": record["name"],
            "expires_at_epoch": number(record["expires_at_epoch"])}
        response.update({key: record[key] for key in ("workspace_id", "organization_id") if key in record})
        workspace_access = None
        if record.get("workspace_id"):
            source = (self.repository.get_cloud_project(project_id) or record.get("member_source_snapshot")
                or {"user_id": record["owner_user_id"], "workspace_id": record["workspace_id"], "organization_id": record["organization_id"]})
            group = self.repository.get_cloud_project_group(record["group_id"])
            workspace_access = workspace_project_access(self.repository, self.caller, source, group or None,
                self.repository.get_cloud_project_group_grant(record["group_id"], self.caller))
            if not workspace_access["can_read"] or group.get("status") == "deleted":
                raise UploadDenied("ACCESS_DENIED", "Workspace project access is no longer available.")
            response.update(can_manage_access=workspace_access["can_manage_access"], workspace_can_write=workspace_access["can_write"])
        if self.sessions._creation(record):
            response.update(source_mode="create_original", local_project_id=record["local_project_id"])
        elif self.sessions._member_creation(record):
            response.update(source_mode="create_member", member_kind="frozen",
                source_project_id=record["source_project_id"], local_project_id=record["local_project_id"])
        if record["status"] == "completed":
            result = record.get("result") or {}
            CloudProjectDownloads._validate_receipt(record, record["entity_id"],
                {"owner_user_id": record["owner_user_id"], "group_id": record["group_id"],
                    **{key: record[key] for key in ("workspace_id", "organization_id") if key in record}}, result,
                current=False, check_routing=False)
            response["cloud_project"] = {**{k: result[k] for k in PROJECT_FIELDS if k in result},
                "owner_user_id": record["owner_user_id"], "role": record.get("uploader_role", "owner"), "can_write": False,
                **({"can_manage_access": workspace_access["can_manage_access"], "workspace_can_write": workspace_access["can_write"]} if workspace_access else {})}
            response["publication"] = {"revision": number(result["document_revision"]),
                "size_bytes": number(record["size_bytes"]), "content_md5": record["content_md5"],
                "etag": record["published_etag"], "publication_id": record["entity_id"]}
        return response

    def complete(self, project_id, operation_id):
        record = self._session(project_id, operation_id)
        if record['status'] == 'completed':
            return self.status(project_id, operation_id)
        editor = record.get('uploader_role') == 'editor'
        if editor:
            self._editor_gate()
        try:
            self.sessions.complete(self.caller, operation_id)
        except (UploadError, UploadDenied) as exc:
            if editor:
                self._owner_quota_error(exc)
            raise
        return self.status(project_id, operation_id)

    def abort(self, project_id, operation_id):
        self._session(project_id, operation_id)
        self.sessions.abort(self.caller, operation_id)
        return self.status(project_id, operation_id)
