"""Workspace accounting shared by legacy writers and conditional publication.

Deploy every workspace writer together. Legacy writes establish an unready fence;
the first conditional publication consistently reads existing usage and marks it
ready. Every mutation updates that fence atomically with its project/session
writes. A GSI cannot bootstrap usage because it may omit a recent project.
Personal owner ledgers remain separate.
"""
from __future__ import annotations

from datetime import datetime, timezone

from botocore.exceptions import ClientError

from .cloud_project_quota import ATTEMPTS, COUNTERS, CloudProjectQuota, CloudQuotaContention, whole_bytes
from .cloud_project_upload_sessions import condition_failed, snapshot_condition
from .cloud_upload_errors import UploadError

FIELDS = ("entity_id", "entity_type", "workspace_id", "organization_id", "ready", "mutation_version", *COUNTERS)


def scoped_quota(repository, record):
    return WorkspaceProjectQuota(repository, record) if record.get("workspace_id") else repository._cloud_quota()


def workspace_contribution(record):
    if (not record or not record.get("workspace_id") or record.get("entity_type") != "cloud_project"
            or record.get("status", "active") in {"archived", "deleted", "purged", "purge_pending"}
            or record.get("storage_mode") not in {"s3_mixroom", "blob_mixroom"}
            or not (record.get("document_key") or record.get("pending_upload_key"))):
        return (0, 0, 0)
    published = whole_bytes(record.get("document_size_bytes")) if record.get("document_key") else 0
    pending = whole_bytes(record.get("pending_upload_size_bytes")) if record.get("pending_upload_key") else 0
    return (1, published, max(0, pending - published))


def workspace_legacy_changes(current, record):
    """Legacy projects have one slot; grouped mutations use family deltas."""
    before, after = workspace_contribution(current), workspace_contribution(record)
    return tuple(b - a for a, b in zip(before, after))


