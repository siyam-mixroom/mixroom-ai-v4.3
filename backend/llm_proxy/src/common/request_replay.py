"""Opt-in V3 response replay. No provider work or usage reservation on duplicates."""
from __future__ import annotations

import hashlib
import json
import re
import time
from typing import Any
from uuid import uuid4


def _error(status: int, code: str, *, pending: bool = False) -> dict:
    return {
        "statusCode": status,
        "headers": {"Content-Type": "application/json", **({"Retry-After": "2"} if pending else {})},
        "body": json.dumps({"error": {"code": code, "message": "The request is still processing." if pending else "The request could not be resumed. Please try again."}}),
    }


class RequestReplay:
    def __init__(self, table: Any, key: str, owner: str):
        self.table, self.key, self.owner = table, key, owner

    @classmethod
    def claim(cls, table: Any, *, user_id: str, project_id: str, request_id: str,
              body: dict, execution_seconds: int = 130, now: int | None = None):
        """Return (owned claim, existing response). Never reclaim ambiguous work."""
        if not re.fullmatch(r"[A-Za-z0-9_-]{1,64}", request_id):
            return None, _error(400, "v3_replay_key_invalid")
        if table is None:
            return None, _error(503, "v3_replay_unavailable")
        now = int(time.time()) if now is None else now
        scope = json.dumps([user_id, project_id, request_id], separators=(",", ":"))
        key = "v3-replay#" + hashlib.sha256(scope.encode()).hexdigest()
        digest = hashlib.sha256(json.dumps(body, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode()).hexdigest()
        owner = str(uuid4())
        try:
            table.put_item(Item={"mapping_key": key, "request_hash": digest,
                "owner": owner, "state": "pending", "deadline": now + max(1, min(execution_seconds, 130)),
                "expires_at": now + 86400}, ConditionExpression="attribute_not_exists(mapping_key)")
            return cls(table, key, owner), None
        except Exception as error:
            if getattr(error, "response", {}).get("Error", {}).get("Code") != "ConditionalCheckFailedException":
                raise
        item = table.get_item(Key={"mapping_key": key}, ConsistentRead=True).get("Item")
        if not item:
            return None, _error(503, "v3_replay_unavailable")
        if item.get("request_hash") != digest:
            return None, _error(409, "v3_replay_payload_mismatch")
        if int(item.get("expires_at", 0)) <= now:
            return None, _error(409, "v3_replay_expired")
        if item.get("state") == "complete":
            return None, json.loads(item["response_json"])
        if int(item.get("deadline", 0)) <= now:
            return None, _error(409, "v3_replay_outcome_unknown")
        return None, _error(202, "v3_request_pending", pending=True)

    def complete(self, response: dict) -> None:
        encoded = json.dumps(response, separators=(",", ":"), ensure_ascii=False)
        # Accepted V3 plans are bounded at 64 KB. Fail closed rather than admit
        # a duplicate inference if an unexpected envelope exceeds item capacity.
        if len(encoded.encode()) > 350_000:
            raise ValueError("v3_replay_response_limit")
        self.table.update_item(Key={"mapping_key": self.key},
            UpdateExpression="SET #state = :complete, response_json = :response",
            ConditionExpression="#owner = :owner AND #state = :pending",
            ExpressionAttributeNames={"#state": "state", "#owner": "owner"},
            ExpressionAttributeValues={":complete": "complete", ":pending": "pending", ":response": encoded, ":owner": self.owner})
