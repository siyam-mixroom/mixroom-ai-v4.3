"""Bounded outbox delivery for project invitations and access removal only."""
from __future__ import annotations

import hashlib
import json
import logging
import time
import urllib.error
import urllib.request
from datetime import datetime, timezone
from email.utils import parsedate_to_datetime
from html import escape
from uuid import uuid4
from urllib.parse import urlsplit

from botocore.exceptions import BotoCoreError, ClientError

from .cloud_project_messages import COPY, language_code, project_email_copy
from . import config
from .cloud_project_destinations import https_destination, identifier
from .cloud_project_family import default_project_id
from .cloud_project_downloads import DownloadError
from .cloud_project_permissions import same_project_scope, workspace_project_access
from .cloud_upload_errors import UploadDenied, UploadError, UploadMissing
from .cloud_project_sharing import GROUP_FIELDS, GRANT_FIELDS, ACCOUNT_FIELDS, PROFILE_FIELDS
from .cloud_project_upload_sessions import snapshot_condition, condition_failed
from .native_auth import _normalize_email, _looks_like_email
from .secrets import load_postmark_server_token

log = logging.getLogger(__name__)
CURSOR_ID = "cloud_project_email_delivery#cursor"
LEASE_SECONDS, MAX_ATTEMPTS = 300, 6
RETRY_SECONDS = (60, 300, 1800, 7200, 43200)
EVENT_FIELDS = ("entity_id", "entity_type", "schema_version", "user_id", "owner_user_id", "recipient_user_id",
    "group_id", "project_id", "grant_entity_id", "invitation_id", "removal_id", "expected_grant_version",
    "event_type", "operation_entity_id", "request_entity_id", "request_cycle_id", "requester_user_id", "role", "access_change_id",
    "destination_email", "status", "attempt_count", "next_attempt_at_epoch", "lease_id",
    "lease_expires_at_epoch", "provider_message_id", "updated_at")


class ProjectEmailError(RuntimeError):
    def __init__(self, kind, code, retry_after=0):
        super().__init__(code)
        self.kind, self.code, self.retry_after = kind, code, retry_after


class InvalidEmailEvent(ValueError):
    pass


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def _retry_after(value):
    try:
        delay = max(0, int(value))
        return delay if delay < 2 ** 63 else 0
    except (ValueError, TypeError):
        try:
            return max(0, int(parsedate_to_datetime(value).timestamp() - time.time()))
        except (ValueError, TypeError, OverflowError):
            return 0


def send_project_email(payload):
    """Strict project adapter; existing auth/billing/contact senders are unchanged."""
    endpoint = config.POSTMARK_API_BASE_URL.rstrip("/") + "/email"
    parts = urlsplit(endpoint)
    if parts.scheme != "https" or not parts.netloc or parts.username or parts.password or parts.query or parts.fragment:
        raise ProjectEmailError("configuration", "PROVIDER_NOT_CONFIGURED")
    if not config.APP_AUTH_EMAIL_FROM_ADDRESS:
        raise ProjectEmailError("configuration", "SENDER_NOT_CONFIGURED")
    try:
        token = load_postmark_server_token()
    except Exception:
        raise ProjectEmailError("configuration", "PROVIDER_NOT_CONFIGURED") from None
    if not token:
        raise ProjectEmailError("configuration", "PROVIDER_NOT_CONFIGURED")
    request = urllib.request.Request(endpoint, data=json.dumps(payload).encode(), method="POST",
        headers={"Content-Type": "application/json", "Accept": "application/json", "X-Postmark-Server-Token": token})
    try:
        with urllib.request.build_opener(_NoRedirect()).open(request, timeout=10) as response:
            if response.status != 200:
                raise ValueError()
            raw = response.read(65537)
        if len(raw) > 65536:
            raise ValueError()
        receipt = json.loads(raw)
        if not isinstance(receipt, dict) or type(receipt.get("ErrorCode")) is not int or receipt["ErrorCode"] != 0:
            raise ValueError()
        message = receipt.get("MessageID")
        if not isinstance(message, str) or not message or len(message) > 256 or not message.isascii() or any(c.isspace() or ord(c) < 32 or ord(c) == 127 for c in message):
            raise ValueError()
        return message
    except urllib.error.HTTPError as exc:
        try:
            body = json.loads(exc.read(65536))
            code = body.get("ErrorCode") if isinstance(body, dict) else None
            if type(code) is not int: code = None
        except (ValueError, OSError):
            code = None
        if code == 406:
            raise ProjectEmailError("suppressed", "SUPPRESSED") from None
        if exc.code in {401, 404, 415} or code in {10, 400, 401, 412, 413, 422, 1235, 1236, 1480}:
            raise ProjectEmailError("configuration", "PROVIDER_CONFIGURATION") from None
        if exc.code in {429, 500, 502, 503, 504}:
            raise ProjectEmailError("transient", "PROVIDER_UNAVAILABLE", _retry_after(exc.headers.get("Retry-After"))) from None
        if 300 <= exc.code < 400:
            raise ProjectEmailError("configuration", "PROVIDER_REDIRECT") from None
        raise ProjectEmailError("permanent", "PROVIDER_REJECTED") from None
    except (urllib.error.URLError, TimeoutError, OSError, ValueError, UnicodeError):
        raise ProjectEmailError("uncertain", "PROVIDER_OUTCOME_UNCERTAIN") from None


