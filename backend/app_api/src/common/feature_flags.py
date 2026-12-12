from __future__ import annotations

from datetime import datetime, timezone
from random import random
from time import sleep
from typing import Any, Dict

try:
    import boto3
    from boto3.dynamodb.conditions import Attr
except ModuleNotFoundError:  # pragma: no cover - local dev/test fallback
    boto3 = None

_FLAG_SET_KEY = "feature_flags#default"
FEATURE_FLAG_NAMES = frozenset(
    {
        "account_plan_billing_enabled",
        "subscription_enforcement_enabled",
        "iap_purchases_enabled",
        "cloud_projects_enabled",
        "general_midi_creation_enabled",
    }
)

_MAX_UPDATE_ATTEMPTS = 5


def _utc_now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def _safe_str(value: Any) -> str:
    return str(value or "").strip()


def _safe_bool(value: Any) -> bool:
    if isinstance(value, bool):
        return value
    normalized = _safe_str(value).lower()
    if normalized in {"true", "1", "yes", "y", "on"}:
        return True
    if normalized in {"false", "0", "no", "n", "off"}:
        return False
    raise ValueError("Feature flag values must be booleans.")


class FeatureFlagsRepository:
    def __init__(self, *, table_name: str | None = None) -> None:
        if table_name is None:
            from . import config

            table_name = config.FEATURE_FLAGS_TABLE
        self._table = (
            boto3.resource("dynamodb").Table(table_name)
            if boto3 is not None and table_name
            else None
        )

    def get_flags(self) -> Dict[str, Any]:
        return self._serialize(self._get_item())

    def update_flags(
        self,
        *,
        flags: Any,
        updated_by_user_id: str,
        updated_by_email: str,
    ) -> Dict[str, Any]:
        if self._table is None:
            raise RuntimeError("Feature flags table is not configured.")

        patch = self._normalize_flags(flags)
        if not patch:
            raise ValueError("Specify at least one feature flag.")
        table = self._table
        for attempt in range(_MAX_UPDATE_ATTEMPTS):
            item = self._get_item()
            stored = item.get("payload")
            if ("payload" in item and not isinstance(stored, dict)) or (
                isinstance(stored, dict)
                and "flags" in stored
                and not isinstance(stored["flags"], dict)
            ):
                raise RuntimeError("Stored feature flag payload has an invalid shape.")
            payload = dict(stored or {})
            payload["flags"] = {**payload.get("flags", {}), **patch}
            condition = (
                Attr("payload").eq(stored)
                if "payload" in item
                else Attr("payload").not_exists()
            )
            try:
                response = table.update_item(
                    Key={"flag_set_key": _FLAG_SET_KEY},
                    ConditionExpression=condition,
                    UpdateExpression=(
                        "SET #kind = :kind, "
                        "#payload = :payload, "
                        "updated_at = :updated_at, "
                        "updated_by_user_id = :updated_by_user_id, "
                        "updated_by_email = :updated_by_email"
                    ),
                    ExpressionAttributeNames={"#kind": "kind", "#payload": "payload"},
                    ExpressionAttributeValues={
                        ":kind": "feature_flags",
                        ":payload": payload,
                        ":updated_at": _utc_now_iso(),
                        ":updated_by_user_id": _safe_str(updated_by_user_id),
                        ":updated_by_email": _safe_str(updated_by_email).lower(),
                    },
                    ReturnValues="ALL_NEW",
                )
                return self._serialize(response.get("Attributes") or {})
            except table.meta.client.exceptions.ConditionalCheckFailedException:
                if attempt == _MAX_UPDATE_ATTEMPTS - 1:
                    raise
                sleep(0.01 * (2**attempt) * (1 + random()))

        raise AssertionError("Feature flag retry loop did not terminate.")

    def _get_item(self) -> Dict[str, Any]:
        if self._table is None:
            return {}
        return (
            self._table.get_item(
                Key={"flag_set_key": _FLAG_SET_KEY},
                ConsistentRead=True,
            ).get("Item")
            or {}
        )

    def _serialize(self, item: Dict[str, Any]) -> Dict[str, Any]:
        payload = item.get("payload") if isinstance(item.get("payload"), dict) else {}
        flags = payload.get("flags") if isinstance(payload.get("flags"), dict) else {}
        supported = {key: value for key, value in flags.items() if key in FEATURE_FLAG_NAMES}
        return {
            "flags": self._normalize_flags(supported),
            "updated_at": _safe_str(item.get("updated_at")),
            "updated_by_user_id": _safe_str(item.get("updated_by_user_id")),
            "updated_by_email": _safe_str(item.get("updated_by_email")).lower(),
            "source": "remote" if item else "default",
            "configurable": self._table is not None,
            "allowed_flags": sorted(FEATURE_FLAG_NAMES),
        }

    def _normalize_flags(self, raw: Any) -> Dict[str, bool]:
        if not isinstance(raw, dict):
            raise ValueError("flags must be an object.")
        normalized: Dict[str, bool] = {}
        for key, value in raw.items():
            flag_key = _safe_str(key).lower()
            if flag_key not in FEATURE_FLAG_NAMES:
                raise ValueError(f"Unsupported feature flag: {flag_key or key}.")
            normalized[flag_key] = _safe_bool(value)
        return normalized
