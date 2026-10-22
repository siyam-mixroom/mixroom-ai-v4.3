"""Project-owned comment operations; no music or object-storage writes."""
from __future__ import annotations

import copy
from datetime import datetime, timezone
from decimal import Decimal
import json
import random
import re
import time

import boto3
from botocore.exceptions import BotoCoreError, ClientError

from . import config
from .app_auth_tokens import AppAuthTokenError, mint_token, verify_token
from .cloud_project_downloads import CloudProjectDownloads
from .cloud_project_upload_sessions import condition_failed, snapshot_condition
from .project_comment_access import ProjectCommentAccess
from .comment_author_profiles import author_presentation
from .project_comments_contract import (
    CommentError, DOCUMENT_BYTES, MAX_THREADS, MAX_MESSAGES, operation_request, digest,
    document_identity, encoded,
)

CURSOR_AUDIENCE = "mixroom-project-comments"
CURSOR_PURPOSE = "project_comments_snapshot"
ENTRY_KEY = re.compile(r"THREAD#[0-9a-f-]{36}#(?:0|1#[0-9a-f-]{36}|2#[0-9]{16}#[0-9a-f-]{36})\Z")
MAX_ATTEMPTS = 6
# Precharge the largest portable deletion timestamp and version expansion so
# deleting short comments still works when the document reaches its byte cap.
TOMBSTONE_RESERVE = len(encoded({"version": 9007199254740991,
    "deletedAtUtc": "9999-12-31T23:59:59.999999Z"})) - len(encoded({"version": 1}))


class _SnapshotChanged(Exception):
    """Retry receipt recovery if its entities changed while being read."""


def _valid_counter(value, limit):
    return (not isinstance(value, bool) and isinstance(value, (int, Decimal))
        and value >= 0 and value <= limit and value == int(value))