def enabled():
    return (config.CLOUD_PROJECT_EMAIL_DELIVERY_ENABLED and config.CLOUD_PROJECT_INVITATION_LINKS_ENABLED
        and config.CLOUD_PROJECT_SHARING_ENABLED)


def _provider_metadata(entity_id):
    # Postmark values allow 80 characters. Canonical event IDs have a fixed
    # namespace plus a 64-character digest; retain the full ID in Tag.
    return {"event_id": entity_id.removeprefix("cloud_project_email_event#")}


class CloudProjectEmailDelivery:
    def __init__(self, repository, accounts, send=send_project_email):
        self.repository, self.accounts, self.send = repository, accounts, send
        self.table, self.client = repository._table, repository._table.meta.client

    def _read(self, entity_id):
        return self.repository._get_cloud_project_record(entity_id)

    @staticmethod
    def _check(table, key, record, fields):
        return {"ConditionCheck": {"TableName": table.name, "Key": key, **snapshot_condition(record, fields)}}

    def _write(self, event, changes, checks=()):
        condition = snapshot_condition(event, EVENT_FIELDS)
        names, values = condition["ExpressionAttributeNames"], condition["ExpressionAttributeValues"]
        changes = {**changes, "updated_at": datetime.now(timezone.utc).isoformat()}
        assignments = []
        for i, (name, value) in enumerate(changes.items()):
            names[f"#u{i}"], values[f":u{i}"] = name, value
            assignments.append(f"#u{i} = :u{i}")
        self.client.transact_write_items(TransactItems=[*checks, {"Update": {"TableName": self.table.name,
            "Key": {"entity_id": event["entity_id"]}, "UpdateExpression": "SET " + ", ".join(assignments), **condition}}])
        return {**event, **changes}

    def _workspace_email_checks(self, group, recipient):
        try:
            project = self.repository.get_cloud_project(default_project_id(group))
            return workspace_project_access(self.repository, recipient, project, group)["checks"]
        except (UploadDenied, UploadError, UploadMissing):
            return None

    def _event_member(self, group, project_id):
        if project_id == group.get("original_project_id"):
            return True
        member = self.repository.get_cloud_project(project_id)
        return (member.get("project_id") == project_id and member.get("group_id") == group.get("group_id")
            and member.get("user_id") == group.get("owner_user_id") and member.get("member_kind") in {"original", "frozen"}
            and same_project_scope(member, group))

    def _context(self, event):
        if event.get('event_type') in {'project_access_changed', 'project_edit_request',
                'project_edit_request_approved', 'project_edit_request_declined', 'project_access_request',
                'project_access_request_approved', 'project_access_request_declined'}:
            return self._direct_context(event)
        owner, recipient, group_id, project_id = (event.get(k) for k in
            ("owner_user_id", "recipient_user_id", "group_id", "project_id"))
        try:
            for value in (owner, recipient, group_id, project_id): identifier(value)
        except DownloadError:
            raise InvalidEmailEvent() from None
        invitation = event.get("event_type") == "project_invitation"
        operation_id = event.get("invitation_id" if invitation else "removal_id")
        prefix = "cloud_project_invitation#" if invitation else "cloud_project_removal#"
        if not isinstance(operation_id, str) or not operation_id.startswith(prefix):
            raise InvalidEmailEvent()
        suffix = operation_id.split("#")[1] if invitation else hashlib.sha256(operation_id.encode()).hexdigest()
        grant_id = self.repository._cloud_project_grant_entity_id(group_id, recipient)
        if (event.get("schema_version") != 1 or event.get("entity_type") != "cloud_project_email_event"
                or event.get("event_type") not in {"project_invitation", "project_access_removed"}
                or event.get("entity_id") != "cloud_project_email_event#" + suffix
                or not isinstance(event.get("user_id"), str) or not event.get("user_id") or event.get("grant_entity_id") != grant_id):
            raise InvalidEmailEvent()
        operation = self._read(operation_id)
        group_key = self.repository._entity_id("cloud_project_group", group_id)
        group, grant = self._read(group_key), self._read(grant_id)
        if event.get("user_id") != owner and (not group.get("workspace_id") or event.get("user_id") != operation.get("user_id")):
            raise InvalidEmailEvent()
        account = self.accounts.get_auth_account(recipient, consistent_read=True) or {}
        profile = self.accounts.get_user_profile(recipient, consistent_read=True) or {}
        checks = [self._check(self.table, {"entity_id": operation_id}, operation, tuple(operation.keys()) or ("entity_id",)),
            self._check(self.table, {"entity_id": group_key}, group, GROUP_FIELDS),
            self._check(self.table, {"entity_id": grant_id}, grant, (*GRANT_FIELDS, "removal_id")),
            self._check(self.accounts._auth_accounts, {"user_id": recipient}, account, (*ACCOUNT_FIELDS, "status", "deleted_at")),
            self._check(self.accounts._users, {"user_id": recipient}, profile, PROFILE_FIELDS)]
        expected_status = "active" if invitation else "revoked"
        binding = "invitation_id" if invitation else "removal_id"
        invited_role = operation.get("result", {}).get("role") if isinstance(operation.get("result"), dict) else None
        if (not isinstance(operation.get("result"), dict)
                or operation.get("status") != "completed" or operation.get("owner_user_id") != owner
                or operation.get("entity_id") != operation_id or operation.get("entity_type") != prefix.rstrip("#")
                or operation.get("schema_version") != 1
                or operation.get("recipient_user_id") != recipient or operation.get("group_id") != group_id
                or (invitation and (operation.get("result", {}).get("project_id") != project_id
                    or invited_role not in ("viewer", "editor") or operation.get("result", {}).get("outcome") != "granted"))
                or (not invitation and (operation.get("result", {}).get("outcome") != "removed"
                    or operation.get("expected_grant_version") != event.get("expected_grant_version")
                    or grant.get("invitation_id") != event.get("invitation_id")))
                or group.get("owner_user_id") != owner or not self._event_member(group, project_id)
                or group.get("status") != "active"
                or grant.get("entity_id") != grant_id or grant.get("group_id") != group_id or grant.get("user_id") != recipient
                or grant.get("role") not in ("viewer", "editor")
                or (invitation and grant.get("role") != invited_role)
                or grant.get("status") != expected_status or grant.get(binding) != operation_id):
            return checks, "SUPERSEDED", None
        if invitation and grant.get('access_change_id') != event.get('access_change_id'):
            return checks, "SUPERSEDED", None
        if group.get("workspace_id"):
            scope_checks = self._workspace_email_checks(group, recipient)
            if scope_checks is None:
                return checks, "SUPERSEDED", None
            checks.extend(scope_checks)
        email = _normalize_email(account.get("email_lc") or account.get("email"))
        if (account.get("user_id") != recipient or account.get("email_verified") is not True or not _looks_like_email(email)
                or email.count("@") != 1 or any(c.isspace() or c in ",;<>" or ord(c) < 32 or ord(c) == 127 for c in email)
                or email != event.get("destination_email") or account.get("status", "active") != "active" or account.get("deleted_at")
                or profile.get("user_id") != recipient or profile.get("profile_status", "active") != "active"):
            return checks, "DESTINATION_CHANGED", None
        # Read failures propagate; optional display fields never confer permission.
        owner_profile = self.accounts.get_user_profile(owner, consistent_read=True) or {}
        project = self.repository.get_cloud_project(default_project_id(group))
        locale = language_code(profile.get("locale_code") or profile.get("locale"))
        labels = COPY[locale]
        title = str((group.get("name") if "family_version" in group else None) or project.get("name") or labels['project'])[:200] if project.get("user_id") == owner else labels['project']
        name = str(owner_profile.get("display_name") or owner_profile.get("username") or labels['owner'])[:100]
        if invitation:
            try:
                url = https_destination(config.CLOUD_PROJECT_PUBLIC_API_BASE_URL, group_id, None if "family_version" in group else project_id,
                    public_base=config.CLOUD_PROJECT_PUBLIC_LINK_BASE_URL)
            except ValueError:
                raise ProjectEmailError("configuration", "DESTINATION_NOT_CONFIGURED") from None
        else:
            url = ""
        subject, intro, detail, action = project_email_copy(event['event_type'], locale, title,
            name=name, role=invited_role if invitation else 'viewer')
        body = "\n\n".join([intro, detail, *([f"{action}: {url}"] if url else [])])
        html = f"<p>{escape(intro)}</p><p>{escape(detail)}</p>" + (f'<p><a href="{escape(url, quote=True)}">{escape(action)}</a></p>' if url else "")
        payload = {"From": config.APP_AUTH_EMAIL_FROM_ADDRESS, "To": email, "Subject": subject,
            "TextBody": body, "HtmlBody": html, "Tag": event["entity_id"], "Metadata": _provider_metadata(event["entity_id"]),
            "TrackOpens": False, "TrackLinks": "None"}
        if config.APP_AUTH_EMAIL_REPLY_TO_ADDRESS: payload["ReplyTo"] = config.APP_AUTH_EMAIL_REPLY_TO_ADDRESS
        if config.POSTMARK_MESSAGE_STREAM: payload["MessageStream"] = config.POSTMARK_MESSAGE_STREAM
        return checks, None, payload

    def _direct_context(self, event):
        from .cloud_project_direct_access import CloudProjectDirectAccess, REQUEST_FIELDS, digest
        owner, recipient, group_id, project_id = (event.get(k) for k in
            ('owner_user_id', 'recipient_user_id', 'group_id', 'project_id'))
        try:
            for value in (owner, recipient, group_id, project_id): identifier(value)
        except DownloadError:
            raise InvalidEmailEvent() from None
        operation_id, kind = event.get('operation_entity_id'), event.get('event_type')
        if (not isinstance(operation_id, str) or not operation_id.startswith('cloud_project_access_operation#')
                or event.get('entity_id') != 'cloud_project_email_event#' + digest([operation_id, kind])
                or event.get('entity_type') != 'cloud_project_email_event' or event.get('schema_version') != 1
                or event.get('user_id') != owner):
            raise InvalidEmailEvent()
        operation, group = self._read(operation_id), self.repository.get_cloud_project_group(group_id)
        result = operation.get('result') if isinstance(operation.get('result'), dict) else {}
        requester = event.get('requester_user_id') if kind != 'project_access_changed' else recipient
        if not isinstance(requester, str): raise InvalidEmailEvent()
        grant_id = self.repository._cloud_project_grant_entity_id(group_id, requester)
        grant = self._read(grant_id)
        account = self.accounts.get_auth_account(recipient, consistent_read=True) or {}
        profile = self.accounts.get_user_profile(recipient, consistent_read=True) or {}
        checks = [self._check(self.table, {'entity_id': operation_id}, operation, tuple(operation.keys()) or ('entity_id',)),
            self._check(self.table, {'entity_id': self.repository._entity_id('cloud_project_group', group_id)}, group, GROUP_FIELDS),
            self._check(self.table, {'entity_id': grant_id}, grant, GRANT_FIELDS),
            self._check(self.accounts._auth_accounts, {'user_id': recipient}, account, ACCOUNT_FIELDS),
            self._check(self.accounts._users, {'user_id': recipient}, profile, PROFILE_FIELDS)]
        valid = (operation.get('entity_type') == 'cloud_project_access_operation' and operation.get('schema_version') == 1
            and operation.get('status') == 'completed' and operation.get('owner_user_id') == owner
            and operation.get('group_id') == group_id and group.get('group_id') == group_id
            and group.get('owner_user_id') == owner and group.get('user_id') == owner
            and group.get('status') == 'active' and self._event_member(group, project_id)
            and (not group.get('organization_id') or group.get('workspace_id'))
            and group.get('entity_type') == 'cloud_project_group'
            and group.get('entity_id') == self.repository._entity_id('cloud_project_group',group_id))
        if kind == 'project_access_changed':
            valid = (valid and grant.get('entity_id') == grant_id and grant.get('group_id') == group_id
                and grant.get('user_id') == requester and grant.get('status') == 'active'
                and (operation.get('user_id') == owner or group.get('workspace_id')) and result.get('recipient_user_id') == recipient
                and result.get('outcome') == 'changed' and event.get('role') in ('viewer', 'editor')
                and result.get('role') == event['role'] and grant.get('role') == event['role']
                and grant.get('access_change_id') == operation_id)
        else:
            request_id = event.get('request_entity_id')
            if request_id != CloudProjectDirectAccess.request_id(group_id, requester): raise InvalidEmailEvent()
            request = self._read(request_id)
            checks.append(self._check(self.table, {'entity_id': request_id}, request, REQUEST_FIELDS))
            recorded = result.get('request') if isinstance(result.get('request'), dict) else {}
            valid = (valid and request.get('owner_user_id') == owner and request.get('group_id') == group_id
                and request.get('user_id') == requester
                and request.get('kind') == ('access' if kind.startswith('project_access_request') else 'edit')
                and request.get('request_cycle_id') == event.get('request_cycle_id')
                and recorded.get('request_cycle_id') == event.get('request_cycle_id'))
            if kind in {'project_edit_request','project_access_request'}:
                valid = (valid and operation.get('user_id') == requester and recipient == owner
                    and result.get('outcome') == 'requested' and request.get('status') == 'pending'
                    and CloudProjectDirectAccess._captured_grant_valid(request,grant))
            elif kind in {'project_edit_request_approved','project_access_request_approved'}:
                valid = (valid and operation.get('user_id') == owner and recipient == requester
                    and result.get('outcome') == 'approved' and request.get('status') == 'approved'
                    and request.get('resolved_by_operation') == operation_id and grant.get('status') == 'active'
                    and event.get('role') in {'viewer','editor'} and result.get('role') == event['role']
                    and grant.get('role') == event['role'] and request.get('granted_role','editor') == event['role']
                    and (request.get('kind') == 'access' or event['role'] == 'editor')
                    and grant.get('access_change_id') == operation_id)
            else:
                valid = (valid and operation.get('user_id') == owner and recipient == requester
                    and result.get('outcome') == 'declined' and request.get('status') == 'declined'
                    and request.get('resolved_by_operation') == operation_id and CloudProjectDirectAccess._captured_grant_valid(request,grant))
        if not valid: return checks, 'SUPERSEDED', None
        if kind in {'project_edit_request','project_access_request'}:
            requester_account = self.accounts.get_auth_account(requester, consistent_read=True) or {}
            requester_profile = self.accounts.get_user_profile(requester, consistent_read=True) or {}
            checks.extend([self._check(self.accounts._auth_accounts, {'user_id':requester}, requester_account, ACCOUNT_FIELDS),
                self._check(self.accounts._users, {'user_id':requester}, requester_profile, PROFILE_FIELDS)])
            if (requester_account.get('user_id') != requester or requester_account.get('status','active') != 'active'
                    or requester_account.get('deleted_at') or requester_profile.get('user_id') != requester
                    or requester_profile.get('profile_status','active') != 'active'):
                return checks, 'SUPERSEDED', None
        if group.get("workspace_id"):
            scope_checks = self._workspace_email_checks(group, recipient)
            if scope_checks is None:
                return checks, "SUPERSEDED", None
            checks.extend(scope_checks)
        email = _normalize_email(account.get('email_lc') or account.get('email'))
        if (account.get('user_id') != recipient or account.get('status', 'active') != 'active' or account.get('deleted_at')
                or account.get('email_verified') is not True or not _looks_like_email(email) or email != event.get('destination_email')
                or email.count('@') != 1 or any(c.isspace() or c in ',;<>' or ord(c) < 32 or ord(c) == 127 for c in email)
                or profile.get('user_id') != recipient or profile.get('profile_status', 'active') != 'active'):
            return checks, 'DESTINATION_CHANGED', None
        project = self.repository.get_cloud_project(default_project_id(group))
        locale = language_code(profile.get('locale_code') or profile.get('locale'))
        labels = COPY[locale]
        title = str((group.get('name') if 'family_version' in group else None) or project.get('name') or labels['project'])[:200] if project.get('user_id') == owner else labels['project']
        name = str(requester_profile.get('display_name') or requester_profile.get('username') or labels['requester'])[:100] if kind in {'project_edit_request', 'project_access_request'} else ''
        subject, intro, detail, action = project_email_copy(kind, locale, title, name=name,
            role=event.get('role'), link_viewer=kind != 'project_access_changed' and request.get('access_source') == 'link')
        try: url = https_destination(config.CLOUD_PROJECT_PUBLIC_API_BASE_URL, group_id, None if "family_version" in group else project_id,
            public_base=config.CLOUD_PROJECT_PUBLIC_LINK_BASE_URL)
        except ValueError: raise ProjectEmailError('configuration', 'DESTINATION_NOT_CONFIGURED') from None
        payload = {'From': config.APP_AUTH_EMAIL_FROM_ADDRESS, 'To': email, 'Subject': subject,
            'TextBody': '\n\n'.join([intro, detail, f'{action}: {url}']),
            'HtmlBody': f'<p>{escape(intro)}</p><p>{escape(detail)}</p><p><a href="{escape(url, quote=True)}">{escape(action)}</a></p>',
            'Tag': event['entity_id'], 'Metadata': _provider_metadata(event['entity_id']), 'TrackOpens': False, 'TrackLinks': 'None'}
        if config.APP_AUTH_EMAIL_REPLY_TO_ADDRESS: payload['ReplyTo'] = config.APP_AUTH_EMAIL_REPLY_TO_ADDRESS
        if config.POSTMARK_MESSAGE_STREAM: payload['MessageStream'] = config.POSTMARK_MESSAGE_STREAM
        return checks, None, payload

    def _finish(self, claimed, changes):
        for _ in range(3):
            try:
                current = self._write(claimed, changes)
                break
            except (ClientError, BotoCoreError):
                current = self._read(claimed["entity_id"])
                if all(current.get(k) == v for k, v in changes.items()): break
                if current.get("status") != "sending" or current.get("lease_id") != claimed["lease_id"]:
                    return current
                claimed = current
        else:
            raise RuntimeError("Email outcome could not be recorded.")
        log.info("cloud_project_email_attempt_outcome", extra={"event_id": claimed["entity_id"],
            "attempt_id": claimed["lease_id"], "outcome_code": changes["last_outcome_code"]})
        return current

    def process(self, entity_id):
        for _ in range(3):
            event, now = self._read(entity_id), int(time.time())
            lease = None
            if not event or event.get("status") in {"accepted", "skipped", "failed"}: return "ignored"
            if event.get("entity_type") != "cloud_project_email_event":
                return "ignored"
            try:
                count = int(event.get("attempt_count", 0))
                if isinstance(event.get("attempt_count"), bool) or count < 0 or count != event.get("attempt_count", 0):
                    raise InvalidEmailEvent()
                due = int(event.get("next_attempt_at_epoch", 0))
                lease_expiry = int(event.get("lease_expires_at_epoch", 0))
            except (ValueError, TypeError, OverflowError):
                return self._write(event, {"status": "failed", "last_outcome_code": "INVALID_EVENT"})["status"]
            if event.get("status") == "sending":
                if count < 1 or not isinstance(event.get("lease_id"), str) or not event["lease_id"]:
                    return self._write(event, {"status": "failed", "last_outcome_code": "INVALID_EVENT"})["status"]
                if lease_expiry > now: return "ignored"
                return self._write(event, {"status": "failed" if count >= MAX_ATTEMPTS else "pending",
                    "last_outcome_code": "LEASE_OUTCOME_UNCERTAIN",
                    "next_attempt_at_epoch": now + RETRY_SECONDS[min(max(count - 1, 0), 4)]})["status"]
            if event.get("status") != "pending":
                return self._write(event, {"status": "failed", "last_outcome_code": "INVALID_EVENT"})["status"]
            if due > now: return "ignored"
            try:
                checks, skip, payload = self._context(event)
                if skip: return self._write(event, {"status": "skipped", "last_outcome_code": skip}, checks)["status"]
                if not enabled(): return "disabled"
                if count >= MAX_ATTEMPTS:
                    return self._write(event, {"status": "failed", "last_outcome_code": "RETRIES_EXHAUSTED"})["status"]
                lease = uuid4().hex
                claimed = self._write(event, {"status": "sending", "attempt_count": count + 1,
                    "lease_id": lease, "lease_expires_at_epoch": now + LEASE_SECONDS}, checks)
            except ProjectEmailError as exc:
                if exc.kind == "configuration": return "configuration"
                raise
            except InvalidEmailEvent:
                return self._write(event, {"status": "failed", "last_outcome_code": "INVALID_EVENT"})["status"]
            except (ClientError, BotoCoreError) as exc:
                # A failed response might hide a successful claim. Only this
                # attempt's lease can justify sending; otherwise retry discovery.
                current = self._read(entity_id)
                if lease is not None and current.get("lease_id") == lease and current.get("status") == "sending":
                    claimed = current
                elif isinstance(exc, ClientError) and condition_failed(exc): continue
                else: raise
            if not enabled():
                self._finish(claimed, {"status": "pending", "attempt_count": count, "last_outcome_code": "DISABLED"})
                return "disabled"
            try:
                message_id = self.send(payload)
            except ProjectEmailError as exc:
                if exc.kind == "configuration":
                    self._finish(claimed, {"status": "pending", "attempt_count": count,
                        "last_outcome_code": exc.code, "next_attempt_at_epoch": now + 60})
                    return "configuration"
                terminal = exc.kind in {"suppressed", "permanent"} or count + 1 >= MAX_ATTEMPTS
                status = "skipped" if exc.kind == "suppressed" else "failed" if terminal else "pending"
                self._finish(claimed, {"status": status, "last_outcome_code": exc.code,
                    "next_attempt_at_epoch": now + max(RETRY_SECONDS[min(count, 4)], exc.retry_after)})
                return "attempted"
            self._finish(claimed, {"status": "accepted", "provider_message_id": message_id,
                "accepted_at": datetime.now(timezone.utc).isoformat(), "last_outcome_code": "PROVIDER_ACCEPTED"})
            log.info("cloud_project_email_accepted", extra={"event_id": entity_id, "attempt_id": claimed["lease_id"]})
            return "accepted"
        raise RuntimeError("Email claim is busy; retry later.")

    def run(self):
        if not enabled(): return {"processed": 0, "attempted": 0, "disabled": True}
        cursor = self._read(CURSOR_ID)
        args = {"IndexName": "type_updated_idx", "KeyConditionExpression": "#kind = :kind",
            "ExpressionAttributeNames": {"#kind": "entity_type"}, "ExpressionAttributeValues": {":kind": "cloud_project_email_event"},
            "Limit": 100, "ScanIndexForward": True}
        if cursor.get("last_key"): args["ExclusiveStartKey"] = cursor["last_key"]
        page, processed, attempted = self.table.query(**args), 0, 0
        deadline = time.monotonic() + 100
        candidates = page.get("Items") or []
        last_key = page.get("LastEvaluatedKey") or {}
        for candidate in candidates:
            if attempted >= 10 or time.monotonic() >= deadline:
                # Finish this candidate page on the next invocation.
                previous = candidates[processed - 1] if processed else None
                last_key = {k: previous[k] for k in ("entity_id", "entity_type", "updated_at")} if previous else cursor.get("last_key", {})
                break
            try:
                outcome = self.process(candidate["entity_id"])
                log.info("cloud_project_email_outcome", extra={"event_id": candidate["entity_id"], "outcome_code": outcome})
                attempted += outcome in {"accepted", "attempted", "configuration"}
                if outcome in {"disabled", "configuration"}:
                    previous = candidates[processed - 1] if processed else None
                    last_key = {k: previous[k] for k in ("entity_id", "entity_type", "updated_at")} if previous else cursor.get("last_key", {})
                    break
            except (ClientError, BotoCoreError, RuntimeError, ValueError, KeyError):
                log.warning("cloud_project_email_failed", extra={"event_id": candidate.get("entity_id"), "outcome_code": "DEPENDENCY_OR_RECORD_FAILURE"})
                # Do not advance past a failed candidate; a later sweep retries.
                return {"processed": processed, "attempted": attempted, "retry": True}
            processed += 1
        updated = {"entity_id": CURSOR_ID, "entity_type": "cloud_project_email_delivery", "cursor_version": uuid4().hex, "last_key": last_key}
        try:
            self.table.put_item(Item=updated, **snapshot_condition(cursor, ("entity_id", "cursor_version", "last_key")))
        except ClientError as exc:
            if not condition_failed(exc): raise
        return {"processed": processed, "attempted": attempted}
