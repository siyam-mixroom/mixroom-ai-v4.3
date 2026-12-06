# Mixroom App API (AWS)

This package is the main authenticated backend for Mixroom.

Today it owns:

- app-user bootstrap and profile endpoints
- native social sign-in completion against Cognito
- entitlement and billing APIs
- billing catalog and collaboration APIs
- admin overview APIs

It still contains the in-house subscription core that normalizes Apple IAP, Google IAP, Paddle, and Toss into one canonical entitlement record per Cognito user.

## What is implemented

- Canonical domain model for plans/providers/statuses.
- Client APIs:
- `GET /v1/entitlements/me`
- `GET /v1/feature-flags`
- `POST /v1/producer-training/sessions/uploads`
- `POST /v1/producer-training/sessions/{session_id}/complete`
- `GET /v1/producer-training/sessions/{session_id}` (verification status)
- `DELETE /v1/producer-training/sessions/{session_id}`
- `GET /v1/billing/catalog`
- `GET /v1/users/me`
- `PATCH /v1/users/me`
- `DELETE /v1/users/me`
- `GET /v1/organizations/me`
- `GET /v1/workspaces/me`
- `GET /v1/cloud-projects/me`
- `GET /v1/cloud-projects/{project_id}`
- `PUT /v1/cloud-projects/{project_id}`
- `POST /v1/billing/web/checkout-session`
  - `POST /v1/billing/mobile/apple/verify`
  - `POST /v1/billing/mobile/google/verify`
  - `POST /v1/billing/restore`
  - `GET /v1/billing/portal-url`
- Admin APIs:
  - `GET|PUT /v1/internal/admin/settings/billing-catalog`
  - `GET|PUT /v1/internal/admin/settings/feature-flags`
  - `GET|POST /v1/internal/admin/billing/organizations`
  - `GET|POST /v1/internal/admin/billing/memberships`
  - `GET|POST /v1/internal/admin/billing/workspaces`
  - `GET|POST /v1/internal/admin/billing/cloud-projects`
- Webhook ingestion:
  - `POST /v1/webhooks/apple`
  - `POST /v1/webhooks/google`
  - `POST /v1/webhooks/paddle`
  - `POST /v1/webhooks/toss`
- Idempotent billing event storage and projection queue.
- Projection worker to update `subscriptions` + `entitlements_current`.
- Scheduled reconciliation worker.
- SAM infrastructure template with DynamoDB/SQS/Lambda/API/EventBridge.
- Slack notifications for verified Apple, Google Play, Paddle, and Toss subscription payments.

## Repo layout

- `template.yaml`: SAM stack definition.
- `openapi.yaml`: API contract reference.
- `src/common/`: config, repository, model helpers.
- `src/handlers/`: Lambda entry points.

## Deploy (SAM)

```bash
cd backend/app_api
sam build
sam deploy --guided
```

This deploy creates the DynamoDB tables for you. You do not create them by hand.

The preferred Flutter define for this backend is `APP_API_BASE_URL`.
`SUBSCRIPTION_API_BASE_URL` is still accepted as a legacy fallback so older local scripts do not break.

If you prefer the AWS website over a local terminal, use:

- [FIRST_DEPLOY_FROM_AWS_CONSOLE.md](FIRST_DEPLOY_FROM_AWS_CONSOLE.md)

## Helper scripts

- Run a reversible live smoke test of reservation, signed upload, verification,
  ingestion tracking, and deletion:

```bash
python3 scripts/producer_training_live_smoke.py
```

- Print or apply the minimal product mapping rows:

```bash
python3 scripts/seed_catalog_mappings.py
python3 scripts/seed_catalog_mappings.py --apply --stage prod
```

- Print or apply remote feature flags:
 
The feature flag endpoint and script update only the specified keys. An interrupted or concurrent apply retries against the current DynamoDB payload. General MIDI creation defaults off. Existing clients continue to read the same flag response shape.

```bash
python3 scripts/set_feature_flags.py \
  --account-plan-billing-enabled false \
  --subscription-enforcement-enabled false \
  --iap-purchases-enabled false

python3 scripts/set_feature_flags.py \
  --stage prod \
  --account-plan-billing-enabled true \
  --subscription-enforcement-enabled true \
  --iap-purchases-enabled true \
  --apply
```

