"""Bounded, repeatable cleanup of internal upload sessions only."""
from __future__ import annotations

import logging
import time
from datetime import datetime
from uuid import uuid4

from botocore.exceptions import BotoCoreError, ClientError

from .cloud_object_storage import object_client_matches_location
from .cloud_project_upload_sessions import (
    CloudProjectUploadSessions,
    _storage_location, condition_failed, snapshot_condition,
)

log = logging.getLogger(__name__)
GRACE_SECONDS = 24 * 3600
MAX_SESSIONS = 100
CURSOR_ID = "cloud_upload_maintenance#cursor"


class CloudProjectMaintenance:
    def __init__(self, repository):
        self.repository = repository
        self.table = repository._table
        # Entry gates do not revoke retained upload operations or prevent closure.
        self.sessions = CloudProjectUploadSessions(repository, allow_editor=True)

    def run(self):
        cursor = self.repository._get_cloud_project_record(CURSOR_ID)
        args = {"IndexName": "type_updated_idx", "KeyConditionExpression": "#kind = :kind",
                "ExpressionAttributeNames": {"#kind": "entity_type"},
                "ExpressionAttributeValues": {":kind": "cloud_project_upload"},
                "Limit": MAX_SESSIONS, "ScanIndexForward": True}
        if cursor.get("last_key"):
            args["ExclusiveStartKey"] = cursor["last_key"]
        page = self.table.query(**args)
        processed, failures = 0, 0
        for candidate in page.get("Items") or []:
            try:
                session = self.repository._get_cloud_project_record(candidate["entity_id"])
                if session:
                    self.process(session)
                processed += 1
            except (ClientError, BotoCoreError, ValueError, RuntimeError, KeyError):
                failures += 1
                log.exception("cloud_upload_maintenance_failed", extra={"session_id": candidate.get("entity_id")})
        updated = {"entity_id": CURSOR_ID, "entity_type": "cloud_upload_maintenance",
                   "cursor_version": uuid4().hex, "last_key": page.get("LastEvaluatedKey") or {}}
        try:
            self.table.put_item(Item=updated, **snapshot_condition(cursor, ("entity_id", "cursor_version", "last_key")))
        except ClientError as exc:
            if not condition_failed(exc):
                raise
            # An overlapping invocation advanced the cursor. Session processing
            # is idempotent; don't replace its checkpoint with our older one.
        return {"processed": processed, "failures": failures}

    def process(self, session):
        expected_id = self.sessions._session_id(session["user_id"], session["operation_id"])
        digest = expected_id.split("#")[1]
        staging = f"pending-uploads/sessions/{digest}.mixroom"
        prefix = f"cloud-project-groups/{digest}/"
        if (session.get("entity_type") != "cloud_project_upload" or session["entity_id"] != expected_id
                or session.get("staging_key") != staging):
            raise ValueError("Invalid upload cleanup identity.")
        if session["status"] == "pending":
            if int(session["expires_at_epoch"]) <= int(time.time()):
                session = self.sessions._close(session, "expired")
            else:
                try:
                    source, group, grant, _ = self.sessions._session_context(session)
                except (FileNotFoundError, PermissionError, ValueError) as exc:
                    if getattr(exc, "status", 409) >= 500:
                        raise
                    session = self.sessions._close(session, "conflicted")
                else:
                    try:
                        self.sessions._check_snapshot(session, source, group, grant)
                    except ValueError:
                        # _check_snapshot closes only a confirmed source/access
                        # conflict; accounting/dependency failures still propagate.
                        session = self.sessions._read(session["user_id"], session["operation_id"])
                        if session.get("status") == "pending":
                            raise
        if session["status"] == "pending":
            return
        if session["status"] not in {"completed", "aborted", "expired", "conflicted"}:
            raise ValueError("Unknown upload cleanup state.")
        closed = session.get("closed_at_epoch")
        if closed is None:
            closed = datetime.fromisoformat(session["updated_at"]).timestamp()
        if int(time.time()) - int(closed) < GRACE_SECONDS:
            return
        if (session["storage_location"] != _storage_location()
                or session["document_bucket"] != session["storage_location"]["bucket"]):
            log.warning("cloud_upload_cleanup_configuration_changed", extra={"session_id": session["entity_id"]})
            return
        # Read failures propagate before any physical cleanup. Terminal receipts
        # retain every winning key even when the project advanced or was deleted.
        source = self.repository.get_cloud_project(session["project_id"])
        protected = {source.get("document_key")}
        if session["status"] == "completed":
            winner = session.get("result", {}).get("document_key")
            if not isinstance(winner, str) or not winner.startswith(prefix):
                raise ValueError("Missing upload publication receipt; retain its objects.")
            protected.add(winner)
        client = self.repository._object_client()
        if client is None:
            raise ValueError("Cloud object storage is unavailable.")
        if not object_client_matches_location(client, session["storage_location"]):
            log.warning("cloud_upload_cleanup_configuration_changed", extra={"session_id": session["entity_id"]})
            return
        bucket = session["document_bucket"]
        versioned = session["storage_provider"] == "s3"
        operation = "list_object_versions" if versioned else "list_objects_v2"
        for target, exact in ((staging, True), (prefix, False)):
            for page in client.get_paginator(operation).paginate(Bucket=bucket, Prefix=target):
                entries = ((page.get("Versions") or []) + (page.get("DeleteMarkers") or [])
                           if versioned else page.get("Contents") or [])
                deletes = []
                for entry in entries:
                    key = entry.get("Key")
                    if not isinstance(key, str) or not (key == target if exact else key.startswith(target)) or key in protected:
                        continue
                    item = {"Key": key}
                    if versioned:
                        if not entry.get("VersionId"):
                            raise ValueError("Missing unused object version identity.")
                        item["VersionId"] = entry["VersionId"]
                    deletes.append(item)
                for offset in range(0, len(deletes), 1000):
                    response = client.delete_objects(Bucket=bucket, Delete={"Objects": deletes[offset:offset + 1000], "Quiet": True})
                    if response.get("Errors"):
                        raise RuntimeError("Cloud upload cleanup was only partially successful.")
        log.info("cloud_upload_objects_cleaned", extra={"session_id": session["entity_id"]})
