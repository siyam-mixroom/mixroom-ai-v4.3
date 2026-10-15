"""Owner accounting fenced by every personal project/session mutation.

Bootstrap is explicit maintenance, never a public-request table scan. Scans are
accepted only if no accounting-aware writer changed the owner fence meanwhile.
"""
from __future__ import annotations

import logging
from datetime import datetime, timezone

from botocore.exceptions import ClientError

from .cloud_entitlements import project_limit, storage_limit_bytes
from .cloud_project_upload_sessions import condition_failed, snapshot_condition
from .cloud_upload_errors import UploadError, UploadDenied

log = logging.getLogger(__name__)
ATTEMPTS = 3
COUNTERS = ("project_count", "published_bytes", "reserved_bytes")
LEDGER_FIELDS = ("entity_id", "entity_type", "owner_user_id", "ready", "mutation_version", *COUNTERS)


class CloudQuotaContention(RuntimeError):
    """Retryable contention; never a revision conflict or an empty allocation."""


def whole_bytes(value):
    if value is None:
        return 0
    try:
        number = int(value)
    except (ValueError, TypeError, OverflowError) as exc:
        raise ValueError("Invalid cloud accounting value.") from exc
    if isinstance(value, bool) or value != number or number < 0:
        raise ValueError("Invalid cloud accounting value.")
    return number


def personal_owner(record):
    if record and record.get("entity_type") == "cloud_project" and not record.get("workspace_id"):
        return record.get("user_id") or ""
    return ""


def contribution(record):
    if (not personal_owner(record) or record.get("status", "active") in {"archived", "deleted"}
            or record.get("storage_mode") not in {"s3_mixroom", "blob_mixroom"}
            or not (record.get("document_key") or record.get("pending_upload_key"))):
        return (0, 0, 0)
    published = whole_bytes(record.get("document_size_bytes")) if record.get("document_key") else 0
    pending = whole_bytes(record.get("pending_upload_size_bytes"))
    return (1, published, max(0, pending - published))


def legacy_changes(current, record):
    changes = {}
    for item, sign in ((current, -1), (record, 1)):
        owner = personal_owner(item)
        if owner:
            prior = changes.get(owner, (0, 0, 0))
            changes[owner] = tuple(a + sign * b for a, b in zip(prior, contribution(item)))
    return changes