- Print a rough subscription KPI snapshot after the backend is live:

```bash
python3 scripts/subscription_kpi_report.py --stage prod
```

- Run a live auth smoke test against deployed `app_api` and optionally `llm_proxy`:

```bash
APP_API_BASE_URL=https://YOUR_APP_API \
LLM_PROXY_API_BASE_URL=https://YOUR_LLM_PROXY \
MIXROOM_TEST_EMAIL=test-user@example.com \
MIXROOM_TEST_PASSWORD=... \
python3 scripts/live_auth_smoke.py
```

This checks sign-in, `GET /v1/users/me`, refresh-token rotation, stale-token rejection after refresh, and sign-out invalidation. If `LLM_PROXY_API_BASE_URL` is set, it also checks `GET /v1/llm/limits` with the same stale-token and sign-out expectations.

## Required environment and secrets

Environment variables (set by template and per-stage overrides):

- `BILLING_EVENTS_TABLE`
- `SUBSCRIPTIONS_TABLE`
- `ENTITLEMENTS_TABLE`
- `USERS_TABLE`
- `USERNAME_CLAIMS_TABLE`
- `CATALOG_MAPPINGS_TABLE`
- `FEATURE_FLAGS_TABLE`
- `COLLABORATION_TABLE`
- `CUSTOMER_LINKS_TABLE`
- `PURCHASE_TOKENS_TABLE`
- `RECONCILIATION_JOBS_TABLE`
- `PROJECTION_QUEUE_URL`
- `CLOUD_PROJECT_DOCUMENTS_BUCKET`
- `CLOUD_PROJECT_PUBLIC_LINK_BASE_URL` — optional verified HTTPS website origin;
  empty preserves existing API-hosted project URLs. Configure only after the
  website handoff routes are deployed and verified. This changes public link
  presentation, not API routing or project authorization.
- `PRODUCER_TRAINING_BUCKET`
- `PRODUCER_TRAINING_SESSIONS_TABLE`
- `AWS_REGION`

Provider secrets should be stored as SSM Parameter Store `SecureString`
parameters and read by handlers. Secrets Manager ARN parameters are kept as
legacy fallback inputs only during migration:

- Apple App Store receipt shared secret
- Google Play developer service account keys
- Paddle webhook secret/API key
- Toss webhook secret/API key

### Slack payment notifications

Create a Slack incoming webhook for `#product-pulse`, then store its URL without
putting it in source control:

```bash
aws ssm put-parameter \
  --region ap-northeast-2 \
  --name /mixroom/prod/slack/payment-webhook \
  --type SecureString \
  --value 'https://hooks.slack.com/services/...' \
  --overwrite
```

Deploy the isolated notification stack with `slack_notifications.template.yaml`.
It subscribes to the existing billing-success SNS topic without changing the
main application stack. Notifications run asynchronously after the verified
billing event has updated subscription state. Slack delivery failures therefore
retry independently and never fail or delay a customer's payment.

```bash
sam build \
  --template-file slack_notifications.template.yaml \
  --build-dir .aws-sam/slack-build
sam deploy \
  --template-file .aws-sam/slack-build/template.yaml \
  --config-file slack_notifications.samconfig.toml \
  --config-env prod
```

Apple signed-data root certificates are public trust material, so store them as
a plain SSM `String` parameter or another non-secret config asset, not as a
Secrets Manager secret.

## Notes

