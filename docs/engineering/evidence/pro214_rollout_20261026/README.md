# PRO-214 production rollout, October 26, 2026

The scoped production update completed with CloudFormation `UPDATE_COMPLETE`.
It updates the nine active workspace sharing, upload, download, comments,
maintenance, legacy collaboration and administrative project-write consumers.
The other 18 Lambda packages retain their captured code hashes. Packages merge
PRO-214 into each live archive and include the cloud-family helpers required by
the updated workspace protocol. Unrelated billing/provider code stays intact.

The reviewed change set adds the workspace preparation route and its invocation
permission, updates three scoped IAM roles, and creates a new API deployment.
It removes or replaces no resource, changes no table definition, retains every
existing API route, and preserves all 106 live stack parameters. Current function
environment settings remain unchanged except the sharing function's upload gate
and R2 credential selection required for server-side workspace preparation.

Preparation copies the accepted workspace snapshot and therefore needs the
existing upload writer credentials. The previous sharing configuration selected
read-only download credentials. The repository template now selects the writer
credential and permits reading its configured secret; download authorization
retains its separate read-only credential. An infrastructure regression check
covers the credential selection and permitted S3 write prefixes.

The existing `cloud-project-downloads` gateway received a content-only update.
The disabled checked-in Wrangler configuration was not deployed. Read-back
confirmed that downloads remain enabled and the live backend URL, storage
allowlist, gateway secret binding and compatibility date remain intact. The new
Worker version is `ddb72202-4ef5-4c38-beaf-22d9314dba65`.

Executed checks:

- 29 workspace sharing/quota tests against each of the nine deployment packages.
- Seven workspace comments tests and 11 real DynamoDB Local workspace cases.
- All 23 gateway tests, including actual Workers runtime and DynamoDB journeys.
- All 14 infrastructure contract tests.
- Production-based cloud suite comparison: 387 candidate cases, with no new
  failing cases relative to the captured production archive. Remaining
  branded-link and rename-manifest failures also occur on that archive and are
  not represented as passing.
- Read-back of all 27 Lambda hashes, active/update status and environment settings;
  exact preservation of stack parameters.
- The selected Education project returns Owner role, `can_manage_access=true`
  and `workspace_can_write=true` through its live collaboration handler.
- Public preparation, discovery and gateway requests without authentication
  return HTTP 401. These smoke checks do not grant access or publish content.

Private original archives, live templates, candidate packages, change-set review
and verification output remain in `/private/tmp/pro214-production-rollout`.
The change set is `pro214-workspace-sharing-20261026`. No project data migration,
grant/revocation operation, ledger reset, billing/catalog change or app release
formed part of the deployment.

After scoped publications begin, preserve the workspace accounting-aware writer
floor described in `cloud_project_rollback.md`. Restoring an older writer without
accounting reconciliation can invalidate ready workspace counters. Do not blindly
restore the pre-rollout archives over active workspace sharing.

## Small follow-up

Removed the six unrelated architecture scope-review paragraphs. All 14 existing
workspaces now have ready accounting: one was already ready and remained unchanged;
13 initialized through the deployed transaction fence. Current workspaces therefore
skip the first-publication scan. New, uninitialized workspaces still use the existing
one-time bootstrap. No runtime code or infrastructure change accompanied this
warmup. The table's approximate size was 1.7 MB across 2,703 items.

The subsequent 15-minute Lambda metrics reported 130 invocations, zero errors and
zero throttles across the updated functions; eight of nine had invocation data.
