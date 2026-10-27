"""Member accounting and explicit preparation for personal cloud families.

The index discovers members; only transactional records and group counters
establish membership, readiness and usage. Existing single-Original groups
acquire these counters only through an explicit publication operation.
"""
from __future__ import annotations

import hashlib
import json
import re

from botocore.exceptions import ClientError

from .cloud_project_upload_sessions import (
    PROJECT_STATE_FIELDS, PUBLICATION_RECEIPT_FIELDS, EDITOR_GROUP_FIELDS,
    personal_cloud_project_id, snapshot_condition, condition_failed,
)
from .cloud_upload_errors import UploadError, UploadDenied
from .cloud_project_permissions import same_project_scope

MEMBER_KINDS = {"original", "frozen"}
FAMILY_FIELDS = ("family_version", "default_project_id", "published_member_count",
    "published_bytes", "content_version", "required_frozen", "remaining_frozen")
FAMILY_GROUP_FIELDS = (*EDITOR_GROUP_FIELDS, *FAMILY_FIELDS, "name", "updated_at", "display_name_override")
MAX_PREPARATION_MEMBERS = 128


def frozen_default_label(name, group_name):
    if not isinstance(name, str) or not isinstance(group_name, str):
        return None
    for style, base in (("plain", group_name if group_name.lower().endswith("frozen mix")
                         else group_name + " Frozen mix"),
                        ("parenthesized", group_name + " (Frozen mix)")):
        if name.casefold() == base.casefold():
            return {"index": 1, "style": style}
        match = re.fullmatch(re.escape(base) + r" ([2-9]|[1-9][0-9]+)", name, re.IGNORECASE)
        if match:
            return {"index": int(match.group(1)), "style": style}
    return None


def member_display_name(source, group, receipt=None):
    override = source.get("display_name_override")
    if isinstance(override, str) and override.strip():
        return override
    name = source.get("name", "")
    if source.get("member_kind") != "frozen":
        return name
    label = source.get("frozen_default_label")
    if label is None and receipt and receipt.get("source_mode") == "create_member":
        prior = receipt.get("member_source_snapshot") or {}
        if prior.get("member_kind", "original") == "original":
            label = frozen_default_label(name, prior.get("name"))
    if not isinstance(label, dict) or label.get("style") not in {"plain", "parenthesized"}:
        return name
    from .cloud_project_quota import whole_bytes
    try:
        index = whole_bytes(label.get("index"))
    except (ValueError, TypeError):
        return name
    if not 1 <= index <= 1000000:
        return name
    title = group.get("name")
    if not isinstance(title, str) or not title.strip():
        return name
    base = title + " (Frozen mix)" if label["style"] == "parenthesized" else (
        title if title.lower().endswith("frozen mix") else title + " Frozen mix")
    return base if index == 1 else f"{base} {index}"


def frozen_cloud_project_id(owner, group_id, uploader, local_id):
    identity = json.dumps(["frozen", group_id, uploader, local_id], separators=(",", ":"))
    return personal_cloud_project_id(owner, identity)


def preparation_inventory(value, owner, group_id):
    if not isinstance(value, list) or len(value) > MAX_PREPARATION_MEMBERS:
        raise UploadError("INVALID_REQUEST", "Use a bounded saved Frozen preparation inventory.", 400)
    result = []
    for item in value:
        if (not isinstance(item, dict) or set(item) != {"local_project_id", "project_id"}
                or any(not isinstance(item.get(field), str) or not item[field]
                    or item[field] != item[field].strip() or len(item[field]) > 256 for field in item)
                or item["project_id"] != frozen_cloud_project_id(owner, group_id, owner, item["local_project_id"])):
            raise UploadError("INVALID_REQUEST", "The Frozen inventory must use stable Owner member identities.", 400)
        result.append(dict(item))
    if len({item["project_id"] for item in result}) != len(result):
        raise UploadError("INVALID_REQUEST", "The Frozen inventory contains duplicate members.", 400)
    return sorted(result, key=lambda item: item["project_id"])