- RevenueCat is optional now. This backend replaces the core Apple/Google subscription verification, webhook, entitlement, and restore flow as long as AWS and the store-side setup are completed correctly.
- `GET /v1/users/me` auto-creates or refreshes the app-level user row from verified Cognito claims.
- `PATCH /v1/users/me` updates app-profile fields like username and bio.
- `DELETE /v1/users/me` deletes Mixroom-side user/profile/link data, but intentionally refuses if the user still has an active paid subscription.
- `GET /v1/billing/catalog` is the source of truth for visible plans, products, offers, and support URLs. Plan codes are `free`, `starter`, `producer`, `studio`, `enterprise`, and `education`.
- `GET /v1/organizations/me`, `GET /v1/workspaces/me`, and `GET /v1/cloud-projects/me` expose the shared-workspace and cloud-project layer used by Studio, Enterprise, and Education plans.
- `GET|PUT /v1/cloud-projects/{project_id}` adds a minimal authenticated cloud-project document rail with optimistic locking via `expected_revision`.
- The admin billing endpoints are the intended control plane for plan configuration, manual contract activation, org seats, workspaces, and cloud-project metadata.
- Username uniqueness is enforced server-side with a dedicated case-insensitive username-claim table.
- Mobile policy is supported by design: no external checkout requirement on iOS/Android clients.
- Apple purchases are verified through signed transaction JWS or legacy receipt fallback.
- Google purchases are verified against the Play Developer API.
- Apple server notifications and Google RTDN are intended to be the canonical renewal/refund/revoke sources once configured.
- Team-plan cloud projects are intentionally split from telemetry. Use `COLLABORATION_TABLE` for authoritative org/workspace/project metadata and `CLOUD_PROJECT_DOCUMENTS_BUCKET` for project document blobs. Set `CloudProjectStorageProvider=r2` plus the R2 account/key parameters when heavy cloud-project storage should use Cloudflare R2 instead of the retained AWS S3 fallback bucket. New bundle records use `storage_mode=blob_mixroom` and `storage_provider=r2|s3`; legacy `storage_mode=s3_mixroom` remains readable for backward compatibility. The client API contract remains signed-upload/signed-download based.
- The backend now verifies Cognito JWTs itself when API Gateway authorizers are not present.
- Event projector is deterministic and idempotent; stale revisions do not overwrite newer entitlement snapshots.

## Reporting Approach

- For now, Mixroom will use the native dashboards manually instead of a paid analytics aggregator.
- Subscription and revenue review should come from:
  - App Store Connect
  - Google Play Console
  - Paddle dashboard, if web billing is added later
  - Toss dashboard, if KR web billing is added later
- Mixroom's own AWS subscription data is useful for product-state reporting such as active entitlements, restores, cancels, refunds, and churn signals.
- For finance/accounting, always treat Apple/Google/Paddle/Toss payout reports as the source of truth, not the analytics dashboard.

## Production setup

See [SETUP_CHECKLIST.md](./SETUP_CHECKLIST.md) for the required AWS, App Store Connect, and Google Play Console configuration.

## Shared-family increment (2026-10-13)

Family-aware publication supports explicit create_member sessions with zero extra Owner slots, required-Frozen preparation inventory, verified group/member discovery and conditional tombstone deletion. See docs/engineering/cloud_project_sharing_app_api.md and cloud_project_rollback.md for contracts, bounded transactions and protected rollback floors. Entry switches default to disabled; the authorized October 14 real-account setup is recorded in cloud_project_compatibility.md.

Genuinely new native account creation conditionally writes its account and empty
ready cloud-owner ledger in one transaction. Existing/migrated accounts retain
their accounting; they require explicit guarded operator reconciliation after
all personal-cloud writers are accounting-aware. Never zero-seed an existing
identity or reconcile by scanning in a public request. Scheduled cloud tasks use
conditional `State` properties, preserving disabled settings through SAM's
transformation; do not use an intrinsic-valued boolean `Enabled` property.

Real-account rollout readiness is recorded in
[`cloud_project_compatibility.md`](../../docs/engineering/cloud_project_compatibility.md).
The deployed API currently serves the legacy cloud contract. The read-only
baseline confirms retained routes/table identities, and actual old initialization
followed by new completion passes against DynamoDB Local. Review the cloud-only
candidate and existing parameter preservation before deployment; a full current
template update also contains unrelated Producer Training resources. Local SAM
build/lint is not a live IAM/storage or released-client compatibility result.

From the repository root, use the existing SAM/OpenAPI validation Python
environment (with PyYAML) for the fast deployed-contract checks:

```bash
python -m unittest discover -s tool/test -p cloud_rollout_contract_test.py
```

The sanitized fixture contains route bindings, resource types and table schema
metadata, not live user data or credentials. Update that baseline only after an
intentional compatibility-contract change is reviewed.

## Project comments: backend create/read foundation (PRO-11)

