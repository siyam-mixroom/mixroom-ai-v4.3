"""Conditional direct-role changes and one current Edit request per user/group."""
from __future__ import annotations

import hashlib
import json
import re
from decimal import Decimal

from botocore.exceptions import BotoCoreError, ClientError

from .app_auth_tokens import AppAuthTokenError, mint_token, verify_token
from .cloud_project_permissions import GRANT_FIELDS
from .cloud_project_sharing import ACCOUNT_FIELDS, PROFILE_FIELDS, GROUP_FIELDS, SharingError, _now
from .cloud_project_downloads import text
from .cloud_project_upload_sessions import condition_failed, snapshot_condition
from .native_auth import _looks_like_email, _normalize_email

REQUEST_PREFIX = "cloud_project_edit_request#"
CURSOR_AUDIENCE = "mixroom-cloud-project-edit-requests"
CURSOR_PURPOSE = "cloud_project_edit_requests_cursor"
SOURCE_FIELDS = ("entity_id", "entity_type", "project_id", "group_id", "user_id", "member_kind",
    "status", "workspace_id", "organization_id")
REQUEST_FIELDS = ("entity_id", "entity_type", "schema_version", "group_id", "user_id", "owner_user_id",
    "request_cycle_id", "kind", "status", "grant_version", "created_at", "updated_at", "resolved_by_operation", "access_source", "link_reference", "granted_role")


def digest(value):
    def encode(number):
        if isinstance(number, Decimal) and number == number.to_integral_value():
            return int(number)
        raise TypeError('Invalid canonical access value')
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(",", ":"), default=encode).encode()).hexdigest()


