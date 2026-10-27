"""Gated direct invitations; durable results, no email sending or uploads."""
from __future__ import annotations

import hashlib
import base64
import json
import re
from datetime import datetime, timezone
from urllib.parse import urlsplit

from boto3.dynamodb.conditions import Key
from botocore.exceptions import BotoCoreError, ClientError

from . import config
from .app_auth_tokens import AppAuthTokenError, mint_token, verify_token
from .avatar_storage import AvatarStorage, _safe_component
from .cloud_project_downloads import CloudProjectDownloads, DownloadError, number, text
from .cloud_project_permissions import GRANT_FIELDS, resolve_cloud_project_group_access, workspace_project_access, same_project_scope
from .cloud_project_upload_sessions import PUBLICATION_RECEIPT_FIELDS, PROJECT_STATE_FIELDS, condition_failed, snapshot_condition
from .cloud_project_family import FAMILY_FIELDS, default_project_id, require_prepared
from .cloud_upload_errors import UploadError, UploadDenied, UploadMissing
from .native_auth import _looks_like_email, _normalize_email
from .users import normalize_avatar_url, normalize_username, validate_username

CURSOR_AUDIENCE = "mixroom-cloud-project-shared-list"
CURSOR_PURPOSE = "cloud_project_shared_cursor"
CURSOR_SECONDS = 900
ACCESS_CURSOR_AUDIENCE = "mixroom-cloud-project-access-list"
ACCESS_CURSOR_PURPOSE = "cloud_project_access_cursor"
GROUP_FIELDS = ("entity_id", "entity_type", "group_id", "owner_user_id", "user_id",
    "original_project_id", "status", "access_version", "workspace_id", "organization_id", *FAMILY_FIELDS)
RECEIPT_FIELDS = PUBLICATION_RECEIPT_FIELDS
ACCOUNT_FIELDS = ("user_id", "email", "email_lc", "email_verified", "status", "deleted_at")
PROFILE_FIELDS = ("user_id", "profile_status", "username", "username_lc")
PUBLIC_PROJECT_FIELDS = ("project_id", "user_id", "name", "group_id", "member_kind",
    "workspace_id", "organization_id", "document_revision", "document_size_bytes", "document_upload_session_id",
    "status", "storage_mode", "created_at", "updated_at", "local_project_id")


class SharingError(DownloadError):
    pass


def _now():
    return datetime.now(timezone.utc).isoformat()


def _identifier(value):
    value = text(value, "recipient")
    if _looks_like_email(value):
        return {"kind": "email", "value": _normalize_email(value)}
    username = normalize_username(value[1:].strip() if value.startswith("@") else value)
    if not username or validate_username(username):
        raise SharingError(400, "INVALID_REQUEST", "Enter a valid username or email.")
    return {"kind": "username", "value": username}