`CloudProjectCommentsEnabled` defaults to `true` and the deployed production
parameter is enabled as of 2026-10-18. Ordinary clients need no build opt-in.
Earlier default-off milestone notes below are historical.
The separate
`CloudProjectCommentsFunction` receives `PROJECT_COMMENTS_TABLE` and serves:

- `GET /v1/cloud-projects/{project_id}/comments?limit=50&cursor=...`
- `POST /v1/cloud-projects/{project_id}/comments/operations`

The backend supports `create_thread`, `add_reply`, `set_resolved`,
`edit_message`, `delete_message`, `delete_thread`, `import_thread`, `import_reply`
and snapshot reads. Parent-cleanup integration, client
outboxes, AI, translation and consent-aware training events are implemented.
[Current activation and verification](../../docs/engineering/evidence/pro11_viewer_readiness_20261018/README.md)
records the live Owner/Viewer/team and ordinary-build boundaries. Existing music, grant,
upload and project-quota records are read/conditioned, never changed by comments.
Only comments and the existing request-rate-limit table are writable by this
function. An additive CORS allow-header supports authenticated View links.

Use the existing app bearer. The service rechecks active account/session and
actual project access. Personal owners use their immutable cloud project ID;
personal groups/Frozen members use the group's retained Original ID; workspace
projects use their immutable project ID and existing organization/workspace/
membership/privacy rules. Read-authorized Viewers and Editors can post without
gaining music-write rights. Workspace ownership retains the existing read
exception outside Education; Education requires active membership. Pass existing
`X-Mixroom-Share-Token` only for an authenticated View link. A link is never an
account or music-write credential. Revocation, reset, expiry and parent deletion
block later operations, including historical receipt recovery.

Example create body (each ID must be a lowercase UUID;
reuse the exact operation ID and logical payload after an uncertain response):

```json
{
  "operation_id": "31cc4076-856f-41cd-bd81-bcf939409a4e",
  "type": "create_thread",
  "thread_id": "61c86c73-a316-4f17-ae4e-27dde6ed39cc",
  "message_id": "015d7929-2193-40bf-886c-d2d393acb934",
  "text": "Make the drums hit harder.",
  "original_language": "en",
  "created_at_utc": "2026-10-16T00:00:00.000Z",
  "anchor": {
    "type": "clip",
    "clipRef": "drums-1",
    "sourcePosition": {"unit": "microseconds", "value": 1500000}
  },
  "creation_context": {
    "timeUs": 1500000,
    "clipRef": "drums-1",
    "tempo": 120,
    "meterNumerator": 4,
    "meterDenominator": 4,
    "musicDigest": "original-music-digest",
    "facts": {"gainDb": -3}
  }
}
```

The server stamps actor, verified display snapshot, member, entity versions and
server time; client creation time is normalized to UTC. Original anchor and
musical context are preserved as caller observations, not trusted authority.
Clip context must name the anchored clip; timeline context must match its time
and lane and omit a clip reference. Optional language identifiers must be
nonempty and contain no surrounding whitespace or control characters.
Bodies are bounded JSON strings within separate thread/message items so finite
musical numbers retain their portable JSON representation. The `document_key` /
`entity_key` base table has `HEAD`, `THREAD#id#0`, `THREAD#id#1#messageId`,
`MESSAGE#messageId` uniqueness guards and actor-scoped hashed `OP#...` receipts.
No indexes, streams, subscriptions or TTL are needed. Receipts contain original
acknowledgement IDs/versions, not duplicate deleted bodies. A create writes all
five records with current authorization conditions atomically. HEAD contention retries
internally; entity collisions and changed operation payloads return 409.

GET returns a deterministic document UUID, revision, supported operations,
ordered thread/message `entries` and a signed `next_cursor`. The limit counts
storage entries, so a thread can span pages. Cursors bind account, session,
requested member, access snapshot and revision. Readers must finish all pages
at one revision before installing a new snapshot, restart on 409, and retain
their complete older cache on failure. Inaccessible-member bodies are filtered
on every page, including pages beginning with a message. Reads and responses
are private/no-store. Stored author snapshots stay immutable; unavailable
profiles are redacted to a safe fallback. No emails, account records, object
keys or tokens are returned in author summaries or logged with comment text.
Deleted-parent projections also mark redacted messages deleted, keeping empty
message bodies valid for the portable model. The [focused contract review](../../docs/engineering/evidence/pro11_backend_review_20261016/README.md)
records before/after regressions and actual Dart acceptance for these cases.