def family_counters(group):
    from .cloud_project_quota import whole_bytes
    if group.get("family_version") != 1 or isinstance(group.get("family_version"), bool):
        raise UploadError("FAMILY_NOT_READY", "Prepare this cloud family before publishing members.", 409)
    if any(field not in group for field in FAMILY_FIELDS):
        raise UploadError("FAMILY_STATE_INVALID", "Cloud family metadata is incomplete.", 503)
    count, size, version = (whole_bytes(group.get(field)) for field in
        ("published_member_count", "published_bytes", "content_version"))
    if count == 0 and group.get("status") != "deleted":
        raise UploadError("FAMILY_STATE_INVALID", "Cloud family accounting is unavailable.", 503)
    if (not isinstance(group.get("default_project_id"), str)
            or not isinstance(group.get("required_frozen"), list)
            or not isinstance(group.get("remaining_frozen"), list)
            or len(group["required_frozen"]) > MAX_PREPARATION_MEMBERS
            or not all(isinstance(item, str) for item in group["required_frozen"] + group["remaining_frozen"])
            or len(set(group["required_frozen"])) != len(group["required_frozen"])
            or len(set(group["remaining_frozen"])) != len(group["remaining_frozen"])
            or not set(group["remaining_frozen"]).issubset(group["required_frozen"])):
        raise UploadError("FAMILY_STATE_INVALID", "Cloud family preparation metadata is unavailable.", 503)
    return count, size, version


def default_project_id(group):
    if "family_version" in group:
        family_counters(group)
        return group["default_project_id"]
    return group.get("original_project_id")


def require_prepared(group):
    if group.get("remaining_frozen"):
        raise UploadError("FAMILY_PREPARATION_INCOMPLETE", "Finish publishing the saved Frozen mixes before sharing.", 409)
    if "family_version" in group:
        family_counters(group)


def declare_preparation(repository, caller, group, inventory, *, authorization_checks=None):
    required = preparation_inventory(inventory, caller, group["group_id"])
    ids = [item["project_id"] for item in required]
    if "required_frozen" in group:
        if group["required_frozen"] != ids:
            raise UploadError("PREPARATION_CHANGED", "Finish the retained family preparation before changing its inventory.")
        return group
    if (group.get("owner_user_id") != caller or group.get("status") != "preparing"
            or group.get("access_version") != 0):
        raise UploadError("PREPARATION_CHANGED", "A first sharing inventory requires a fresh owner-only group.")
    updated = {**group, "required_frozen": ids, "remaining_frozen": ids}
    _quota(repository, group).transact([{"Put": {"TableName": repository._table.name, "Item": updated,
        **snapshot_condition(group, FAMILY_GROUP_FIELDS)}}], {caller: (0, 0, 0)}, require_ready=True,
        authorization_checks=authorization_checks)
    return updated


def published_group(group, *, project_id, member_kind, before_bytes, size_bytes, created=False):
    count, size, version = family_counters(group)
    if member_kind not in MEMBER_KINDS or (member_kind == "original" and project_id != group["original_project_id"]):
        raise UploadError("UNSUPPORTED_PROJECT", "Cloud member identity is invalid.", 409)
    total = size + size_bytes - before_bytes
    if total < 0:
        raise UploadError("ACCOUNTING_NOT_READY", "Cloud family accounting needs reconciliation.", 503)
    return {**group, "published_member_count": count + int(created), "published_bytes": total,
        "content_version": version + 1,
        "remaining_frozen": [item for item in group["remaining_frozen"] if item != project_id]}