class WorkspaceProjectQuota:
    def __init__(self, repository, record):
        self.repository, self.table = repository, repository._table
        self.workspace_id = record["workspace_id"]
        workspace = repository._get_cloud_project_record("workspace#" + self.workspace_id)
        self.organization_id = workspace.get("organization_id")
        if not self.organization_id or record.get("organization_id") not in (None, "", self.organization_id):
            raise UploadError("ACCOUNTING_NOT_READY", "Workspace accounting identity is invalid.", 503)

    def key(self, _owner=None):
        return "cloud_workspace_quota#" + self.workspace_id

    def read(self, _owner=None):
        record = self.repository._get_cloud_project_record(self.key())
        if record:
            if (record.get("entity_id") != self.key() or record.get("entity_type") != "cloud_workspace_quota"
                    or record.get("workspace_id") != self.workspace_id
                    or record.get("organization_id") != self.organization_id
                    or not isinstance(record.get("ready"), bool)
                    or any(field not in record for field in ("mutation_version", *COUNTERS))):
                raise UploadError("ACCOUNTING_NOT_READY", "Workspace accounting identity is invalid.", 503)
            for field in ("mutation_version", *COUNTERS):
                whole_bytes(record[field])
        return record

    def _record(self, before, counters, *, ready=True):
        return {"entity_id": self.key(), "entity_type": "cloud_workspace_quota",
            "workspace_id": self.workspace_id, "organization_id": self.organization_id, "ready": ready,
            "mutation_version": whole_bytes(before.get("mutation_version")) + 1,
            **dict(zip(COUNTERS, counters)), "updated_at": datetime.now(timezone.utc).isoformat()}

    def _put(self, before, record):
        guard = snapshot_condition(before, FIELDS) if before else {"ConditionExpression": "attribute_not_exists(entity_id)"}
        return {"Put": {"TableName": self.table.name, "Item": record, **guard}}

    def _existing_usage(self):
        counters, grouped, groups = [0, 0, 0], {}, {}
        args = {"ConsistentRead": True, "FilterExpression": "workspace_id = :workspace",
            "ExpressionAttributeValues": {":workspace": self.workspace_id}}
        while True:
            page = self.table.scan(**args)
            for item in page.get("Items") or []:
                if item.get("workspace_id") != self.workspace_id:
                    continue
                if item.get("organization_id") not in (None, "", self.organization_id):
                    raise UploadError("ACCOUNTING_NOT_READY", "Workspace project scope is inconsistent.", 503)
                kind = item.get("entity_type")
                if kind == "cloud_project":
                    delta = workspace_contribution(item)
                    if item.get("group_id") and delta[0]:
                        total = grouped.setdefault(item["group_id"], [0, 0, 0])
                        total[:] = [a + b for a, b in zip(total, delta)]
                    else:
                        counters = [a + b for a, b in zip(counters, delta)]
                elif kind == "cloud_project_group":
                    groups[item["group_id"]] = item
                elif kind == "cloud_project_upload" and item.get("status") == "pending":
                    counters[0] += whole_bytes(item.get("reserved_project_count"))
                    counters[2] += whole_bytes(item.get("reserved_bytes"))
            if not page.get("LastEvaluatedKey"):
                break
            args["ExclusiveStartKey"] = page["LastEvaluatedKey"]
        for group_id, total in grouped.items():
            group = groups.get(group_id, {})
            if group.get("status") not in {"active", "preparing"}:
                raise UploadError("ACCOUNTING_NOT_READY", "Workspace project family needs reconciliation.", 503)
            if "family_version" in group:
                from .cloud_project_family import family_counters
                members, size, _ = family_counters(group)
                if [members, size] != total[:2]:
                    raise UploadError("ACCOUNTING_NOT_READY", "Workspace family usage differs from its members.", 503)
            elif total[0] != 1:
                raise UploadError("ACCOUNTING_NOT_READY", "Workspace project family needs reconciliation.", 503)
            counters = [counters[0] + 1, counters[1] + total[1], counters[2] + total[2]]
        return tuple(counters)

    def ensure_ready(self):
        for attempt in range(ATTEMPTS):
            before = self.read()
            if before.get("ready"):
                return before
            try:
                if not before:
                    fence = self._record({}, (0, 0, 0), ready=False)
                    self.table.meta.client.transact_write_items(TransactItems=[self._put({}, fence)])
                    before = fence
                counters = self._existing_usage()
                record = self._record(before, counters)
                self.table.meta.client.transact_write_items(TransactItems=[self._put(before, record)])
                return record
            except ClientError as exc:
                if not condition_failed(exc):
                    raise
                if attempt == ATTEMPTS - 1:
                    raise CloudQuotaContention("Workspace storage changed during accounting preparation. Please retry.") from exc

    def usage(self, _owner=None):
        ledger = self.read()
        if not ledger.get("ready"):
            return None
        return {"project_count": ledger["project_count"], "used_bytes": ledger["published_bytes"] + ledger["reserved_bytes"]}

    def entitlement(self, _owner=None):
        from .billing_catalog_repository import BillingCatalogRepository
        from .billing_catalog import catalog_plan_by_code
        organization = self.repository._get_cloud_project_record("organization#" + self.organization_id)
        plan = catalog_plan_by_code(organization.get("plan_code"), catalog=BillingCatalogRepository().get_catalog(strict=True))
        limits = dict(plan.get("limits") or {})
        if limits.get("shared_storage_gb") not in (None, ""):
            limits["storage_gb"] = limits["shared_storage_gb"]
        limits.setdefault("storage_gb", 0)
        return {"capabilities": plan.get("capabilities") or {}, "limits": limits, "plan_code": plan.get("code")}

    def transact(self, operations, changes, *, admit=(), growth=(), check_slots=(), require_ready=False,
            before_attempt=None, authorization_checks=None):
        delta = tuple(sum(change[i] for change in changes.values()) for i in range(3))
        if require_ready:
            self.ensure_ready()
        for attempt in range(ATTEMPTS):
            if before_attempt:
                before_attempt()
            ledger = self.read()
            ready = ledger.get("ready", False)
            if require_ready and not ready:
                raise UploadError("ACCOUNTING_NOT_READY", "Workspace accounting is not ready.", 503)
            counters = tuple(whole_bytes(ledger[field]) + value for field, value in zip(COUNTERS, delta)) if ready else (0, 0, 0)
            if min(counters) < 0:
                raise UploadError("ACCOUNTING_NOT_READY", "Workspace accounting needs reconciliation.", 503)
            if ready and admit:
                CloudProjectQuota.check(self.entitlement(), counters, growth=bool(growth), new_slot=delta[0] > 0 or bool(check_slots))
            checks = authorization_checks() if authorization_checks else []
            try:
                self.table.meta.client.transact_write_items(TransactItems=[*operations, *checks,
                    self._put(ledger, self._record(ledger, counters, ready=ready))])
                return
            except ClientError as exc:
                code = exc.response.get("Error", {}).get("Code")
                conflicts = any(reason.get("Code") == "TransactionConflict" for reason in exc.response.get("CancellationReasons") or [])
                if not (condition_failed(exc) or conflicts or code == "TransactionConflictException"):
                    raise
                if self.read() == ledger and not conflicts and code != "TransactionConflictException":
                    raise
                if attempt == ATTEMPTS - 1:
                    raise CloudQuotaContention("Workspace storage is busy. Please retry this save.") from exc