Bounds match the local portable model: 4,000 scalars / 16 KiB UTF-8 per message,
32 KiB original context, 8 MiB logical document, 1,000 threads / 10,000 messages,
64 KiB requests and JSON depth 16. Logical capacity reserves any extra bytes
needed for unavailable-author fallback. Capacity errors preserve existing data;
future schemas or unexpected ownership/scope bindings fail closed without reset.
Missing current photos use normal avatar fallback; signed photo delivery remains
part of the later avatar integration.

Run `test_project_comments.py`, the loopback-only
`tests/integration/test_project_comments_dynamodb.py` with
`CLOUD_UPLOAD_DYNAMODB_ENDPOINT`, and
`tool/test/project_comments_backend_contract_test.py`. See the
[create/read acceptance evidence](../../docs/engineering/evidence/pro11_backend_create_read_20261016/README.md)
for exact commands, client-format validation, sharing regressions and the
separately reproduced existing billing-test failure. No deployment is part of
this increment.

### Replies and resolve/reopen

The same operations route accepts these additional typed requests:

```json
{
  "operation_id": "0f80d052-9e9d-491a-a442-20a7696df294",
  "type": "add_reply",
  "thread_id": "61c86c73-a316-4f17-ae4e-27dde6ed39cc",
  "message_id": "d18d52d5-7567-4b5d-b5cb-eb09dd21ea85",
  "text": "The drums sound better now.",
  "original_language": "en"
}
```

```json
{
  "operation_id": "6e09a054-fab2-4a4a-be69-c0d7cf59a44e",
  "type": "set_resolved",
  "thread_id": "61c86c73-a316-4f17-ae4e-27dde6ed39cc",
  "expected_thread_version": 1,
  "resolved": true
}
```

Replies accept the same optional original timestamp/language and message bounds
as roots, without client-supplied anchor/context/attribution. They require an open,
undeleted parent. The retained root key is `THREAD#id#1#messageId`; replies use
`THREAD#id#2#<16-digit-commit-revision>#messageId`, so root-first and commit order
survive arbitrary UUIDs, older offline timestamps and page boundaries. A reply
conditions the parent and writes HEAD, message, identity guard and receipt in one
transaction. It does not advance the thread's status version.
Identity guards retain the exact message key for future point reads by message ID;
the original root key remains derivable for older guards.

All read-authorized commenters can resolve/reopen, including Viewers and ordinary
workspace members. A real transition increments the thread version and sets or
removes server-owned `resolvedBy` / `resolvedAtUtc`; anchor/context and messages
stay unchanged. A matching-version same-state request preserves attribution and
thread version while committing a durable receipt and document revision. Stale
versions return `COMMENT_VERSION_CONFLICT`. Resolve/reopen counts its actual
metadata byte change toward document capacity, without consuming a message slot.

Both the route member and the actual parent member must remain authorized. Their
distinct project checks and shared account/session/group checks participate in
the transaction. IAM adds only comment-table `ConditionCheckItem` for the reply's
parent guard; source-write permissions remain unchanged. Snapshot capabilities
advertise `canResolveThread` and the supported operation names.

Receipts retain affected entry keys and original acknowledgement versions, not
copied bodies. Replay returns current affected entries, so retrying an old resolve
cannot reapply it after a reopen. Original create receipts without the new entry
keys still recover. Resolution responses contain thread metadata only; create and
reply responses contain the parent and the affected message. Clients must merge
entries by entity version and must not reconstruct current status from an older
acknowledgement. No complete discussion refresh occurs in a mutation response.

Run the existing foundation suite plus
`tests/integration/test_project_comment_threads_dynamodb.py`. The
[reply/resolution acceptance evidence](../../docs/engineering/evidence/pro11_replies_resolve_20261016/README.md)
includes race regressions, actual portable snapshots and unchanged sharing
replays. No client/UI wiring, visual redesign, deployment or activation is included.

### Moving comment attachments