class CloudProjectDirectAccess:
    def __init__(self, sharing):
        self.sharing = sharing
        self.repository, self.accounts = sharing.repository, sharing.accounts
        self.table, self.client = sharing.table, sharing.client

    @staticmethod
    def request_id(group, user):
        return REQUEST_PREFIX + digest([group, user])

    def _read(self, key):
        return self.repository._get_cloud_project_record(key)

    def _put(self, item, previous=None, fields=None):
        condition = snapshot_condition(previous, fields or tuple(previous.keys())) if previous else {
            "ConditionExpression": "attribute_not_exists(entity_id)"}
        return {"Put": {"TableName": self.table.name, "Item": item, **condition}}

    def _check(self, table, key, record, fields):
        return self.sharing._check(table, key, record, fields)

    def _auth(self, caller, session_id):
        account = self.accounts.get_auth_account(caller, consistent_read=True) or {}
        session = self.accounts.get_auth_session(session_id, consistent_read=True) or {}
        if (account.get("user_id") != caller or session.get("user_id") != caller
                or account.get("status", "active") != "active" or account.get("deleted_at")):
            raise SharingError(401, "AUTHENTICATION_REQUIRED", "Sign in again to manage project access.")
        return [self._check(self.accounts._auth_accounts, {"user_id": caller}, account, ACCOUNT_FIELDS),
            self._check(self.accounts._auth_sessions, {"session_id": session_id}, session,
                tuple(session.keys()) or ("session_id", "user_id"))]

    def _active(self, caller, group_id, *, owner=True):
        group = self.repository.get_cloud_project_group(group_id)
        if group.get("workspace_id") and not owner:
            self.sharing._workspace_checks(caller, group, require_manager=False)
        else:
            self.sharing._require_owner(group.get("owner_user_id") if not owner else caller, group_id, group)
        if group.get("status") != "active":
            raise SharingError(409, "GROUP_NOT_READY", "This project is not ready for access requests.")
        return group

    def _source(self, group):
        from .cloud_project_family import default_project_id
        from .cloud_project_downloads import DownloadError
        source = self.repository.get_cloud_project(default_project_id(group))
        if not self._valid_source(group, source):
            raise SharingError(409, "PROJECT_UNAVAILABLE", "The shared member is unavailable.")
        try:
            # Access upgrades and requests require a retained verified member,
            # without making management depend on the storage provider.
            source, _, checks = self.sharing.families()._verified(group, source["project_id"])
        except DownloadError as exc:
            raise SharingError(exc.status, exc.code, str(exc)) from exc
        return source, checks

    def _valid_source(self, group, source):
        from .cloud_project_family import default_project_id
        return (source.get("entity_id") == self.repository._entity_id("cloud_project", default_project_id(group))
            and source.get("entity_type") == "cloud_project" and source.get("project_id") == default_project_id(group)
            and source.get("group_id") == group.get("group_id") and source.get("user_id") == group.get("owner_user_id")
            and source.get("status") == "active" and source.get("member_kind") in {"original", "frozen"}
            and all(source.get(key, "") == group.get(key, "") for key in ("workspace_id", "organization_id")))

    def _target(self, user, *, eligible=False):
        account = self.accounts.get_auth_account(user, consistent_read=True) or {}
        profile = self.accounts.get_user_profile(user, consistent_read=True) or {}
        if eligible and (account.get("user_id") != user or account.get("status", "active") != "active"
                or account.get("deleted_at") or profile.get("user_id") != user
                or profile.get("profile_status", "active") != "active"):
            raise SharingError(409, "RECIPIENT_UNAVAILABLE", "This account cannot receive Edit access.")
        return account, profile

    def _event(self, operation, group, recipient, event_type, *, request=None, role=None):
        account, profile = self._target(recipient)
        email = _normalize_email(account.get("email_lc") or account.get("email"))
        verified = (account.get("user_id") == recipient and account.get("status", "active") == "active"
            and not account.get("deleted_at") and account.get("email_verified") is True and _looks_like_email(email)
            and profile.get("user_id") == recipient and profile.get("profile_status", "active") == "active")
        mail = {"status": "pending"} if verified else {"status": "skipped", "reason": "no_verified_email"}
        item = {"entity_id": "cloud_project_email_event#" + digest([operation, event_type]),
            "entity_type": "cloud_project_email_event", "schema_version": 1,
            "user_id": group["owner_user_id"], "owner_user_id": group["owner_user_id"],
            "recipient_user_id": recipient, "group_id": group["group_id"], "project_id": group["original_project_id"],
            "operation_entity_id": operation, "event_type": event_type, **mail, "created_at": _now(), "updated_at": _now()}
        if verified:
            item["destination_email"] = email
        if request:
            item.update(request_entity_id=request["entity_id"], request_cycle_id=request["request_cycle_id"],
                requester_user_id=request["user_id"])
        if role:
            item["role"] = role
            item["access_change_id"] = operation
        return mail, [self._check(self.accounts._auth_accounts, {"user_id": recipient}, account, ACCOUNT_FIELDS),
            self._check(self.accounts._users, {"user_id": recipient}, profile, PROFILE_FIELDS), self._put(item)]

    def _request(self, record):
        if record and (record.get("entity_id") != self.request_id(record.get("group_id"), record.get("user_id"))
                or record.get("entity_type") != "cloud_project_edit_request" or record.get("schema_version") not in {1, 2}
                or record.get("kind") not in {"edit", "access"} or record.get("status") not in {"pending", "approved", "declined", "fulfilled", "closed"}
                or not all(isinstance(record.get(k), str) and record[k] for k in
                    ("group_id", "user_id", "owner_user_id", "request_cycle_id", "created_at", "updated_at"))
                or not isinstance(record.get("grant_version"), str) or not re.fullmatch(r"[0-9a-f]{64}", record["grant_version"])):
            raise SharingError(409, "REQUEST_STATE_INVALID", "The access request metadata is invalid.")
        if record:
            from .cloud_project_links import valid_reference
            linked = record.get("access_source", "direct") == "link"
            if (record.get("access_source", "direct") not in {"direct", "link"}
                    or linked and (record["schema_version"] != 2 or not valid_reference(record.get("link_reference")))
                    or not linked and (record["kind"] != "edit" or "link_reference" in record)
                    or "granted_role" in record and (record["granted_role"] not in {"viewer", "editor"}
                        or record["kind"] == "edit" and record["granted_role"] != "editor")):
                raise SharingError(409, "REQUEST_STATE_INVALID", "The access request provenance is invalid.")
        return record

    @staticmethod
    def request_version(record):
        return digest({k: record[k] for k in REQUEST_FIELDS if k in record})

    def _describe(self, request, *, effective_status=None):
        return {"request_id": request["entity_id"], "request_version": self.request_version(request),
            "request_cycle_id": request["request_cycle_id"], "group_id": request["group_id"],
            "owner_user_id": request["owner_user_id"], "requester": self.sharing._public_profile(request["user_id"]),
            "kind": request["kind"], "status": effective_status or request["status"],
            **({"granted_role": request["granted_role"]} if "granted_role" in request else {}),
            "created_at": request["created_at"], "updated_at": request["updated_at"]}

    def close_pending(self, group, grant, *, fulfilled=False, operation=None, role="editor"):
        """Join an existing grant mutation; never close a later request on receipt replay."""
        record = self._request(self._read(self.request_id(group["group_id"], grant["user_id"])))
        if not record:
            return [self._check(self.table, {"entity_id": self.request_id(group["group_id"], grant["user_id"])}, {}, REQUEST_FIELDS)]
        if record["owner_user_id"] != group["owner_user_id"]:
            raise SharingError(409, "REQUEST_STATE_INVALID", "The access request owner is invalid.")
        if record["status"] != "pending":
            return [self._check(self.table, {"entity_id": record["entity_id"]}, record, REQUEST_FIELDS)]
        snapshot = grant if grant.get("entity_id") else {}
        matches = self._captured_grant_valid(record, snapshot) and (record["kind"] == "access" or role == "editor")
        updated = {**record, "status": "fulfilled" if fulfilled and matches else "closed", "updated_at": _now()}
        if updated["status"] == "fulfilled":
            updated["granted_role"] = role
        if operation:
            updated["resolved_by_operation"] = operation
        return [self._put(updated, record, REQUEST_FIELDS)]

    def _transition(self, group, grant, role, operation, *, close_request=True, user_id=None, actor=None):
        changed = {**grant, "role": role, "access_change_id": operation, "updated_at": _now(),
            "updated_by_user_id": actor or group["owner_user_id"]}
        def update(record, fields, changes):
            condition = snapshot_condition(record, fields)
            assignments = []
            for i, (field, value) in enumerate(changes.items()):
                condition['ExpressionAttributeNames'][f'#u{i}'] = field
                condition.setdefault('ExpressionAttributeValues', {})[f':u{i}'] = value
                assignments.append(f'#u{i} = :u{i}')
            return {"Update": {"TableName": self.table.name, "Key": {"entity_id": record["entity_id"]},
                "UpdateExpression": "SET " + ", ".join(assignments), **condition}}
        # Update only access fields: concurrent publication may change the title.
        if grant.get("status") == "active":
            grant_action = update(grant, GRANT_FIELDS, {k: changed[k] for k in
                ('role', 'access_change_id', 'updated_at', 'updated_by_user_id')})
        else:
            if not user_id:
                raise RuntimeError("Recipient required for a new direct grant")
            changed.update(entity_id=self.repository._cloud_project_grant_entity_id(group["group_id"], user_id),
                entity_type="cloud_project_grant", group_id=group["group_id"], user_id=user_id,
                status="active", created_at=grant.get("created_at") or _now())
            grant_action = self._put(changed, grant, GRANT_FIELDS)
        actions = [grant_action, update(group, GROUP_FIELDS,
            {'access_version': int(group['access_version']) + 1, 'updated_at': _now()})]
        if close_request:
            actions.extend(self.close_pending(group, grant, fulfilled=role == "editor", operation=operation, role=role))
        return changed, actions

    def _receipt(self, key, caller, fingerprint):
        record = self._read(key)
        if not record:
            return None
        if (record.get("entity_id") != key or record.get("entity_type") != "cloud_project_access_operation"
                or record.get("schema_version") != 1 or record.get("user_id") != caller
                or record.get("status") != "completed" or not isinstance(record.get("result"), dict)):
            raise SharingError(409, "OPERATION_STATE_INVALID", "The access operation receipt is invalid.")
        if record.get("request_fingerprint") != fingerprint:
            raise SharingError(409, "OPERATION_ID_CONFLICT", "Use a new operation ID for different access changes.")
        result = record["result"]
        inputs, action = record.get('inputs'), record.get('action')
        valid = isinstance(inputs, dict) and action in {'change_role', 'request_edit', 'request_access', 'decide_request'}
        if valid and action == 'change_role':
            valid = (result.get('access_change_id') == key and result.get('owner_user_id') == record.get('owner_user_id')
                and result.get('recipient_user_id') == inputs.get('recipient_user_id') and result.get('role') == inputs.get('role')
                and result.get('previous_role') in ('viewer', 'editor') and result.get('outcome') in ('changed', 'already_has_role'))
        elif valid:
            row = result.get('request')
            valid = (isinstance(row, dict) and row.get('group_id') == record.get('group_id')
                and row.get('owner_user_id') == record.get('owner_user_id') and isinstance(row.get('requester'), dict)
                and row.get('kind') in {'edit', 'access'} and isinstance(row.get('request_version'), str)
                and bool(re.fullmatch(r'[0-9a-f]{64}', row['request_version'])))
            if valid and action in {'request_edit', 'request_access'}:
                valid = row['requester'].get('user_id') == caller and result.get('outcome') in ('requested', 'already_pending')
            elif valid:
                valid = row.get('request_id') == inputs.get('request_id') and result.get('outcome') == (
                    'approved' if inputs.get('decision') == 'approve' else 'declined')
        if (not valid or result.get("operation_id") != record.get("operation_id") or result.get("group_id") != record.get("group_id")):
            raise SharingError(409, "OPERATION_STATE_INVALID", "The access operation receipt is invalid.")
        return result

    def _execute(self, caller, session, group_id, payload, action, build):
        caller, session, group_id = text(caller, "account"), text(session, "session"), text(group_id, "group_id")
        operation = text(payload.get("operation_id"), "operation_id")
        if len(operation) > 128:
            raise SharingError(400, "INVALID_REQUEST", "Operation ID must be at most 128 characters.")
        inputs = {k: v for k, v in payload.items() if k != "operation_id"}
        fingerprint = digest({"action": action, "group_id": group_id, **inputs})
        key = "cloud_project_access_operation#" + digest([caller, operation])
        for _ in range(3):
            previous = self._receipt(key, caller, fingerprint)
            if previous is not None:
                return previous
            auth = self._auth(caller, session)
            group, actions, result = build(key)
            result = {"operation_id": operation, "group_id": group_id, **result}
            record = {"entity_id": key, "entity_type": "cloud_project_access_operation", "schema_version": 1,
                "user_id": caller, "owner_user_id": group["owner_user_id"], "group_id": group_id,
                "operation_id": operation, "request_fingerprint": fingerprint, "status": "completed",
                "action": action, "inputs": inputs,
                "result": result, "created_at": _now(), "updated_at": _now()}
            # Owner request emails condition the same account/profile as caller auth.
            combined = []
            seen = set()
            for entry in [*auth, *actions, *self.sharing._workspace_checks(caller, group,
                    inputs.get("recipient_user_id") or (result.get("request") or {}).get("requester", {}).get("user_id"),
                    eligible=action == "change_role" or action == "decide_request" and inputs.get("decision") == "approve",
                    require_manager=action in {"change_role", "decide_request"}), self._put(record)]:
                op = next(iter(entry.values()))
                identity = (op["TableName"], json.dumps(op.get("Key") or {"entity_id": op["Item"]["entity_id"]}, sort_keys=True))
                if identity in seen:
                    # Only duplicate account checks are allowed, never two writes.
                    if "ConditionCheck" not in entry:
                        raise RuntimeError("Duplicate transaction write")
                    continue
                seen.add(identity)
                combined.append(entry)
            try:
                self.client.transact_write_items(TransactItems=combined)
                return result
            except (ClientError, BotoCoreError) as exc:
                previous = self._receipt(key, caller, fingerprint)
                if previous is not None:
                    return previous
                if isinstance(exc, ClientError) and (condition_failed(exc) or self.sharing.downloads._retryable(exc)):
                    continue
                raise SharingError(503, "ACCESS_OUTCOME_UNAVAILABLE", "Outcome unavailable. Retry with the same operation ID.") from exc
        raise SharingError(503, "ACCESS_CONTENTION", "Project access is busy. Retry with the same operation ID.")

    def change_role(self, caller, session, group_id, user, payload):
        user = text(user, "recipient_user_id")
        if (not isinstance(payload, dict) or set(payload) - {'operation_id','expected_grant_version','role'} or payload.get("role") not in ("viewer", "editor")
                or not isinstance(payload.get("expected_grant_version"), str)
                or not re.fullmatch(r"[0-9a-f]{64}", payload["expected_grant_version"])):
            raise SharingError(400, "INVALID_REQUEST", "Choose View or Edit using the current grant version.")
        payload = {**payload, "recipient_user_id": user}
        def build(key):
            group = self._active(caller, group_id)
            if user == group["owner_user_id"]:
                raise SharingError(400, "OWNER_GRANT_FIXED", "Owner access cannot be changed.")
            grant = self.repository.get_cloud_project_group_grant(group_id, user)
            self.sharing._grant(group_id, user, grant)
            if grant.get("status") != "active" or self.sharing.grant_version(grant) != payload["expected_grant_version"]:
                raise SharingError(409, "ACCESS_CHANGED", "This person's access changed. Refresh and confirm again.")
            actions, mail = [], {"status": "not_queued"}
            if grant["role"] == payload["role"]:
                actions.extend([self._check(self.table, {"entity_id": group["entity_id"]}, group, GROUP_FIELDS),
                    self._check(self.table, {"entity_id": grant["entity_id"]}, grant, GRANT_FIELDS)])
                changed = grant
            else:
                if payload["role"] == "editor":
                    account, profile = self._target(user, eligible=True)
                    source, publication_checks = self._source(group)
                    actions.extend([*publication_checks,
                        self._check(self.accounts._auth_accounts, {"user_id": user}, account, ACCOUNT_FIELDS),
                        self._check(self.accounts._users, {"user_id": user}, profile, PROFILE_FIELDS)])
                changed, transitions = self._transition(group, grant, payload["role"], key, actor=caller)
                mail, events = self._event(key, group, user, "project_access_changed", role=payload["role"])
                actions.extend([*transitions, *events])
            return group, actions, {"access_change_id": key, "recipient_user_id": user,
                "owner_user_id": group["owner_user_id"], "previous_role": grant["role"], "role": changed["role"],
                "grant_version": self.sharing.grant_version(changed),
                "outcome": "already_has_role" if changed is grant else "changed", "email_event": mail}
        return self._execute(caller, session, group_id, payload, "change_role", build)

    @staticmethod
    def _captured_grant_valid(request, grant):
        if request.get("grant_version") != digest({k: grant[k] for k in GRANT_FIELDS if k in grant}):
            return False
        if request.get("access_source", "direct") == "link":
            from .cloud_project_links import valid_reference
            if request.get("schema_version") != 2 or not valid_reference(request.get("link_reference")):
                return False
            return not grant or grant.get("status") == "revoked"
        return grant.get("status") == "active" and grant.get("role") == "viewer"

    def create_request(self, caller, session, group_id, payload, *, share_token=None):
        if not isinstance(payload, dict) or set(payload) - {'operation_id','kind'} or payload.get("kind") not in {"edit", "access"}:
            raise SharingError(400, "INVALID_REQUEST", "Choose an Access or Edit access request.")
        if share_token is not None:
            if not isinstance(share_token, str) or len(share_token) > 256:
                raise SharingError(400, "INVALID_LINK", "This project link is invalid.")
            payload = {**payload, "link_hash": hashlib.sha256(share_token.encode()).hexdigest()}
        rate_checked = False
        def build(key):
            nonlocal rate_checked
            group = self._active(caller, group_id, owner=False)
            if group.get("workspace_id"):
                raise SharingError(409, "UNSUPPORTED_PROJECT", "Ask a workspace administrator to change project access.")
            source, publication_checks = self._source(group)
            grant_id = self.repository._cloud_project_grant_entity_id(group_id, caller)
            grant = self.repository.get_cloud_project_group_grant(group_id, caller)
            self.sharing._grant(group_id, caller, grant)
            direct_viewer = grant.get("status") == "active" and grant.get("role") == "viewer"
            linked = None
            if caller == group["owner_user_id"] or grant.get("status") == "active" and grant.get("role") == "editor":
                raise SharingError(403, "REQUEST_NOT_APPLICABLE", "This account already has editing access.")
            if payload['kind'] == 'edit' and direct_viewer:
                access_source = 'direct'
            else:
                if share_token is None:
                    raise SharingError(403, "VIEWER_REQUIRED", "A current Viewer or valid project link is required.")
                linked_group, linked_source, linked_grant, locator, reference, access = self.sharing.links().inspect(caller, share_token)
                if linked_group['group_id'] != group_id or self.sharing.grant_version(linked_grant) != self.sharing.grant_version(grant):
                    raise SharingError(409, "ACCESS_CHANGED", "Project access changed. Please retry.")
                group = linked_group
                source, publication_checks = self._source(group)
                expected_role = 'none' if payload['kind'] == 'access' else 'viewer'
                if access['role'] != expected_role or access['access_source'] != ('direct' if expected_role == 'none' else 'link'):
                    raise SharingError(403, "REQUEST_NOT_APPLICABLE", "Request the permission appropriate to your current access.")
                access_source = 'link'
                linked = locator, reference
            account, profile = self._target(caller, eligible=True)
            request_id = self.request_id(group_id, caller)
            old = self._request(self._read(request_id))
            same = old.get("status") == "pending" and self._captured_grant_valid(old, grant)
            if same and old['kind'] != payload['kind']:
                raise SharingError(409, "REQUEST_PENDING", "An access request is already pending.")
            if not same and not rate_checked and self.sharing.rate_limiter:
                decision = self.sharing.rate_limiter.enforce(scope_key=f"cloud_project_request:user:{caller}", limit=30, window_seconds=60)
                if not decision.allowed:
                    raise SharingError(429, "RATE_LIMITED", "Too many requests. Please retry later.",
                        headers={"Retry-After": str(decision.retry_after_seconds)})
                rate_checked = True
            timestamp = _now()
            request = old if same else {"entity_id": request_id, "entity_type": "cloud_project_edit_request", "schema_version": 2 if linked else 1,
                "user_id": caller, "owner_user_id": group["owner_user_id"], "group_id": group_id,
                "request_cycle_id": key, "kind": payload['kind'], "status": "pending",
                "grant_version": self.sharing.grant_version(grant), "created_at": timestamp, "updated_at": timestamp,
                **({"access_source": "link", "link_reference": linked[1]} if linked else {})}
            group_fields = GROUP_FIELDS
            if linked:
                from .cloud_project_links import LINK_FIELDS, LOCATOR_FIELDS
                group_fields = (*GROUP_FIELDS, *LINK_FIELDS)
            actions = [self._check(self.table, {"entity_id": group["entity_id"]}, group, group_fields),
                *publication_checks,
                self._check(self.table, {"entity_id": grant_id}, grant, GRANT_FIELDS),
                self._check(self.accounts._auth_accounts, {"user_id":caller}, account, ACCOUNT_FIELDS),
                self._check(self.accounts._users, {"user_id":caller}, profile, PROFILE_FIELDS)]
            if linked:
                actions.append(self._check(self.table, {'entity_id':linked[0]['entity_id']}, linked[0], LOCATOR_FIELDS))
            mail = {"status": "not_queued"}
            if same:
                actions.append(self._check(self.table, {"entity_id": request_id}, old, REQUEST_FIELDS))
            else:
                actions.append(self._put(request, old, REQUEST_FIELDS))
                event = "project_access_request" if payload['kind'] == 'access' else "project_edit_request"
                mail, events = self._event(key, group, group["owner_user_id"], event, request=request)
                actions.extend(events)
            return group, actions, {"request": self._describe(request), "outcome": "already_pending" if same else "requested", "email_event": mail}
        return self._execute(caller, session, group_id, payload, "request_access" if payload['kind'] == 'access' else "request_edit", build)

    def decide(self, caller, session, group_id, request_id, payload):
        if (not isinstance(payload, dict) or set(payload) - {'operation_id','expected_request_version','decision','role'} or payload.get("decision") not in ("approve", "decline")
                or "role" in payload and (payload["decision"] != "approve" or payload["role"] not in {"viewer", "editor"})
                or not isinstance(payload.get("expected_request_version"), str)
                or not re.fullmatch(r"[0-9a-f]{64}", payload["expected_request_version"])
                or not isinstance(request_id, str) or not re.fullmatch(REQUEST_PREFIX + r"[0-9a-f]{64}", request_id)):
            raise SharingError(400, "INVALID_REQUEST", "Use the current request version to approve or decline.")
        payload = {**payload, "request_id": request_id}
        def build(key):
            group = self._active(caller, group_id)
            request = self._request(self._read(request_id))
            if (not request or request["group_id"] != group_id or request["owner_user_id"] != group["owner_user_id"]
                    or request["status"] != "pending" or self.request_version(request) != payload["expected_request_version"]):
                raise SharingError(409, "REQUEST_CHANGED", "This request changed. Refresh and confirm again.")
            user = request["user_id"]
            grant = self.repository.get_cloud_project_group_grant(group_id, user)
            self.sharing._grant(group_id, user, grant)
            if not self._captured_grant_valid(request, grant):
                raise SharingError(409, "REQUEST_CHANGED", "This person's access changed. Refresh the requests.")
            approved = payload["decision"] == "approve"
            role = payload.get('role', 'viewer' if request['kind'] == 'access' else 'editor')
            if request['kind'] == 'edit' and role != 'editor':
                raise SharingError(400, 'INVALID_REQUEST', 'Edit requests can only be approved with Edit access.')
            resolved = {**request, "status": "approved" if approved else "declined", "updated_at": _now(), "resolved_by_operation": key}
            if approved:
                resolved['granted_role'] = role
            actions = [self._put(resolved, request, REQUEST_FIELDS)]
            if approved:
                account, profile = self._target(user, eligible=True)
                actions.extend([self._check(self.accounts._auth_accounts, {"user_id": user}, account, ACCOUNT_FIELDS),
                    self._check(self.accounts._users, {"user_id": user}, profile, PROFILE_FIELDS)])
                source, publication_checks = self._source(group)
                actions.extend(publication_checks)
                changed, transitions = self._transition(group, grant, role, key, close_request=False, user_id=user, actor=caller)
                actions.extend(transitions)
            else:
                changed = grant
                actions.extend([self._check(self.table, {"entity_id": group["entity_id"]}, group, GROUP_FIELDS),
                    self._check(self.table, {"entity_id": self.repository._cloud_project_grant_entity_id(group_id, user)}, grant, GRANT_FIELDS)])
            prefix = 'project_access_request' if request['kind'] == 'access' else 'project_edit_request'
            mail, events = self._event(key, group, user, prefix + ('_approved' if approved else '_declined'),
                request=resolved, role=role if approved else None)
            actions.extend(events)
            return group, actions, {"request": self._describe(resolved), "outcome": resolved["status"],
                "role": changed["role"] if approved else ("none" if request["kind"] == "access" else "viewer"),
                "grant_version": self.sharing.grant_version(changed), "email_event": mail}
        return self._execute(caller, session, group_id, payload, "decide_request", build)

    def _snapshot(self, request_id):
        request = self._request(self._read(request_id))
        if not request:
            return {}, {}, {}, {}
        group_id, user = request["group_id"], request["user_id"]
        group = self.repository.get_cloud_project_group(group_id)
        from .cloud_project_family import default_project_id
        source_id = default_project_id(group)
        keys = [request_id, self.repository._entity_id("cloud_project_group", group_id),
            self.repository._cloud_project_grant_entity_id(group_id, user),
            self.repository._entity_id("cloud_project", source_id) if source_id else "cloud_project#missing"]
        for _ in range(3):
            try:
                rows = self.client.transact_get_items(TransactItems=[{"Get": {"TableName": self.table.name,
                    "Key": {"entity_id": key}}} for key in keys]).get("Responses", [])
                if len(rows) != len(keys):
                    raise SharingError(503, "REQUESTS_UNAVAILABLE", "Requests are unavailable. Please retry.")
                current, group, grant, source = [row.get("Item") or {} for row in rows]
                self._request(current)
                if current and (current["entity_id"] != request_id or current["group_id"] != group_id or current["user_id"] != user):
                    raise SharingError(409, "REQUEST_STATE_INVALID", "The request binding is invalid.")
                return current, group, grant, source
            except ClientError as exc:
                if not self.sharing.downloads._retryable(exc):
                    raise
        raise SharingError(503, "ACCESS_CONTENTION", "Requests are busy. Please retry.")

    def _pending_valid(self, request, group, grant, source):
        return (request.get("status") == "pending" and group.get("status") == "active"
            and group.get("owner_user_id") == request.get("owner_user_id") and self._valid_source(group, source)
            and self._captured_grant_valid(request, grant))

    def mine(self, caller, group_id):
        caller, group_id = text(caller, "account"), text(group_id, "group_id")
        request, group, grant, source = self._snapshot(self.request_id(group_id, caller))
        status = None
        if request:
            available = group.get('status') == 'active' and self._valid_source(group, source)
            if request['status'] == 'pending' and not self._pending_valid(request, group, grant, source):
                status = 'closed'
            elif request['status'] in {'approved','fulfilled'} and (not available or grant.get('status') != 'active'
                    or grant.get('role') != request.get('granted_role', 'editor')
                    or request.get('resolved_by_operation') not in {grant.get('access_change_id'),grant.get('invitation_id')}):
                status = 'closed'
            elif request['status'] == 'declined' and (not available or not self._captured_grant_valid(request,grant)):
                status = 'closed'
        return {"group_id": group_id, "request": self._describe(request, effective_status=status) if request else None}

    def pending(self, caller, group_id, *, limit=25, cursor=None):
        self._active(caller, group_id)
        if isinstance(limit, bool) or not re.fullmatch(r"[0-9]{1,3}", str(limit)) or not 1 <= int(limit) <= 100:
            raise SharingError(400, "INVALID_REQUEST", "Listing limit must be between 1 and 100.")
        args = {"IndexName": "group_entity_idx", "KeyConditionExpression": "#g = :g AND begins_with(#id, :prefix)",
            "ExpressionAttributeNames": {"#g": "group_id", "#id": "entity_id"},
            "ExpressionAttributeValues": {":g": group_id, ":prefix": REQUEST_PREFIX}, "Limit": int(limit)}
        if cursor is not None:
            try:
                if not isinstance(cursor, str) or len(cursor) > 8192:
                    raise AppAuthTokenError("Invalid cursor")
                claims = verify_token(cursor, expected_audience=CURSOR_AUDIENCE)
                key = claims.get("key")
                if (claims.get("sub") != caller or claims.get("group_id") != group_id or claims.get("token_use") != CURSOR_PURPOSE
                        or not isinstance(key, dict) or set(key) != {"entity_id", "group_id"} or key.get("group_id") != group_id
                        or not isinstance(key.get("entity_id"), str) or not key["entity_id"].startswith(REQUEST_PREFIX)):
                    raise AppAuthTokenError("Invalid cursor")
                args["ExclusiveStartKey"] = key
            except (AppAuthTokenError, UnicodeError, ValueError) as exc:
                raise SharingError(400, "INVALID_CURSOR", "Refresh the request list.") from exc
        page = self.table.query(**args)
        requests, seen = [], set()
        for candidate in page.get("Items", []):
            key = candidate.get("entity_id")
            if not isinstance(key, str) or not key.startswith(REQUEST_PREFIX) or key in seen:
                continue
            request, group, grant, source = self._snapshot(key)
            if not request or request["group_id"] != group_id:
                continue
            self.sharing._require_owner(caller, group_id, group)
            if request and request["group_id"] == group_id and self._pending_valid(request, group, grant, source):
                requests.append(self._describe(request))
                seen.add(key)
        self._active(caller, group_id)
        key = page.get("LastEvaluatedKey")
        return {"group_id": group_id, "requests": requests, "next_cursor": mint_token(
            {"sub": caller, "aud": CURSOR_AUDIENCE, "group_id": group_id, "key": key},
            token_use=CURSOR_PURPOSE, ttl_seconds=900) if key else None}