def prepare_existing(repository, caller, group_id, inventory, *, authorization_checks=None):
    """Seed verified single-Original totals once, without scanning or repairing."""
    from .cloud_project_downloads import CloudProjectDownloads
    for attempt in range(3):
        group = repository.get_cloud_project_group(group_id)
        if caller != group.get("owner_user_id"):
            raise UploadDenied("OWNER_REQUIRED", "Only the Owner can prepare a project family.")
        required = preparation_inventory(inventory, caller, group_id)
        ids = [item["project_id"] for item in required]
        if "family_version" in group:
            family_counters(group)
            if group["required_frozen"] != ids:
                raise UploadError("PREPARATION_CHANGED", "The declared family inventory changed. Finish the retained preparation first.")
            return group
        original = group.get("original_project_id")
        group, source, _, receipt = CloudProjectDownloads(repository)._context(caller, group_id, original)
        if source.get("member_kind") != "original":
            raise UploadError("UNSUPPORTED_PROJECT", "Family preparation requires the verified Original.")
        updated = {**group, "family_version": 1, "default_project_id": original,
            "published_member_count": 1, "published_bytes": receipt["size_bytes"],
            "content_version": 1, "required_frozen": ids, "remaining_frozen": ids}
        try:
            _quota(repository, group).transact([
                {"Put": {"TableName": repository._table.name, "Item": updated,
                    **snapshot_condition(group, FAMILY_GROUP_FIELDS)}},
                {"ConditionCheck": {"TableName": repository._table.name,
                    "Key": {"entity_id": source["entity_id"]}, **snapshot_condition(source, PROJECT_STATE_FIELDS)}},
                {"ConditionCheck": {"TableName": repository._table.name,
                    "Key": {"entity_id": receipt["entity_id"]}, **snapshot_condition(receipt, PUBLICATION_RECEIPT_FIELDS)}},
            ], {caller: (0, 0, 0)}, require_ready=True, authorization_checks=authorization_checks)
            return updated
        except ClientError as exc:
            if not condition_failed(exc):
                raise
            if attempt == 2:
                raise UploadError("FAMILY_CONTENTION", "Cloud family changed during preparation. Please retry.", 503) from exc