`move_thread` requires `thread_id`, `expected_thread_version`, `location_anchor`
and an operation UUID. Only the live root's verified author can move it, matching
message editing permissions. The conditional transaction advances the thread
version and supports durable receipt replay. The optional `locationAnchor` stores
the current attachment while `anchor` and `creationContext` retain the original
location and musical facts. History imports preserve this field. Clients enable
moving only when the server advertises `canMoveThread` and `move_thread`.

### Editing and deletion

The same gated route now accepts `edit_message` and `delete_message` with
`message_id`, `thread_id`, operation UUID and `expected_message_version`.
Editing additionally requires replacement `text`; optional `original_language`
updates the language, while omission preserves it (`und` means unknown). Only
the author of a `serverVerified` message may edit it, including in a resolved
thread. An owner or existing authorized workspace owner/admin/manager may delete
another message, but cannot rewrite it. Historical/imported attribution grants
neither editing nor own-message deletion rights.

An edit advances only the message version and stamps `editedAtUtc`; creation,
author, anchor and original musical context remain intact. Message deletion
clears its stored body and retains IDs/version/timestamps. Deleting a root with
surviving replies leaves its placeholder and anchor. Deleting the last surviving
message atomically tombstones the empty parent and advances its version. A
strongly consistent, paginated sibling query stops at the first live message;
the HEAD transaction condition prevents a racing reply/deletion from making its
empty result stale. No unbounded write transaction or new counter is needed.

`delete_thread` requires `thread_id`, `expected_thread_version` and an operation
UUID, and is restricted to current moderators. It tombstones the parent without
rewriting every reply. All subsequent fresh mutations are rejected. Reads and
receipt recovery redact every child body, including across page boundaries;
underlying children remain retained until the later lifecycle cleanup step.
Counts/identity guards retain tombstones and cannot be reused to reset limits.

Receipts keep the original acknowledgement and return current affected entities.
Recovery checks HEAD before/after reading those entities and retries if a change
races it, preventing stale pre-deletion bodies from being returned with a newer
parent state. Fresh responses use the same safe profile projection as reads.
Edits/deletes condition the affected message and parent plus existing current
ACLs, HEAD and receipt. Unrelated replies or edits to other messages do not
create message-version conflicts. New entities precharge a small deletion
timestamp/version reserve so deletion remains possible at the byte cap; older
pre-reserve fixture rows retain their original accounting and normal byte checks.

No IAM, table, dependency, app controller or UI change is needed. Run all three
comments DynamoDB suites, including `test_project_comment_changes_dynamodb`.
See [edit/delete acceptance](../../docs/engineering/evidence/pro11_edit_delete_20261016/README.md).

### Historical imports

The same operations route accepts owner-only `import_thread` / `import_reply`.
`canImportComments` means the actual source project record's owner, including
workspace projects; workspace moderation or a Viewer/Editor/link grant does not
grant import authority. Existing project/account/session/membership checks remain
transaction conditions. Each import contains one message, with the same UUID,
request/text/context limits, HEAD/capacity checks and durable retry semantics as
ordinary additions. No generic document replacement or bulk reply array exists.

Example root import (the IDs are stable across retries):

```json
{
  "operation_id": "8fedcf11-e20c-43ea-9ddb-0f7ed4453292",
  "type": "import_thread",
  "thread_id": "61c86c73-a316-4f17-ae4e-27dde6ed39cc",
  "message_id": "015d7929-2193-40bf-886c-d2d393acb934",
  "source_document_id": "54b48241-4497-47f5-9fb0-b84f8c1b58b4",
  "anchor": {"type": "timeline", "timeUs": 1500000},
  "creation_context": {
    "timeUs": 1500000, "tempo": 120, "meterNumerator": 4,
    "meterDenominator": 4, "musicDigest": "offline-music-v1", "facts": {}
  },
  "historical_thread": {"status": "open"},
  "historical_message": {
    "authorRef": "local-author-1",
    "authorDisplaySnapshot": {"displayName": "민수"},
    "originalText": "Make the drums clearer.",
    "createdAtUtc": "2026-10-15T09:00:00.000Z"
  }
}
```

