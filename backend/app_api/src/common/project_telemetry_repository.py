from __future__ import annotations

import gzip
import hashlib
import json
import re
import uuid
from datetime import datetime, timezone
from typing import Any, Dict

try:
    import boto3
except ModuleNotFoundError:  # pragma: no cover - local dev/test fallback
    boto3 = None

from . import config

_SAFE_KEY_CHARS_RE = re.compile(r"[^a-zA-Z0-9._-]+")


def _utc_now() -> datetime:
    return datetime.now(timezone.utc)


def _safe_key_part(value: Any, *, fallback: str) -> str:
    raw = str(value or "").strip()
    if not raw:
        return fallback
    safe = _SAFE_KEY_CHARS_RE.sub("-", raw).strip("-._")
    if not safe:
        return fallback
    return safe[:96]


def _stable_hash(value: Any) -> str:
    return hashlib.sha256(str(value or "").encode("utf-8")).hexdigest()[:16]


class ProjectTelemetryRepository:
    def __init__(self) -> None:
        self._bucket = config.TELEMETRY_PROJECT_SNAPSHOTS_BUCKET
        self._s3 = boto3.client("s3") if boto3 is not None and self._bucket else None

    @property
    def is_configured(self) -> bool:
        return self._s3 is not None and bool(self._bucket)

    def _comment_prefix(self, user_id):
        return f"comment-events/v1/user={_stable_hash(user_id)}/"

    def _comment_deleted(self, prefix):
        try:
            self._s3.head_object(Bucket=self._bucket, Key=prefix + 'deleted')
            return True
        except Exception as exc:
            response = getattr(exc, 'response', {})
            if str(response.get('Error', {}).get('Code')) in {'404', 'NoSuchKey', 'NotFound'}:
                return False
            raise

    def store_comment_event(self, *, user_id, event):
        if not self.is_configured:
            raise RuntimeError('Comment capture storage is not configured.')
        prefix = self._comment_prefix(user_id)
        key = prefix + event['event_id'] + '.json.gz'
        if self._comment_deleted(prefix):
            return False
        raw = json.dumps(event, ensure_ascii=False, separators=(',', ':'), sort_keys=True).encode('utf-8')
        checksum = hashlib.sha256(raw).hexdigest()
        envelope = {'schema_version': 1, 'actor_hash': _stable_hash(user_id),
                    'provenance_authority': 'client_reported',
                    'consent': 'client_and_current_author_preference',
                    'ingested_at': _utc_now().isoformat(), 'event': event}
        payload = gzip.compress(json.dumps(envelope, ensure_ascii=False, separators=(',', ':')).encode('utf-8'), compresslevel=6)
        try:
            self._s3.put_object(Bucket=self._bucket, Key=key, Body=payload,
                ContentType='application/json', ContentEncoding='gzip', ServerSideEncryption='AES256',
                IfNoneMatch='*', Metadata={'event-sha256': checksum})
        except Exception as exc:
            if str(getattr(exc, 'response', {}).get('Error', {}).get('Code')) != 'PreconditionFailed':
                raise
            existing = self._s3.head_object(Bucket=self._bucket, Key=key)
            if existing.get('Metadata', {}).get('event-sha256') != checksum:
                raise ValueError('Capture identity was reused.') from None
        # Account deletion's tombstone fences writes already in flight.
        if self._comment_deleted(prefix):
            self._s3.delete_object(Bucket=self._bucket, Key=key)
            return False
        return True

    def delete_comment_events(self, user_id):
        if not self.is_configured:
            return
        prefix = self._comment_prefix(user_id)
        self._s3.put_object(Bucket=self._bucket, Key=prefix + 'deleted', Body=b'',
            ContentType='application/octet-stream', ServerSideEncryption='AES256')
        paginator = self._s3.get_paginator('list_objects_v2')
        for page in paginator.paginate(Bucket=self._bucket, Prefix=prefix):
            objects = [{'Key': item['Key']} for item in page.get('Contents', []) if item['Key'] != prefix + 'deleted']
            if objects:
                result = self._s3.delete_objects(Bucket=self._bucket, Delete={'Objects': objects})
                if result.get('Errors'):
                    raise RuntimeError('Comment capture deletion needs retry.')

    def store_snapshot(
        self,
        *,
        user_id: str,
        payload: Dict[str, Any],
        project_id: str,
    ) -> Dict[str, Any]:
        if not self.is_configured or self._s3 is None or not self._bucket:
            raise RuntimeError("Project telemetry bucket is not configured.")

        now = _utc_now()
        serialized = json.dumps(
            payload,
            ensure_ascii=False,
            separators=(",", ":"),
            sort_keys=True,
        ).encode("utf-8")
        compressed = gzip.compress(serialized, compresslevel=6)

        object_id = f"telemetry_{now.strftime('%Y%m%dT%H%M%S')}_{uuid.uuid4().hex[:12]}"
        key = (
            f"year={now.strftime('%Y')}/"
            f"month={now.strftime('%m')}/"
            f"day={now.strftime('%d')}/"
            f"user={_stable_hash(user_id)}/"
            f"project={_safe_key_part(project_id, fallback='unknown-project')}/"
            f"{object_id}.json.gz"
        )

        self._s3.put_object(
            Bucket=self._bucket,
            Key=key,
            Body=compressed,
            ContentType="application/json",
            ContentEncoding="gzip",
            ServerSideEncryption="AES256",
            Metadata={
                "user-hash": _stable_hash(user_id),
                "project-id": _safe_key_part(project_id, fallback="unknown-project"),
            },
        )

        return {
            "object_key": key,
            "object_id": object_id,
            "size_bytes": len(serialized),
            "compressed_size_bytes": len(compressed),
            "stored_at": now.isoformat(),
        }