class CloudProjectSharing:
    def __init__(self, repository, accounts, rate_limiter=None):
        self.repository, self.accounts, self.rate_limiter = repository, accounts, rate_limiter
        self.table = repository._table
        self.downloads = CloudProjectDownloads(repository)
        self.client = self.table.meta.client

    def direct_access(self):
        from .cloud_project_direct_access import CloudProjectDirectAccess
        return CloudProjectDirectAccess(self)

    def links(self):
        from .cloud_project_links import CloudProjectLinks
        return CloudProjectLinks(self)

    def families(self):
        from .cloud_project_family import CloudProjectFamilies
        return CloudProjectFamilies(self)

    @staticmethod
    def operation_id(owner, operation):
        pair = json.dumps([owner, operation], separators=(",", ":"))
        return "cloud_project_invitation#" + hashlib.sha256(pair.encode()).hexdigest()

    def _owner(self, caller, group_id):
        group = self.repository.get_cloud_project_group(group_id)
        return self._require_owner(caller, group_id, group)

    def _require_owner(self, caller, group_id, group):
        if (group.get("entity_id") != self.repository._entity_id("cloud_project_group", group_id)
                or group.get("group_id") != group_id or group.get("entity_type") != "cloud_project_group"
                or group.get("user_id") != group.get("owner_user_id")
                or not isinstance(group.get("original_project_id"), str) or not default_project_id(group).strip()
                or group.get("status") not in {"preparing", "active"}
                or (group.get("organization_id") and not group.get("workspace_id"))):
            raise SharingError(404, "GROUP_NOT_FOUND", "Cloud project group is unavailable.")
        access = resolve_cloud_project_group_access(caller, group)
        if group.get("workspace_id"):
            if not same_project_scope(group, self.repository.get_cloud_project(default_project_id(group))):
                raise SharingError(404, "GROUP_NOT_FOUND", "Cloud project group is unavailable.")
            try:
                access = workspace_project_access(self.repository, caller,
                    self.repository.get_cloud_project(default_project_id(group)), group)
            except (UploadError, UploadDenied, UploadMissing) as exc:
                raise SharingError(exc.status, exc.code, str(exc)) from exc
        if not access["can_manage_access"]:
            raise SharingError(403, "OWNER_REQUIRED", "Only the owner can manage project access.")
        number(group.get("access_version"))
        return group

    def _workspace_checks(self, caller, group, recipient=None, *, eligible=True, require_manager=True):
        if not group.get("workspace_id"):
            return []
        project = self.repository.get_cloud_project(default_project_id(group))
        try:
            actor = workspace_project_access(self.repository, caller, project, group,
                self.repository.get_cloud_project_group_grant(group["group_id"], caller))
            if not actor["can_manage_access"] and require_manager:
                raise SharingError(403, "OWNER_REQUIRED", "Project management permission is required.")
            if not require_manager and not actor["can_read"]:
                raise SharingError(403, "ACCESS_DENIED", "Current project access is required.")
            checks = actor["checks"]
            if recipient is not None and eligible:
                target = workspace_project_access(self.repository, recipient,
                    {**project, "visibility": "workspace"}, group)
                # Recipient eligibility is membership, independent of project privacy.
                checks += target["checks"]
            unique = {}
            for entry in checks:
                op = entry["ConditionCheck"]
                key = (op["TableName"], op["Key"]["entity_id"])
                if key in unique and unique[key] != entry:
                    raise SharingError(409, "ACCESS_CHANGED", "Workspace access changed. Please retry.")
                unique[key] = entry
            return list(unique.values())
        except (UploadError, UploadDenied, UploadMissing) as exc:
            raise SharingError(exc.status, exc.code, str(exc)) from exc

    def _grant(self, group_id, user_id, grant):
        if grant and (not isinstance(user_id, str) or not user_id or user_id != user_id.strip()
                or grant.get("entity_id") != self.repository._cloud_project_grant_entity_id(group_id, user_id)
                or grant.get("entity_type") != "cloud_project_grant" or grant.get("group_id") != group_id
                or grant.get("user_id") != user_id or grant.get("role") not in {"viewer", "editor"}
                or grant.get("status") not in {"active", "revoked"}
                or not all(isinstance(grant.get(key), str) and grant[key] for key in ("created_at", "updated_at"))):
            raise SharingError(409, "GRANT_STATE_INVALID", "Project access metadata is invalid.")

    @staticmethod
    def grant_version(grant):
        snapshot = {key: grant[key] for key in GRANT_FIELDS if key in grant}
        return hashlib.sha256(json.dumps(snapshot, sort_keys=True, separators=(",", ":")).encode()).hexdigest()

    def _public_profile(self, user_id):
        profile = self.accounts.get_user_profile(user_id, consistent_read=True) or {}
        available = profile.get("user_id") == user_id and profile.get("profile_status", "active") == "active"
        result = {"user_id": user_id, "username": str(profile.get("username") or "") if available else "",
            "display_name": str(profile.get("display_name") or "") if available else "", "available": available}
        if available:
            try:
                avatar = normalize_avatar_url(profile.get("avatar_url"))
            except ValueError:
                avatar = None
            key = profile.get("avatar_object_key")
            if (config.CLOUD_PROJECT_DOCUMENTS_BUCKET
                    and profile.get("avatar_object_bucket") == config.CLOUD_PROJECT_DOCUMENTS_BUCKET
                    and isinstance(key, str)
                    and key.startswith(f"profile-avatars/users/{_safe_component(user_id)}/")):
                try:
                    avatar = AvatarStorage().avatar_url(profile)
                except Exception:
                    # A profile image is optional; storage availability must not
                    # block viewing or managing the authoritative access list.
                    pass
            try:
                parsed = urlsplit(avatar or "")
                if (not avatar or len(avatar) > 2048 or parsed.scheme not in {"http", "https"}
                        or not parsed.hostname or parsed.username or parsed.password
                        or any(char.isspace() for char in avatar)):
                    avatar = None
            except ValueError:
                avatar = None
            if avatar:
                result["avatar_url"] = avatar
        return result

    def _access_snapshot(self, caller, group_id, grant_id=None):
        ids = [self.repository._entity_id("cloud_project_group", group_id)] + ([grant_id] if grant_id else [])
        for _ in range(3):
            try:
                response = self.client.transact_get_items(TransactItems=[
                    {"Get": {"TableName": self.table.name, "Key": {"entity_id": key}}} for key in ids])
                rows = response.get("Responses", [])
                if len(rows) != len(ids):
                    raise SharingError(503, "ACCESS_UNAVAILABLE", "Project access is unavailable. Please retry.")
                group = self._require_owner(caller, group_id, rows[0].get("Item") or {})
                return group, (rows[1].get("Item") or {}) if grant_id else {}
            except ClientError as exc:
                if not self.downloads._retryable(exc):
                    raise
        raise SharingError(503, "ACCESS_CONTENTION", "Project access is busy. Please retry.")

    def access(self, caller, group_id, *, limit=25, cursor=None):
        caller, group_id = text(caller, "account"), text(group_id, "group_id")
        self._owner(caller, group_id)
        if isinstance(limit, bool) or not re.fullmatch(r"[0-9]{1,3}", str(limit)) or not 1 <= int(limit) <= 100:
            raise SharingError(400, "INVALID_REQUEST", "Listing limit must be between 1 and 100.")
        args = {"IndexName": "group_entity_idx", "KeyConditionExpression": "#group = :group AND begins_with(#id, :prefix)",
            "ExpressionAttributeNames": {"#group": "group_id", "#id": "entity_id"},
            "ExpressionAttributeValues": {":group": group_id, ":prefix": "cloud_project_grant#"}, "Limit": int(limit)}
        if cursor is not None:
            try:
                if not isinstance(cursor, str) or len(cursor) > 8192:
                    raise AppAuthTokenError("Invalid cursor")
                claims = verify_token(cursor, expected_audience=ACCESS_CURSOR_AUDIENCE)
                key = claims.get("key")
                if (claims.get("token_use") != ACCESS_CURSOR_PURPOSE or claims.get("sub") != caller
                        or claims.get("group_id") != group_id or not isinstance(key, dict)
                        or set(key) != {"entity_id", "group_id"} or key.get("group_id") != group_id
                        or not isinstance(key.get("entity_id"), str) or not key["entity_id"].startswith("cloud_project_grant#")):
                    raise AppAuthTokenError("Invalid cursor")
                args["ExclusiveStartKey"] = key
            except (AppAuthTokenError, UnicodeError, ValueError) as exc:
                raise SharingError(400, "INVALID_CURSOR", "Refresh the people list.") from exc
        page, grants, seen = self.table.query(**args), [], set()
        for candidate in page.get("Items", []):
            grant_id = candidate.get("entity_id")
            if (candidate.get("group_id") != group_id or not isinstance(grant_id, str)
                    or not grant_id.startswith("cloud_project_grant#") or grant_id in seen):
                continue
            _, grant = self._access_snapshot(caller, group_id, grant_id)
            if not grant:
                continue
            self._grant(group_id, grant.get("user_id"), grant)
            if grant["status"] != "active" or grant["user_id"] == caller:
                continue
            grants.append({"recipient": self._public_profile(grant["user_id"]), "role": grant["role"],
                "grant_version": self.grant_version(grant)})
            seen.add(grant_id)
        group, _ = self._access_snapshot(caller, group_id)
        key = page.get("LastEvaluatedKey")
        next_cursor = mint_token({"sub": caller, "aud": ACCESS_CURSOR_AUDIENCE, "group_id": group_id, "key": key},
            token_use=ACCESS_CURSOR_PURPOSE, ttl_seconds=CURSOR_SECONDS) if key else None
        return {"group_id": group_id, "owner_user_id": group["owner_user_id"],
            "owner_profile": self._public_profile(group["owner_user_id"]), "grants": grants, "next_cursor": next_cursor}

    @staticmethod
    def removal_id(owner, operation):
        return "cloud_project_removal#" + hashlib.sha256(json.dumps([owner, operation], separators=(",", ":")).encode()).hexdigest()

    def _removal(self, caller, entity_id, fingerprint):
        record = self.repository._get_cloud_project_record(entity_id)
        if not record:
            return None
        if (record.get("entity_id") != entity_id or record.get("entity_type") != "cloud_project_removal"
                or record.get("schema_version") != 1 or record.get("user_id") != caller
                or record.get("status") != "completed" or not isinstance(record.get("result"), dict)):
            raise SharingError(409, "REMOVAL_STATE_INVALID", "The removal receipt is invalid.")
        if record.get("request_fingerprint") != fingerprint:
            raise SharingError(409, "OPERATION_ID_CONFLICT", "Use a new operation ID for a different removal.")
        result = record["result"]
        if (result.get("removal_id") != entity_id or result.get("owner_user_id") != record.get("owner_user_id")
                or result.get("group_id") != record.get("group_id") or result.get("recipient_user_id") != record.get("recipient_user_id")
                or result.get("expected_grant_version") != record.get("expected_grant_version")
                or result.get("outcome") not in {"removed", "already_removed"}
                or not isinstance(result.get("email_event"), dict)
                or set(result) != {"removal_id", "group_id", "owner_user_id", "recipient_user_id", "expected_grant_version", "outcome", "email_event"}):
            raise SharingError(409, "REMOVAL_STATE_INVALID", "The removal receipt is invalid.")
        mail = result["email_event"]
        expected_mail = {"status": "not_queued"} if result["outcome"] == "already_removed" else None
        if (expected_mail is not None and mail != expected_mail) or (expected_mail is None and mail not in (
                {"status": "pending"}, {"status": "skipped", "reason": "no_verified_email"})):
            raise SharingError(409, "REMOVAL_STATE_INVALID", "The removal receipt is invalid.")
        return result

    def remove(self, caller, session_id, group_id, recipient, payload):
        caller, session_id = text(caller, "account"), text(session_id, "session")
        group_id, recipient = text(group_id, "group_id"), text(recipient, "recipient_user_id")
        if not isinstance(payload, dict):
            raise SharingError(400, "INVALID_REQUEST", "Removal information is required.")
        operation = text(payload.get("operation_id"), "operation_id")
        expected = payload.get("expected_grant_version")
        if len(operation) > 128 or not isinstance(expected, str) or not re.fullmatch(r"[0-9a-f]{64}", expected):
            raise SharingError(400, "INVALID_REQUEST", "Use the current grant version and a valid operation ID.")
        group = self._owner(caller, group_id)
        if recipient == group["owner_user_id"]:
            raise SharingError(400, "OWNER_GRANT_FIXED", "Owner access cannot be removed.")
        fingerprint = hashlib.sha256(json.dumps({"group_id": group_id, "recipient_user_id": recipient,
            "expected_grant_version": expected}, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
        entity_id = self.removal_id(caller, operation)
        for _ in range(3):
            group = self._owner(caller, group_id)
            previous = self._removal(caller, entity_id, fingerprint)
            if previous is not None:
                return previous
            account = self.accounts.get_auth_account(caller, consistent_read=True) or {}
            session = self.accounts.get_auth_session(session_id, consistent_read=True) or {}
            if account.get("user_id") != caller or session.get("user_id") != caller:
                raise SharingError(401, "AUTHENTICATION_REQUIRED", "Sign in again to manage access.")
            grant_id = self.repository._cloud_project_grant_entity_id(group_id, recipient)
            grant = self.repository.get_cloud_project_group_grant(group_id, recipient)
            self._grant(group_id, recipient, grant)
            active = grant.get("status") == "active"
            if active and self.grant_version(grant) != expected:
                raise SharingError(409, "ACCESS_CHANGED", "This person's access changed. Refresh and confirm again.")
            timestamp, mail = _now(), {"status": "not_queued"}
            actions = [self._check(self.accounts._auth_accounts, {"user_id": caller}, {"user_id": caller}, ("user_id",)),
                self._check(self.accounts._auth_sessions, {"session_id": session_id}, {"user_id": caller}, ("user_id",))]
            group_condition = snapshot_condition(group, GROUP_FIELDS)
            if active:
                destination = self.accounts.get_auth_account(recipient, consistent_read=True) or {}
                profile = self.accounts.get_user_profile(recipient, consistent_read=True) or {}
                email = _normalize_email(destination.get("email_lc") or destination.get("email"))
                verified = (destination.get("user_id") == recipient and destination.get("email_verified") is True
                    and _looks_like_email(email) and profile.get("user_id") == recipient
                    and profile.get("profile_status", "active") == "active")
                mail = {"status": "pending"} if verified else {"status": "skipped", "reason": "no_verified_email"}
                if recipient == caller:
                    actions = actions[1:]  # The full recipient account fence subsumes caller identity.
                actions.extend([self._check(self.accounts._auth_accounts, {"user_id": recipient}, destination, ACCOUNT_FIELDS),
                    self._check(self.accounts._users, {"user_id": recipient}, profile, PROFILE_FIELDS)])
                group_condition["ExpressionAttributeNames"].update({"#v": "access_version", "#u": "updated_at"})
                group_condition["ExpressionAttributeValues"].update({":next": int(group["access_version"]) + 1, ":now": timestamp})
                actions.append({"Update": {"TableName": self.table.name, "Key": {"entity_id": group["entity_id"]},
                    "UpdateExpression": "SET #v = :next, #u = :now", **group_condition}})
                grant_condition = snapshot_condition(grant, GRANT_FIELDS)
                grant_condition["ExpressionAttributeNames"].update({"#status": "status", "#time": "updated_at",
                    "#by": "updated_by_user_id", "#removal": "removal_id"})
                grant_condition["ExpressionAttributeValues"].update({":revoked": "revoked", ":time": timestamp,
                    ":by": caller, ":removal": entity_id})
                actions.append({"Update": {"TableName": self.table.name, "Key": {"entity_id": grant_id},
                    "UpdateExpression": "SET #status = :revoked, #time = :time, #by = :by, #removal = :removal",
                    **grant_condition}})
                event_id = "cloud_project_email_event#" + hashlib.sha256(entity_id.encode()).hexdigest()
                event = {"entity_id": event_id, "entity_type": "cloud_project_email_event", "schema_version": 1,
                    "user_id": caller, "owner_user_id": group["owner_user_id"], "recipient_user_id": recipient, "group_id": group_id,
                    "project_id": group.get("original_project_id"), "removal_id": entity_id,
                    "grant_entity_id": grant_id, "expected_grant_version": expected,
                    "event_type": "project_access_removed", **mail, "created_at": timestamp, "updated_at": timestamp}
                if grant.get("invitation_id"):
                    event["invitation_id"] = grant["invitation_id"]
                if verified:
                    event["destination_email"] = email
                actions.append({"Put": {"TableName": self.table.name, "Item": event, "ConditionExpression": "attribute_not_exists(entity_id)"}})
            else:
                actions.extend([self._check(self.table, {"entity_id": group["entity_id"]}, group, GROUP_FIELDS),
                    self._check(self.table, {"entity_id": grant_id}, grant, GRANT_FIELDS)])
            actions.extend(self.direct_access().close_pending(group, {**grant, "user_id": recipient}, operation=entity_id))
            result = {"removal_id": entity_id, "group_id": group_id, "owner_user_id": group["owner_user_id"],
                "recipient_user_id": recipient, "expected_grant_version": expected,
                "outcome": "removed" if active else "already_removed", "email_event": mail}
            record = {"entity_id": entity_id, "entity_type": "cloud_project_removal", "schema_version": 1,
                "owner_user_id": group["owner_user_id"], "user_id": caller, "group_id": group_id, "recipient_user_id": recipient,
                "operation_id": operation, "expected_grant_version": expected, "request_fingerprint": fingerprint,
                "status": "completed", "result": result, "created_at": timestamp, "updated_at": timestamp}
            actions.append({"Put": {"TableName": self.table.name, "Item": record, "ConditionExpression": "attribute_not_exists(entity_id)"}})
            try:
                self.client.transact_write_items(TransactItems=actions + self._workspace_checks(caller, group, recipient,
                    eligible=False))
                return result
            except (ClientError, BotoCoreError) as exc:
                previous = self._removal(caller, entity_id, fingerprint)
                if previous is not None:
                    return previous
                if isinstance(exc, ClientError) and (condition_failed(exc) or self.downloads._retryable(exc)):
                    continue
                raise SharingError(503, "REMOVAL_UNAVAILABLE", "Removal outcome is unavailable. Retry with the same operation ID.") from exc
        raise SharingError(503, "ACCESS_CONTENTION", "Project access changed during removal. Retry with the same operation ID.")

    def _operation(self, caller, entity_id, fingerprint, *, role="viewer"):
        record = self.repository._get_cloud_project_record(entity_id)
        if not record:
            return None
        if (record.get("schema_version") != 1 or record.get("entity_type") != "cloud_project_invitation"
                or record.get("entity_id") != entity_id or record.get("user_id") != caller
                or record.get("status") != "completed" or not isinstance(record.get("result"), dict)):
            raise SharingError(409, "INVITATION_STATE_INVALID", "The invitation receipt is invalid.")
        if record.get("request_fingerprint") != fingerprint:
            raise SharingError(409, "OPERATION_ID_CONFLICT", "Use a new operation ID for a different invitation.")
        result = record["result"]
        if (result.get("invitation_id") != entity_id or result.get("owner_user_id") != record.get("owner_user_id")
                or result.get("group_id") != record.get("group_id") or result.get("role") != role
                or result.get("outcome") not in {"granted", "already_has_access"}
                or not isinstance(result.get("recipient"), dict)
                or result["recipient"].get("user_id") != record.get("recipient_user_id")
                or set(result) != {"invitation_id", "group_id", "project_id", "owner_user_id", "role", "outcome", "recipient", "email_event"}):
            raise SharingError(409, "INVITATION_STATE_INVALID", "The invitation receipt is invalid.")
        return result

    def _target(self, user_id, identifier):
        account = self.accounts.get_auth_account(user_id, consistent_read=True) or {}
        profile = self.accounts.get_user_profile(user_id, consistent_read=True) or {}
        if (not user_id or account.get("user_id") != user_id or profile.get("user_id") != user_id
                or account.get("status", "active") != "active" or account.get("deleted_at")
                or profile.get("profile_status", "active") != "active"):
            return None
        claim = None
        if identifier["kind"] == "username":
            claim = self.accounts.get_username_claim(identifier["value"], consistent_read=True) or {}
            if (claim.get("user_id") != user_id or claim.get("username_lc") != identifier["value"]
                    or profile.get("username_lc") != identifier["value"]):
                return None
        elif (account.get("email_verified") is not True
                or _normalize_email(account.get("email_lc") or account.get("email")) != identifier["value"]):
            return None
        return {"account": account, "profile": profile, "claim": claim}

    def _resolve(self, identifier):
        if identifier["kind"] == "username":
            claim = self.accounts.get_username_claim(identifier["value"], consistent_read=True) or {}
            user_id = claim.get("user_id")
            result = self._target(user_id, identifier) if isinstance(user_id, str) else None
            if result:
                return result
        else:
            table = self.accounts._auth_accounts
            if table is None:
                raise RuntimeError("AUTH_ACCOUNTS_TABLE is not configured.")
            remaining, start, matches = 100, None, {}
            while remaining:
                args = {"IndexName": "email_idx", "KeyConditionExpression": Key("email_lc").eq(identifier["value"]),
                    "Limit": remaining}
                if start:
                    args["ExclusiveStartKey"] = start
                page = table.query(**args)
                candidates = page.get("Items", [])
                for candidate in candidates:
                    user_id = candidate.get("user_id")
                    target = self._target(user_id, identifier) if isinstance(user_id, str) else None
                    if target:
                        matches[user_id] = target
                if len(matches) > 1:
                    raise SharingError(409, "RECIPIENT_AMBIGUOUS", "Use the recipient's unique username.")
                remaining -= max(len(candidates), int(page.get("ScannedCount", len(candidates))), 1)
                start = page.get("LastEvaluatedKey")
                if not start:
                    if matches:
                        return next(iter(matches.values()))
                    break
            if start:
                raise SharingError(409, "RECIPIENT_AMBIGUOUS", "Use the recipient's unique username.")
        raise SharingError(404, "RECIPIENT_NOT_FOUND", "No eligible account was found. Check the username or verified email.")

    @staticmethod
    def _check(table, key, record, fields):
        if table is None:
            raise RuntimeError("Required account table is not configured.")
        return {"ConditionCheck": {"TableName": table.name, "Key": key, **snapshot_condition(record, fields)}}

    def invite(self, caller, session_id, group_id, payload):
        caller, session_id, group_id = text(caller, "account"), text(session_id, "session"), text(group_id, "group_id")
        if not isinstance(payload, dict) or payload.get("role") not in ("viewer", "editor"):
            raise SharingError(400, "UNSUPPORTED_ROLE", "Choose View or Edit access.")
        role = payload["role"]
        operation = text(payload.get("operation_id"), "operation_id")
        if len(operation) > 128:
            raise SharingError(400, "INVALID_REQUEST", "Operation ID must be at most 128 characters.")
        identifier = _identifier(payload.get("recipient"))
        request = {"group_id": group_id, "recipient": identifier, "role": role}
        fingerprint = hashlib.sha256(json.dumps(request, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
        entity_id = self.operation_id(caller, operation)
        group = self._owner(caller, group_id)
        previous = self._operation(caller, entity_id, fingerprint, role=role)
        if previous is not None:
            return previous
        try:
            require_prepared(group)
        except (UploadError, UploadDenied, UploadMissing) as exc:
            raise SharingError(exc.status, exc.code, str(exc)) from exc
        # Check publication before lookup, so this cannot become a general account-search API.
        self.downloads._context(caller, group_id, text(default_project_id(group), "project_id"))
        if self.rate_limiter:
            decision = self.rate_limiter.enforce(scope_key=f"cloud_project_invite:user:{caller}", limit=30, window_seconds=60)
            if not decision.allowed:
                raise SharingError(429, "RATE_LIMITED", "Too many invitations. Please retry later.",
                    headers={"Retry-After": str(decision.retry_after_seconds)})
        target = self._resolve(identifier)
        recipient = target["account"]["user_id"]
        if recipient == group["owner_user_id"]:
            raise SharingError(400, "OWNER_GRANT_FIXED", "The owner already has access.")

        for attempt in range(3):
            self._owner(caller, group_id)
            previous = self._operation(caller, entity_id, fingerprint, role=role)
            if previous is not None:
                return previous
            current_target = self._target(recipient, identifier)
            if current_target is None:
                raise SharingError(409, "RECIPIENT_CHANGED", "The recipient account changed. Start a new invitation.")
            caller_account = self.accounts.get_auth_account(caller, consistent_read=True) or {}
            caller_session = self.accounts.get_auth_session(session_id, consistent_read=True) or {}
            if caller_account.get("user_id") != caller or caller_session.get("user_id") != caller:
                raise SharingError(401, "AUTHENTICATION_REQUIRED", "Sign in again to invite people.")
            group, source, _, receipt = self.downloads._context(caller, group_id, default_project_id(group))
            try:
                require_prepared(group)
            except (UploadError, UploadDenied, UploadMissing) as exc:
                raise SharingError(exc.status, exc.code, str(exc)) from exc
            if source.get("pending_upload") or source.get("pending_upload_key"):
                raise SharingError(409, "PUBLICATION_NOT_READY", "Finish or abort the legacy upload before sharing.")
            grant_id = self.repository._cloud_project_grant_entity_id(group_id, recipient)
            grant = self.repository.get_cloud_project_group_grant(group_id, recipient)
            if group["status"] == "preparing" and (number(group["access_version"]) != 0 or grant):
                raise SharingError(409, "GROUP_NOT_READY", "This preparing group has prior access changes; it cannot be activated automatically.")
            if grant and (grant.get("entity_id") != grant_id or grant.get("entity_type") != "cloud_project_grant"
                    or grant.get("group_id") != group_id or grant.get("user_id") != recipient
                    or grant.get("status") not in {"active", "revoked"} or grant.get("role") not in {"viewer", "editor"}):
                raise SharingError(409, "GRANT_STATE_INVALID", "Project access metadata is invalid.")
            if grant.get("status") == "active" and grant.get("role") != role:
                current_role = "Edit" if grant["role"] == "editor" else "View"
                raise SharingError(409, "EXISTING_ACCESS_DIFFERS",
                    f"This account already has {current_role} access. Change it in People in this Project.")
            unchanged = grant.get("status") == "active" and grant.get("role") == role
            timestamp = _now()
            email = _normalize_email(current_target["account"].get("email_lc") or current_target["account"].get("email"))
            verified_email = email if _looks_like_email(email) and current_target["account"].get("email_verified") is True else ""
            event_id = "cloud_project_email_event#" + entity_id.split("#")[1]
            mail = {"status": "not_queued"} if unchanged else ({"status": "pending"} if verified_email else
                {"status": "skipped", "reason": "no_verified_email"})
            profile = current_target["profile"]
            result = {"invitation_id": entity_id, "group_id": group_id, "project_id": source["project_id"],
                "owner_user_id": group["owner_user_id"], "role": role, "outcome": "already_has_access" if unchanged else "granted",
                "recipient": {"user_id": recipient, "username": profile.get("username") or "",
                    "display_name": profile.get("display_name") or ""}, "email_event": mail}
            record = {"entity_id": entity_id, "entity_type": "cloud_project_invitation", "schema_version": 1,
                "owner_user_id": group["owner_user_id"], "user_id": caller, "operation_id": operation,
                "request_fingerprint": fingerprint, "recipient_user_id": recipient, "group_id": group_id,
                "status": "completed", "result": result, "created_at": timestamp, "updated_at": timestamp}
            actions = [self._check(self.table, {"entity_id": source["entity_id"]}, source, PROJECT_STATE_FIELDS),
                self._check(self.table, {"entity_id": receipt["entity_id"]}, receipt, RECEIPT_FIELDS)]
            group_condition = snapshot_condition(group, GROUP_FIELDS)
            if unchanged:
                actions.extend([self._check(self.table, {"entity_id": group["entity_id"]}, group, GROUP_FIELDS),
                    self._check(self.table, {"entity_id": grant_id}, grant, GRANT_FIELDS)])
            else:
                group_condition["ExpressionAttributeNames"].update({"#state": "status", "#version": "access_version", "#updated": "updated_at"})
                group_condition["ExpressionAttributeValues"].update({":active": "active", ":next": int(group["access_version"]) + 1, ":now": timestamp})
                actions.append({"Update": {"TableName": self.table.name, "Key": {"entity_id": group["entity_id"]},
                    "UpdateExpression": "SET #state = :active, #version = :next, #updated = :now", **group_condition}})
                new_grant = {**grant, "entity_id": grant_id, "entity_type": "cloud_project_grant", "group_id": group_id,
                    "user_id": recipient, "role": role, "status": "active", "invitation_id": entity_id,
                    "created_at": grant.get("created_at") or timestamp, "updated_at": timestamp, "updated_by_user_id": caller}
                new_grant.pop("access_change_id", None)
                actions.extend(self.direct_access().close_pending(group, {**grant, "user_id": recipient}, fulfilled=True, role=role, operation=entity_id))
                actions.append({"Put": {"TableName": self.table.name, "Item": new_grant,
                    **snapshot_condition(grant, GRANT_FIELDS)}})
                event = {"entity_id": event_id, "entity_type": "cloud_project_email_event", "schema_version": 1,
                    "user_id": caller, "owner_user_id": group["owner_user_id"], "recipient_user_id": recipient,
                    "group_id": group_id, "project_id": source["project_id"], "invitation_id": entity_id,
                    "grant_entity_id": grant_id, "event_type": "project_invitation", **mail,
                    "created_at": timestamp, "updated_at": timestamp}
                if verified_email:
                    event["destination_email"] = verified_email
                actions.append({"Put": {"TableName": self.table.name, "Item": event,
                    "ConditionExpression": "attribute_not_exists(entity_id)"}})
            actions.append({"Put": {"TableName": self.table.name, "Item": record,
                "ConditionExpression": "attribute_not_exists(entity_id)"}})
            actions.extend([self._check(self.accounts._auth_accounts, {"user_id": recipient}, current_target["account"], ACCOUNT_FIELDS),
                self._check(self.accounts._users, {"user_id": recipient}, profile, PROFILE_FIELDS),
                *([self._check(self.accounts._auth_accounts, {"user_id": caller}, {"user_id": caller}, ("user_id",))] if recipient != caller else []),
                self._check(self.accounts._auth_sessions, {"session_id": session_id}, {"user_id": caller}, ("user_id",))])
            if identifier["kind"] == "username":
                actions.append(self._check(self.accounts._username_claims, {"username_lc": identifier["value"]},
                    current_target["claim"], ("username_lc", "user_id")))
            try:
                self.client.transact_write_items(TransactItems=actions + self._workspace_checks(caller, group, recipient,
                    eligible=True))
                return result
            except (ClientError, BotoCoreError) as exc:
                # Even a transport failure can hide a successful commit. No compensation.
                previous = self._operation(caller, entity_id, fingerprint, role=role)
                if previous is not None:
                    return previous
                if isinstance(exc, ClientError) and (condition_failed(exc) or self.downloads._retryable(exc)):
                    continue
                raise SharingError(503, "INVITATION_UNAVAILABLE", "Invitation outcome is unavailable. Retry with the same operation ID.") from exc
        raise SharingError(503, "INVITATION_CONTENTION", "Project access changed during invitation. Retry with the same operation ID.")

    def prepare_workspace(self, caller, session_id, project_id, payload):
        """Publish the immutable existing workspace snapshot for access management.

        Management-only callers never receive a PUT credential. The internal
        session marker permits only this server copy, not arbitrary music edits.
        """
        from .cloud_project_upload_sessions import CloudProjectUploadSessions
        from .cloud_project_owner_uploads import PUBLIC_MAX_BYTES
        from .cloud_object_storage import copy_object_extra_args, supports_object_versions
        caller, session_id, project_id = text(caller, "account"), text(session_id, "session"), text(project_id, "project_id")
        if not isinstance(payload, dict) or set(payload) != {"operation_id"}:
            raise SharingError(400, "INVALID_REQUEST", "Use a preparation operation ID.")
        operation = text(payload["operation_id"], "operation_id")
        if len(operation) > 128:
            raise SharingError(400, "INVALID_REQUEST", "Operation ID must be at most 128 characters.")
        project = self.repository.get_cloud_project(project_id)
        if (project.get("entity_id") != self.repository._entity_id("cloud_project", project_id)
                or project.get("entity_type") != "cloud_project" or project.get("project_id") != project_id
                or project.get("status") != "active" or not isinstance(project.get("user_id"), str) or not project["user_id"]):
            raise SharingError(404, "PROJECT_NOT_FOUND", "Workspace project is unavailable.")
        try:
            access = workspace_project_access(self.repository, caller, project)
        except (UploadError, UploadDenied, UploadMissing) as exc:
            raise SharingError(exc.status, exc.code, str(exc)) from exc
        if not access["can_manage_access"]:
            raise SharingError(403, "OWNER_REQUIRED", "Project management permission is required.")
        self.direct_access()._auth(caller, session_id)
        group_id = project.get("group_id") or project_id
        if project.get("group_id"):
            group = self.repository.get_cloud_project_group(group_id)
            self._require_owner(caller, group_id, group)
            require_prepared(group)
            # A prepared publication needs no further object copy or revision.
            self.downloads._context(caller, group_id, project_id)
            descriptor = self.families()._descriptor(caller, group_id, include_editor=True)
            return {"cloud_project": self.resolve(caller, group_id, project_id, include_editor=True)["cloud_project"], "cloud_group": descriptor}
        if self.rate_limiter:
            decision = self.rate_limiter.enforce(scope_key=f"cloud_project_prepare:user:{caller}", limit=10, window_seconds=60)
            if not decision.allowed:
                raise SharingError(429, "RATE_LIMITED", "Too many preparation requests. Please retry later.")
        if (project.get("status") != "active" or project.get("storage_mode") not in {"s3_mixroom", "blob_mixroom"}
                or project.get("pending_upload") or project.get("pending_upload_key") or not project.get("document_key")):
            raise SharingError(409, "PUBLICATION_NOT_READY", "Finish the existing workspace upload before sharing.")
        client = self.repository._object_client()
        bucket, key = project.get("document_bucket"), project["document_key"]
        source = {"Bucket": bucket, "Key": key}
        if project.get("document_version_id") and supports_object_versions():
            source["VersionId"] = project["document_version_id"]
        head = client.head_object(**source)
        size = number(head.get("ContentLength"))
        if not 0 < size <= PUBLIC_MAX_BYTES or size != number(project.get("document_size_bytes")):
            raise SharingError(409, "PUBLICATION_NOT_READY", "The workspace snapshot size is inconsistent.")
        response = client.get_object(**source, IfMatch=head["ETag"])
        body = response["Body"]
        digest, read_bytes = hashlib.md5(), 0
        try:
            while True:
                chunk = body.read(1024 * 1024)
                if not chunk:
                    break
                read_bytes += len(chunk)
                if read_bytes > size:
                    raise SharingError(409, "PUBLICATION_NOT_READY", "The workspace snapshot changed.")
                digest.update(chunk)
        finally:
            body.close()
        if read_bytes != size:
            raise SharingError(409, "PUBLICATION_NOT_READY", "The workspace snapshot is incomplete.")
        sessions = CloudProjectUploadSessions(self.repository, allow_editor=True, management_preparation=True,
            authorization_checks=lambda: self.direct_access()._auth(caller, session_id))
        try:
            sessions.initialize(caller, {"operation_id": operation, "project_id": project_id,
                "expected_revision": number(project.get("document_revision", 0)), "name": project.get("name") or "Untitled Project",
                "size_bytes": size, "content_md5": base64.b64encode(digest.digest()).decode()})
            session = sessions._read(caller, operation)
            if session["status"] == "pending":
                client.copy_object(Bucket=session["document_bucket"], Key=session["staging_key"],
                    CopySource=source, CopySourceIfMatch=head["ETag"], **copy_object_extra_args())
                sessions.complete(caller, operation)
        except (UploadError, UploadDenied, UploadMissing) as exc:
            raise SharingError(exc.status, exc.code, str(exc)) from exc
        descriptor = self.families()._descriptor(caller, group_id, include_editor=True)
        return {"cloud_project": self.resolve(caller, group_id, project_id, include_editor=True)["cloud_project"], "cloud_group": descriptor}

    def _project_editor_fields(self, project):
        editor = str(project.get("updated_by_user_id") or project["user_id"]).strip()
        return {"updated_by_user_id": editor, "updated_by_profile": self._public_profile(editor)}

    def resolve(self, caller, group_id, project_id, *, include_editor=False, share_token=None):
        caller, group_id, project_id = text(caller, "account"), text(group_id, "group_id"), text(project_id, "project_id")
        group, project, access, publication = self.downloads._context(caller, group_id, project_id, share_token=share_token)
        if access["role"] not in ({"owner", "viewer", "editor"} if include_editor else {"owner", "viewer"}):
            raise SharingError(409, "UNSUPPORTED_ROLE", "Edit access cannot be opened in this build.")
        owner = group["owner_user_id"]
        profile = self._public_profile(owner)
        from .cloud_project_family import member_display_name
        return {"cloud_project": {**{k: project[k] for k in PUBLIC_PROJECT_FIELDS if k in project},
            **self._project_editor_fields(project),
            "display_name": member_display_name(project, group, publication), "owner_user_id": owner, "owner_profile": profile, "role": access["role"], "can_write": False,
            **({"can_manage_access": access["can_manage_access"], "workspace_can_write": access["can_write"]} if project.get("workspace_id") else {})}}

    def hidden_shared_groups(self, caller):
        key = self.repository._entity_id("hidden_shared_groups", text(caller, "account"))
        item = self.table.get_item(Key={"entity_id": key}, ConsistentRead=True).get("Item") or {}
        return item.get("groups", set())

    def set_shared_visibility(self, caller, group_id, *, hidden):
        caller, group_id = text(caller, "account"), text(group_id, "group_id")
        if hidden:
            descriptor = self.families().group(caller, group_id, include_editor=True)["cloud_group"]
            if descriptor.get("owner_user_id") == caller:
                raise SharingError(400, "INVALID_REQUEST", "Owners cannot hide their own projects.")
        key = self.repository._entity_id("hidden_shared_groups", caller)
        try:
            self.table.update_item(Key={"entity_id": key},
                UpdateExpression=("ADD" if hidden else "DELETE") + " #groups :groups",
                ExpressionAttributeNames={"#groups": "groups"},
                ExpressionAttributeValues={":groups": {group_id}, **({} if hidden else {":groups_member": group_id})},
                **({} if hidden else {"ConditionExpression": "contains(#groups, :groups_member)"}))
        except ClientError as exc:
            if hidden or exc.response.get("Error", {}).get("Code") != "ConditionalCheckFailedException":
                raise
        return {"hidden": hidden, "group_id": group_id}

    def shared(self, caller, *, limit=25, cursor=None, include_editor=False, include_members=False, include_workspace=False):
        caller = text(caller, "account")
        if not isinstance(include_editor, bool) or not isinstance(include_members, bool):
            raise SharingError(400, "INVALID_REQUEST", "Use include_editor=true or false.")
        if isinstance(limit, bool) or not re.fullmatch(r"[0-9]{1,3}", str(limit)) or not 1 <= int(limit) <= 100:
            raise SharingError(400, "INVALID_REQUEST", "Listing limit must be between 1 and 100.")
        args = {"IndexName": "user_updated_idx", "KeyConditionExpression": Key("user_id").eq(caller),
            "Limit": int(limit), "ScanIndexForward": False}
        if cursor is not None:
            try:
                if not isinstance(cursor, str) or len(cursor) > 8192:
                    raise AppAuthTokenError("Invalid cursor")
                claims = verify_token(cursor, expected_audience=CURSOR_AUDIENCE)
                key = claims.get("key")
                cursor_mode = claims.get("include_editor", False)
                if (claims.get("token_use") != CURSOR_PURPOSE or claims.get("sub") != caller or claims.get("view") != "shared"
                        or not isinstance(cursor_mode, bool) or cursor_mode != include_editor
                        or claims.get("include_members", False) is not include_members
                        or claims.get("include_workspace", False) is not include_workspace
                        or not isinstance(key, dict) or set(key) != {"entity_id", "user_id", "updated_at"}
                        or key.get("user_id") != caller or not all(isinstance(v, str) and v for v in key.values())):
                    raise AppAuthTokenError("Invalid cursor")
                args["ExclusiveStartKey"] = key
            except (AppAuthTokenError, UnicodeError, ValueError) as exc:
                raise SharingError(400, "INVALID_CURSOR", "Restart the shared-project listing.") from exc
        hidden_groups = self.hidden_shared_groups(caller)
        page = self.table.query(**args)
        projects, owners, seen, groups = [], {}, set(), []
        for candidate in page.get("Items", []):
            group_id = candidate.get("group_id")
            if (candidate.get("entity_type") != "cloud_project_grant" or candidate.get("user_id") != caller
                    or not isinstance(group_id, str) or not group_id or len(group_id) > 256 or group_id in hidden_groups or group_id in seen
                    or candidate.get("entity_id") != self.repository._cloud_project_grant_entity_id(group_id, caller)):
                continue
            group = self.repository.get_cloud_project_group(group_id)
            if group.get("workspace_id") and not include_workspace:
                continue
            project_id = default_project_id(group) if include_members else group.get("original_project_id")
            if not isinstance(project_id, str) or not project_id or len(project_id) > 256:
                continue
            try:
                current_group, project, access, _ = self.downloads._context(caller, group_id, project_id)
            except DownloadError as exc:
                if exc.status in {403, 404, 409}:
                    continue
                raise
            if access["role"] not in ({"viewer", "editor"} if include_editor else {"viewer"}):
                continue
            owner = current_group["owner_user_id"]
            if owner not in owners:
                profile = self.accounts.get_user_profile(owner, consistent_read=True) or {}
                if profile and profile.get("user_id") != owner:
                    continue
                owners[owner] = {"user_id": owner, "username": profile.get("username") or "",
                    "display_name": profile.get("display_name") or ""}
            projects.append({**{k: project[k] for k in PUBLIC_PROJECT_FIELDS if k in project},
                **self._project_editor_fields(project),
                "owner_user_id": owner, "owner_profile": owners[owner], "role": access["role"], "can_write": False,
                **({"can_manage_access": access["can_manage_access"], "workspace_can_write": access["can_write"]} if project.get("workspace_id") else {})})
            if include_members:
                groups.append(self.families()._descriptor(caller, group_id, include_editor=include_editor))
            seen.add(group_id)
        next_key = page.get("LastEvaluatedKey")
        next_cursor = mint_token({"sub": caller, "aud": CURSOR_AUDIENCE, "view": "shared", "include_editor": include_editor,
            "include_members": include_members, "include_workspace": include_workspace, "key": next_key},
            token_use=CURSOR_PURPOSE, ttl_seconds=CURSOR_SECONDS) if next_key else None
        return {"cloud_projects": projects, "next_cursor": next_cursor, "hidden_group_ids": sorted(hidden_groups), **({"cloud_groups": groups} if include_members else {})}