Replies use `type: import_reply`, a new message/operation UUID and the same
`thread_id` / `source_document_id` / `historical_message`; omit root metadata,
anchor and context. The parent must already be imported from that source document.
A private parent binding enforces this; source UUIDs and origin labels grant no
access. Imports append absent IDs only; collisions, existing tombstones or another
source cannot be overwritten. Historical replies may append to a resolved parent,
without changing its current status/version/resolver. Ordinary replies still
require an open parent. Queue the root then replies in original order.

Historical author/display, text/language, creation/edit/deletion times, origin
labels, anchor/context and initial resolution state are preserved. Times normalize
to UTC. The server supplies version 1, `provenance: imported`, `importedBy`,
`importedAtUtc`, current `serverCreatedAtUtc`, actual member and canonical document.
Imported display supports bounded name/username text only; no live account/profile
lookup is made from an unverified author reference. Matching a real account ID
never grants author editing/deletion. Historical resolution has
`resolutionProvenance: imported`; later verified resolution stamps the current
actor/time and `serverVerified`, and reopening clears resolution attribution.

`historical_thread.locationUnavailable` is an optional strict boolean. It keeps
copied/rendered or other-member history readable without claiming the original
location is accessible in this member. The original anchor/context remain intact;
the marker grants no access or import authority. Omitted input retains the prior
behavior. Unknown fields still fail validation. This additive validation change
does not change the schema version or existing music routes.

Deleted message bodies are discarded before storage. A deleted historical root
can remain a placeholder in an open/resolved thread so later surviving historical
replies can append. A historically deleted parent imports its root tombstone only
and rejects later replies. New server deletions likewise block remaining imports;
replaying an old import recovers current redacted entities rather than resurrecting
its body or old status. Receipt recovery requires current read access and does
not submit history again. Historical imports are not training ingestion.

Target IDs retain the normal lowercase UUID contract. The later client integration
must preserve valid local UUIDs and stable outbox operation IDs; older noncanonical
local IDs require deterministic mapping with origin labels. Unknown/unsupported
import fields are rejected rather than silently discarded. No client conversion,
outbox, UI, IAM, table, dependency, cleanup or production activation is included.
Run `test_project_comment_imports_dynamodb` with the three existing comment suites.
See [import acceptance](../../docs/engineering/evidence/pro11_imports_20261016/README.md).

### Parent/account lifecycle cleanup (PRO-11)

The existing `CloudProjectMaintenanceFunction` also runs bounded discussion
cleanup. It uses `PROJECT_COMMENTS_TABLE` independently of the public comments
entry flag, so disabling posting does not strand deleted-project data. The
existing `CloudProjectMaintenanceEnabled` schedule remains the operator control;
this change does not enable that schedule or deploy anything.

Each successful comment mutation stamps the canonical source and family IDs on
its private HEAD. Strong parent reads and a cross-table conditional transaction
mark HEAD permanently deleted only when its project/family or workspace/organization
is absent or permanently deleted/purged, or a personal family's owner account is
removed/deleted. Missing source routing on older staged HEADs is retained until
an authorized mutation adds it. Read errors, unknown schema and scope/owner
rebinding preserve data for review.

A surviving personal family retains one discussion when its Original or another
member is removed. Invitation/link changes and membership removal/expiry do not
purge history. Team discussions are owned by the workspace lifecycle, so deleting
or changing the uploading user's account preserves them. Locked, suspended,
archived and `purge_pending` parents retain discussions until permanent purge.

Cleanup scans at most 1,000 table items and visits at most ten documents per
invocation. After a terminal HEAD is committed, up to four transactions of 90
records remove messages, anchors/context, identity guards and operation receipts.
The existing maintenance cursor retains unfinished partitions and resumes them
before further discovery. HEAD itself is retained without discussion text. Late
writes and same-ID source recreation cannot revive it; receipt expiry is not
introduced for live documents. Physical removal is asynchronous and may require
multiple scheduled invocations. Parent restoration before the terminal transaction
wins its condition check and preserves the whole discussion. No music, quota,
access-grant, account or object-storage writer changes are involved.

See [lifecycle acceptance](../../docs/engineering/evidence/pro11_lifecycle_20261016/README.md).
App cloud integration, assistance, capture/privacy acceptance and end-to-end
release checks remain pending; `CloudProjectCommentsEnabled` stays default off.

