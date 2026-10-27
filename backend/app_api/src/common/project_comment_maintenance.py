"""Bounded cleanup of discussions whose authoritative parent is permanently gone.

Access revocation and archival are not deletion. A terminal HEAD is retained so
late operations cannot recreate a purged discussion or reuse its old receipts.
"""
from __future__ import annotations

from datetime import datetime, timezone
import logging
from uuid import uuid4

import boto3
from botocore.exceptions import BotoCoreError, ClientError

from . import config
from .cloud_project_upload_sessions import condition_failed, snapshot_condition
from .project_comment_access import PROJECT_FIELDS, GROUP_FIELDS, WORKSPACE_FIELDS, ORGANIZATION_FIELDS
from .project_comments_contract import CommentError, document_identity, identifier

log = logging.getLogger(__name__)
CURSOR_ID = "project_comment_maintenance#cursor"
SCAN_LIMIT = 1000
MAX_DOCUMENTS = 10
DELETE_LIMIT = 90
DELETE_BATCHES = 4
MAX_DELETED_RECORDS = DELETE_LIMIT * DELETE_BATCHES


class ProjectCommentMaintenance:
    def __init__(self, repository, *, table=None, accounts=None):
        self.parents = repository._table
        if table is None:
            table = boto3.resource("dynamodb").Table(config.PROJECT_COMMENTS_TABLE)
        if accounts is None:
            accounts = boto3.resource("dynamodb").Table(config.AUTH_ACCOUNTS_TABLE)
        self.table, self.accounts = table, accounts
        self.client = table.meta.client

    @staticmethod
    def _get(table, key):
        return table.get_item(Key=key, ConsistentRead=True).get("Item") or {}

    @staticmethod
    def _condition(table, key, record, fields=()):
        return {"ConditionCheck": {"TableName": table.name, "Key": key,
            **snapshot_condition(record, tuple(dict.fromkeys((*record, *fields))) or tuple(key))}}

    @staticmethod
    def _gone(record):
        return not record or record.get("status") in {"deleted", "purged"}

    def _deletion_checks(self, head):
        project_id = head["source_project_id"]
        binding = head.get("binding") or {}
        checks = []

        def parent(kind, identity, *, id_field=None):
            key = {"entity_id": kind + "#" + identifier(identity, "cleanup parent")}
            record = self._get(self.parents, key)
            if record and (record.get("entity_type") != kind
                    or record.get(id_field or kind + "_id") != identity):
                raise ValueError("Invalid discussion parent identity.")
            # Include absent routing fields: a concurrently added workspace or
            # family binding must invalidate an old personal-parent snapshot.
            fields = {"cloud_project": PROJECT_FIELDS, "cloud_project_group": GROUP_FIELDS,
                "workspace": WORKSPACE_FIELDS, "organization": ORGANIZATION_FIELDS}[kind]
            checks.append(self._condition(self.parents, key, record, fields))
            return record

        project = parent("cloud_project", project_id, id_field="project_id")
        if set(binding) == {"workspace_id", "organization_id"}:
            workspace_id, organization_id = binding["workspace_id"], binding["organization_id"]
            if project and (project.get("workspace_id") != workspace_id
                    or project.get("organization_id") not in (None, "", organization_id)):
                raise ValueError("Discussion workspace binding changed; retain it.")
            workspace = parent("workspace", workspace_id)
            if workspace and workspace.get("organization_id") != organization_id:
                raise ValueError("Discussion organization binding changed; retain it.")
            organization = parent("organization", organization_id)
            stored_group = head.get("source_group_id") or ""
            current_group = project.get("group_id") or ""
            if stored_group and current_group and stored_group != current_group:
                raise ValueError("Discussion family binding changed; retain it.")
            group = parent("cloud_project_group", stored_group or current_group or project_id, id_field="group_id")
            if group and (group.get("original_project_id") != project_id
                    or group.get("workspace_id") != workspace_id or group.get("organization_id") != organization_id
                    or not group.get("owner_user_id") or group.get("user_id") != group.get("owner_user_id")
                    or project and project.get("user_id") != group.get("owner_user_id")):
                raise ValueError("Discussion workspace family changed; retain it.")
            family_bound = stored_group or current_group or group and (
                group.get("status") != "preparing" or group.get("family_version") == 1)
            # The uploading author's account does not own a team's discussion.
            gone = any(self._gone(row) for row in (group if family_bound else project, workspace, organization))
        elif set(binding) == {"owner_user_id"}:
            owner = identifier(binding["owner_user_id"], "cleanup owner")
            if project and (project.get("user_id") != owner or project.get("workspace_id") or project.get("organization_id")):
                raise ValueError("Discussion owner binding changed; retain it.")
            stored_group = head.get("source_group_id") or ""
            current_group = project.get("group_id") or ""
            if stored_group and current_group and stored_group != current_group:
                raise ValueError("Discussion family binding changed; retain it.")
            # PRO-117 conversion uses the Original ID as the family ID. Checking
            # it also protects history seeded before conversion, even if the
            # Original is subsequently removed while Frozen members survive.
            group_id = stored_group or current_group or project_id
            group = parent("cloud_project_group", group_id, id_field="group_id")
            if group and (group.get("original_project_id") != project_id
                    or group.get("owner_user_id") != owner or group.get("user_id") != owner
                    or group.get("workspace_id") or group.get("organization_id")):
                raise ValueError("Invalid discussion family; retain it.")
            # An unbound, unpublished preparation placeholder is not a surviving
            # family. It must not retain a permanently removed private source.
            family_bound = stored_group or current_group or group and (
                group.get("status") != "preparing" or group.get("family_version") == 1)
            gone = self._gone(group) if family_bound else self._gone(project)
            key = {"user_id": owner}
            account = self._get(self.accounts, key)
            if account and account.get("user_id") != owner:
                raise ValueError("Invalid discussion owner identity.")
            checks.append({"ConditionCheck": {"TableName": self.accounts.name, "Key": key,
                **snapshot_condition(account, ("user_id", "status", "deleted_at"))}})
            gone = gone or not account or bool(account.get("deleted_at")) or account.get("status") == "deleted"
        else:
            raise ValueError("Unknown discussion binding; retain it.")
        return checks if gone else None

    def process(self, partition):
        head_key = {"document_key": partition, "entity_key": "HEAD"}
        head = self._get(self.table, head_key)
        if not head:
            return 0
        # Older, never-activated foundation rows cannot be reverse-mapped from
        # their hash. Retain them until an authorized mutation stamps metadata.
        if not head.get("source_project_id"):
            return 0
        project_id = identifier(head["source_project_id"], "cleanup project")
        if (head.get("schema_version") != 1
                or (partition, head.get("document_id")) != document_identity(project_id)):
            raise ValueError("Unknown discussion schema or identity; retain it.")
        if head.get("status") != "deleted":
            if head.get("status") != "active":
                raise ValueError("Unknown discussion state; retain it.")
            checks = self._deletion_checks(head)
            if checks is None:
                return 0
            terminal = {**head, "status": "deleted", "revision": int(head["revision"]) + 1,
                "deleted_at": datetime.now(timezone.utc).isoformat(), "thread_count": 0,
                "message_count": 0, "logical_bytes": 0}
            try:
                self.client.transact_write_items(TransactItems=[*checks,
                    {"Put": {"TableName": self.table.name, "Item": terminal,
                        **snapshot_condition(head, tuple(head))}}])
            except ClientError as exc:
                if condition_failed(exc):
                    return 0  # Parent or discussion changed; retry from fresh reads next sweep.
                raise
            head = terminal
        # Query the whole partition, including identities and operation receipts.
        # Retain HEAD. Re-query from the start after each atomic batch; a lost
        # response needs no per-message progress marker and safely retries.
        deleted = 0
        for _ in range(DELETE_BATCHES):
            page = self.table.query(KeyConditionExpression="document_key = :d",
                ExpressionAttributeValues={":d": partition}, ConsistentRead=True,
                ProjectionExpression="document_key, entity_key", Limit=DELETE_LIMIT + 1)
            keys = [row for row in page.get("Items", []) if row["entity_key"] != "HEAD"][:DELETE_LIMIT]
            if not keys:
                break
            self.client.transact_write_items(TransactItems=[self._condition(self.table, head_key, head),
                *[{"Delete": {"TableName": self.table.name, "Key": key}} for key in keys]])
            deleted += len(keys)
            # DynamoDB may stop at its byte limit before reaching the item cap.
            if not page.get("LastEvaluatedKey"):
                break
        return deleted

    def run(self):
        cursor_key = {"entity_id": CURSOR_ID}
        cursor = self._get(self.parents, cursor_key)
        args = {"FilterExpression": "entity_key = :head", "ExpressionAttributeValues": {":head": "HEAD"},
            "ProjectionExpression": "document_key, entity_key", "ConsistentRead": True, "Limit": SCAN_LIMIT}
        if cursor.get("last_key"):
            args["ExclusiveStartKey"] = cursor["last_key"]
        pending = cursor.get("pending_documents") or []
        # Finish bounded purges on subsequent scheduled runs instead of waiting
        # for another scan of every retained message in the table.
        page = ({"Items": [{"document_key": key, "entity_key": "HEAD"} for key in pending],
                 "LastEvaluatedKey": cursor.get("last_key")} if pending else self.table.scan(**args))
        processed = deleted = failures = 0
        remaining = []
        candidates = page.get("Items", [])
        for candidate in candidates[:MAX_DOCUMENTS]:
            try:
                count = self.process(candidate["document_key"])
                deleted += count
                if count:
                    # A byte-limited batch can leave work even when fewer than
                    # MAX_DELETED_RECORDS were removed. Two projected keys are
                    # enough to distinguish terminal HEAD from remaining data.
                    rest = self.table.query(KeyConditionExpression="document_key = :d",
                        ExpressionAttributeValues={":d": candidate["document_key"]}, ConsistentRead=True,
                        ProjectionExpression="document_key, entity_key", Limit=2)
                    if any(row["entity_key"] != "HEAD" for row in rest.get("Items", [])):
                        remaining.append(candidate["document_key"])
                processed += 1
            except (ClientError, BotoCoreError, CommentError, ValueError, RuntimeError, KeyError, TypeError) as exc:
                failures += 1
                if isinstance(exc, (ClientError, BotoCoreError, RuntimeError)):
                    remaining.append(candidate["document_key"])
                log.exception("project_comment_cleanup_failed", extra={"document_key": candidate.get("document_key")})
        last_key = candidates[MAX_DOCUMENTS - 1] if len(candidates) > MAX_DOCUMENTS else page.get("LastEvaluatedKey") or {}
        updated = {**cursor_key, "entity_type": "project_comment_maintenance", "cursor_version": uuid4().hex,
            "last_key": last_key, "pending_documents": remaining}
        try:
            self.parents.put_item(Item=updated, **snapshot_condition(cursor, ("entity_id", "cursor_version", "last_key")))
        except ClientError as exc:
            if not condition_failed(exc):
                raise
        return {"processed": processed, "deleted_records": deleted, "failures": failures}
