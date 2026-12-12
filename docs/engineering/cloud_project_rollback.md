# Cloud project deployment and rollback

Owner: Release Engineering
Status: Current backend alignment deployed; focused Mac acceptance passed; release gates remain open
Last reviewed: 2026-10-16
Update trigger: Revalidate for every cloud schema, writer, receipt, permission, accounting, maintenance, gateway or app increment.

Rollback preserves committed user data. It stops new feature work and restores a
compatible executable; it does not reverse successful saves. Keep additive
schemas, published objects, groups, grants, receipts and downloaded local work.
Do not automatically group projects or introduce destructive migrations.

Current package/IAM and preserved enabled email scheduling are recorded in
[backend alignment](evidence/pro117_backend_alignment_20261015/README.md).
[Acceptance closeout](evidence/pro117_acceptance_closeout_20261015/README.md)
records current app artifacts and blocked released-binary/simulator-audio gates.
The dated inventories below are historical floors, not instructions to disable
currently enabled sending or restore older incompatible accounting readers.

The October 14 real-account setup uses runtime ZIP SHA-256
`709af0cde5efa4742302ee33278723eb634c327b034ebf2d9e914fee91436867`, retained
in the existing SAM artifact bucket under its content-hash key. Keep the stable
share-link signing key, gateway service key and read-only R2 credential in SSM.
The deployment token is Worker-scoped and must not be added to backend roles.
Preserve reconciled ledgers and the new account-birth transaction; restoring
older accounting-unaware writers requires the existing invalidation/reconciliation
procedure. At that initial setup the email rule was disabled; explicit conditional `State` must survive
SAM transformation. Backend template defaults stay disabled, while deployed parameters and the
dedicated gateway are enabled. Normal client defaults now include sharing; the
dated disabled-client notes below are historical pre-activation evidence. Recorded deployed templates,
change sets, previous disabled Worker versions and hashes are retained in
`/private/tmp/pro117-real-account-readiness-rxdNWJ`.

## Supported baseline

Once an Editor publication exists, the historical Owner-only artifacts below
are insufficient rollback targets. Use the Editor-aware protected source floor
documented at the end of this runbook; deployed/packaged artifact validation is
still an activation gate.

The locally tested backend source version is
`cloud-owner-download-rollback-2026-10-09`, SHA-256
`3f070e0d65039ded86f00cb89f71d186b589ca5d167710a2cafd8b02ccf922c8`.
The deterministic archive contains all 77 runtime Python sources sorted by path,
followed by `template.yaml`, `openapi.yaml` and `requirements.txt`. Archive
tar metadata is fixed (mode 0644, timestamp/UID/GID zero), and gzip has timestamp
zero and no filename. It was extracted to a fresh directory and tested against
retained DynamoDB Local records. The archive was created locally at
`/private/tmp/mixroom-sharing-review/cloud-owner-download-rollback-2026-10-09.tar.gz`.

The cloud source is now isolated on `pro-117-shared-cloud-projects`, based on
main `da697314`. That pre-feature main commit alone is **not** this rollback
version. Before any deployment, commit the reviewed foundation, retain this
source archive and the immutable built/SAM-packaged release artifacts in durable
release storage, and record their hashes. A temporary local archive is not a
production release store. Verify the retained archive with:

```bash
shasum -a 256 "$ROLLBACK_SOURCE_ARCHIVE"
```

Any supported version serving grouped records must keep group/permission write
guards, revision conditions, publication references and durable winning receipts.
A backend predating those protections is not a supported rollback target. Keep
the publication/accounting-aware foundation when rolling back a later feature.
Rehearse its retained built artifacts before declaring a deployed version safe;
the local tests do not establish live IAM/provider or CloudFormation behavior.

## Record before release

Record the app build/flags, backend commit and source/package hashes, Lambda
artifact versions, Worker version/configuration, stack and maintenance rule,
complete SAM parameters and Lambda environment, storage routing, secret
references, and affected owner IDs. Keep secrets in existing secret stores; do
not put values in release notes or logs. Preserve the same tables/buckets and
resource identities. Retain DynamoDB deletion protection, point-in-time recovery,
CloudFormation retention policies and published-object protection.

Normal app builds include sharing and the verified public HTTPS routes. Optional
explicit false client overrides remain for protected-cache/recovery verification;
server controls can stop installed apps without shipping another build. The native
runner restores normal defaults unless `OWNER_NATIVE_RESTORE_DEFINES` selects an
explicit compatible profile. The deployment profile is no longer required for
ordinary app builds. Backend
`CloudProjectAuthenticatedDownloadsEnabled` and Worker `DOWNLOADS_ENABLED` are
independent switches; maintenance uses `CloudProjectMaintenanceEnabled`.

Deployment order is all publication/accounting-aware writers, explicit owner
reconciliation, disabled authorization handler, disabled Worker and service
secrets/allowlists, controlled provider/IAM verification, then separately
approved entry-point enablement. App upload sessions and sharing remain gated.

## Disable and restore

These are operational commands for a separately approved deployment. None was
executed as part of the local increment. Variables refer to recorded artifacts
and configurations, not reconstructed defaults.

1. Pause every internal publication caller. Disable sharing, the Worker and backend
   download entry points and the maintenance schedule first. Restore the recorded
   disabled Worker version (it must have `DOWNLOADS_ENABLED=false`) and set the
   authorization Lambda's full recorded environment with the backend switch
   false. The environment file must preserve every unrelated variable.

   ```bash
   npx wrangler versions deploy "$DISABLED_WORKER_VERSION@100%" --config "$RELEASE_WORKER_CONFIG"
   aws lambda update-function-configuration --function-name "$SHARING_FUNCTION" --environment "file://$DISABLED_SHARING_ENVIRONMENT_JSON"
   aws lambda wait function-updated --function-name "$SHARING_FUNCTION"
   aws lambda update-function-configuration --function-name "$DOWNLOAD_AUTH_FUNCTION" --environment "file://$DISABLED_AUTH_ENVIRONMENT_JSON"
   aws lambda wait function-updated --function-name "$DOWNLOAD_AUTH_FUNCTION"
   aws events disable-rule --name "$MAINTENANCE_RULE"
   ```

   Persist these disabled values in the full SAM release configuration too.
   An already-authorized stream may finish. A disabled entry point must deny all
   later manifests, GETs and resumes; test this with an already-installed app.

2. Establish authoritative outcomes of in-flight saves using strongly consistent
   session/receipt reads. Completed receipts keep their winning results. Leave
   pending reservations and uncertain candidates intact until normal completion
   or conditional abort/expiry establishes the outcome. A timeout is not an
   instruction to delete an object or release capacity.

3. If accounting-unaware personal writers must resume, invalidate affected
   owner ledgers **before** starting them. This exception still requires a
   compatibility-aware backend retaining all grouped-write guards. Run the
   existing internal operation in the approved maintenance role with recorded
   owners; there is no public endpoint or bootstrap request:

   ```python
   from common.collaboration_repository import CollaborationRepository
   repository = CollaborationRepository()
   for owner_id in affected_owner_ids:
       repository.invalidate_cloud_project_owner_quota(owner_id)
   ```

   Invalidation changes readiness/version, preserving usage, reservations,
   sources and receipts. Pending internal publication stays blocked until ready
   accounting is restored. Never restore the pre-guard legacy backend.

4. Restore the supported packaged backend with disabled switches and the full
   saved configuration. Create and review the change set before execution;
   reject table/bucket replacement or deletion and removal of protection.

   ```bash
   sam deploy --template-file "$ROLLBACK_PACKAGED_TEMPLATE" --config-file "$RELEASE_SAM_CONFIG" --config-env rollback --no-execute-changeset
   aws cloudformation describe-change-set --stack-name "$CLOUD_STACK" --change-set-name "$REVIEWED_CHANGE_SET"
   aws cloudformation execute-change-set --stack-name "$CLOUD_STACK" --change-set-name "$REVIEWED_CHANGE_SET"
   aws cloudformation wait stack-update-complete --stack-name "$CLOUD_STACK"
   ```

   Keep tables, buckets, secrets and receipt records. Backup restoration is
   separate disaster recovery; it would otherwise discard newer committed work.

## Verify and re-enable

Verify grouped legacy writes/deletion are still rejected with the update message;
legacy personal/workspace requests still work; winning receipts remain readable
and repeat completion returns the original result; reservations are retained;
and local owner caches still open/edit/copy/export while downloads are disabled.
No operation may silently detach or republish a grouped cache through legacy APIs.

Restore accounting-aware writers **everywhere**, then reconcile all affected
owners through `reconcile_cloud_project_owner_quota(owner_id)`. Reconciliation
is version-guarded; retry contention without clearing reservations or changing
the caller's revision. Confirm ready accounting and expected counts/bytes before
resuming internal publication. Reconcile after any period with older writers,
even if a ledger appeared ready before rollback.

Prepare a forward release configuration from the recorded settings with the
reviewed enable switches. Apply it through the same change-set process; deploy
the tested enabled Worker version and validate controlled manifests, checksums,
newer-publication pinning and revoked-session denial. Re-enable maintenance only
after its separate cleanup checks. Record the resulting artifact/configuration
versions and owner reconciliation results. Public activation requires the live
provider/IAM, native playback and released-app checks below.