class CloudProjectComments:
    def __init__(self, repository, accounts, *, table=None):
        self.repository = repository
        self.accounts = accounts
        self.access = ProjectCommentAccess(repository, accounts)
        if table is None:
            if not config.PROJECT_COMMENTS_TABLE:
                raise CommentError(503, "COMMENTS_UNAVAILABLE", "Comments are unavailable. Please retry.")
            table = boto3.resource("dynamodb").Table(config.PROJECT_COMMENTS_TABLE)
        self.table, self.client = table, table.meta.client

    def _read(self, partition, key):
        record = self.table.get_item(Key={"document_key": partition, "entity_key": key},
                                    ConsistentRead=True).get("Item") or {}
        return self._decoded(record)

    @staticmethod
    def _decoded(record):
        if record.get("kind") in {"thread", "message"}:
            try:
                return {**record, "data": json.loads(record["data_json"])}
            except (KeyError, ValueError, TypeError) as exc:
                raise CommentError(503, "COMMENTS_STATE_INVALID", "The saved discussion needs review.") from exc
        return record

    @staticmethod
    def _key(context):
        return document_identity(context.canonical_project_id)

    def _head(self, context):
        partition, document_id = self._key(context)
        head = self._read(partition, "HEAD")
        if not head:
            empty = {"schemaVersion": 1, "documentId": document_id, "threads": []}
            return {"document_key": partition, "entity_key": "HEAD", "schema_version": 1,
                "document_id": document_id, "binding": context.binding, "status": "active", "revision": 0,
                "thread_count": 0, "message_count": 0, "logical_bytes": len(encoded(empty))}, False
        if head.get("status") == "deleted":
            raise CommentError(404, "COMMENTS_DELETED", "This project's discussion is no longer available.")
        limits = {"revision": 9007199254740991, "thread_count": MAX_THREADS,
                  "message_count": MAX_MESSAGES, "logical_bytes": DOCUMENT_BYTES}
        if (head.get("schema_version") != 1 or head.get("document_id") != document_id
                or head.get("binding") != context.binding or head.get("status") != "active"
                or any(not _valid_counter(head.get(key), limit)
                    for key, limit in limits.items())):
            raise CommentError(503, "COMMENTS_STATE_INVALID", "The saved discussion needs review.")
        return head, True

    def _author(self, actor):
        return self._author_snapshot(actor)[0]

    def _author_snapshot(self, actor):
        account = self.accounts.get_auth_account(actor, consistent_read=True) or {}
        profile = self.accounts.get_user_profile(actor, consistent_read=True) or {}
        if (account.get("user_id") != actor or account.get("status", "active") != "active" or account.get("deleted_at")
                or profile.get("user_id") != actor or profile.get("profile_status", "active") != "active"):
            return {"displayName": "Deleted member"}, {}
        name, username = profile.get("display_name"), profile.get("username")
        result = {"displayName": name if isinstance(name, str) and name.strip() and len(name) <= 256 else "Member"}
        if isinstance(username, str) and username and len(username) <= 256:
            result["username"] = username
        # Signed photo delivery remains optional; never return object keys/email.
        return result, profile

    @staticmethod
    def _capabilities(context):
        return {"canReadComments": True, "canPostComments": True,
                "canResolveThread": True, "canMoveThread": True, "canModerateComments": context.can_moderate,
                "canImportComments": context.can_import,
                "operations": ["create_thread", "add_reply", "set_resolved", "move_thread", "edit_message", "delete_message", "delete_thread",
                    "import_thread", "import_reply"]}

    @staticmethod
    def _entry(record):
        if record.get("kind") == "thread":
            return {"kind": "thread", "thread": copy.deepcopy(record["data"])}
        return {"kind": "message", "thread_id": record["thread_id"], "message": copy.deepcopy(record["data"])}

    def _visible_entries(self, caller, session, context, records, share_token, *, include_profiles=False):
        partition, _ = self._key(context)
        parents, members, authors, entries = {}, {context.project_id: context}, {}, []
        presentations = {}
        for raw_record in records:
            record = self._decoded(raw_record) if "data" not in raw_record else raw_record
            key = record.get("entity_key", "")
            if (record.get("document_key") != partition or not ENTRY_KEY.fullmatch(key)
                    or record.get("kind") not in {"thread", "message"} or not isinstance(record.get("data"), dict)):
                raise CommentError(503, "COMMENTS_STATE_INVALID", "The saved discussion needs review.")
            thread_id = key.split("#")[1]
            if (record["kind"] == "thread" and not key.endswith("#0")
                    or record["kind"] == "message" and (not ("#1#" in key or "#2#" in key) or record.get("thread_id") != thread_id
                        or record["data"].get("id") != key.rsplit("#", 1)[-1])):
                raise CommentError(503, "COMMENTS_STATE_INVALID", "The saved discussion needs review.")
            if record["kind"] == "thread":
                parent = record
                parents[thread_id] = record
            else:
                parent = parents.get(thread_id) or self._read(partition, "THREAD#" + thread_id + "#0")
                parents[thread_id] = parent
            data = parent.get("data") or {}
            member = data.get("memberRef")
            if data.get("id") != thread_id or not isinstance(member, str) or not member:
                raise CommentError(503, "COMMENTS_STATE_INVALID", "The saved discussion needs review.")
            if member not in members:
                try:
                    candidate = self.access.resolve(caller, session, member, share_token=share_token)
                    members[member] = candidate if (candidate.canonical_project_id == context.canonical_project_id
                        and candidate.binding == context.binding) else None
                except CommentError as exc:
                    if exc.status not in {403, 404}:
                        raise
                    members[member] = None
            if members[member] is None:
                continue
            entry = self._entry(record)
            if entry["kind"] == "message":
                message = entry["message"]
                if data.get("deletedAtUtc") and not message.get("deletedAtUtc"):
                    message["deletedAtUtc"] = data["deletedAtUtc"]
                if data.get("deletedAtUtc") or message.get("deletedAtUtc"):
                    message["originalText"] = ""
                actor = message.get("authorRef")
                if not isinstance(actor, str) or not actor:
                    raise CommentError(503, "COMMENTS_STATE_INVALID", "The saved discussion needs review.")
                # Imported references are historical display data, not an
                # authenticated account binding or a live profile lookup key.
                if message.get("provenance") == "serverVerified":
                    if actor not in authors:
                        display, profile = self._author_snapshot(actor)
                        authors[actor] = display
                        if include_profiles:
                            presentations[actor] = author_presentation(self, actor, context, display, profile)
                    if authors[actor] == {"displayName": "Deleted member"}:
                        message["authorDisplaySnapshot"] = authors[actor]
            entries.append(entry)
        visible = entries, [member for member in members.values() if member is not None]
        return (*visible, presentations) if include_profiles else visible

    def read(self, caller, session, project_id, *, limit=50, cursor=None, share_token=None):
        if isinstance(limit, bool) or not re.fullmatch(r"[0-9]{1,3}", str(limit)) or not 1 <= int(limit) <= 100:
            raise CommentError(400, "INVALID_REQUEST", "Comment page size must be between 1 and 100 entries.")
        context = self.access.resolve(caller, session, project_id, share_token=share_token)
        head, exists = self._head(context)
        partition, document_id = self._key(context)
        args = {"KeyConditionExpression": "#document = :document AND begins_with(#entity, :prefix)",
            "ExpressionAttributeNames": {"#document": "document_key", "#entity": "entity_key"},
            "ExpressionAttributeValues": {":document": partition, ":prefix": "THREAD#"},
            "ConsistentRead": True, "Limit": int(limit)}
        if cursor is not None:
            try:
                if not isinstance(cursor, str) or len(cursor) > 8192:
                    raise AppAuthTokenError("Invalid cursor")
                claims = verify_token(cursor, expected_audience=CURSOR_AUDIENCE)
                key = claims.get("key")
                if (claims.get("token_use") != CURSOR_PURPOSE or claims.get("sub") != caller
                        or claims.get("sid") != session or claims.get("document_id") != document_id
                        or claims.get("project_id") != project_id or not isinstance(key, dict)
                        or set(key) != {"document_key", "entity_key"} or key.get("document_key") != partition
                        or not isinstance(key.get("entity_key"), str) or not ENTRY_KEY.fullmatch(key["entity_key"])):
                    raise AppAuthTokenError("Invalid cursor")
                if claims.get("revision") != int(head["revision"]):
                    raise CommentError(409, "COMMENT_SNAPSHOT_CHANGED", "Comments changed. Restart the snapshot read.")
                if claims.get("access") != context.fingerprint:
                    raise CommentError(409, "COMMENT_ACCESS_CHANGED", "Project access changed. Restart the snapshot read.")
                args["ExclusiveStartKey"] = key
            except (AppAuthTokenError, ValueError, TypeError) as exc:
                raise CommentError(400, "INVALID_CURSOR", "Reopen the project to read comments.") from exc
        page = self.table.query(**args)
        records = page.get("Items", [])
        entries, contexts, profiles = self._visible_entries(caller, session, context, records, share_token, include_profiles=True)
        if caller not in profiles:
            display, profile = self._author_snapshot(caller)
            profiles[caller] = author_presentation(self, caller, context, display, profile)
        after, _ = self._head(context)
        if after["revision"] != head["revision"]:
            raise CommentError(409, "COMMENT_SNAPSHOT_CHANGED", "Comments changed. Restart the snapshot read.")
        if (records and (not exists or not head["thread_count"])
                or not cursor and head["thread_count"] and not records):
            raise CommentError(503, "COMMENTS_STATE_INVALID", "The saved discussion needs review.")
        for previous in contexts:
            current = self.access.resolve(caller, session, previous.project_id, share_token=share_token)
            if current.fingerprint != previous.fingerprint:
                raise CommentError(409, "COMMENT_ACCESS_CHANGED", "Project access changed. Restart the snapshot read.")
        key = page.get("LastEvaluatedKey")
        next_cursor = mint_token({"sub": caller, "sid": session, "aud": CURSOR_AUDIENCE,
            "document_id": document_id, "project_id": project_id, "access": context.fingerprint,
            "revision": int(head["revision"]), "key": key}, token_use=CURSOR_PURPOSE, ttl_seconds=900) if key else None
        return {"schema_version": 1, "document_id": document_id, "revision": int(head["revision"]),
            "project_binding": {"account_user_id": caller, "project_id": context.project_id,
                "canonical_project_id": context.canonical_project_id, "scope": context.scope,
                **context.binding, **({"group_id": context.group_id} if context.group_id else {})},
            "entries": entries, "author_profiles": profiles,
            "capabilities": self._capabilities(context), "next_cursor": next_cursor}

    def _acknowledgement(self, caller, session, context, operation_key, fingerprint, share_token):
        partition, _ = self._key(context)
        receipt = self._read(partition, operation_key)
        if not receipt:
            return None
        if receipt.get("fingerprint") != fingerprint:
            raise CommentError(409, "OPERATION_ID_CONFLICT", "Use a new operation ID for different comment content.")
        ack = receipt.get("acknowledgement")
        if receipt.get("kind") != "operation" or not isinstance(ack, dict):
            raise CommentError(503, "COMMENTS_STATE_INVALID", "The comment receipt needs review.")
        before, _ = self._head(context)
        thread_key = "THREAD#" + ack["thread_id"]
        keys = receipt.get("entry_keys")
        if keys is None and ack.get("type") == "create_thread":
            # Retain receipts written by the original create/read foundation.
            keys = [thread_key + "#0", thread_key + "#1#" + ack["message_id"]]
        if (not isinstance(keys, list) or not 1 <= len(keys) <= 2 or keys[0] != thread_key + "#0"
                or any(not isinstance(key, str) or not key.startswith(thread_key + "#")
                    or not ENTRY_KEY.fullmatch(key) for key in keys)):
            raise CommentError(503, "COMMENTS_STATE_INVALID", "The comment receipt needs review.")
        records = [self._read(partition, key) for key in keys]
        if any(not record for record in records):
            raise CommentError(503, "COMMENTS_STATE_INVALID", "The saved comment needs review.")
        target = self._thread_access(caller, session, context, records[0].get("data") or {}, share_token)
        # Receipts keep IDs/versions only, never a second publicly retrievable body.
        entries, _ = self._visible_entries(caller, session, context, records, share_token)
        after, _ = self._head(context)
        if before["revision"] != after["revision"]:
            raise _SnapshotChanged()
        for previous in {item.project_id: item for item in (context, target)}.values():
            current = self.access.resolve(caller, session, previous.project_id, share_token=share_token)
            if self._key(current) != self._key(previous) or current.binding != previous.binding:
                raise CommentError(409, "COMMENT_ACCESS_CHANGED", "Project access changed. Reopen to review comments.")
            current.check_time()
        return {"acknowledgement": ack, "entries": entries}

    def _thread_access(self, caller, session, context, thread, share_token):
        member = thread.get("memberRef")
        if not isinstance(member, str) or not member:
            raise CommentError(503, "COMMENTS_STATE_INVALID", "The saved discussion needs review.")
        target = context if member == context.project_id else self.access.resolve(caller, session, member, share_token=share_token)
        if self._key(target) != self._key(context) or target.binding != context.binding:
            raise CommentError(403, "COMMENT_ACCESS_DENIED", "You no longer have access to this thread.")
        return target

    @staticmethod
    def _snapshot(record):
        return snapshot_condition(record, tuple(key for key in record if key != "data"))

    def _put(self, record, condition=None):
        item = {key: value for key, value in record.items() if key != "data"}
        if "data" in record:
            item["data_json"] = encoded(record["data"]).decode("utf-8")
        return {"Put": {"TableName": self.table.name, "Item": item,
            **(condition or {"ConditionExpression": "attribute_not_exists(document_key)"})}}

    def _message(self, caller, request, now):
        if request["type"] in {"import_thread", "import_reply"}:
            message = {**copy.deepcopy(request["historical_message"]), "id": request["message_id"], "version": 1,
                "provenance": "imported", "serverCreatedAtUtc": now, "importedBy": caller, "importedAtUtc": now}
            if message.get("deletedAtUtc"):
                message["originalText"] = ""
            return message
        message = {"id": request["message_id"], "version": 1, "authorRef": caller,
            "authorDisplaySnapshot": self._author(caller), "provenance": "serverVerified",
            "originalText": request["text"], "createdAtUtc": request.get("created_at_utc", now), "serverCreatedAtUtc": now}
        if "original_language" in request:
            message["originalLanguage"] = request["original_language"]
        return message

    @staticmethod
    def _author_reserve(message):
        return max(0, len(encoded({"displayName": "Deleted member"})) - len(encoded(message["authorDisplaySnapshot"])))

    def _existing_message(self, partition, prefix, message_id):
        identity = self._read(partition, "MESSAGE#" + message_id)
        if not identity or identity.get("thread_id") != prefix.split("#")[1]:
            raise CommentError(404, "COMMENT_MESSAGE_NOT_FOUND", "This comment is unavailable.")
        key = identity.get("message_key", prefix + "#1#" + message_id)
        if (identity.get("kind") != "message_identity" or not isinstance(key, str)
                or not ENTRY_KEY.fullmatch(key) or not key.startswith(prefix + "#") or not key.endswith("#" + message_id)):
            raise CommentError(503, "COMMENTS_STATE_INVALID", "The saved comment needs review.")
        record = self._read(partition, key)
        message = record.get("data") or {}
        if (record.get("kind") != "message" or record.get("thread_id") != identity["thread_id"]
                or message.get("id") != message_id or not _valid_counter(message.get("version"), 9007199254740991)
                or not message["version"]):
            raise CommentError(503, "COMMENTS_STATE_INVALID", "The saved comment needs review.")
        return record

    def _has_other_messages(self, partition, prefix, message_id):
        # Stop at the first surviving sibling. The bounded document and HEAD
        # condition make an empty result safe even if a reply races this scan.
        args = {"KeyConditionExpression": "document_key = :d AND begins_with(entity_key, :p)",
            "ExpressionAttributeValues": {":d": partition, ":p": prefix + "#"}, "ConsistentRead": True}
        while True:
            page = self.table.query(**args)
            for record in page.get("Items", []):
                if record.get("kind") == "message":
                    message = self._decoded(record)["data"]
                    if message.get("id") != message_id and not message.get("deletedAtUtc"):
                        return True
            if not page.get("LastEvaluatedKey"):
                return False
            args["ExclusiveStartKey"] = page["LastEvaluatedKey"]

    def mutate(self, caller, session, project_id, payload, *, share_token=None):
        request = operation_request(payload)
        operation = request["type"]
        importing = operation in {"import_thread", "import_reply"}
        new_thread = operation in {"create_thread", "import_thread"}
        new_message = operation in {"create_thread", "add_reply", "import_thread", "import_reply"}
        fingerprint = digest({"project_id": project_id, "request": request})
        operation_key = "OP#" + digest([caller, request["operation_id"]])
        for attempt in range(MAX_ATTEMPTS):
            try:
                context = self.access.resolve(caller, session, project_id, share_token=share_token)
                previous = self._acknowledgement(caller, session, context, operation_key, fingerprint, share_token)
                if previous is not None:
                    return previous
                if importing and not context.can_import:
                    raise CommentError(403, "COMMENT_IMPORT_DENIED", "Only the project owner can import comment history.")
                partition, document_id = self._key(context)
                head, exists = self._head(context)
                prefix = "THREAD#" + request["thread_id"]
                parent = self._read(partition, prefix + "#0")
                checks = list(context.checks)
                contexts = [context]
                if not new_thread:
                    if not parent:
                        raise CommentError(404, "COMMENT_THREAD_NOT_FOUND", "This thread is unavailable.")
                    thread = parent.get("data") or {}
                    if (not exists or parent.get("kind") != "thread" or thread.get("id") != request["thread_id"]
                            or thread.get("status") not in {"open", "resolved"}
                            or not _valid_counter(thread.get("version"), 9007199254740991) or not thread["version"]):
                        raise CommentError(503, "COMMENTS_STATE_INVALID", "The saved discussion needs review.")
                    target = self._thread_access(caller, session, context, thread, share_token)
                    contexts.append(target)
                    # The latest common account/session/group snapshot authorizes
                    # both members; each distinct project remains conditioned.
                    unique = {}
                    for item in contexts:
                        for check in item.checks:
                            action = check["ConditionCheck"]
                            unique[(action["TableName"], encoded(action["Key"]))] = check
                    checks = list(unique.values())
                    if thread.get("deletedAtUtc"):
                        previous = self._acknowledgement(caller, session, context, operation_key, fingerprint, share_token)
                        if previous is not None:
                            return previous
                        raise CommentError(409, "COMMENT_THREAD_DELETED", "This thread was deleted.")
                    if importing and not target.can_import:
                        raise CommentError(403, "COMMENT_IMPORT_DENIED", "Only the project owner can import comment history.")
                    if importing and (parent.get("import_source_document_id") != request["source_document_id"]
                            or thread.get("provenance") != "imported"):
                        raise CommentError(409, "COMMENT_IMPORT_SOURCE_CONFLICT", "Import replies only into their matching historical thread.")
                collision = (new_thread and parent or new_message
                    and self._read(partition, "MESSAGE#" + request["message_id"]))
                if collision:
                    # The same operation may have committed after the first receipt read.
                    previous = self._acknowledgement(caller, session, context, operation_key, fingerprint, share_token)
                    if previous is not None:
                        return previous
                    raise CommentError(409, "COMMENT_ID_CONFLICT", "This comment ID is already in use.")
                now = datetime.now(timezone.utc).isoformat().replace("+00:00", "Z")
                message_delta = 1 if new_message else 0
                thread_delta = 1 if new_thread else 0
                mutations = []
                if operation in {"set_resolved", "delete_thread", "move_thread"}:
                    if operation == "delete_thread" and not target.can_moderate:
                        raise CommentError(403, "COMMENT_MODERATION_DENIED", "Only a project moderator can delete a thread.")
                    if operation == "move_thread":
                        roots = self.table.query(KeyConditionExpression="document_key = :d AND begins_with(entity_key, :p)",
                            ExpressionAttributeValues={":d": partition, ":p": prefix + "#1#"}, ConsistentRead=True, Limit=1)
                        record = self._decoded(roots["Items"][0]) if roots.get("Items") else {}
                        root = record.get("data") or {}
                        if (record.get("kind") != "message" or record.get("thread_id") != thread["id"]
                                or root.get("authorRef") not in {caller, "account:" + caller}
                                or root.get("provenance") not in {"serverVerified", "imported"}):
                            raise CommentError(403, "COMMENT_MESSAGE_ACCESS_DENIED", "You cannot move this comment.")
                        if root.get("deletedAtUtc"):
                            previous = self._acknowledgement(caller, session, context, operation_key, fingerprint, share_token)
                            if previous is not None:
                                return previous
                            raise CommentError(409, "COMMENT_MESSAGE_DELETED", "This comment was deleted.")
                        checks.append({"ConditionCheck": {"TableName": self.table.name,
                            "Key": {"document_key": partition, "entity_key": record["entity_key"]}, **self._snapshot(record)}})
                    if thread["version"] != request["expected_thread_version"]:
                        # A duplicate may have committed after the receipt read.
                        previous = self._acknowledgement(caller, session, context, operation_key, fingerprint, share_token)
                        if previous is not None:
                            return previous
                        raise CommentError(409, "COMMENT_VERSION_CONFLICT", "This thread changed. Reopen to review it.")
                    updated = copy.deepcopy(thread)
                    desired = "resolved" if request.get("resolved") else "open"
                    if operation == "move_thread":
                        updated.update(locationAnchor=request["location_anchor"], version=updated["version"] + 1)
                        updated.pop("locationUnavailable", None)
                    elif operation == "delete_thread":
                        updated.update(deletedAtUtc=now, version=updated["version"] + 1)
                    elif updated["status"] != desired:
                        updated.update(status=desired, version=updated["version"] + 1)
                        if request["resolved"]:
                            updated.update(resolvedBy=caller, resolvedAtUtc=now)
                            if updated.get("provenance") == "imported":
                                updated["resolutionProvenance"] = "serverVerified"
                        else:
                            updated.pop("resolvedBy", None)
                            updated.pop("resolvedAtUtc", None)
                            updated.pop("resolutionProvenance", None)
                    size = len(encoded(updated)) - len(encoded(thread))
                    affected = [{**parent, "data": updated}]
                    if operation == "delete_thread":
                        size -= int(parent.get("deletion_reserve", 0))
                        affected[0]["deletion_reserve"] = 0
                    mutations.append(self._put(affected[0], self._snapshot(parent)))
                    thread = updated
                elif operation in {"edit_message", "delete_message"}:
                    record = self._existing_message(partition, prefix, request["message_id"])
                    original = record["data"]
                    own = original.get("authorRef") == caller and original.get("provenance") == "serverVerified"
                    if not own and not (operation == "delete_message" and target.can_moderate):
                        raise CommentError(403, "COMMENT_MESSAGE_ACCESS_DENIED", "You cannot change this comment.")
                    if original.get("deletedAtUtc") or original["version"] != request["expected_message_version"]:
                        previous = self._acknowledgement(caller, session, context, operation_key, fingerprint, share_token)
                        if previous is not None:
                            return previous
                        code = "COMMENT_MESSAGE_DELETED" if original.get("deletedAtUtc") else "COMMENT_VERSION_CONFLICT"
                        raise CommentError(409, code, "This comment changed. Reopen to review it.")
                    message = copy.deepcopy(original)
                    message["version"] += 1
                    if operation == "delete_message":
                        message.update(originalText="", deletedAtUtc=now)
                    else:
                        message.update(originalText=request["text"], editedAtUtc=now)
                        # Omission preserves the known language; clients can send
                        # 'und' when the replacement text's language is unknown.
                        if "original_language" in request:
                            message["originalLanguage"] = request["original_language"]
                    size = len(encoded(message)) + self._author_reserve(message) - len(encoded(original)) - self._author_reserve(original)
                    affected = [parent, {**record, "data": message}]
                    if operation == "delete_message":
                        size -= int(record.get("deletion_reserve", 0))
                        affected[1]["deletion_reserve"] = 0
                    mutations.append(self._put(affected[1], self._snapshot(record)))
                    if operation == "delete_message" and not self._has_other_messages(partition, prefix, message["id"]):
                        updated = {**thread, "deletedAtUtc": now, "version": thread["version"] + 1}
                        size += len(encoded(updated)) - len(encoded(thread)) - int(parent.get("deletion_reserve", 0))
                        affected[0] = {**parent, "data": updated, "deletion_reserve": 0}
                        mutations.append(self._put(affected[0], self._snapshot(parent)))
                        thread = updated
                    else:
                        checks.append({"ConditionCheck": {"TableName": self.table.name,
                            "Key": {"document_key": partition, "entity_key": prefix + "#0"}, **self._snapshot(parent)}})
                else:
                    message = self._message(caller, request, now)
                    if new_thread:
                        thread = {"id": request["thread_id"], "memberRef": context.project_id, "version": 1, "status": "open",
                            "anchor": request["anchor"], "creationContext": request["creation_context"],
                            "creator": message["authorRef"], "createdAtUtc": message["createdAtUtc"]}
                        if importing:
                            thread.update(copy.deepcopy(request["historical_thread"]))
                            thread.update(provenance="imported", importedBy=caller, importedAtUtc=now)
                            if thread["status"] == "resolved":
                                thread["resolutionProvenance"] = "imported"
                            if thread.get("deletedAtUtc"):
                                message["originalText"] = ""
                                message.setdefault("deletedAtUtc", thread["deletedAtUtc"])
                        parent = {"document_key": partition, "entity_key": prefix + "#0", "kind": "thread", "data": thread,
                            "deletion_reserve": TOMBSTONE_RESERVE}
                        if importing:
                            parent["import_source_document_id"] = request["source_document_id"]
                        message_key = prefix + "#1#" + message["id"]
                        size = len(encoded({**thread, "messages": [message]})) + self._author_reserve(message) + 2 * TOMBSTONE_RESERVE + (1 if head["thread_count"] else 0)
                        mutations.append(self._put(parent))
                    else:
                        if thread["status"] != "open" and not importing:
                            raise CommentError(409, "COMMENT_THREAD_RESOLVED", "Reopen this thread before replying.")
                        # Roots retain their existing key. Replies sort after them
                        # by commit revision, regardless of UUID or client time.
                        message_key = prefix + "#2#" + f"{int(head['revision']) + 1:016d}" + "#" + message["id"]
                        size = len(encoded(message)) + self._author_reserve(message) + TOMBSTONE_RESERVE + 1
                        checks.append({"ConditionCheck": {"TableName": self.table.name,
                            "Key": {"document_key": partition, "entity_key": prefix + "#0"}, **self._snapshot(parent)}})
                    message_record = {"document_key": partition, "entity_key": message_key, "kind": "message",
                        "thread_id": thread["id"], "data": message, "deletion_reserve": TOMBSTONE_RESERVE}
                    affected = [parent, message_record]
                    mutations.extend([self._put(message_record), self._put({"document_key": partition,
                        "entity_key": "MESSAGE#" + message["id"], "kind": "message_identity",
                        "thread_id": thread["id"], "message_key": message_key})])
                if (head["thread_count"] + thread_delta > MAX_THREADS or head["message_count"] + message_delta > MAX_MESSAGES
                        or head["logical_bytes"] + size > DOCUMENT_BYTES):
                    raise CommentError(409, "COMMENTS_CAPACITY_REACHED", "This discussion has reached its storage limit.")
                updated_head = {**head, "revision": int(head["revision"]) + 1,
                    "source_project_id": context.canonical_project_id, "source_group_id": context.group_id or "",
                    "thread_count": int(head["thread_count"]) + thread_delta,
                    "message_count": int(head["message_count"]) + message_delta, "logical_bytes": int(head["logical_bytes"]) + size}
                ack = {"operation_id": request["operation_id"], "type": operation, "document_id": document_id,
                    "revision": updated_head["revision"], "thread_id": thread["id"],
                    "thread_version": thread["version"], "server_created_at_utc": now}
                if new_message or operation in {"edit_message", "delete_message"}:
                    ack.update(message_id=message["id"], message_version=message["version"])
                receipt = {"document_key": partition, "entity_key": operation_key, "kind": "operation",
                    "fingerprint": fingerprint, "acknowledgement": ack,
                    "entry_keys": [record["entity_key"] for record in affected]}
                writes = [self._put(updated_head, self._snapshot(head) if exists else None), *mutations, self._put(receipt)]
                for item in contexts:
                    item.check_time()
                self.client.transact_write_items(TransactItems=[*checks, *writes])
                entries, _ = self._visible_entries(caller, session, context, affected, share_token)
                return {"acknowledgement": ack, "entries": entries}
            except (_SnapshotChanged, BotoCoreError, ClientError) as exc:
                if isinstance(exc, ClientError) and not (condition_failed(exc) or CloudProjectDownloads._retryable(exc)):
                    raise
                if attempt + 1 < MAX_ATTEMPTS:
                    time.sleep(random.uniform(.005, .015) * 2 ** attempt)
        raise CommentError(503, "COMMENTS_BUSY", "Comments are busy. Retry the same operation ID.")