class CloudProjectFamilies:
    """Verified member reads and bounded, receipt-backed Owner deletion."""

    def __init__(self, sharing):
        self.sharing, self.repository, self.table = sharing, sharing.repository, sharing.table

    @staticmethod
    def member_version(member):
        return hashlib.sha256(json.dumps({key: member[key] for key in PROJECT_STATE_FIELDS if key in member},
            sort_keys=True, separators=(",", ":"), default=str).encode()).hexdigest()

    @staticmethod
    def group_version(group):
        return hashlib.sha256(json.dumps({key: group[key] for key in FAMILY_GROUP_FIELDS if key in group},
            sort_keys=True, separators=(",", ":"), default=str).encode()).hexdigest()

    def _verified(self, group, project_id):
        from .cloud_project_downloads import CloudProjectDownloads, DownloadError
        source = self.repository.get_cloud_project(project_id)
        if (source.get("entity_id") != "cloud_project#" + project_id or source.get("entity_type") != "cloud_project"
                or source.get("project_id") != project_id or source.get("group_id") != group["group_id"]
                or source.get("user_id") != group["owner_user_id"] or source.get("status") != "active"
                or source.get("member_kind") not in MEMBER_KINDS
                or not same_project_scope(source, group)
                or (source.get("member_kind") == "original" and project_id != group["original_project_id"])):
            raise DownloadError(404, "PROJECT_NOT_FOUND", "Cloud member is unavailable.")
        receipt_id = source.get("document_upload_session_id")
        if not isinstance(receipt_id, str):
            raise DownloadError(409, "PUBLICATION_NOT_READY", "This member has no verified publication.")
        receipt = self.repository._get_cloud_project_record(receipt_id)
        CloudProjectDownloads._validate_receipt(receipt, receipt_id, group, source, current=True, check_routing=False)
        checks = [{"ConditionCheck": {"TableName": self.table.name, "Key": {"entity_id": item["entity_id"]},
            **snapshot_condition(item, fields)}} for item, fields in
            ((source, PROJECT_STATE_FIELDS), (receipt, PUBLICATION_RECEIPT_FIELDS))]
        return source, receipt, checks

    def _usage(self, group):
        if "family_version" in group:
            count, size, version = family_counters(group)
            return group, count, size, version, []
        # Deleting an older single-Original group is an explicit family
        # operation. Verify its retained receipt without contacting storage.
        source, receipt, checks = self._verified(group, group["original_project_id"])
        updated = {**group, "family_version": 1, "default_project_id": source["project_id"],
            "published_member_count": 1, "published_bytes": receipt["size_bytes"], "content_version": 0,
            "required_frozen": group.get("required_frozen", []), "remaining_frozen": group.get("remaining_frozen", [])}
        return updated, 1, receipt["size_bytes"], 0, checks

    def _survivor(self, group, removed):
        from .cloud_project_downloads import DownloadError
        anchor = group["original_project_id"]
        if anchor != removed:
            try:
                source, _, checks = self._verified(group, anchor)
                return source["project_id"], checks
            except DownloadError as exc:
                if exc.code != "PROJECT_NOT_FOUND":
                    raise
        args = {"IndexName": "group_entity_idx", "KeyConditionExpression": "#group = :group AND begins_with(#id, :prefix)",
            "ExpressionAttributeNames": {"#group": "group_id", "#id": "entity_id"},
            "ExpressionAttributeValues": {":group": group["group_id"], ":prefix": "cloud_project#"}, "Limit": 100}
        while True:
            page = self.table.query(**args)
            for candidate in page.get("Items", []):
                key = candidate.get("entity_id", "")
                if not isinstance(key, str) or not key.startswith("cloud_project#"):
                    continue
                project_id = key.removeprefix("cloud_project#")
                if project_id == removed:
                    continue
                try:
                    source, _, checks = self._verified(group, project_id)
                    return source["project_id"], checks
                except DownloadError as exc:
                    if exc.code not in {"PROJECT_NOT_FOUND", "PUBLICATION_NOT_READY"}:
                        raise
            if not page.get("LastEvaluatedKey"):
                break
            args["ExclusiveStartKey"] = page["LastEvaluatedKey"]
        # An omitted GSI candidate cannot prove there is no survivor. Group
        # totals are authoritative, so retry instead of deleting the group.
        raise DownloadError(503, "MEMBERS_UNAVAILABLE", "A remaining member is not discoverable yet. Please retry.")

    def _receipt(self, caller, entity_id, fingerprint):
        from .cloud_project_sharing import SharingError
        record = self.repository._get_cloud_project_record(entity_id)
        if not record:
            return None
        if (record.get("entity_id") != entity_id or record.get("entity_type") != "cloud_project_deletion"
                or record.get("schema_version") != 1 or record.get("owner_user_id") != caller
                or record.get("status") != "completed" or not isinstance(record.get("result"), dict)
                or record["result"].get("deletion_id") != entity_id
                or record["result"].get("owner_user_id") != caller
                or record["result"].get("group_id") != record.get("group_id")
                or record["result"].get("project_id") != record.get("project_id")):
            raise SharingError(409, "DELETION_STATE_INVALID", "The deletion receipt is invalid.")
        if record.get("request_fingerprint") != fingerprint:
            raise SharingError(409, "OPERATION_ID_CONFLICT", "Use a new operation for a different deletion.")
        if (record["result"].get("outcome") != "deleted" or not isinstance(record["result"].get("group_deleted"), bool)
                or (record.get("project_id") is None and record["result"]["group_deleted"] is not True)):
            raise SharingError(409, "DELETION_STATE_INVALID", "The deletion outcome is invalid.")
        return record["result"]

    def _descriptor(self, caller, group_id, *, include_editor=False, share_token=None):
        from .cloud_project_sharing import PUBLIC_PROJECT_FIELDS, SharingError
        head = self.repository.get_cloud_project_group(group_id)
        project_id = default_project_id(head)
        if not isinstance(project_id, str) or not project_id:
            raise SharingError(404, "GROUP_NOT_FOUND", "This cloud project was deleted or is unavailable.")
        group, source, access, publication = self.sharing.downloads._context(caller, group_id, project_id, share_token=share_token)
        if access["role"] == "editor" and not include_editor:
            raise SharingError(409, "UNSUPPORTED_ROLE", "Update Mixroom to open Edit access.")
        count = family_counters(group)[0] if "family_version" in group else 1
        descriptor = {"group_id": group_id, "owner_user_id": group["owner_user_id"],
            "owner_profile": self.sharing._public_profile(group["owner_user_id"]), "name": group.get("name", source.get("name", "")),
            "status": group["status"], "role": access["role"],
            **{key: group[key] for key in ("workspace_id", "organization_id") if key in group},
            **({"can_manage_access": access["can_manage_access"], "workspace_can_write": access["can_write"]} if group.get("workspace_id") else {}), "original_project_id": group["original_project_id"],
            "default_project_id": project_id, "published_member_count": count,
            "published_bytes": family_counters(group)[1] if "family_version" in group else source["document_size_bytes"],
            "group_version": self.group_version(group),
            "preparation_complete": not bool(group.get("remaining_frozen")),
            "cloud_project": {**{key: source[key] for key in PUBLIC_PROJECT_FIELDS if key in source},
                **self.sharing._project_editor_fields(source),
                "owner_user_id": group["owner_user_id"], "role": access["role"], "can_write": False,
                **({"can_manage_access": access["can_manage_access"], "workspace_can_write": access["can_write"]} if group.get("workspace_id") else {}),
                "owner_profile": self.sharing._public_profile(group["owner_user_id"]),
                "member_version": self.member_version(source), "display_name": member_display_name(source, group, publication)}}
        return descriptor

    def group(self, caller, group_id, *, include_editor=False, share_token=None):
        return {"cloud_group": self._descriptor(caller, group_id, include_editor=include_editor, share_token=share_token)}

    @staticmethod
    def _page_args(caller, group_id, *, limit, cursor, mode, include_editor=False):
        from .app_auth_tokens import verify_token, AppAuthTokenError
        from .cloud_project_sharing import SharingError
        if isinstance(limit, bool) or not re.fullmatch(r"[0-9]{1,3}", str(limit)) or not 1 <= int(limit) <= 100:
            raise SharingError(400, "INVALID_REQUEST", "Listing limit must be between 1 and 100.")
        owned = mode in {"owned", "owned_members", "owned_workspace", "owned_members_workspace"}
        args = ({"IndexName": "user_updated_idx", "KeyConditionExpression": "#user = :user",
            "ExpressionAttributeNames": {"#user": "user_id"}, "ExpressionAttributeValues": {":user": caller},
            "ScanIndexForward": False} if owned else
            {"IndexName": "group_entity_idx", "KeyConditionExpression": "#group = :group AND begins_with(#id, :prefix)",
                "ExpressionAttributeNames": {"#group": "group_id", "#id": "entity_id"},
                "ExpressionAttributeValues": {":group": group_id, ":prefix": "cloud_project#"}})
        args["Limit"] = int(limit)
        if cursor is not None:
            try:
                if not isinstance(cursor, str) or len(cursor) > 8192:
                    raise AppAuthTokenError("Invalid cursor")
                claims = verify_token(cursor, expected_audience="mixroom-cloud-family-list")
                key = claims.get("key")
                if (claims.get("token_use") != "cloud_family_cursor" or claims.get("sub") != caller
                        or claims.get("mode") != mode or claims.get("group_id") != group_id
                        or claims.get("include_editor") is not include_editor or not isinstance(key, dict)
                        or set(key) != ({"entity_id", "user_id", "updated_at"} if owned else {"entity_id", "group_id"})
                        or not all(isinstance(value, str) and value for value in key.values())
                        or (owned and key.get("user_id") != caller)
                        or (not owned and (key.get("group_id") != group_id or not key["entity_id"].startswith("cloud_project#")))):
                    raise AppAuthTokenError("Invalid cursor")
                args["ExclusiveStartKey"] = key
            except (AppAuthTokenError, ValueError, UnicodeError) as exc:
                raise SharingError(400, "INVALID_CURSOR", "Refresh the cloud family list.") from exc
        return args

    @staticmethod
    def _cursor(caller, group_id, mode, include_editor, key):
        from .app_auth_tokens import mint_token
        if not key:
            return None
        return mint_token({"sub": caller, "aud": "mixroom-cloud-family-list", "mode": mode,
            "group_id": group_id, "include_editor": include_editor, "key": key},
            token_use="cloud_family_cursor", ttl_seconds=900)

    def members(self, caller, group_id, *, limit=25, cursor=None, include_editor=False, share_token=None):
        from .cloud_project_sharing import PUBLIC_PROJECT_FIELDS
        from .cloud_project_downloads import DownloadError
        descriptor = self._descriptor(caller, group_id, include_editor=include_editor, share_token=share_token)
        args = self._page_args(caller, group_id, limit=limit, cursor=cursor, mode="members", include_editor=include_editor)
        page, members, seen = self.table.query(**args), [], set()
        for candidate in page.get("Items", []):
            key = candidate.get("entity_id")
            if not isinstance(key, str) or not key.startswith("cloud_project#") or candidate.get("group_id") != group_id or key in seen:
                continue
            seen.add(key)
            project_id = key.removeprefix("cloud_project#")
            try:
                group, source, access, publication = self.sharing.downloads._context(caller, group_id, project_id, share_token=share_token)
            except DownloadError as exc:
                if exc.code in {"PROJECT_NOT_FOUND", "PUBLICATION_NOT_READY"}:
                    continue
                raise
            members.append({**{field: source[field] for field in PUBLIC_PROJECT_FIELDS if field in source},
                **self.sharing._project_editor_fields(source),
                "owner_user_id": group["owner_user_id"], "owner_profile": descriptor["owner_profile"],
                "role": access["role"], "can_write": False, "member_version": self.member_version(source),
                **({"can_manage_access": access["can_manage_access"], "workspace_can_write": access["can_write"]} if group.get("workspace_id") else {}),
                "display_name": member_display_name(source, group, publication)})
        # A stale index page does not bypass current group/grant authorization.
        self._descriptor(caller, group_id, include_editor=include_editor, share_token=share_token)
        return {"group_id": group_id, "cloud_projects": members,
            "next_cursor": self._cursor(caller, group_id, "members", include_editor, page.get("LastEvaluatedKey"))}

    def owned(self, caller, *, limit=25, cursor=None, include_members=False, include_workspace=False):
        from .cloud_project_downloads import DownloadError
        mode = ("owned_members" if include_members else "owned") + ("_workspace" if include_workspace else "")
        args = self._page_args(caller, None, limit=limit, cursor=cursor, mode=mode)
        page, groups, seen = self.table.query(**args), [], set()
        for candidate in page.get("Items", []):
            key = candidate.get("entity_id")
            if not isinstance(key, str) or not key.startswith("cloud_project_group#") or candidate.get("user_id") != caller:
                continue
            group_id = key.removeprefix("cloud_project_group#")
            if group_id in seen:
                continue
            seen.add(group_id)
            if candidate.get("workspace_id") and not include_workspace:
                continue
            try:
                descriptor = self._descriptor(caller, group_id, include_editor=True)
            except DownloadError as exc:
                if exc.status in {403, 404, 409}:
                    continue
                raise
            if descriptor["owner_user_id"] != caller or descriptor["role"] != "owner":
                continue
            if include_members:
                descriptor["members"] = self.members(caller, group_id, include_editor=True)
            groups.append(descriptor)
        return {"cloud_groups": groups, "cloud_projects": [group["cloud_project"] for group in groups],
            "next_cursor": self._cursor(caller, None, mode, False, page.get("LastEvaluatedKey"))}

    def rename(self, caller, session_id, group_id, project_id, payload):
        from .cloud_project_sharing import PUBLIC_PROJECT_FIELDS, SharingError, _now
        if not isinstance(payload, dict) or set(payload) != {"name", "expected_member_version"}:
            raise SharingError(400, "INVALID_REQUEST", "Enter a project name and current version.")
        name, expected = payload["name"], payload["expected_member_version"]
        if (not isinstance(name, str) or not name.strip() or len(name) > 256
                or any(ord(c) < 32 for c in name)
                or not isinstance(expected, str) or not re.fullmatch(r"[0-9a-f]{64}", expected)):
            raise SharingError(400, "INVALID_REQUEST", "Use a project name of at most 256 characters.")
        name = name.strip()
        for attempt in range(3):
            group = self.sharing._owner(caller, group_id)
            if group["owner_user_id"] != caller:
                raise SharingError(403, "OWNER_REQUIRED", "Only the Owner can rename a project.")
            source, publication, checks = self._verified(group, project_id)
            authorization = self.sharing.direct_access()._auth(caller, session_id)
            if source.get("display_name_override") == name:
                updated = source
                break
            if self.member_version(source) != expected:
                raise SharingError(409, "MEMBER_CHANGED", "This project changed. Refresh and rename again.")
            updated = {**source, "display_name_override": name, "updated_at": _now(), "updated_by_user_id": caller}
            updated_group = dict(group)
            if project_id == default_project_id(group):
                updated_group.update(name=name, display_name_override=name, updated_at=updated["updated_at"])
            operations = [*authorization, checks[1],
                {"Put": {"TableName": self.table.name, "Item": updated,
                    **snapshot_condition(source, PROJECT_STATE_FIELDS)}},
                {"Put": {"TableName": self.table.name, "Item": updated_group,
                    **snapshot_condition(group, FAMILY_GROUP_FIELDS)}}]
            try:
                self.sharing.client.transact_write_items(TransactItems=operations + self.sharing._workspace_checks(caller, group))
                group = updated_group
                break
            except ClientError as exc:
                if condition_failed(exc) or self.sharing.downloads._retryable(exc):
                    continue
                raise
        else:
            raise SharingError(503, "RENAME_UNAVAILABLE", "The project changed. Retry renaming.")
        return {"cloud_project": {**{key: updated[key] for key in PUBLIC_PROJECT_FIELDS if key in updated},
            **self.sharing._project_editor_fields(updated),
            "owner_user_id": caller, "role": "owner", "can_write": False,
            "owner_profile": self.sharing._public_profile(caller),
            "member_version": self.member_version(updated), "display_name": member_display_name(updated, group, publication)}}

    def delete(self, caller, session_id, group_id, payload, *, project_id=None):
        from .cloud_project_sharing import SharingError, _now
        from .cloud_project_quota import CloudQuotaContention
        from .cloud_project_downloads import text
        from botocore.exceptions import BotoCoreError
        caller, group_id = text(caller, "account"), text(group_id, "group_id")
        expected_field = "expected_member_version" if project_id is not None else "expected_group_version"
        if not isinstance(payload, dict) or set(payload) != {"operation_id", expected_field}:
            raise SharingError(400, "INVALID_REQUEST", "Confirm the current cloud version before deleting.")
        operation, expected = text(payload["operation_id"], "operation_id"), payload[expected_field]
        if len(operation) > 128 or not isinstance(expected, str) or not re.fullmatch(r"[0-9a-f]{64}", expected):
            raise SharingError(400, "INVALID_REQUEST", "Use a valid operation and current deletion version.")
        request = {"group_id": group_id, "project_id": project_id, expected_field: expected}
        fingerprint = hashlib.sha256(json.dumps(request, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
        entity_id = "cloud_project_deletion#" + hashlib.sha256(json.dumps([caller, operation], separators=(",", ":")).encode()).hexdigest()
        for attempt in range(3):
            previous = self._receipt(caller, entity_id, fingerprint)
            if previous is not None:
                # Authentication is rechecked even for historical outcomes.
                self.sharing.direct_access()._auth(caller, session_id)
                return previous
            group = self.sharing._owner(caller, group_id)
            if group["owner_user_id"] != caller:
                raise SharingError(403, "OWNER_REQUIRED", "Only the Owner can delete a project.")
            accounted, count, size, version, checks = self._usage(group)
            if project_id is None:
                if self.group_version(group) != expected:
                    raise SharingError(409, "GROUP_CHANGED", "The project changed. Refresh and confirm deletion again.")
                released, last = size, True
            else:
                source, receipt, source_checks = self._verified(group, project_id)
                if self.member_version(source) != expected:
                    raise SharingError(409, "MEMBER_CHANGED", "This mix changed. Refresh and confirm deletion again.")
                released, last = receipt["size_bytes"], count == 1
                # The member is written once; its receipt remains a separate
                # condition. Old single-Original seeding needs no duplicate CAS.
                checks = [check for check in checks if check["ConditionCheck"]["Key"]["entity_id"] not in
                    {source["entity_id"], receipt["entity_id"]}]
                checks.append(source_checks[1])
                checks.append({"Put": {"TableName": self.table.name,
                    "Item": {**source, "status": "deleted", "deleted_at": _now(), "deleted_by_user_id": caller},
                    **snapshot_condition(source, PROJECT_STATE_FIELDS)}})
            updated = {**accounted, "content_version": version + 1, "updated_at": _now(),
                "published_member_count": 0 if last else count - 1,
                "published_bytes": 0 if last else size - released}
            if updated["published_bytes"] < 0:
                raise SharingError(503, "ACCOUNTING_NOT_READY", "Cloud family usage needs reconciliation.")
            if last:
                updated.update(status="deleted", default_project_id="", deleted_at=_now(), deleted_by_user_id=caller)
            elif project_id == default_project_id(group):
                updated["default_project_id"], survivor_checks = self._survivor(group, project_id)
                checks.extend(survivor_checks)
            result = {"deletion_id": entity_id, "owner_user_id": caller, "group_id": group_id,
                "project_id": project_id, "outcome": "deleted", "group_deleted": last}
            receipt_record = {"entity_id": entity_id, "entity_type": "cloud_project_deletion", "schema_version": 1,
                "user_id": caller, "owner_user_id": caller, "group_id": group_id, "project_id": project_id,
                "status": "completed", "request_fingerprint": fingerprint, "created_at": _now(), "result": result}
            operations = [*checks,
                {"Put": {"TableName": self.table.name, "Item": updated, **snapshot_condition(group, FAMILY_GROUP_FIELDS)}},
                {"Put": {"TableName": self.table.name, "Item": receipt_record, "ConditionExpression": "attribute_not_exists(entity_id)"}}]
            try:
                _quota(self.repository, group).transact(operations, {caller: (-int(last), -released, 0)},
                    require_ready=True, authorization_checks=lambda: self.sharing.direct_access()._auth(caller, session_id) + self.sharing._workspace_checks(caller, group))
                return result
            except (ClientError, BotoCoreError, CloudQuotaContention) as exc:
                previous = self._receipt(caller, entity_id, fingerprint)
                if previous is not None:
                    return previous
                if isinstance(exc, ClientError) and (condition_failed(exc) or self.sharing.downloads._retryable(exc)):
                    continue
                raise SharingError(503, "DELETION_UNAVAILABLE", "Retry this deletion with the same operation ID.") from exc
        raise SharingError(503, "DELETION_CONTENTION", "The cloud project changed. Retry with the same operation ID.")


def _quota(repository, group):
    if not group.get("workspace_id"):
        return repository._cloud_quota()
    from .cloud_project_workspace_quota import scoped_quota
    return scoped_quota(repository, group)