For General MIDI archives, disabling experiment creation preserves existing
archives for reading and compatible-copy export. Keep advanced canonical cloud
publication disabled until every server write path rejects incompatible
clients and the oldest supported installed writers pass acceptance. Project
archives and original source bytes travel with the suitable portable copy.
[General MIDI acceptance](midi-production/IMPLEMENTATION_STATUS.md#concurrent-writers-and-release-packaging)

## Local evidence and limits

The owner Dart → real Worker → actual DynamoDB journey disables downloads,
restores a fresh compatible repository against populated records, re-enables
downloads and denies a revoked app session while preserving the local cache.
Two DynamoDB rollback tests retain completed and pending operations, invalidate
ledgers, accept compatible legacy work, reconcile and finish publication without
losing earlier winning objects. The retained source archive passes 185 focused
cloud tests and all 22 DynamoDB Local plus two S3/R2 SDK adapter checks. Its wider
App API suite passes 602/603; the known Toss checkout failure remains 404 vs 200.

The opt-in native macOS owner harness additionally disables delivery while the
same app is running, preserves and edits its local cache, restores a compatible
repository against retained records, re-enables downloads, and tests a
client-disabled cache without cached entitlement/listing information. Revoking
the fixture session denies subsequent downloads before any object fetch. It
uses the production Projects/import/editor path and actual JUCE playback. See
the [native verification commands and evidence](testing_debugging_playbook.md#native-macos-owner-verification).

The completed 2026-10-09 native run passes server disable/compatible
restore/re-enable and client disable without losing local edits or associations.
It records 18 verified downloads and restores the ordinary disabled macOS debug
build successfully. The run's `checks.json`, `report.json`, screenshots and
`runner-result.json` are retained at the evidence location in the playbook.

These are local compatibility rehearsals. They do not deploy or prove live
provider/IAM, CloudFormation, audible listening, installed third-party plugins,
other platforms, released-app compatibility or public sharing. Each later
increment must repeat these checks with its populated records and retained
supported rollback artifacts before deployment. The native fixture's fresh
repository restoration supplements the retained-source rollback tests; it does
not constitute a deployed artifact rollback.


## Viewer-safe app rollback prerequisite

The central DAW policy is additive and Viewer entry is disabled by default with
`CLOUD_PROJECT_VIEW_MODE_ENABLED=false`. Turning entry off must never change an
already-established Viewer context into local/Owner access. Its source writes,
undo actions, interactive plugin windows and recording remain denied. Committed
independent copies and Owner caches remain editable and are not removed by rollback.

Before enabling actual recipient opening, retain and verify a packaged app artifact
that enforces the same Viewer policy at native mutation and persistence boundaries.
An older unrestricted editor is not a supported rollback artifact for Viewer caches.
Record that artifact hash/build flags with the backend/Worker versions. Continue
using the server-first disable procedure above for already-installed apps; build
flags supplement it. Do not strip cache associations or delete local work to make
an older build usable. No migration or rollback framework is introduced.

The isolated native Viewer fixture uses populated backend records, disables and
restores delivery while the Viewer remains open, and verifies unchanged source
files and retained independent copies. The unit policy suite verifies that entry
being disabled cannot confer edit permission and that session replacement denies
pending writes/copies. Public Viewer activation and released-app compatibility
remain separate gates.

The 2026-10-09 read-only verification passes both full native journeys and
restores the ordinary disabled debug artifact after each. Viewer delivery
disable/compatible restore/re-enable retains populated records; session loss
blocks a late copy; all 12 source entries, including recovery/undo/version
records, compare identically after playback, denied edits, export and copying.
Canonical and rendered independent copies remain editable at 126 BPM on reopen.
The policy suite separately proves default-disabled entry does not confer edit
permission. See the testing playbook's read-only foundation results and retained
evidence paths. These local rehearsals do not establish a packaged Viewer-safe
rollback release or authorize Viewer activation.


The post-separation native rerun passes on 2026-10-10 from primary PRO-117 commit
`065e8273`, after cleanup of obsolete verification caches. Owner and Viewer
runners both restore the ordinary disabled debug artifact successfully. The
retained-record delivery disable/restore cases, session-loss denial, unchanged
12-entry Viewer source comparison and editable independent copies pass again.
See the testing playbook's safe-cleanup section for evidence paths, measurements
and repeat commands. This closes the local disk-capacity verification blocker;
a packaged Viewer-safe rollback release and deployment gates remain separate.

## Managed recipient-cache rollback boundary

A supported recipient app rollback must recognize
`.shared_cloud_cache_v1/<account-hash>/<project>/` and require the external verified
Viewer registry/context on every opening/export/initial-action route. This guard
remains active when authenticated downloads or Viewer entry are disabled. An
unrestricted editor is not a supported rollback target for managed caches. Older
flat readers skip the container, rather than advertising its nested caches as
ordinary editable projects. Preserve all registry/current/pending records and
source files; do not detach or rewrite a cache to enable an older editor.

Continue server-first disable of delivery, maintenance and new publication. Already
installed apps must fail safely at those backend boundaries; build switches are
supplemental. Preserve pending reservations, uncertain candidates, winning receipts
and committed local imports. Restore the protected accounting/publication-aware
backend; invalidate/reconcile ledgers around any accounting-unaware writer rollback
as above. Retained downloaded bytes can be explicitly reopened read-only by the
matching account; a revoked grant authorizes no further transfer. Independent
copies and ordinary Owner/workspace/local projects retain their usual behavior.

Locally recorded source versions (not deployed release artifacts):

- App: `pro117-verified-viewer-2026-10-10`, source base `5f63eeb09cb93a25fe3ab879e545e2d11ce8d241` plus this reviewed increment; deterministic archive SHA-256 `4e7814cd26ba12c7c638b32cb780cb24d9023a9b2842b6bba5851bf8969f6d4d`.
- Backend: `cloud-owner-download-rollback-2026-10-09`, SHA-256 `3f070e0d65039ded86f00cb89f71d186b589ca5d167710a2cafd8b02ccf922c8`. Regenerated runtime archive matches the previously tested protected version byte-for-byte; no production Python or infrastructure change.
- Source archives and per-app-file hashes: `/private/tmp/pro117-viewer-evidence-s05033ck/`. Retain immutable packaged releases and these hashes in durable release storage before activation; temporary evidence is not a deployed rollback artifact.

Verify source archives with `shasum -a 256 protected-app.tar.gz protected-backend.tar.gz`.
The full native runner restores the ordinary disabled debug artifact after testing;
record its binary hash with the sanitized checks report. Re-enable only after
registry/pending-import recovery, Owner and Viewer native journeys, source retention,
current authorization and the existing live/released-app gates pass. No rollback
framework, data deletion, migration, deployment or public activation is introduced.

The 2026-10-10 final recipient run verifies populated-cache server disable,
compatible repository restore/re-enable, both client gates off and session/disposal
cancellation. Both earlier native foundations pass again. All three restore the
ordinary disabled debug artifact and complete owned-process cleanup. Pending,
committed and failed-removal bookkeeping recovery is covered by the real Dart
filesystem tests. The sanitized `checks.json` records the restored executable
hash, protected source versions and native evidence paths; the testing playbook
lists repeat commands. Live packaged/released-app rollback remains an activation
prerequisite rather than a claim from these local checks.

## Gated invitation rollback

`CloudProjectSharingEnabled=false` / `CLOUD_PROJECT_SHARING_ENABLED=false` gates
both new routes independently. Disable it server-side before restoring the
previous protected backend. Preserve the full recorded environment; do not omit
unrelated settings or rely on a new app build to stop installed clients.
The handler adds no migration, TTL, scheduler, Postmark secret or storage writes.
Retain versioned invitation receipts and pending/skipped email events indefinitely
alongside grants, publication receipts and reservations. A committed invitation
may finish during disabling; do not compensate or return its group to preparing.

The actual DynamoDB Local rollback test restores archive
`cloud-owner-download-rollback-2026-10-09` (SHA-256 above) into an isolated process
against populated active grants, pending email intents and a growth reservation.
It checks Viewer authorization, grouped legacy-write rejection, Owner completed
upload receipts and unchanged records. After returning to this increment, the
same invitation operation returns its durable result without another event and
the pending upload can complete. This rehearses source/data compatibility locally;
deployment-specific Lambda/IAM and packaged-release compatibility remain gates.

Re-enable the retained publication/accounting-aware writers first, reconcile any
invalidated ledgers, then verify authorized downloads and shared listing before
separately enabling sharing. Email delivery is still disabled/unimplemented here;
the next email increment must bind delivery to the grant's current invitation ID.
Restore/retry tests retain downloaded recipient caches and their read-only policy.
Independent copies and legacy Owner/workspace workflows remain usable.

New local backend source version: `cloud-viewer-invitations-2026-10-10`,
SHA-256 `702a497f8bd49f794b3d00925594881bd8c233b280613a69e78d3d74995bf0d7`,
at `/private/tmp/pro117-invitation-evidence-2tjjty0w/protected-backend.tar.gz`.
The deterministic format above includes 79 runtime Python files. The protected
app runtime archive remains byte-for-byte unchanged (`pro117-verified-viewer-2026-10-10`,
SHA-256 `4e7814cd26ba12c7c638b32cb780cb24d9023a9b2842b6bba5851bf8969f6d4d`).
This increment changes only backend behavior and controlled test fixtures.
Retain these sources and immutable packaged artifacts durably before release;
local source/data rehearsals do not claim a deployed rollback release.

The completed invitation increment reruns all three native journeys against
populated records/caches. Recipient sharing-and-delivery disable/restore/re-enable,
Owner legacy/local workflows, Viewer history/source protection and independently
editable copies pass. Every runner records completed native evidence, restores
the ordinary disabled debug build and cleans only owned resources. Final executable
SHA-256: `874353446e4011164e9eb475a9819707482f6a538e4d910e3a21d94d00fac230`.
Sanitized `checks.json` at `/private/tmp/pro117-invitation-evidence-2tjjty0w/`
records retained source artifacts and complete native paths. The earlier locked
run remains explicitly incomplete; host-runner checks now reject incomplete
reports even when Flutter exits zero. This closes the local verification gate,
while packaged/live rollback and public activation remain separate requirements.

## Viewer invitation UI rollback

This app increment leaves `CLOUD_PROJECT_SHARING_ENABLED`,
`CLOUD_PROJECT_AUTHENTICATED_DOWNLOADS_ENABLED`, and
`CLOUD_PROJECT_VIEW_MODE_ENABLED` false by default. It adds no production backend
route or migration. Follow the existing server-first procedure: disable sharing,
backend download authorization, Worker delivery, maintenance scheduling and
internal publication before restoring supported protected artifacts. Installed
clients can retain visible cards/panels; unavailable responses must not bypass
authorization or fall back to legacy storage. Closing/dismissing a pending panel
cancels its request, but cannot undo a committed grant.

Retain grants, invitation receipts, email intents, publication receipts,
reservations and protected caches. Invitation UUID attempts remain only in the
current Projects account/session memory; restarting the app does not replay or
send them in the background. Within that session, uncertain close/reopen/Retry
uses the same ID. A recorded retry confirms the original outcome rather than
restoring revoked access. Re-enable server routes only after controlled listing,
manifest authorization and invitation retry checks against retained records.
No Postmark sending is included.

Recipient cache recognition and trusted read-only reopening remain unconditional
with respect to entry flags. Explicit On Device opening for the matching account
and independent local copies stay usable when delivery/sharing is disabled.
An app predating those guards remains an unsupported rollback target. Restoring
older accounting writers still requires the existing ledger invalidation and
later reconciliation; this app increment does not change that requirement.

Local protected source version `cloud-viewer-ui-2026-10-10` is retained at
`/private/tmp/pro117-sharing-ui-evidence-i87gmlom/`:

- App runtime sources and the new invitation SVG, 243 entries:
  `protected-app.tar.gz`, SHA-256
  `d033150b2afff6a1ea2d2db31d7874860a04edf9ceb0b56b21f076c23900874e`.
- Shared Apple engine/bridge sources, including the reproduced shutdown-order fix:
  `protected-native.tar.gz`, SHA-256
  `08f4a72be9acc64cb521b02d908a12f13ef79adaa6237d8e8a3f2ff036f9ced7`.
- Backend source remains the protected invitation artifact
  `702a497f8bd49f794b3d00925594881bd8c233b280613a69e78d3d74995bf0d7` above;
  all captured backend source/configuration files match the increment baseline.

The native UI mode verifies populated caches/grants through server disable,
compatible backend restore/re-enable, revocation and account replacement. The
app tests verify disabled gates, missing/corrupt provenance, pending import
recovery and preserved cache protection; actual DynamoDB tests verify retained
receipts/reservations and backend restore/retry. `checks.json` records complete
native reports and the final ordinary disabled macOS executable hash. The runner
restores that build without installation, deployment or changes to user accounts,
project libraries or audio settings. Retain immutable packaged artifacts and
source evidence in durable release storage before activation: local source/data
rehearsals do not establish released-app or live-provider rollback compatibility.

All four final native reports complete with accepted native exit zero and
ordinary disabled-build exit zero. Both source comparison pairs in the final
invitation UI/recipient runs and the Viewer source/history comparison match.
The restored executable SHA-256 is
`a39938f6a23b36db684be197c19ed466ceb2d7af99cdb942d4ebf7f642f9c65f`.
The 741 app and required integration regressions pass, including flag-off cache
protection, retained populated backend rollback and receipt/retry behavior.
These local checks close this increment's rollback gate; immutable packaged
release/live-provider rehearsal remains required before activation.

## Owner access-management deployment and rollback

Create the additive group_entity_idx before deploying the compatible disabled
sharing backend, and wait for IndexStatus ACTIVE. Existing grants already carry
group_id/entity_id, so no application migration/backfill runs. Deploy the disabled
app after the compatible backend; activation remains a separate reviewed gate.
Do not enable an access endpoint while its index is unavailable. Verify with:

```sh
aws dynamodb describe-table --table-name "$COLLABORATION_TABLE" --query 'Table.GlobalSecondaryIndexes[?IndexName==`group_entity_idx`].[IndexName,IndexStatus]'
```

Use the existing recorded stack/configuration commands to first disable sharing,
backend/Worker download entry, maintenance and internal publication. Restore only
a supported protected artifact. Retain the index through application rollback,
along with grants, revocations, removal/invitation receipts, email events, quota
reservations, committed publications and local work. Never restore access as
compensation for an uncertain removal. Strongly reread its receipt; retry the same
operation/version after compatible restore. Old completed receipts cannot revoke
a newer invitation. Downloaded caches remain read-only even with entry flags off.

The pre-increment protected invitation backend is a supported source rollback for
this slice: it understands revoked grants and preserved publications/accounting.
Its actual retained-record restore test is required; new management endpoints
are unavailable there. Restoring the new source and retrying must preserve the
receipt and newly re-invited grant. Record exact source/package hashes and deployed
configuration/owners; preserve the existing ledger invalidation/reconciliation
rules if restoring accounting-unaware writers. No table/index/object deletion or
email delivery is a rollback action. Live packaged/provider rehearsal remains a
separate activation gate.

Sharing-handler transaction reads use the existing table-scoped GetItem permission;
transaction writes use PutItem/UpdateItem with EnclosingOperation and record-prefix
conditions. TransactGetItems is an API, not a standalone DynamoDB IAM action.
See [AWS transaction IAM rules](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/transaction-apis-iam.html).
The new handler receives no storage-write or Postmark-secret permission. Local
SAM validation is separate from the required live IAM activation check.

Protected local source version `cloud-access-management-2026-10-10` is retained
at `/private/tmp/pro117-access-evidence-nilhdvs4/`:

- Backend runtime plus template/OpenAPI/requirements, 82 entries:
  `protected-backend.tar.gz`, SHA-256
  `8ae9629e1b06c5b46579b62b7c204f0fd255106f32b1c8d416edf9854b90a433`.
- App runtime and invitation/access SVGs, 244 entries:
  `protected-app.tar.gz`, SHA-256
  `bb71cfed66f0bf1c91e2a9dd7e7702ef4880460c7e272d555a4a9cc2487d5eb0`.
- Unchanged protected Apple engine/bridge artifact, three entries:
  `protected-native.tar.gz`, SHA-256
  `08f4a72be9acc64cb521b02d908a12f13ef79adaa6237d8e8a3f2ff036f9ced7`.

Actual DynamoDB tests disable sharing with retained completed/lost-response
removals, restore the prior protected invitation backend over both revoked and
re-invited records, then restore current code and retry old operations without
changing the new grant. Native UI checks disable sharing/delivery, restore and
re-enable over retained caches/grants. All four complete native runs restore the
ordinary disabled build successfully. Its final executable SHA-256 is
`6ff90fd68d4d1bd4ed20682a11f024ced5412f18e05c8ee803a6172947fbb250`.
The 769 app checks preserve unconditional managed-cache read-only protection and
independent-copy usability. `checks.json` records outcomes and source comparisons;
retain these immutable source/package versions in durable release storage before
activation. This local rehearsal does not establish packaged or live-provider
rollback compatibility, and no deployment is performed.


## Invitation destinations and Postmark delivery rollback

Both `CloudProjectInvitationLinksEnabled` and `CloudProjectEmailDeliveryEnabled`
default to false. `CloudProjectPublicApiBaseUrl` must be an explicitly configured
HTTPS App API origin including the deployment-stage path. The dedicated email
rule runs every minute only when enabled; its Lambda has reserved concurrency one.
Configure the existing verified sender/reply-to/transactional stream and secret
references before any controlled live acceptance test. No live sending or
deployment is part of local verification.

Deployment order remains: protected accounting/publication-aware writers and
reconciliation, compatible disabled download/sharing backend, disabled invitation
resolution/landing and email handler, explicit public-origin/Postmark settings,
protected typed-routing app, controlled live IAM/provider/inbox and released-app
checks, then separate activation. Exact resolution performs reads only. The
existing sharing handler retains its invitation/removal permissions; the email
handler can condition current collaboration/account/profile records and update
only email-event/cursor prefixes. It receives no project/grant writes or storage
permissions. Confirm those IAM conditions against live resources before activation.

Disable scheduled delivery **first**, then sending, then invitation-link and
sharing/download entry points as needed. These are operational examples for a
separately authorized release, never commands executed by the local tests:

```bash
aws events disable-rule --name "$PROJECT_EMAIL_RULE"
aws lambda update-function-configuration --function-name "$PROJECT_EMAIL_FUNCTION" --environment "file://$RECORDED_DISABLED_EMAIL_ENVIRONMENT_JSON"
aws lambda wait function-updated --function-name "$PROJECT_EMAIL_FUNCTION"
aws lambda update-function-configuration --function-name "$PROJECT_DESTINATION_FUNCTION" --environment "file://$RECORDED_DISABLED_DESTINATION_ENVIRONMENT_JSON"
aws lambda wait function-updated --function-name "$PROJECT_DESTINATION_FUNCTION"
aws lambda update-function-configuration --function-name "$SHARING_FUNCTION" --environment "file://$RECORDED_DISABLED_SHARING_ENVIRONMENT_JSON"
aws lambda wait function-updated --function-name "$SHARING_FUNCTION"
```

Each recorded environment file preserves every unrelated setting and disables
its entry switches. An already-started provider request can finish after disable;
links contain no permission. Pause internal publication and maintenance as the
existing procedure requires. Restore only compatible protected artifacts. Retain
tables/indexes, events (including accepted outcomes, retry times and leases),
access receipts/revocations, reservations, publications, secrets and local work.
There is no event deletion/reset, compensation or resend operation in rollback.
Accounting-unaware rollback still requires ledger invalidation and later
accounting-aware writer restoration/reconciliation everywhere.

The previously tested protected access-management backend remains the supported
source rollback for this slice:
`/private/tmp/pro117-access-evidence-nilhdvs4/protected-backend.tar.gz`, SHA-256
`8ae9629e1b06c5b46579b62b7c204f0fd255106f32b1c8d416edf9854b90a433`.
The actual DynamoDB rehearsal restores that source in a separate process over
retained pending/accepted/skipped events, revoked/current grants, publications
and completed upload receipts. Restoring current code consumes only still-eligible
pending events; accepted/skipped events are not sent again. New logical events
are never recreated from an old invitation/removal receipt.

A supported app rollback must retain managed-cache recognition and Viewer opening
guards. If it forwards project URLs, it must also retain typed routing before
education acceptance. The earlier protected app does not forward project URLs;
a forwarding unrestricted app is not a supported target. Installed apps remain
controllable through backend entry switches. Recipient caches and independent
copies remain usable under their established protections while flags are off.

Retain the new source/package hashes, full configuration and affected owners in
durable release storage before deployment. Local source archives and desktop
fixture evidence establish neither packaged-release rollback nor live-provider/IAM
behavior. Re-enable only after compatible sources are restored, preserved event
outcomes and caches are verified, expired leases follow normal bounded recovery,
and the required live/released-app gates pass. A provider acceptance lost before
bookkeeping can result in a rare later duplicate; rollback must not reset accepted
records or claim exactly-once external delivery.

The landing/resolution SAM function reuses the existing sharing handler with a
read-only role. Its route configuration can be disabled or rolled back without
changing grant writers; it has no storage, grant-write or Postmark-secret access.

The local protected source version `cloud-invitation-email-2026-10-10` is retained
at `/private/tmp/pro117-email-evidence-apw9e54f/` on branch
`pro-117-shared-cloud-projects`, based on HEAD
`5f63eeb09cb93a25fe3ab879e545e2d11ce8d241` plus the documented working changes:

- Backend runtime/template/OpenAPI, 85 entries:
  `fdf8b8bdbc0de55eec5df2a3f1e96656ab453cefae24bd1fac5131febe16ce2d`.
- App runtime/access assets, 245 entries:
  `416c6afaf6715e8a829f340a9c96b603cc91ba9a7cd447856a6e84b2118bee66`.
- JUCE sources and macOS/iOS/Android forwarding, 7 entries:
  `b72587fbf9bff116dbf4d594dcf0b3c7f1f8242b2f0d4357eacc72f46469bcdd`.

These deterministic source archives are review/reproduction evidence, not deployed
release artifacts. Record the separately tested package hashes and full environment
before deployment. The two destination routes must be disabled on their own
read-only Lambda when using direct configuration commands; disabling only the
invitation/removal Lambda does not change that function's environment.

## Owner app publication disable and recovery

Deployment ordering remains: all project writers accounting-aware → explicit
owner reconciliation → compatible disabled upload handler/app → controlled
verification → separate activation. Initialization requires a ready ledger before
preparing a group; application requests never reconcile or scan CollaborationTable.

Disable `CloudProjectUploadSessionsEnabled` first (SAM parameter false), pausing
initialization and completion. Keep authenticated GET status and conditional abort
available in the supported artifact. Stop other new sharing/download entry points
and maintenance as required by the server-first procedure above. Preserve pending
reservations, uncertain candidates, completed receipts and app journals. A timeout
is not proof of failure; establish the authoritative outcome before closure.

The previous protected backend source archive is the invitation/email increment:
`/private/tmp/pro117-email-evidence-apw9e54f/protected-backend.tar.gz`, SHA-256
`fdf8b8bdbc0de55eec5df2a3f1e96656ab453cefae24bd1fac5131febe16ce2d`.
Actual DynamoDB Local restore tests retain pending/completed upload records and
grouped write guards, then restore the current protocol and close/recover work.
That older artifact has no public upload routes: an unavailable endpoint must keep
the app intent and block legacy fallback. It cannot replace the supported status/
abort artifact during normal graceful disable. Packaged deployed rollback, live IAM
and released-app checks remain required before activation.

Record deployed artifacts/configuration and affected owners. Never delete or
reset tables, buckets, groups, publications, grants, email events, receipts or
local work to roll back. If accounting-unaware writers are restored, invalidate
affected ledgers using the existing operator operation while retaining group
guards; restore accounting-aware writers everywhere and reconcile before re-enable.
Supported app rollback must retain publication journals/fences, grouped recognition
and managed-recipient access protections. Restore the ordinary disabled debug
artifact after each local native verification; no installed app or deployment is
changed by this increment.

### Recorded Owner publication source and local rollback evidence

Final local evidence: `/private/tmp/pro117-publication-evidence-yr_57upr/`.
The source archives have these SHA-256 values:

- `protected-backend.tar.gz`: `4c579544463137e3808343295588ec03cdcf1b37cf5ec1b9eb083075e728abb6`.
- `protected-app.tar.gz`: `8a1416da19702018e2ced89f5bbe724af052c095c5bc2c2c8686781ac69a1320`.
- `protected-native.tar.gz`: `b72587fbf9bff116dbf4d594dcf0b3c7f1f8242b2f0d4357eacc72f46469bcdd`.
- `protected-verification.tar.gz`: `56c879f90f56683bf390c4050178a52d9e115466a5bb20d7349188139a8e63e4`.

`checks.json` records the restored disabled debug executable hash, all six
completed native reports and actual transaction restoration checks. The new
journey disables publication, restores the compatible backend over populated
records, re-enables it and recovers the retained intent. A lost successful
completion is recovered by a recreated coordinator from the receipt without a
second upload; a stale working base cannot publish. Local editing and cached
Viewer protection remain available. Source archives and local debug restoration
do not replace packaged deployed-artifact or live IAM verification. Those checks
remain required before activation.

## Critical correction rollback floor (2026-10-11)

Any release selected for activation or subsequent production rollback must retain
the correction pass: immutable legacy bundle/JSON publication keys and conditional
pointer writes, inactive/deleted recipient checks and transaction guards, and
trusted read-only cache startup independent of entry flags. Earlier source-archive
restoration checks remain historical additive-data compatibility evidence; they
do not establish this updated production rollback floor.

Existing keys and S3 versions remain readable. Newly published legacy keys work
with older clients through the unchanged download endpoint; requests still need
no checksum, operation ID or revision field. Do not delete published, failed or
uncertain attempt objects as a rollback action. Deploy all legacy writers with
immutable publication before relying on the corrected race guarantee. Retain
accounting-aware writer/reconciliation requirements and all server-first disable
steps above. No new migration, cleanup service or rollback framework is added.

The disabled-build native regression uses populated verified recipient records
and compiles `CLOUD_PROJECT_VIEW_MODE_ENABLED=false`. It opens through On Device,
proves native playback, denied editing/recording, copy/export and unchanged source
contents/modification times, and edits/reopens an independent copy. New delivery
and sharing entry points stay disabled throughout that opening journey.
Corrected source hashes, native reports and disabled executable evidence are
recorded in `/private/tmp/pro117-correction-evidence-i0ya6y0q/`.

Protected local source version `cloud-critical-corrections-2026-10-11` uses these
SHA-256 archives in that directory:

- Backend: `d8f52e84c862feda78dcc1c1e22bccd2f9623e9a678fd6b49855383ce05dbfa4`
- App: `8e816384793f7f52ad57a8c37f852cecab24b7ede58f08fe0c60e3dddf033849`
- Native: `b72587fbf9bff116dbf4d594dcf0b3c7f1f8242b2f0d4357eacc72f46469bcdd`
- Verification: `fba06e812e27e7df807bf6b05eb741ca3f890db47c1ea43afd21e3676220ea77`

The corrected backend archive passes six actual DynamoDB Local retained-record
checks, including pending reservation closure, completed-result retries and
grouped legacy-write protection. These are protected source snapshots of the
dirty feature checkout, not deployed or signed release artifacts. Build and
rehearse packaged artifacts before activation; retain the source archives and
complete native reports in durable release storage.

## Second audit rollback floor (2026-10-11)

Retain the earlier correction floor and the actual R2 client-route checks before
verified upload publication and destructive cleanup. For R2, configure
`CloudProjectR2EndpointUrl` or `CloudProjectR2AccountId` explicitly and ensure the
SDK endpoint resolved from writer/download credentials agrees. A credential-only
endpoint must not silently select a namespace. If routing changes, stop publication
and cleanup; reservation closure remains safe. Restore the captured route to
retry or inspect retained candidates. Do not delete evidence to force recovery.

Supported app artifacts must additionally recognize retained Owner intents across
account partitions and preserve their cloud association during legacy sync or
deletion cleanup. Recovery remains account-bound. Restore an artifact retaining
these guards, then recover with the original account; disabling entry flags does
not permit foreign-account legacy publication. Keep the narrowed maintenance IAM
policy and all existing server-first disable, accounting and retention procedures.

Protected source version `cloud-second-audit-2026-10-11` is recorded in
`/private/tmp/pro117-second-audit-1k3mjail/protected-artifact-hashes.json`:

- Backend: `ec7ef045593e99cdbcab6723542502b8f3068fe91781af9831d0a297d44a18af`
- App: `94bfc5c390c3e77fcb7c74dddf2e6322c7e7905a446a9c092d44ec3ae60a9737`
- Native: `b72587fbf9bff116dbf4d594dcf0b3c7f1f8242b2f0d4357eacc72f46469bcdd`
- Verification: `9ef02b9855c717b36158914943ed2f81d17f63e2e945d2c959cc515fcd2c47d1`

Six actual DynamoDB Local retained-record cases pass against this current source
snapshot. It is not a deployed or signed artifact; live IAM/provider and packaged
rollback checks remain gates. The native publication journey and restoration of
the ordinary disabled debug build pass without deployment or data deletion.

## Editor-aware rollback floor

Version `cloud-editor-publication-2026-10-11` adds retained Editor-session/receipt
recognition and Owner accounting. `CloudProjectEditorUploadsEnabled` defaults to
false independently of the existing global upload switch. Disable Editor
initialization and pending completion first; if all publication is paused, disable
the global upload switch too. Preserve authenticated status and conditional abort.
Disabling alone does not revoke grants or close valid pending sessions. In-flight
authorized writes retain their authoritative outcome.

Restore only a backend that can validate Editor receipts, serve permitted
Owner/Viewer reads, return the caller's historical receipt and release pending
Editor reservations against the Owner ledger. A preceding Owner-only backend
cannot validate new Editor publications and is not a supported restoration floor.
Keep uploaded objects, grants, receipts, reservations, ledgers and local work.
Existing accounting-aware writer/reconciliation ordering still applies.

Use the existing full-environment configuration files with both publication
switches false; never reconstruct a Lambda environment containing only these
flags. Retain current download/sharing/maintenance disable controls as needed.
The Editor-aware source replay test extracts the recorded artifact into a fresh
process against populated DynamoDB Local records, verifies committed reads and
status, conditionally aborts retained pending work, then restores/re-enables the
current implementation without another publication of the completed operation.

Protected backend source archive:
`/private/tmp/pro117-editor-publication-p_mr_lib/protected-editor-backend.tar.gz`,
SHA-256 `010fb021d5473afa3567588d02bd7f94cb293f44c255fb95dcaa9c8e071a9dd0`.
Its manifest is `protected-editor-backend.json` in the same evidence directory.
The dedicated Editor replay retains a completed revision and pending sessions
across revocation/re-invitation: stale work closes, valid work remains pending
while disabled and can be aborted, and Owner/Viewer reads keep working. Six
existing retained-record rehearsals also pass against this artifact. Historical
Owner-only artifacts remain evidence for records predating Editor publication;
they are not restoration targets for populated Editor records.

Repeat the source rehearsal using the additional integration command in the
testing playbook with `CLOUD_EDITOR_ROLLBACK_ARCHIVE` pointing to this archive.
The evidence directory's `run-protected-restore.py` replays the six older cases
against it, adjusting only pinned archive hashes in test-owned temporary copies.
For an operational rollback, record the full deployed configuration and package
hash, set `CloudProjectEditorUploadsEnabled=false` in that configuration, and
apply the existing server-first disable/restore/verify/re-enable commands above
with an Editor-aware package. Keep status/abort available and reconcile Owner
ledgers before restoring publication if any accounting-unaware writer ran.

This source rehearsal does not prove a deployed Lambda package or live IAM.
Grant no additional grant-management or storage permissions for Editor publication;
the existing writer only reads/conditions grants and writes the Original/group
title, upload session and Owner ledger.

Final disable/restore evidence is retained in `/private/tmp/pro117-editor-publication-p_mr_lib/checks.json`, including
both completed final Owner/publication reports and the restored disabled debug
executable SHA-256 `9d67e96c5d43e8feda00ccfd0be4317bb6b69e683108c25798cd1eb729907ab3`. The 87 actual DynamoDB checks,
two SDK checks and six separate retained-record rehearsals pass locally.
No release package, deployment or live provider/IAM check is implied.

## Editor-cache-aware app rollback floor

Any app serving version-two Editor managed caches must retain cache classification,
registry parsing, imported-base/access separation, protected reopening and the ban
on legacy recipient publication. Older Viewer-only registry readers are unsupported
restoration targets for populated Editor caches. Entry flags do not remove retained
cache protections or discard device drafts/private recovery.

Disable server publication and email schedules first as required, then new app
Editor/invitation/sharing/download entry points. Retain the existing Editor-aware
backend floor and its status/abort/accounting rules. Restore only a tested protected
app artifact; preserve recipient registries, pending imports, caches and private
recovery snapshots. Re-enable after authoritative recovery checks. No schema/data
rollback, grant reset, automatic migration or cloud rebase is introduced.


Protected Editor app artifacts must also retain the private full-capacity recovery
marker reader. Before library enumeration or retiring missing cache bindings,
restore the old cache if its independent replacement did not commit, or finish
bookkeeping without deleting the committed copy. Keep private snapshots and
unresolved markers; feature disable cannot erase them. Record the app source
manifest and restored disabled debug package separately: source replay and local
package hashes do not certify a signed release or deployed rollback.


Locally verified protected version: `cloud-editor-device-drafts-2026-10-11`, base
checkout `5f63eeb09cb93a25fe3ab879e545e2d11ce8d241` plus the manifest's working-tree
sources. Evidence root: `/private/tmp/pro117-editor-opening-p_uilo_t/`.

- Protected app source: `protected-editor-app-source.tar.gz`, SHA-256
  `cc56706217ad3a0d32500bb7462e54f9abf3c20e78898183e457a8d9c251d35c`. Its 336-file manifest is `protected-app-source-files.json`;
  the independently extracted package root passes 85 cache/draft/library checks.
- Restored ordinary disabled debug app: `protected-editor-disabled-debug-app.tar.gz`,
  SHA-256 `180e67c0a4d6d931d15c5eee8570e07c053f4fc617411e86878b97faefbb4663`. Every archived file was checked against the
  restored bundle; `protected-debug-app-files.json` records 1,962 file hashes.
  Debug executable SHA-256: `724ce25af75c029739208bbd6e4ee53841a4f38d3f775882dea57d74caca29e6`.
- Retain the Editor-aware backend floor above (SHA-256
  `010fb021d5473afa3567588d02bd7f94cb293f44c255fb95dcaa9c8e071a9dd0`).
  Six retained-record source replays pass; its old resolution endpoint cannot
  activate new Editor entry. Keep entry switches off during restoration, retain
  pending destinations/drafts, then restore the compatible opted-in endpoint
  before separately enabling new entry.

Repeat source verification by extracting the source archive into a test-owned
checkout, pointing that checkout's `mixroom` package root at the extracted source,
and running `editor_cloud_draft_test.dart`, `shared_cloud_cache_test.dart`, and
`projects_cloud_multiselect_test.dart`. The evidence manifest records exact commands
and toolchains. Native disable/restore/re-enable checks retain populated caches,
private drafts and grant/publication records; completed reports and the final
ordinary disabled build all pass. A resolution/transfer denial cannot be undone by
pending-import recovery or disabled/offline opening. Older Viewer records preserve
unbaselined assets before an Editor upgrade.

These are local source/debug artifacts, not signed release or deployed packages.
Live provider/IAM, released-app restoration and other-platform checks remain gates.
Do not install this debug artifact over the user's app as part of verification.

## Publication-acknowledgement-aware app rollback floor

Manual Editor publication requires version
`cloud-editor-manual-publication-2026-10-11`. Retain the existing Editor-aware
backend floor. The supported app must distinguish `pending_kind: publication`
from an import and recover its recorded winning receipt without importing content
or clearing private undo/recovery. Earlier app readers that treat this pending
record as an import are unsupported restoration targets.

Disable server Editor/global initialization and pending completion first, retaining
authenticated status and conditional abort. Keep the existing download/sharing/
email/maintenance controls and accounting-aware writer ordering. App entry flags
are supplementary; retained installed apps still need server controls. Preserve
committed revisions, Owner reservations, grants, receipts, journals, private
drafts, pending acknowledgements and cache protection. Never delete or reset them
as rollback. A manual save already started retains its authoritative outcome.

A restored protected app may inspect status/abort and acknowledge a winning result
with entry flags off; it cannot initialize, PUT or complete pending uploads.
Unavailable older endpoints retain the intent and prohibit legacy fallback. Re-enable
only after binding/provenance recovery and current authorization checks. A receipt
can advance a cached base but never restore a previously observed Editor role.

The independent protected-source replay tests populated pending acknowledgements,
Editor/Viewer caches, drafts, lost responses, disabled status recovery and Owner
compatibility. Native disable/restore retains the same records and recovers the
same operation without duplicate publication. The full-capacity private-recovery
and accounting rollback rules above still apply.

Protected source archive:
`/private/tmp/pro117-editor-manual-0_49lobq/protected-editor-publication-app-source.tar.gz`,
SHA-256 `0f470eb61a4e4efcb8b956b881984049a24dbc0ea7fd025dc7285482d92f5f3e`.
The 336-file manifest and archive comparison are `protected-app-source-files.json`
and `protected-app-source.json` beside it. The extracted source passes 145
cache/draft/library/publication/policy/Owner checks. This is local source/debug
evidence, not a signed release or deployed artifact. Preserve it with the recorded
release artifacts before activation; live packaged restoration remains a gate.

The ordinary disabled macOS debug app is restored after every native verification.
Its final archive/hash and completed reports are recorded with the final test
evidence. No installed user app, library, account, audio device or system volume is
changed by this verification. Operational commands remain the existing server-first
disable/restore/verify/re-enable commands above; no rollback framework is added.


Final verified disabled debug archive:
`/private/tmp/pro117-editor-manual-0_49lobq/protected-editor-publication-disabled-debug-app.tar.gz`,
SHA-256 `593de3ff8277c2e5b2494b81549b3bfc90f5e41ab6bead4d799fe453b0891b33`;
executable SHA-256 `4c35f3dfbc76a7e413e9e58b0571862715ca47816dadf4c7fffb7449ef20c0d3`.
`protected-debug-app-files.json` records 1962 file hashes and
45 symbolic links, individually verified against the archive.
The source archive SHA-256 is `0f470eb61a4e4efcb8b956b881984049a24dbc0ea7fd025dc7285482d92f5f3e`; its 336
current source hashes match `protected-app-source-files.json`.

The final 27-step native repeat and all eight unique native journeys finish with
successful ordinary disabled-build restoration. They retain pending/completed
operations through disable/compatible restore/re-enable, acknowledge the recorded
winning receipt without republishing, and preserve drafts and downgraded cache
protection. The extracted source passes all 145 required replay cases; the six
retained backend artifact checks also pass. Completed reports and actual UI/source
comparisons are retained beside `checks.json`. These artifacts establish a local
source/debug rollback floor; signed release/released-client restoration remains
unverified and must be tested before activation. Never install this debug archive
over the user's app as a verification shortcut.

## Editor Auto disable and protected rollback

Editor Auto adds only the default-off app flag
`CLOUD_PROJECT_EDITOR_AUTO_UPLOADS_ENABLED`; the upload journal and publication
acknowledgement formats remain unchanged. Server-side disable of initialization
and completion remains the first publication stop. Retain authenticated status
and conditional abort, reservations, candidates, receipts and working drafts.

The preceding publication-acknowledgement-aware protected source artifact is the
compatible rollback floor for this increment:
`/private/tmp/pro117-editor-manual-0_49lobq/protected-editor-publication-app-source.tar.gz`
(SHA-256 `0f470eb61a4e4efcb8b956b881984049a24dbc0ea7fd025dc7285482d92f5f3e`).
It understands the same populated Editor cache and upload intent formats. Restoring
it disables new Auto scheduling while preserving manual status/receipt recovery.
An older import-only reader or unrestricted editor remains unsupported.

Rehearsal: disable initialization/completion; retain pending/completed intents;
restore the protected reader and confirm local drafts/read-only caches; restore
current code, resolve status using the same operation, then re-enable separately.
Never delete a journal merely because a timeout occurred or a feature was disabled.
The existing Editor-aware backend and accounting-aware writer/reconciliation
requirements still apply. Local source/debug artifacts do not establish signed
release or already-installed-client rollback compatibility.


Local Auto protected artifacts (verified 2026-10-12), with verified archive contents:

- Source version `cloud-editor-auto-publication-2026-10-11`, base commit
  `5f63eeb09cb93a25fe3ab879e545e2d11ce8d241`; `337` source files.
  Archive `/private/tmp/pro117-editor-auto-w6evaevo/protected-editor-auto-app-source.tar.gz`.
  SHA-256 `caa9e613b9aece128aa26abeb9c2d7635b1177e629cd4ecf6e39eb11bc827ff6`.
- Ordinary disabled macOS debug archive `/private/tmp/pro117-editor-auto-w6evaevo/protected-editor-auto-disabled-debug-app.tar.gz`.
  SHA-256 `542b25cc84b76fec12b6986293ccdb895ed6149e48f27c1d7d290ee05f7a6eeb`; executable SHA-256
  `a7a6cceb0a9240bfce7a649f8e89423beb90d739bef5a77a9ed46501cc466011`. All `1962` files and
  `45` symlinks match the archived manifest.

The prior manual-publication source is independently extracted and passes 145
protected-reader/pending-publication/recovery cases. The six retained-record
backend replays also pass. Auto changes no persisted format, so this preceding
publication-aware reader remains the rollback floor. All nine current native
journeys pass with ordinary disabled-build restoration; Auto specifically retains
its pending/completed intent through server disable/restore and restart, resolves
the winning receipt, and preserves the downgraded source and editable copy.
These are local source/debug checks, not signed-release or live deployment proof.
The exact records and commands are in
`/private/tmp/pro117-editor-auto-w6evaevo/checks.json` and `sanitized-native/`.

## Permission-refresh protection and disable ordering

`CLOUD_PROJECT_ACCESS_REFRESH_ENABLED=false` disables new foreground/manual
checks; it never upgrades established in-memory or registry permissions. Continue
the server-first publication/download disable procedure and retain authenticated
status/conditional abort, uncertain intents, receipts/reservations and private
drafts. No grants, publications or local files are removed during rollback.

The refresh increment uses the existing registry versions and tagged publication
acknowledgements. Supported artifacts must retain managed-cache recognition,
Viewer/none reductions and receipt-aware recovery. Test the preceding protected
Auto artifact against retained records and record the current refresh-aware
source/debug artifact hashes below. Temporary local archives are local rehearsal
evidence, not signed release or deployed rollback artifacts.

Restore compatible code with entry switches off; verify populated downgraded and
revoked caches, pending/completed uploads, acknowledgements and private recovery;
then re-enable only the separately approved controls. Preserve existing accounting
writer/ledger reconciliation rules. Disabling delivery or restoring backend code
cannot convert a managed cache into unrestricted local content.

Legacy Viewer registry records retain optional `access_role` (`viewer` or `none`) and `access_verified_at` while keeping record version 1. They never carry Editor authority or invent title/asset baselines. Older protected readers continue treating them as Viewer caches and preserve the stored fields; current readers retain denial across refresh/restart. Version 2 Editor provenance is unchanged.

Refresh-aware protected artifacts verified 2026-10-12:

- Source version `cloud-access-refresh-2026-10-12`, base commit
  `5f63eeb09cb93a25fe3ab879e545e2d11ce8d241`, 338 files.
  Archive `/private/tmp/pro117-access-refresh-n442qnir/protected-access-refresh-app-source.tar.gz`; SHA-256
  `bda350b6d45f11657ca567c743991358aa5f93d77b4b73351a7386b25a4b6980`.
- Ordinary disabled macOS debug archive `/private/tmp/pro117-access-refresh-n442qnir/protected-access-refresh-disabled-debug-app.tar.gz`;
  SHA-256 `b166ddfa58a2286b27db559290b5f6fc3078cde14251f036c1a27a83b553c923`; executable SHA-256
  `f6f98af45d7b832cee92751035bef89ee5dd276153fef7f8b542f9eba46c81cb`. All 1962 files and 45 symlinks
  match the verified archive manifest. This is a local debug artifact, not a
  signed release or deployed version.

The preceding protected Auto source passes 145 cases and reads actual new
settled-none, pending-Viewer-publication-acknowledgement and legacy-Viewer-none
records without granting editing or rewriting retained content. Current protected
source passes 206 cases. All ten native journeys restore the disabled build;
server/client disable, retained pending/completed operations, recovery and re-enable
preserve observed reductions and committed outcomes. Six backend retained-record
replays retain the Editor-aware backend floor. Artifact manifests, commands and
completed native reports are in `/private/tmp/pro117-access-refresh-n442qnir/`.

Use the existing server-first disable/restore/recover/re-enable procedure above.
Do not remove registry access reductions, private drafts or publication intents.
An unrestricted editor or import-only acknowledgement reader remains unsupported.

## Editor-sharing compatible rollback floor

Before activation, retain an Editor-sharing-aware backend/email artifact. A
Viewer-only invitation/removal/email implementation is not a supported rollback
target after Editor invitation records exist. The compatible reader must preserve
role-bound receipts, both-role conditional removal, mode-bound cursor behavior,
Editor publication references and role-correct event eligibility.

Disable email sending/scheduling first and relevant sharing/download/publication
entry points next. Keep authenticated status/conditional abort recovery available.
Preserve grants, revocations, historical outcomes, accepted events, reservations,
publications, protected caches and private drafts. Historical invitation/removal
retries never change a newer grant. Restore only a verified compatible artifact;
then verify retained data, retry/recovery and separately re-enable.

The protected backend source archive is
`/private/tmp/pro117-editor-sharing-zymlur8u/protected-editor-sharing-backend.tar.gz`,
SHA-256 `2ec09837f50684d149aad5c2ffc198b18f77513729112b313e9bd56ed056301a`.
Source version `cloud-editor-sharing-2026-10-12`, base commit
`5f63eeb09cb93a25fe3ab879e545e2d11ce8d241`. Retained-record replays pass; app/debug artifact hashes are recorded below. The permission-refresh/cache/publication app floor remains mandatory;
feature disable never turns a managed cache into an unrestricted local project.
No deployment or rollback of production occurs during local verification.

Final protected artifacts, verified locally (2026-10-12):

- App source `/private/tmp/pro117-editor-sharing-zymlur8u/protected-editor-sharing-app-source.tar.gz`, SHA-256 `e9aff1baf1b32cb7b97316a80e51cea19a70ab344a7e9b972df9535d80a49b2c`; 339
  source files verified. Shared support assets are recorded in
  `protected-support-assets.json`; the exact role chevron is retained separately
  as `figma-role-chevron.svg` and included in the verified app bundle.
- Backend/email source `/private/tmp/pro117-editor-sharing-zymlur8u/protected-editor-sharing-backend.tar.gz`,
  SHA-256 `2ec09837f50684d149aad5c2ffc198b18f77513729112b313e9bd56ed056301a`; 88 files verified.
- Ordinary disabled macOS debug app `/private/tmp/pro117-editor-sharing-zymlur8u/protected-editor-sharing-disabled-debug-app.tar.gz`, SHA-256
  `fd9b6026164d10151c49e848a41c669c2d5f48922c43c75294edb1eff20b9817`; executable SHA-256 `395b339af6b02d588de02123b5f9c375227919e512fc6a2c197716f0a7626da7`.
  Archive contents and symlink targets verified. This is a local debug artifact,
  not a signed released or deployed artifact.

All protected reader/retry/reduction replays and native disable/restore journeys
pass. Restore only the documented compatible floors. Disable sending and entry
points first; never erase grants, revocations, receipts, accepted events, quota
reservations, publications, caches or private drafts. Preserve accounting-aware
writer/reconciliation ordering. Existing grants cannot silently change roles.

## Direct-access-management compatible rollback floor

After role-change/request records exist, retain an access-management-aware
backend/email artifact. It must understand canonical access-change identities,
request cycles, durable decision receipts and new event eligibility. Older email
readers are not supported sending rollback targets. Preserve the existing
Editor-aware publication, accounting and managed-cache app floors.

Disable email sending/scheduling first, then relevant sharing/download/publication
entry points. Keep authenticated upload status and conditional abort available.
Restore the compatible disabled artifact against retained records, verify historical
retries and pending reservation closure, then separately re-enable. Do not delete
or reverse grants, requests, receipts, accepted/skipped events, publications,
reservations, managed caches, private drafts or observed permission reductions.
Retain accounting-aware writer/reconciliation ordering. A successful access change
is committed user data, not something rollback undoes.

Protected local source/artifacts, verified 2026-10-12:

- Backend/email `/private/tmp/pro117-direct-access-ziwQxi/protected-direct-access-backend.tar.gz`, SHA-256
  `5ceefb4f610e18dd6062af242a783a9a989efcc66ff4b11644dc7d2e6b9beaf8`; 88 files, version
  `cloud-direct-access-2026-10-12`, base
  `5f63eeb09cb93a25fe3ab879e545e2d11ce8d241`.
- App source `/private/tmp/pro117-direct-access-ziwQxi/protected-direct-access-app-source.tar.gz`, SHA-256
  `05a256cc25c42577d98e57438a5219e508f7933812b0ad6c1dfd51ab1e255b11`; 341 files verified against archive contents.
- Ordinary disabled macOS debug app `/private/tmp/pro117-direct-access-ziwQxi/protected-direct-access-disabled-debug-app.tar.gz`, SHA-256
  `b4df1392f73b1478ccabf8dd870bd990b913b19fa4b572cd4cf07ee905e204d8`; executable SHA-256
  `385e99d6221793fc49f665c13d00e43bba3b25517f9b8e21483d607140c06692`. All 1963 files and
  45 symlink targets verified. This is a local debug artifact,
  not a signed release or deployed artifact.

The actual DynamoDB Local replay restores this backend source with pending and
resolved requests, historical role/decision receipts, accepted email events and
an Owner reservation. Entry disable/re-enable preserves records; old retries do
not alter the later Viewer grant/request, accepted events are not sent again,
and conditional abort releases the retained reservation once. The native journey
also restores compatible disabled delivery with populated caches and preserves
read-only access reductions and private work. No recipient registry format or
publication acknowledgement schema changes in this increment; preceding protected
app readers remain the cache/publication rollback floor.

Exact executed/reused evidence, source manifests, completed reports and repeatable
commands are in `/private/tmp/pro117-direct-access-ziwQxi/checks.json`. Retain these artifacts in durable release
storage before activation; temporary local archives alone are not a production
rollback strategy. Live provider/IAM, signed/released artifacts and released-client
compatibility still require separately controlled verification. No deployment,
production rollback or real-user email was performed.

## Link/access-request-aware protected floor (2026-10-12, tested locally)

The current source archive is `/private/tmp/pro117-link-sharing-y_da2kqa/protected-link-sharing-backend.tar.gz`, SHA256
`50b1d930a2993c4b39cf996c19a26e50a96365e185d7f3319e0f1db03e0a2b97`, version `cloud-link-sharing-2026-10-12`.
It contains 90 runtime/contract files with deterministic archive metadata.
Its manifest is `protected-backend-files.json` in the evidence directory. This
archive adds link/request-aware readers and signing-key permissions; older direct-
access-only artifacts cannot serve link-only authorization or send new Access
request events safely. Compatible app/Worker artifacts and native completion are recorded below.
Signed/released artifacts and live-provider checks remain activation gates.

Disable email scheduling/sending, then relevant sharing/invitation/download and
publication entry switches. Preserve authenticated upload status/conditional
closure, reservations, uncertain candidates and committed receipts. Keep the
stable dedicated SSM SecureString signing key, all locators/generations, request
cycles and accepted outbox outcomes. Reset is never reversed by restoring code.
A routine app/backend rollback must not rotate/delete that key or restore an old
group snapshot. Existing accounting writer invalidation/reconciliation rules
still apply.

Set `CloudProjectShareLinkSigningKeyParameterName` explicitly (empty default).
Provision the key separately, retain its value across releases, then deploy the
compatible disabled backend/Worker/app, verify controlled behavior, and activate
only as a separate approved step. Never derive the public API/stage from Host.
Exclude share query tokens and headers from edge/request logging, retain no-store,
no-referrer/CSP on the generic landing, and keep raw capabilities out of artifacts.

Supported app artifacts must retain account-partitioned managed caches, restrictive
access reductions, publication acknowledgement recovery, typed URL classification,
and capability storage outside project files. Existing macOS SensitiveStorage
uses preferences fallback; this is not a Keychain guarantee. Offline protected
inspection and independent copies remain usable after server entry disable.

Companion protected artifacts in `/private/tmp/pro117-link-sharing-y_da2kqa/`:

| Artifact | SHA256 | Local verification |
| --- | --- | --- |
| App source, 352 files | `7c8cbded517d00e910ffe3d7c88cdc73a6efe12b6434bccb85ec2c846e714ab0` | Archive contents checked; 147 independently extracted retained-record/recovery checks pass. |
| Worker, 11 files | `ec3a91a4376cbd944e51c19bf70db956cb85519c96f21f82ec216bcc2edbc00f` | Archive contents checked; 20 independently extracted checks pass with real backend/Local/provider fixtures. Routes/preview remain disabled. |
| Ordinary disabled macOS debug app | `6c86eefb0d27832a547c8f051887bcc2db94daa96dc7d3f6185a5f95655f30bf` | 1,966 file hashes and 45 symlinks checked; runner restoration exits zero. Executable `353a340a66db0d0ed5afa61f865f772fd0d7d9a5f7aa895abe1d1722f5f24786`. |

The actual backend replay preserves reset/disabled link generations, pending
requests, accepted email records and absent direct grants. Restored signing
reconstructs the same current link hash using the retained key; re-enable preserves
identity, old reset links remain invalid, and the submitted request can still be
approved. Restrict/Disable do not depend on publication readiness; creating a
replacement link does. Neither restoration nor retries restore an old generation.
The native disable/restore/re-enable cycle retains recipient caches, private drafts
and observed access reductions. Committed publication receipts and Owner accounting
remain protected by the existing floors.

Use `checks.json`, `protected-*-files.json`, `native-summary.json` and the runner
scripts for source/configuration provenance and repeatable local commands. These
archives are local evidence, not deployed/signed releases. Move verified artifacts
and hashes into durable release storage before activation; temporary local paths
alone are not a production rollback strategy. No deployment, production rollback,
real-user sending, table deletion, migration or signing-key rotation occurred.

## Creation-aware protected floor (2026-10-13)

Device-only first publication adds pending slot reservations. Any supported
backend rollback must understand `source_mode: create_original`, explicit source/
group absence, `reserved_project_count: 1`, creation receipt validation, and slot
closure/reconciliation. Pre-creation maintenance/abort/reconciliation artifacts
are unsupported for populated creation sessions, even when entry switches are off.

The locally extracted protected backend is
`/private/tmp/pro117-device-sharing-ndav3jv2/protected-device-sharing-backend.tar.gz`,
version `cloud-device-sharing-2026-10-13`, SHA256
`7eb4d766a6c74012be3f5174d7bc6486360a5ad6c8d888eaae46ed7c5ede2f2b`.
The actual DynamoDB replay retains completed and pending creation records, disables
publication, reads the winning receipt, validates delivery, reconciles the pending
slot, then aborts it once and reconciles the published slot. It preserves the
published source/group/receipt. Source manifests and commands live beside the
archive. These temporary local artifacts must move to durable release storage
before activation; they are not signed/deployed releases.

Deployment order remains: every project writer accounting-aware, explicit Owner
reconciliation, compatible disabled backend/app, controlled verification, then
separately approved activation. Do not add public bootstrap scans. Disable upload
initialization/completion server-side first; retain authenticated status and
conditional abort. Retain pending reservations, candidates, immutable local bundles
and committed receipts until authoritative outcomes establish closure/publication.
Never delete source data, grants, links, requests, email outcomes or ledgers as rollback.

The supported app floor must understand tagged creation journals and recover
first-publication acknowledgement before choosing an uploader/importer. An older
endpoint's unavailable response retains the journal and blocks legacy fallback.
Turning `CLOUD_PROJECT_LIBRARY_NAVIGATION_ENABLED` off preserves history, folders,
associations, managed-cache recognition and read-only access reductions. Existing
older-writer ledger invalidation/reconciliation requirements remain unchanged.
The native disable/restore/re-enable journey and extracted protected app replay
pass locally; the tested companion artifacts below complete this floor.


| Creation-aware companion | SHA256 | Evidence |
| --- | --- | --- |
| App source, 356 files | `2040b0a7b7a7af192dcc71bd5b46e98ca7cba9bafada387c7abd9ab16df5b625` | Independently extracted runtime passes 179 retained cache/journal/acknowledgement/Recent/family checks. |
| Ordinary disabled macOS debug app | `c57e7884171ab83c1168d1f718f84e977b30a72313963a07ac32de74e6bda1f1` | Restored build exits zero; 1,966 files and 45 symlinks verified. Executable `0afe0956a62cc3905432fec3eb138314b15b17859d87f3134d5eb7ea614c54fa`. |

Both archives are in `/private/tmp/pro117-device-sharing-ndav3jv2`, with manifests
and `checks.json`. The existing protected Worker hash remains unchanged because
its transfer contract is unchanged; all 20 checks execute against the current
backend fixtures. Sanitized native evidence includes an exact Viewer source-file
comparison and completed first-publication/Auto/disable/restore report. No deploy,
production rollback, signing-key rotation or real-user email sending occurred.

## Family-aware rollback floor

Once Frozen publications exist, Original-only quota, maintenance, receipt, email
and app readers are unsupported rollback targets. The protected artifact must
understand per-group totals, zero-slot member reservations, preparation inventory,
Frozen receipt provenance, group destinations, cache record version three, Recent
version two and tombstones. Preserve the prior accounting-aware writer and ledger
invalidation/reconciliation requirements.

Disable sending, initialization/completion and relevant entry points server-side
first. Keep authenticated status/conditional abort, immutable candidates, pending
reservations, completed receipts, grants/requests, signing keys, accepted events
and device/private work. Restore a family-aware compatible artifact; do not drop
indexes/tables, delete objects or clear tombstones. Re-enable only after retained
record replay, accounting checks and acknowledgement recovery. Turning navigation
off retains history and managed-cache protection. Application rollback does not
reverse publication, deletion or access changes.

Repeat the local retained-record check with `CLOUD_FAMILY_ROLLBACK_ARCHIVE` pointing
to the independently archived family-aware backend and
`CLOUD_UPLOAD_DYNAMODB_ENDPOINT` pointing only to DynamoDB Local:

```sh
python -m unittest discover -s backend/app_api/tests/integration -p test_cloud_family_dynamodb.py
```

The evidence manifest under `/private/tmp/pro117-family-sharing-vy1smrdv` records
protected source/build hashes and executed versus reused checks. This temporary
archive must be moved to durable release storage before deployment. There is no
deployment or activation in this increment.

The tested family floor is `cloud-family-sharing-2026-10-13`, based on PRO-117
HEAD `5f63eeb09cb93a25fe3ab879e545e2d11ce8d241` plus the recorded source manifests.
Temporary archives are in `/private/tmp/pro117-family-sharing-vy1smrdv`:

| Protected artifact | SHA256 | Local verification |
| --- | --- | --- |
| Backend, 91 files | `ea6f414be4bdd8216c994248a4f9f79cbb16ced2cfa953d447bcf23000418f0f` | Actual retained partial/completed/deleted family records replay publication receipt, status/abort, maintenance closure and one-slot reconciliation from independently extracted code. |
| App source, 359 files | `471af176d6d140b7654bdd985230267c6287e268fcd593b199592aa306f8127d` | 190 independently extracted cache/journal/acknowledgement/Recent/family and deletion-scope checks. |
| Worker, 12 files | `4e07089bf1a43e61f3b957c0028deadd37d08410382e58c4fd660cb8166f3248` | Independently extracted runtime passes all 21 checks against controlled backend/storage fixtures. |
| Ordinary disabled macOS debug app | `9d88e3fca6361489d3ee5f0eb56108508f517f694fdffd8394d64179203a8c0f` | Restore exits zero; all 1,966 files and 45 symlinks verified. Executable `bae533137443dd7de5905c08c19829bdff9fea6a70341b7f2e288e32313bb621`. |

The final native disable/compatible restore/re-enable sequence preserves group and
member tombstones, completed receipts, private work and denied managed caches.
Confirmed group deletion is latched across matching caches; member deletion is
scoped to one member. Older unrestricted/Original-only artifacts remain unsupported.
Commands, hashes and sanitized outcomes are in `checks.json` and the scripts beside
these archives. Move them to durable, reviewed release storage before deployment;
these are local verification artifacts, not signed releases or live-provider proof.

## Correction-aware protected app floor (2026-10-13)

Retain the existing family-aware backend/Worker/email floor, accounting-aware writers
and reconciliation rules. This pass changes no production backend schema/protocol.
The supported app source must preserve Frozen member kind during permission reduction
and historical receipt acknowledgement, managed-cache classification with flags off,
source-write guards, typed share routing and recovery evidence. Older unrestricted
editors are never supported rollback targets.

The current corrected app source/archive hashes and disabled-build hash are recorded
in `/private/tmp/pro117-corrections-tpq06pct/checks.json`. Locally tested retained
transactions and the existing extracted-family protected-reader evidence remain
separate from signed released-artifact verification. Existing grants, publications,
receipts, reservations, private drafts and observed access reductions survive disable/
restore/re-enable. No reset, deletion, regrouping or publication rollback is introduced.

Legacy Owner reads/local work remain usable; unsupported shared saves require an
update. The published +60 artifact/source provenance and mobile runtime inventory are
explicitly incomplete, as documented in
[compatibility evidence](cloud_project_compatibility.md). Activation remains blocked
until the actual release/provider/platform gates execute. Windows remains deferred.

## Frozen-recovery and exact-member link floor — 2026-10-13

Supported corrected source: `pro117-frozen-recovery-20261013`. The app must retain validated Frozen receipt/source identities and recover already-written incomplete receipts through authoritative same-operation status. A recorded completion must never initialize, PUT or complete again. Status recovery survives publication disable/access reduction; target authorization still governs import/editing. Pending continuation retains current write/publication gates. Candidate/bundle/receipt evidence remains after unavailable or mismatched outcomes. Old readers that strip these identities or fail before status recovery are unsupported rollback targets.

Version-one capabilities retain the same account/group storage key; the initial member is historical. The backend floor supports `X-Mixroom-Share-Token` on existing exact-member resolution. Recent resolves its exact member and cannot substitute the group's current default. Restriction/reset invalidates link-only access while direct grants retain precedence. No route, index or IAM expansion was added.

Disable sending and publication initialization/completion server-first. Keep authenticated status/abort recovery, reservations, publications, receipts, grants, accepted events and protected caches/private candidates. Preserve the existing family-aware accounting floor and signing key. Corrected extracted app/backend readers replay retained incomplete/completed receipts and group capability records; actual Local restoration uses populated family/link data with publication disabled. No migration or destructive compensation is performed.

Corrected local source hashes (debug/source evidence, not signed release artifacts):

| Artifact | SHA256 |
| --- | --- |
| App source, 362 entries | `76f7d9de6bc8f03e702a19545461f5b40e6d0324f533285964aec4a2ceedfe0a` |
| Backend exact-member/receipt reader | `ea0a85c729e0902577e5895973676c2cf062ed878cb50d9b185b7f59ee46a9ff` |

[Checks/artifact locations](evidence/pro117_frozen_recovery_20261013/checks.json) record the final disabled app hash, source manifests, commands, native restart/source comparisons and executed/reused checks. Archive files in temporary storage must be copied to controlled release storage before activation; local debug evidence is not released-client or live-provider verification. Refresh only the local review snapshot; do not push or create a remote PR.

## Complete UI review artifact — 2026-10-13

The complete UI source/build evidence inherits the corrected Frozen receipt,
family-link, publication-acknowledgement and managed-cache floors above. Visual
card labels, People insets and disabled controls add no retained schema or
permission behavior. The current [UI evidence](evidence/pro117_ui_complete_20261013/review.json)
records source/debug artifact hashes, restored disabled builds and native outcomes.
Production sending/publication/download disable order and authenticated status/abort
recovery remain unchanged. No user data, grants or local work is deleted by this pass.


## Share-readiness correction — 2026-10-14

No schema, route, accounting or retained-record format changed. The existing
family/cache/publication protected floor remains required. Current source/debug
hashes and restoration are recorded in [readiness evidence](evidence/pro117_share_readiness_20261014/review.json).
A completed Editor receipt must remain recoverable despite failure of an optional
post-commit permission refresh; parent cancellation/session guards remain active.
Missing-render MIDI loading must not manufacture content changes or direct
protected listening renders into source files. The restored artifact uses the
existing private real-account configuration; it is not a signed release artifact.
No general email switch or backend deployment was changed by this correction.


The focused [save/reopen acceptance artifact](evidence/pro117_save_reopen_20261014/checks.json)
now passes the current MIDI/Auto/acknowledgement/Owner Share journey and successful
normal-build restoration. This pass changes test fixtures and coverage only;
production schemas, permission floors, backend and disable procedures are
unchanged. The debug/source hashes establish local verification, not signed
release-client compatibility.


## Automatic project-email acceptance — 2026-10-14

The focused native acceptance completed and the normal real-account debug build
was restored. The existing dedicated project-email Lambda delivery flag is now
true and `mixroom-cloud-project-email-prod` is enabled with `rate(1 minute)`;
source/SAM defaults remain false. No new email package was deployed in this pass.
Deployed package SHA-256: `2Wx47QoCHeb2vs9LxGGyxVcMCt4uoAi78j/fyqx8uBU=`.
Reserved concurrency is one; the existing exact EventBridge target/invocation
permission and narrow event/cursor-write role were checked.

Real scheduled cycles completed bounded sweeps with zero errors/throttling. Three
still-valid backlog events were accepted, two superseded events skipped, and old
accepted data remained unchanged. The controlled approval was accepted as
MessageID `489c91d1-3109-4933-bd7f-06261e0a7f0c` and observed in the approved work
inbox with the correct authenticated group destination. Provider tag searches
show one submission for each accepted event. The remaining request-to-Owner
check passed at 19:52 KST: the second synthetic account authenticated normally,
resolved the existing Restricted link and requested access. The scheduled sender
recorded MessageID `fbb6740c-f808-46bc-bed8-220fb2c28b91` on attempt one, and the
correct request email arrived in the approved work inbox. The actual Owner Review
Requests panel showed that pending request. The app session remained unchanged;
no sender was manually invoked. All nine event types also passed the production
scheduled-handler path with actual DynamoDB and the HTTP provider fixture. These
fixture results are not live inbox evidence for every event type or locale.

To roll back sending, disable the existing EventBridge rule **first**, then set
`CLOUD_PROJECT_EMAIL_DELIVERY_ENABLED=false` on the dedicated Lambda. Preserve
all other environment values and use the current Lambda RevisionId. Retain grants,
requests, events, leases, accepted MessageIDs and receipts. Do not delete backlog,
reset accepted records or revive terminal failures. Future infrastructure changes
must explicitly preserve the selected runtime activation. Rare duplicate messages
remain possible after uncertain external acceptance.

See [executed and reused evidence](evidence/pro117_focused_acceptance_20261014/checks.json).
Mobile runtime, exact released-client compatibility and peer review remain separate.


## A01–A18/R01 protected correction floor — 2026-10-14

Retain the family-aware backend/app floor with canonical member titles, optional
default-label metadata, asset-scope compatibility, relocation recovery and orphaned
private-draft discovery. Do not roll back to a reader that weakens managed-cache
recognition, treats publication acknowledgement as import, or ignores group/slot
accounting. Old incomplete/completed receipts, retained capabilities, pending
sessions and private snapshots remain evidence, not disposable temporary data.

Disable publication entry server-side first if a future deployment needs rollback;
keep authenticated status/abort and committed outcomes available. This correction
pass itself performs no deployment and does not change live scheduled sending.
The exact-member signing-key wiring in the local template is not evidence of live
IAM/configuration validation.

The native runner finalizer attempts owned cleanup and normal-build restoration
once across success, exceptions and handled signals, and records both outcomes.
A failed verification or cleanup must not report successful completion. SIGKILL,
power loss and host failure cannot guarantee restoration; inspect the recorded
build result before using the application after interruption. Protected archives,
hashes and executed/reused scope are recorded in the correction evidence.

### Localized presentation package (2026-10-14)

Package `lib/l10n/cloud_project_translations.dart` with the app and
`common/cloud_project_messages.py` with both sharing/destination and email
functions. Imports require those resources; partial file-only rollout is unsafe.
No schema, grants, publication/accounting state, permission floor or feature
switch changes accompany localization. Existing protected-reader floors remain.
Locale changes affect presentation only, never accepted event records, immutable
receipts, stored canonical names or cache authority. Preserve pending/accepted
outbox records when restoring compatible code. The local localization artifact
and source hashes are recorded separately from the prior correction artifact.
No deployment, production schedule change or live sending occurred in this pass.

## Current corrected deployment floor — 2026-10-15

The branded-link follow-up is now deployed to the sharing/email functions only.
Its package SHA-256 is
`e12d4a89e741ea192a154f94a9861b116ee5128693b0562aaf0941bc99857e3c`.
The other five cloud consumers retain the corrected `4c4cbff5…` package below.
The four changed common modules add URL presentation only. The website routes
and exact assets/headers were verified before activation; the production
`CloudProjectPublicLinkBaseUrl` is `https://www.mixroom.ai`. Setting it empty resumes
legacy URLs without resetting tokens, grants, receipts or accepted email records.
The optional `branded_share_url` must coexist with the legacy `share_url`; older
consumers retain their original API-origin validation. Preserve deployed public
website routes after activation because already-sent branded URLs depend on them.
The signing key and all family/accounting/recovery floors remain required. Do not
disable the existing scheduled sender as a side effect of a URL-format rollback.
See [branded-link evidence](evidence/pro117_branded_links_20261015/README.md) for
the deployed website commit, pre-execution change-set review and live checks.

The earlier alignment baseline used ZIP
`4c4cbff593ad7794ff7f9e8c1ebfa0322c9908d6472d6adf89ebfea306dd07e6`
across seven active cloud consumers; the two branded-link consumers above now
supersede that package without changing its protected data requirements. The Users-only avatar-reference helper
package is `2708b118529504328c4a2c1f9ec453dba5dbd52765fec6449d8a8ba396a115eb`.
Retain the current legacy Original preparation guard, family numbering, avatar
reference preservation, protected accounting/receipts and signing key. A photo-only
rollback may return to initials; it must not reverse publications, grants or email
outcomes. The two public-profile roles add only narrowly scoped photo reads using
the existing read-only download credentials. Live flags and scheduled delivery
were preserved. [Deployed package and focused verification](evidence/pro117_backend_alignment_20261015/README.md)
record the exact applied scope and the post-execution structural review.

The common cloud runtime baseline ZIP SHA-256 is
`74eff7a9d5f842a858b5f49087df69a810f1aa15171a242d61f94947d3047780`.
This is the family/accounting/receipt-aware package with current corrections and
English/Korean/Japanese backend messages. Preserve the destination's dedicated
share-key environment setting and exact-parameter conditional SSM read. Retain the
key; ordinary token rotation is unrelated.

At 2026-10-15 08:23:56 UTC, only the upload Lambda received the minimal legacy
Original preparation correction. Its deployed ZIP SHA-256 is
`c07dcb9811e63cff4a87189dab0997b0dc0a3585de99e1d92d3492e84cb363fa`.
Other functions and configuration are unchanged. Restoring the baseline to that
function reintroduces W01; it is not a schema downgrade. Compare current code
hash/RevisionId before restoring and retain sessions, receipts and reservations.
See [focused QA closeout](evidence/pro117_qa_closeout_20261015/README.md) for the
actual deployment and closed live verification scope.

Email activation is now infrastructure-managed and true, matching its already-on
runtime and one-minute rule. Disable scheduling first if an email blocker requires
rollback, then disable sending. Do not accidentally restore a historical false
parameter. The former live email ZIP included a manually applied metadata fix
that the older stack Code reference did not represent. Therefore a blind historical
template restore is insufficient: use the actual retained email package or this
protected corrected floor. Do not reset accepted records, delete pending events,
release uncertain reservations speculatively, or reverse committed access changes.

Four actual previous-live source/retained-record replays passed locally, including
pending/completed uploads, reset links/requests/emails, family tombstones and exact
Frozen resolution. They do not replace signed-client or mobile compatibility tests.
The current enabled profile is opt-in; disabling app entry does not remove managed
cache protection. See [October 15 deployment evidence](evidence/pro117_gap_closure_20261015/README.md) for artifact/check hashes and executed scope.

## Save/reopen correction compatibility — 2026-10-15

The local correction archives only an authoritatively absent, uninitialized replacement intent after a strictly matching newer accepted working base. Retain its immutable bundle and `superseded-intent.json`. Never use this rule for initialized, uncertain, completed or creation intents; never derive a base from listing data. Preserve account/session-bound provenance-only legacy acknowledgement and the preparation barrier together. Existing family/managed-cache protected floors remain required. No records or production configuration were changed in this pass; corrected app installation/native exit validation is pending. [Evidence](evidence/pro117_sharing_safety_review_20261015/README.md).

## Explicit legacy Original preparation — 2026-10-15

The local W01 correction treats absent `member_kind` as Original only at the explicit Owner preparation-inventory guard, consistently with its existing source context. It introduces no record migration/schema or new rollback floor. Existing family/Editor/accounting-aware floors remain required. Four retained-record replays pass through the corrected protected source snapshot; two oldest exact historical archives are missing and are explicitly unverified. Current production configuration/sending was not changed. [Workflow evidence](evidence/pro117_workflow_audit_20261015/README.md).

Workflow-audit UI follow-up W02: Recent retains loading until its first authoritative history read, with account-change/error handling; regression and affected Projects suites are recorded in the current workflow evidence. This changes no stored format or publication/lifecycle behavior. Fresh affected analysis retains 193 inherited findings and adds none. The current normal Mac build includes this follow-up; the iPad has not been updated in this pass.

## iPad sandbox relocation follow-up — 2026-10-15

iOS protected app readers must resolve retained library-relative bindings after a data-container UUID change. The current correction reads old records without resetting roles, receipts, bases or drafts; do not clear caches/history or downgrade to a reader that treats relocation as permission loss. The same-device CoreSimulator application-container move uses the same validation; it cannot rebind another user/device or cross physical/simulator roots. No persisted schema change is introduced.

## Comments create/read foundation (2026-10-16; not deployed)

The proposed comments table has Retain policies, deletion protection and PITR.
Its operation receipts/identity guards have no TTL. Disabling comments must not
delete the table, reset document identities, rewrite project files or clear
uncertain local work. Older sharing functions remain unaware of this separate
table; their records/protocols were not migrated by this increment. Existing
Editor/link/direct-access protected replay suites remain applicable and pass.
No comments rollback floor or live migration is claimed before deployment and
client integration. Gate activation on the remaining mutation, parent/account
cleanup and synchronization work in the [comments plan](project_comments_implementation_plan.md).

The [create/read contract review](evidence/pro11_backend_review_20261016/README.md)
only tightens invalid-input rejection and makes redacted responses portable. It
does not change stored keys/schema, permissions, deployment flags or the rollback
floor. Existing affected protected replay suites still pass.

### Replies and resolution reader requirement

The gated thread-operation increment retains old roots and receipts while adding
commit-ordered `THREAD#id#2#revision#messageId` replies, message-key identity
pointers and receipt entry keys. A foundation-only comments reader cannot read
reply keys. After any environment has accepted replies, retain the capable
comments function, or disable cloud comments while retaining its table; do not
enable an older comments reader against that data. Portable document schema v1
and existing sharing/music functions remain compatible. This increment itself
does not deploy or establish a new live rollback floor. See [acceptance and
retained-format checks](evidence/pro11_replies_resolve_20261016/README.md).

### Edit/delete retention requirement

The gated edit/delete increment retains portable v1, the same keys and receipts,
and adds a private per-entity deletion byte reserve on new rows. Existing root
guards without message-key pointers still work. Older pre-reserve rows keep
their original accounting; they do not receive the new full-cap deletion-space
guarantee. No production table/migration is claimed. Before activation, include
any retained staged data in capacity/rollback acceptance or start with a fresh
isolated staging table; do not discard production history.

After edits/deletions are accepted, keep the capable comments writer/reader or
disable comments while retaining its table. Earlier writers cannot enforce the
new mutation/empty-thread lifecycle and do not reserve deletion bytes. Parent
tombstones remain authoritative over every child and old receipt; a rollback
must never reconstruct content from original acknowledgement versions. Explicit
thread deletion retains underlying child rows for the later physical cleanup
integration. Source/music sharing readers are unaffected. See
[edit/delete acceptance](evidence/pro11_edit_delete_20261016/README.md).

### Historical import reader/writer requirement

The gated import increment keeps the same table, keys, portable major version and
receipts. It adds a private source-document binding on imported parents and
additive imported-by/time and resolution-provenance fields. Pre-import roots,
message guards and receipts remain readable and mutable. No deployment, production
retained-data migration or new live rollback floor is claimed.

After staging accepts historical imports, retain an import-capable comments
reader/writer or disable comments while retaining the table. Older readers may
replace unverified historical display with live-account fallback and older writers
cannot service pending imports or preserve resolution provenance. Do not roll back
by resetting IDs, reclassifying historical authors as verified, dropping receipts
or replaying history over existing versions/tombstones. Sharing/music readers are
unchanged. The earlier pre-reserve capacity caveat still applies. See
[import acceptance](evidence/pro11_imports_20261016/README.md).

### Parent/account cleanup requirement

PRO-11 now extends the existing hourly maintenance function with private HEAD
source/family metadata, a dedicated checkpoint and bounded comment-table writes.
After a confirmed permanent parent deletion, it retains terminal HEAD and removes
child bodies, identities and receipts. Never remove/reset that HEAD to repair a
failed retry or recreate a discussion under the same cloud identity. A restored
parent after permanent cleanup does not restore its discussion; use an explicit
independent project identity. Restore/backups require separate operator handling,
not automatic reconstruction from an old operation receipt.

Retain this cleanup-capable maintenance function after accepting the increment.
Disabling public comments does not disable cleanup; the existing maintenance
schedule controls it independently. Pausing that schedule retains data and delays
physical removal. Older staged heads lacking source metadata are deliberately
retained until an authorized mutation adds it; inventory those rows before
activation. No live migration, rollout or new deployed rollback floor is claimed.
See [lifecycle acceptance](evidence/pro11_lifecycle_20261016/README.md).

The [lifecycle follow-up](evidence/pro11_lifecycle_review_20261016/README.md) changes
cleanup progress only: byte-limited pages retain unfinished work, permanent binding
errors no longer hold the discovery cursor, and an unbound unpublished preparation
record does not retain a deleted private source. No stored format, IAM, resource
or rollback-floor change accompanies these corrections.

### PRO-11 read client rollback — 2026-10-16

Keep the client comments flag off until a compatible staged backend supplies
`project_binding`. Turning the read flag off stops this new reader and retains
its account-scoped cache; no music file, cloud discussion or pending operation is
removed. There is no new writable outbox in this increment. Do not promote it as
full cloud-comment support before outgoing/copy/version workflows are accepted.

PRO-11 outgoing root increment (2026-10-16): disabling the existing client comments
flag stops new reads/sends and retains the canonical journal and per-member views.
Keep pending operation UUIDs/payloads and recovery files; never translate a lost
response into a new create UUID. This slice has no deployment, new resource or
migration. An older read-only client does not process the new journal; preserve it
for a capable restore, and keep portable cloud materialization gated.


PRO-11 moderation UI (2026-10-17) reuses existing server `delete_message`
and `delete_thread` operations and transaction authorization. Optional device
capabilities are false when absent; no bundle/public schema or backend migration.
Queues retain immutable deletion payloads and private drafts through denied or
uncertain delivery. Preserve the canonical journal on rollback; older released
clients do not read it. Comments remain default-off, with no deployment.
[Evidence](evidence/pro11_moderation_20261017/README.md).


## Workspace sharing (PRO-214)

PRO-214 adds workspace quota fences and counters in CollaborationTable, separate from personal accounting. Deploy all workspace writers together before first scoped publication; ready counters depend on every subsequent legacy and shared mutation updating the fence. Disable new sharing/publication entry points before rollback, retain journals/receipts and grouped legacy-write protections, and never restore accounting-unaware writers without explicit accounting reconciliation. Workspace comment bindings and family history must survive rollback.