class CloudProjectQuota:
    def __init__(self, repository):
        self.repository = repository
        self.table = repository._table

    @staticmethod
    def key(owner):
        return "cloud_project_quota#" + owner

    def read(self, owner):
        record = self.repository._get_cloud_project_record(self.key(owner))
        if record:
            if (record.get("entity_id") != self.key(owner)
                    or record.get("entity_type") != "cloud_project_quota"
                    or record.get("owner_user_id") != owner
                    or not isinstance(record.get("ready"), bool)
                    or any(f not in record for f in ("mutation_version", *COUNTERS))):
                raise ValueError("Invalid cloud owner accounting identity.")
            whole_bytes(record.get("mutation_version"))
            for field in COUNTERS:
                whole_bytes(record.get(field))
        return record

    def entitlement(self, owner):
        return self.repository._personal_cloud_quota_entitlement(owner)

    @staticmethod
    def check(entitlement, counters, *, growth=False, new_slot=False):
        if not entitlement.get("capabilities", {}).get("cloud_projects"):
            raise UploadDenied("CLOUD_CAPABILITY_REQUIRED", "Your current plan does not include cloud projects.")
        limits = entitlement.get("limits") or {}
        slots = project_limit(limits.get("cloud_projects"))
        capacity = storage_limit_bytes(limits)
        if new_slot and slots is not None and counters[0] > slots:
            raise UploadDenied("PROJECT_QUOTA_EXCEEDED", "Cloud project limit reached for your current plan.")
        if growth and capacity is not None and counters[1] + counters[2] > capacity:
            raise UploadDenied("STORAGE_QUOTA_EXCEEDED", "Cloud storage limit reached for your current plan.")

    def usage(self, owner):
        ledger = self.read(owner)
        if not ledger.get("ready"):
            return None
        return {"project_count": int(ledger["project_count"]),
                "used_bytes": int(ledger["published_bytes"] + ledger["reserved_bytes"])}

    def invalidate(self, owner):
        """Internal rollback fence: pause sessions while legacy writers resume."""
        for attempt in range(ATTEMPTS):
            before = self.read(owner)
            if not before.get("ready"):
                return before
            record = {**before, "ready": False, "mutation_version": int(before["mutation_version"]) + 1,
                      "updated_at": datetime.now(timezone.utc).isoformat()}
            try:
                self.table.put_item(Item=record, **snapshot_condition(before, LEDGER_FIELDS))
                return record
            except ClientError as exc:
                if not condition_failed(exc):
                    raise
                if attempt == ATTEMPTS - 1:
                    raise CloudQuotaContention("Cloud accounting changed during rollback preparation. Please retry.") from exc

    def transact(self, operations, changes, *, admit=(), growth=(), check_slots=(), require_ready=False, before_attempt=None, authorization_checks=None):
        """Append one conditional accounting Put per owner to a caller's CAS.

        Only accounting contention is retried. Fixed project/session conditions
        still guard the original revision, pending identity, and permissions.
        """
        for attempt in range(ATTEMPTS):
            if before_attempt:
                before_attempt()
            authorized_operations = operations + (authorization_checks() if authorization_checks else [])
            ledgers, writes = {}, []
            for owner, delta in sorted(changes.items()):
                ledger = self.read(owner)
                ledgers[owner] = ledger
                ready = ledger.get("ready", False)
                if require_ready and not ready:
                    raise UploadError("ACCOUNTING_NOT_READY", "Cloud owner accounting is not ready. Reconcile it before starting an upload.", 503)
                counters = tuple(whole_bytes(ledger.get(f)) + d for f, d in zip(COUNTERS, delta)) if ready else (0, 0, 0)
                if min(counters) < 0:
                    raise UploadError("ACCOUNTING_NOT_READY", "Cloud owner accounting needs reconciliation.", 503)
                if ready and owner in admit:
                    self.check(self.entitlement(owner), counters, growth=owner in growth,
                               new_slot=delta[0] > 0 or owner in check_slots)
                record = {**ledger, "entity_id": self.key(owner), "entity_type": "cloud_project_quota",
                          "owner_user_id": owner, "ready": ready,
                          "mutation_version": whole_bytes(ledger.get("mutation_version")) + 1,
                          **dict(zip(COUNTERS, counters)),
                          "updated_at": datetime.now(timezone.utc).isoformat()}
                guard = (snapshot_condition(ledger, LEDGER_FIELDS) if ledger
                         else {"ConditionExpression": "attribute_not_exists(entity_id)"})
                writes.append({"Put": {"TableName": self.table.name, "Item": record, **guard}})
            try:
                self.table.meta.client.transact_write_items(TransactItems=[*authorized_operations, *writes])
                return
            except ClientError as exc:
                code = exc.response.get("Error", {}).get("Code")
                conflicts = any(r.get("Code") == "TransactionConflict" for r in exc.response.get("CancellationReasons") or [])
                if not (condition_failed(exc) or conflicts or code == "TransactionConflictException"):
                    raise
                changed = any(self.read(owner) != ledger for owner, ledger in ledgers.items())
                if not changed and not conflicts and code != "TransactionConflictException":
                    raise
                if attempt == ATTEMPTS - 1:
                    raise CloudQuotaContention("Cloud storage is busy. Please retry this save.") from exc

    def reconcile(self, owner):
        try:
            return self._reconcile(owner)
        except Exception:
            log.exception("cloud_quota_reconciliation_failed", extra={"owner_user_id": owner})
            raise

    def _reconcile(self, owner):
        if not isinstance(owner, str) or not owner.strip():
            raise ValueError("Cloud owner is required.")
        owner = owner.strip()
        # Establish the fence before reading any source records, even on an
        # otherwise empty account. No counters are authoritative yet.
        if not self.read(owner):
            self.transact([], {owner: (0, 0, 0)})
        for attempt in range(ATTEMPTS):
            before = self.read(owner)
            counts = [0, 0, 0]
            groups, member_totals = {}, {}
            args = {"ConsistentRead": True,
                    "FilterExpression": "(#kind = :project AND user_id = :owner) OR (#kind IN (:session, :group) AND owner_user_id = :owner)",
                    "ExpressionAttributeNames": {"#kind": "entity_type"},
                    "ExpressionAttributeValues": {":project": "cloud_project", ":session": "cloud_project_upload", ":group": "cloud_project_group", ":owner": owner}}
            while True:
                page = self.table.scan(**args)
                for item in page.get("Items") or []:
                    kind = item.get("entity_type")
                    if kind == "cloud_project" and personal_owner(item) == owner:
                        group_id = item.get("group_id")
                        delta = contribution(item)
                        if not group_id:
                            counts = [a + b for a, b in zip(counts, delta)]
                            continue
                        total = member_totals.setdefault(group_id, [0, 0, 0, False, False])
                        total[:3] = [a + b for a, b in zip(total[:3], delta)]
                        if delta[0]:
                            total[3] |= item.get("member_kind") == "frozen"
                            total[4] |= item.get("member_kind", "original") not in {"original", "frozen"}
                    elif kind == "cloud_project_group" and item.get("owner_user_id") == owner and "family_version" in item:
                        groups[item["group_id"]] = item
                    elif kind == "cloud_project_upload" and item.get("owner_user_id") == owner:
                        if item.get("status") == "pending" and "reserved_bytes" in item:
                            from .cloud_project_upload_sessions import CloudProjectUploadSessions
                            counts[0] += int(CloudProjectUploadSessions._creation(item))
                            counts[2] += whole_bytes(item["reserved_bytes"])
                        # Completed receipts are permanent. Do not retain them
                        # in memory while reconciling current usage.
                if not page.get("LastEvaluatedKey"):
                    break
                args["ExclusiveStartKey"] = page["LastEvaluatedKey"]
            from .cloud_project_family import family_counters
            for key, total in member_totals.items():
                if key in groups:
                    continue
                if total[3]:
                    if self.read(owner) == before:
                        self.invalidate(owner)
                    raise UploadError("ACCOUNTING_NOT_READY", "Cloud member has no authoritative family accounting.", 503)
                counts = [a + b for a, b in zip(counts, total[:3])]
            for key, group in groups.items():
                try:
                    members, size, _ = family_counters(group)
                except ValueError:
                    if self.read(owner) == before:
                        self.invalidate(owner)
                    raise
                if (group.get("user_id") != owner or group.get("entity_id") != "cloud_project_group#" + key
                        or group.get("workspace_id") or group.get("organization_id")):
                    if self.read(owner) == before:
                        self.invalidate(owner)
                    raise UploadError("ACCOUNTING_NOT_READY", "Cloud family accounting identity is invalid.", 503)
                if group.get("status") == "deleted":
                    continue
                total = member_totals.get(key, [0, 0, 0, False, False])
                if (group.get("status") not in {"active", "preparing"} or total[4]
                        or total[:2] != [members, size]):
                    if self.read(owner) == before:
                        self.invalidate(owner)
                    raise UploadError("ACCOUNTING_NOT_READY", "Cloud family usage differs from its members. Operator reconciliation is required.", 503)
                counts[0] += 1
                counts[1] += size
                counts[2] += total[2]
            record = {**before, "ready": True, "mutation_version": whole_bytes(before.get("mutation_version")) + 1,
                      **dict(zip(COUNTERS, counts)), "updated_at": datetime.now(timezone.utc).isoformat()}
            try:
                self.table.put_item(Item=record, **snapshot_condition(before, LEDGER_FIELDS))
                log.info("cloud_quota_reconciled", extra={"owner_user_id": owner, "previous_usage": {f: before.get(f) for f in COUNTERS}, "usage": dict(zip(COUNTERS, counts))})
                return record
            except ClientError as exc:
                if not condition_failed(exc):
                    raise
                if attempt == ATTEMPTS - 1:
                    raise CloudQuotaContention("Cloud usage changed during reconciliation. Please retry.") from exc

    def preview(self, owner, current, size):
        ledger = self.read(owner)
        if not ledger.get("ready"):
            return None
        replacement = {**current, "entity_type": "cloud_project", "user_id": owner,
                       "storage_mode": "blob_mixroom", "pending_upload_key": "reserved", "pending_upload_size_bytes": size}
        delta = legacy_changes(current, replacement)[owner]
        counters = tuple(int(ledger[f]) + d for f, d in zip(COUNTERS, delta))
        entitlement = self.entitlement(owner)
        self.check(entitlement, counters, growth=size > contribution(current)[1], new_slot=delta[0] > 0)
        return entitlement