The lifecycle follow-up review handles byte-limited DynamoDB pages independently
of the item count and checks whether records actually remain before retaining a
purge checkpoint. A pending document with a permanent schema/binding problem is
preserved and logged without blocking later discovery. An unbound, unpublished
sharing-preparation placeholder does not extend a deleted private project's
lifetime; actual bound/published Original/Frozen families keep their protections.
See [review regressions](../../docs/engineering/evidence/pro11_lifecycle_review_20261016/README.md).

### PRO-11 client read binding — 2026-10-16

Successful comment snapshot pages now include required `project_binding`: the
current authenticated account, requested project, canonical project, scope, and
authorized owner or workspace/organization, plus group when shared. This is
resolved by the existing comment access layer; it is never copied from a client
body. Empty snapshots carry the same binding. The addition changes no grants,
operations, music writes or resources. Deploy this contract before enabling the
new read client; both comments feature flags remain off by default.

### Optional comment capture and current author profiles

`POST /v1/telemetry/comment-events` accepts one strict schema-1 event (64 KiB max).
It requires device consent plus the current authenticated author's explicit
`comment_training_enabled: true` and enabled analytics. Existing accounts default
off. Only eligible own creation/reply/edit text is accepted; foreign/imported text,
private generated output, drafts, profiles and audio are excluded. AI/apply/Undo
events carry bounded request/operation/transaction joins, never executable commands.
Project references and provenance are client-reported context, not access grants.

The existing encrypted telemetry bucket stores conditional, deterministic
`comment-events/v1/user=<hash>/<event-id>.json.gz` objects. Duplicate acknowledgements
are idempotent; changed content under an old ID is rejected. Account deletion
fences in-flight writes with an empty deletion marker and removes captured objects.
Future dataset readers must honor that marker; no new model-training pipeline is
introduced here. Recursive broad snapshot/producer sanitizers exclude nested
discussion, translation and private-assistance fields.

Authenticated comment reads include optional `author_profiles` presentation.
Current name/photo/access labels are separate from portable history/capabilities;
only verified author references are hydrated. Photo signing failures use fallback
faces. S3 reads are restricted to `profile-avatars/users/*`. R2 signing overrides
the global upload credential with the existing download-only SSM/Secrets Manager
configuration; the comments function cannot read the writer secret. Missing
read-only credentials retain fallback faces. No deployment or
cloud-comments activation is performed by this increment.

### Authorized live rollout — 2026-10-17

The comments and consent-aware capture backend is deployed additively. Existing
music/sharing/upload/download handlers remain unchanged. All 97 previous API paths
and 211 HTTP methods (including OPTIONS), existing storage resources and schedules
retain their definitions. Comments retain their default-off source/rollout gate;
activation during synthetic-account acceptance is recorded separately.

[Live evidence and cleanup/release boundaries](../../docs/engineering/evidence/pro11_live_acceptance_20261017/README.md)
include actual two-user concurrency, workspace/Viewer permissions, conditional
S3 capture, avatar hydration and unchanged old-source music consumers. Team author
labels use a base organization read rather than a seat-summary query, preserving
the comments role's narrow permissions. Users omits two irrelevant webhook-only
Google PubSub environment keys to stay within Lambda's existing 4 KiB limit;
webhook/global configuration is retained.


## Workspace sharing (PRO-214)

Studio/Education sharing extends the existing group, grant, publication and
authenticated download protocols. Modern discovery opts in with
`include_workspace=true`; older consumers retain Personal-only grouped results.
`POST /v1/cloud-projects/{project_id}/prepare-sharing` lets authorized workspace
administrators prepare the unchanged accepted snapshot without a client PUT
credential or music-edit permission. Workspace grants require current active
membership and lifecycle authorization; public links/external recipients and
access requests remain unsupported.

Update the existing Share gateway's manifest whitelist and workspace accounting
writers with the updated SAM routes/IAM before client rollout. Workspace counters/fences live
in CollaborationTable and must not receive accounting-unaware writers after
activation. See the engineering sharing, compatibility and rollback documents.
No deployment or live-data migration was performed for this change.
