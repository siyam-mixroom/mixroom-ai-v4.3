# Project And File Model

Owner: Engineering  
Status: Draft  
Last reviewed: 2026-10-16
Update trigger: Update this when project schema, clip storage, waveform
storage, asset import, backup/recovery, cloud sync, collaboration, or export
file behavior changes.

## Purpose

Mixroom projects combine timeline state, audio assets, generated data,
preferences, undo/recovery metadata, and optional cloud-facing state. This page
points to the code that owns those concerns and records the invariants that
should not drift.

## Client Entry Points

- `lib/helpers/project_manager.dart`
- `lib/helpers/audio_project_persistence.dart`
- `lib/helpers/project_version_store.dart`
- `lib/helpers/project_version_preferences.dart`
- `lib/helpers/project_undo_history_store.dart`
- `lib/helpers/cloud_project_service.dart`
- `lib/helpers/cloud_sync_preferences.dart`
- `lib/helpers/audio_export_plan.dart`
- `lib/helpers/export_save_dialog.dart`
- `lib/models/`
- `lib/screens/projects.dart`
- `lib/screens/audio_editor.dart`
- `lib/screens/audio_timeline_pro.dart`

## Backend Entry Points

- `backend/app_api/src/handlers/api_project_telemetry.py`
- `backend/app_api/src/handlers/api_collaboration.py`
- `backend/app_api/src/common/cloud_object_storage.py`
- `backend/app_api/src/common/cloud_project_permissions.py`
- `backend/app_api/src/common/cloud_project_downloads.py`
- `backend/app_api/src/handlers/cloud_project_download_authorization.py`
- `cloudflare/cloud-project-downloads-worker/src/index.js`
- `backend/app_api/src/common/collaboration_repository.py`
- `backend/app_api/src/common/project_telemetry_repository.py`

## What A Project Contains

A project can include:

- project name and metadata
- BPM, key, tempo mode, and timeline settings
- rows, clips, MIDI notes, automation, and effect state
- source audio files and generated audio files
- waveform and analysis data
- undo history and recovery metadata
- AI chat history and project context
- local/cloud sync preferences

Use the model and persistence code as the source of truth for exact field names.
This page should describe ownership and invariants, not duplicate every
serialized key.

## File Ownership Rules

- Project state should remain recoverable after app restart.
- Imported audio must have a stable project-owned location or a documented
  external-file dependency.
- Generated/exported files need clear naming and user-visible save/share
  behavior.
- Missing files should produce recoverable project-open behavior where possible.
- Schema or migration changes need tests or a manual migration check using an
  older project.

Action-first V3 execution does not introduce a project schema. Verified local
changes enter the existing compound Undo history and persistence path; failed
or rolled-back work must not be saved as a successful assistant completion.
PRO-62 moves V3 semantic planning to the backend but preserves client-side
project-context collection and the existing persistence and Undo boundaries.
No project-file field or migration is introduced by that cutover.

## Live project recovery (PRO-167)

Temporary audio-device failures retain the hydrated project and unsaved editor
state. Recovery recreates the device, preserving native row/clip IDs, instruments,
row/master effects, automation, loop settings, and the paused playhead. It does
not reload a saved project or replace Undo history. The native regression fixture
checks retained graph identity and non-silent audio, MIDI, and export across
repeated reopen cycles. See [comparison evidence](pro167_audio_recovery_comparison.md).
Project formats and persistence migrations are unchanged. Recovery after process
termination continues to use the existing saved-project restoration path.

## Export Interaction

Export is both an engine concern and a project/file concern. The engine renders.
The app chooses destination, format options, and post-export UX. Update this
page when export changes saved file names, file extensions, output folders,
share behavior, or recovery behavior after a failed export.

## Cloud Sync And Collaboration

Cloud sync and collaboration must treat local project files and cloud object
storage as separate responsibilities. Keep identity, access control, and object
paths documented when those flows change.

The first PRO-117 backend increment adds permission records to the existing
CollaborationTable. `cloud_project_group` owns a stable ID and one immutable
`owner_user_id`; `cloud_project_grant` associates a group and recipient account
with active/revoked Editor or Viewer access. Owner access derives only from the
group. Workspace membership, a group ID, and client-supplied roles do not grant
shared access. Cloud project/group/grant reads are strongly consistent, and
database read failures propagate so callers cannot overwrite an existing project
as if it were missing or silently acknowledge a revocation.

`ensure_cloud_project_group` internally prepares an existing personal cloud
snapshot using its original cloud ID as the group ID. A conditional transaction
checks source ownership, publication, revision and scope before creating the
group; retries retain the same group and owner. Grant changes/revocation update
the group's access version and grant atomically. Group/grant records are not
cloud-project entries and do not consume additional project slots or bytes.

This is a foundation release: no public group/grant/upload-session routes,
activation, links, invitations, automatic migration, or client UI are present. Preparing groups allow
only their owner to resolve access. Existing ungrouped projects keep their
current personal/workspace behavior. If a server record already has a `group_id`,
the common cloud access boundary validates the group and permits legacy reads
only for the owner; all legacy writes and deletion are blocked. Grouped workspace
records stay inaccessible until their storage/access mapping is implemented.

The internal `initialize_cloud_project_upload_session`,
`complete_cloud_project_upload_session`, and `abort_cloud_project_upload_session`
operations now publish one existing personal cloud Original for its owner.
They delegate to `cloud_project_upload_sessions.py` and reuse CollaborationTable
and the current S3/R2 adapter. A caller-scoped operation ID hashes to a stable
session identity; different inputs under that ID conflict. Initialization captures
the base revision, authoritative source/group state, storage routing, expected
size, and base64 MD5 checksum. Sessions expire after one hour; signed PUTs last
at most 15 minutes and require `Content-MD5`. The internal single-copy maximum
is 5,000,000,000 bytes. Legacy upload limits and request formats are unchanged.

Each session has independent staging bytes. Completion captures an opaque ETag
and conditionally copies to a fresh final key outside `pending-uploads/`; final
objects never receive writable upload URLs. After size/ETag verification, one
transaction checks source existence, owner, scope, metadata, pointer, revision,
legacy pending state, group identity/status/access version, and pending/unexpired
session. It attaches the group identity on first publication, advances the
Original revision, updates its group title, and records the completed result.
The source and result include `document_upload_session_id`; the completed
session records the verified final object's `published_etag`.
The group remains preparing; this does not activate sharing. Retrying completion
returns the recorded result even after a later save advances the project.

Abort and expiry conditionally close pending sessions and cannot undo completion.
A canceled attempt can delete its own uncommitted candidate. Uncertain database
outcomes retain candidate bytes; a timeout is not proof that publication failed.
Terminal records and every published object are retained indefinitely in this
internal increment. Editors, Frozen members, new projects and workspace-backed
publication remain outside this protocol.

### Authenticated revision-pinned delivery

The separate private Worker and authorization handler deliver one personal
Original published through the internal protocol. The manifest contains IDs,
owner/current role, revision, size, base64 MD5, opaque ETag, expiry, a gateway
content path and a transfer token. It contains no storage routing or raw URL.
Preparing groups remain owner-only. Active fixture groups allow directly invited
Editors and Viewers; recipient quota/plan checks are not part of reads.

Initialization discovers the retained completed receipt from
`document_upload_session_id`, then validates group, project, caller grant and
receipt in one transactional read. Current pointer, revision, size, owner,
Original identity, checksum and captured storage routing must match. Older
completed receipts are unchanged; a missing verified reference requires a fresh
internal publication. There is no scan or filename-based receipt lookup.

An account-bound, one-hour token selects this receipt for the entire transfer.
It never grants access by itself. Each GET, HEAD and range request verifies the
actual app bearer/session and current transactional access again. A later
publication does not change an existing transfer's bytes/revision; a new
manifest selects the latest receipt. Deleted sources/groups, revoked grants,
invalid scope/state and changed storage routing fail closed. A previously
authorized stream may finish after revocation/expiry; subsequent requests fail.

The backend signs a server-only GET/HEAD URL valid for 60 seconds with `If-Match`
and the retained S3 version ID where present. The Worker allows only configured
HTTPS origins, rejects redirects, normalizes single-range delivery through the
backend, checks upstream ETag/length/range, and streams with exact-length
enforcement. Authorization has a ten-second timeout; there is no permission or
CDN cache. Responses are private/no-store. Published object retention and
maintenance protection remain unchanged, including earlier publications.
The authorization function uses a separately configured read-only R2 credential
pair (or its S3 read-only role). Before signing, it checks the adapter's resolved
R2 endpoint against captured routing so secret JSON cannot select another account.

Consumers must validate the **full downloaded size and MD5** before associating
a local bundle with the manifest revision. Partial downloads/resumes must stay
within that token's receipt; failed/revoked/incomplete transfers must leave the
working cache intact. Existing
legacy personal/workspace presigned downloads and response fields are unchanged.
Backend/Worker templates retain explicit activation controls; normal app builds
include the enabled sharing configuration; group activation, link
access, shared-role app opening and Frozen delivery remain gated.

### Verified owner download and local cache

`CloudProjectService` selects the configured HTTPS gateway only when the app
flag is enabled and the record is grouped. The consumer then requires a personal
bundle Original owned by the current account and an Owner manifest matching the
account/group/project. Selected gateway failures never fall back to storage URLs.
Old models omit the optional group/member/publication fields safely; unselected
legacy personal/workspace downloads keep their existing route.

`AuthenticatedCloudDownloader` streams into a unique temporary directory while
counting bytes and computing MD5. Before import it verifies full size, MD5, ETag,
revision and checksum headers; rejects redirects, encoding/range surprises and
oversized manifests; and preserves the 512 MiB compressed, 1 GiB extracted and
512-entry limits. Manifest/headers time out after 20 seconds and body inactivity
after 60 seconds. Interrupted content is discarded; retry obtains a new manifest.
Bearer refresh is bounded before consuming successful content. Tokens/URLs are
never part of stored metadata or logs.

`VerifiedCloudDownload` supplies public provenance to an optional
`CloudProjectImportContext`. The incoming JSON contains `cloudAccountId`,
`cloudGroupId`, `cloudProjectId`, `cloudDocumentRevision`, `cloudSyncedAt` and
`cloudChangeFingerprint` before its commit; revision is never stamped afterward.
The manifest controls the revision/size even if the list is older. First import
gets a fresh local ID and no inherited family. An update preserves the local ID,
folder and Frozen-family links. Exact legacy cloud-ID owner associations acquire
the account/group tuple only through verified import, not list refresh.

`VerifiedCloudProjectCache` serializes account/group/project operations and
rereads the library before creating a cache. Matching uses that tuple, never
name or the packaged local ID. Existing Keep Device, Take Cloud and Keep Both
choices remain. The final update checks the local content fingerprint under the
same per-project write boundary used by saves; changes during download stop
replacement. Staged directory/JSON recovery restores pre-commit work. After the
JSON commits, cleanup failure retains the new project and leftover old assets
for a later cleanup attempt; it does not claim the old project is unchanged.

Local saves/recovery preserve verified association fields and reject an editor
snapshot from an older grouped revision. Fingerprints exclude association data;
independent copies and .mixroom exports strip it. Grouped caches bypass legacy
auto-sync, publication, detachment and replacement-copy fallbacks, including
when cached entitlements/listing rows are absent. Local owner editing remains
available. Disabled downloads retain completed local caches.

Before rebasing, compatibility metadata/assets are validated against the packaged
canonical source. Current WAV renders and canonical plugin state survive import;
stale/incomplete renders are never made current by rebasing. Missing plugins
still use the existing valid compatible projection or blocked-open/preparation
behavior. Owner download does not implement Viewer mode or shared uploads.

Account/session-generation guards remain alive through import and navigation.
Logout, replacement sessions and opening-flow disposal cancel the operation;
ordinary refresh of the same session leaves it valid. Recheck before import,
commit and navigation; clean operation-owned temporary files after consumption
or failure. See [cloud rollback instructions](cloud_project_rollback.md).

Owner accounting uses one CollaborationTable record containing readiness,
mutation version, project count, published bytes and reserved bytes. Session
initialization requires ready accounting and reserves only positive growth over
the current published size. Separate sessions reserve independently; retries
reserve once. Publication adjusts published bytes and releases its reservation
in the same transaction as the source, group title and completion receipt.
Abort, expiry and permanent source/access conflicts close the session and release
its reservation atomically. Same-size and smaller replacements consume no extra
slot or bytes and remain possible after a storage/slot downgrade. Growth rechecks
the owner's current personal entitlement, including catalog rules and overrides.
Database failures cannot become empty usage or default quota allowances.

The internal `reconcile_cloud_project_owner_quota(owner_user_id)` operation
bootstraps or repairs usage with a paginated strongly consistent table scan.
It commits only if the owner's mutation version has not changed. Every personal
legacy project mutation advances that version atomically; ready accounts also
apply their usage delta and check growth/new-slot admission in that transaction.
Legacy drafts count once, and pending legacy uploads reserve their growth.
Workspace storage keeps its existing allocation rules. Unprepared accounts keep
the legacy quota contract; no public request runs a bootstrap scan. Reconciliation
counts expired reservations until their conditional closure actually succeeds.
Existing storage response fields use the ledger when ready. Quota represents
current logical content and reservations, not retained historical object bytes.

`CloudProjectMaintenanceFunction` has a disabled-by-default hourly schedule
controlled by `CloudProjectMaintenanceEnabled`. It processes up to 100 indexed
session candidates, rereads their current records, persists a pagination cursor,
and repeats sweeps. It closes expired/invalid sessions through the same accounting
boundary. After a 24-hour terminal-state grace period, it removes staging and
unused candidates only within that session's exact prefixes. S3 cleanup removes
unused versions and delete markers; R2 uses object listing/deletion. Completed
receipts protect all winners even after a later save, while current published
pointers are also protected. Changed storage routing or failed authoritative
reads prevent destructive cleanup. Partial failures and late objects are retried
on subsequent sweeps. No TTL, bucket-wide purge or legacy upload expiry is added.

Legacy initialization, completion, abort, JSON/admin writes, deletion and organization storage purge now use
conditional record mutations that protect their read source and absence of a
group association. Destructive cleanup follows the successful conditional state
change. Listing re-reads every project candidate, including stale index rows
without a group marker, and preserves the owner's existing cloud ID. Grouped
legacy writes return an update message that preserves local work.

Organization purge verifies the project's current workspace/organization scope
with authoritative reads before conditionally deleting its record and cleaning
its objects. Stale workspace index entries cannot purge a personal group, and
scope read failures cannot falsely acknowledge a successful purge.

Legacy uploads retain their existing single pending slot and mutable final key.
Their conditional writes protect record identity and group association; the new
session protocol provides immutable, revision-checked shared publication. Every
shared save must use that protocol when client support is enabled.

Before activation, extend owner accounting to the remaining group-member flows,
complete revocable downloads, enforce DAW View mode, and verify deployed storage
and released applications. All project writers must deploy the accounting-aware
backend before preparing owner ledgers or enabling internal sessions. Pause the
internal protocol and call `invalidate_cloud_project_owner_quota(owner_user_id)`
for affected owners before older writers resume. This marks accounting unready
and blocks new sessions while preserving the legacy contract. Reconcile again
after restoring every accounting-aware writer. Pre-reservation internal pending sessions
must be aborted/expired and restarted; completed receipts and legacy uploads
initialized before this backend change remain supported.
The remaining implementation is tracked in
[the shared cloud projects plan](shared_cloud_projects_implementation_plan.md).

Backward compatibility is a release requirement. Preserve supported older
clients' existing personal/workspace cloud contracts and local workflows;
deployment must not automatically migrate all owned projects into the staged
group restrictions above. Local tests cover late legacy writes racing attachment,
unchanged personal/workspace requests, and uploads initialized before deployment.
Released-app checks must also cover legacy owner behavior when a project becomes
shared and uploads spanning deployment. Any unsupported
shared operation needs a specific update response that preserves local work and
cannot trigger missing/foreign-project detachment or automatic copy fallbacks.


## DAW shared access and independent copies

`DawProjectAccessContext` is supplied by the authenticated opening boundary before
loading the editor. It binds account/session generation, owner, group/member,
verified revision and role. It is never serialized as authority in project JSON.
The editor validates the existing account/group/project/revision cache association;
a missing or mismatched explicit shared context fails closed before native startup.
Local projects retain their existing policy. Owner and Editor local edits are
represented; grouped legacy publication remains blocked, and Editor publication
is not activated. Source history/access management remain Owner capabilities.

`CLOUD_PROJECT_VIEW_MODE_ENABLED` defaults true. An explicit false override gates
new Viewer entry while retained managed-cache protection remains independent.
The policy does not consult the switch to decide whether an established Viewer
can edit. Logout or session replacement invalidates shared access and cancels
pending autosave, tempo commits, MIDI input and AI work. Async persistence/copy
commits recheck the policy. Ordinary token refresh retains the same session.
Sharing permission is checked before the independent plugin-compatibility gate.

Viewer solo/mute and group collapse use editor-session maps and cloned group
presentation state. Canonical rows/groups, undo history and dirty flags do not
change. Reopening clears these overlays. Native graph reconstruction and playback
automation remain available; interactive native plugin windows are denied.
Inspection renders use operation-owned temporary storage outside the project.
Recovery reads do not repair the source. Viewer autosave is intentionally
suppressed, including startup, background and exit flushes.

`saveIndependentDawProjectCopy` holds the existing source write boundary, checks
normal local-copy limits and the session, and writes only its new destination.
The copy receives a fresh local ID, has cloud/access/family associations and
inherited recovery/undo/version records removed, and starts a local editable
editor. Available plugin state/assets are preserved. An unavailable-plugin copy
requires current packaged compatible audio and promotes WAV assets only into the
destination; stale/missing renders fail without changing the source. The existing
Frozen-copy operation is not used because it writes family links to the Original.
A committed copy is retained even if later navigation or cleanup fails.

Viewer audio export uses the current playback graph and may include listening
solo/mute. Independent `.mixroom` exports use canonical content, exclude listening
overlays, and strip associations and inherited undo data in both main and
compatible project JSON. Export settings are session controls, not source edits.
No source save or compatibility preparation is performed for either export.
Recipient downloads/navigation and live permission refresh remain deferred.

## Verified recipient caches

Direct-Viewer personal Originals use the ordinary library's
`.shared_cloud_cache_v1/<sha256(accountId)>/<project-folder>/` managed location.
Neither container level contains `project.json`. The exact pre-increment flat
reader therefore skips these caches while retaining ordinary Owner projects and
independent copies. Current enumeration counts physical projects across both
locations; Projects displays a managed cache only to its matching signed-in
account. Copies use the ordinary root. No legacy cloud listing exposes recipients.

Project JSON retains the downloaded account/group/project association, local ID,
base revision and synced content fingerprint. It does not authorize access.
The external `.shared_cloud_cache_v1/.access_v1.json` registry is version 1 and
contains only verified owner/Viewer identity, exact folder/local-ID binding,
imported revision/size/MD5/ETag, fingerprint, owner label and verification time.
It contains no bearer, transfer token or signed storage URL. Registry writes are
serialized and use flushed temporary-file replacement.

Before a verified content commit, the registry stores previous and candidate
provenance in a pending record. After content commits, bookkeeping finalizes it.
Only the shared cache coordinator may resolve that pending record through the
existing incoming/outgoing import markers. It chooses an exact authoritative
old/new identity and revision; ambiguous content or unsupported/corrupt records
remain blocked with files retained. A post-commit bookkeeping failure reports
committed content needing access recovery, rather than claiming an unchanged
source. An interrupted first import without enough provenance to resolve remains
blocked; no guessed association or role is assigned.

Access refresh never stamps a newer base revision. Online On Device reopening
uses manifest initialization with the existing six-second budget; timed-out
refreshes are cancelled. A clean verified update retains the folder/local ID,
works at the physical local limit and takes no Owner history snapshot. The final
write lock rechecks local content. Changed content is retained read-only with an
independent-copy option. Canonical plugin state and current compatibility WAVs
retain their existing validation/rebasing rules; loading cannot prepare or repair
a Viewer source.

Every managed location requires a verified Viewer context before DAW loading,
regardless of entry switches. Missing/mismatched access cannot become editable
local access. Signed-out/wrong-account opening is blocked. Explicit cloud denial
fetches no object and has no raw-storage fallback. Explicit On Device opening
can retain previously verified read-only bytes for the matching account when
offline, revoked or delivery-disabled; it grants no new cloud access. Account or
session replacement invalidates pending operations and the established DAW policy.

Managed menus offer Save a copy, audio/bundle export and Remove from Device.
Rename, source history/restore, legacy sync and detachment remain guarded at their
callbacks. Copy/export representations strip associations and exclude transient
solo/mute. Remove from Device deletes only that cache and its registry binding
after successful local deletion; it changes no grant or cloud project. If deletion
succeeded but registry cleanup failed, the next verified cloud open conditionally
retires that exact missing binding before importing anew.

## Gated Viewer invitations and discovery

Invitation and email-intent records live only in CollaborationTable; `.mixroom`
bundles and recipient cache provenance do not contain them. The disabled
`CLOUD_PROJECT_SHARING_ENABLED` boundary accepts an existing account as a direct
Viewer of one already-published personal Original. It neither creates a project
nor charges recipient cloud quota. The first invitation activates only a fresh
preparing group with access version zero, in the same transaction as its grant,
operation receipt and email intent. Source identity/publication and owner quota
remain unchanged. Existing internal upload sessions still detect changed group
access versions and close reservations through their normal conflict lifecycle.

Version-1 `cloud_project_invitation#<hash>` records bind owner/operation ID to a
normalized request fingerprint and durable completed result. A recorded retry
does not resolve the identifier again, change a grant or restore revoked access.
`cloud_project_email_event#<hash>` records identify the winning invitation and
grant, verified destination, event type and pending/skipped state. Username-only
invitations succeed with `skipped/no_verified_email`. No email body, credential,
provisional link, TTL, queue or delivery worker is stored or introduced here.

The authenticated shared listing queries existing user-index candidates and
validates current grant/group/Original/completed-receipt snapshots. Its safe
descriptors include the owner's public profile, Viewer role and current
publication metadata; they expose no storage location or download credential.
Listing may lag index propagation and a filtered page may be empty with a cursor.
Listing revision remains discovery metadata: only verified import advances a
cache's revision. The existing downloader refreshes permissions independently.
Recipients remain absent from legacy Owner/workspace listing.

### Sharing UI discovery does not change project provenance (2026-10-10)

The gated Shared with Me list is display/discovery state only. Refreshing names,
roles or publication revisions never stamps a cached project. Explicit Shared
open/copy/export requires current manifest authorization and the existing verified
cache coordinator; an unchanged cache is reused and a newer revision is committed
only with verified content. On Device retains explicit offline read-only opening.
Invite attempts live only in the Projects session and add no project JSON fields,
registry schema or persistent queue. Owner Share project requires an exact
account/group/project association plus a supported publication descriptor. Local
Remove from Device does not alter grants, cloud receipts or published content.

### Owner people list and removal (2026-10-10)

No project JSON, cache registry or publication schema changes are introduced.
The additive CollaborationTable `group_entity_idx` (group_id/entity_id, KEYS_ONLY)
discovers grants; transactional current records authorize listing. Grant versions
hash canonical identity/role/status/invitation/timestamp fields and confer no
permission. Conditional Viewer removal preserves unrelated grant fields, keeps
the group active and advances only access_version/updated_at. Durable
`cloud_project_removal` receipts and `project_access_removed` email intents commit
with revocation. Email intents retain the prior grant/invitation identity and a
current verified destination or skipped/no_verified_email; no delivery occurs.
Terminal records have no TTL. Old removal/invitation retries cannot retarget a
later re-invitation. Removal affects future cloud authorization/discovery; local
verified bytes and independent copies are retained under their existing policies.


## Invitation targets and email delivery records

Invitation URL handling adds no permission or revision field to project JSON.
One version-one `cloud_project_invitation_destination_v1` preferences record
contains group/project identifiers and a timestamp only, expiring after 24 hours.
It is outside source projects and the managed-cache access registry. It is never
an authorization credential. Exact resolution supplies discovery metadata; only
authenticated manifest/import provenance advances cached bytes and revision.
Copies/exports and managed-cache recognition retain their existing protections.

The existing CollaborationTable version-one email event gains additive delivery
metadata: attempt count, next-attempt epoch, lease identity/expiry, safe outcome,
Postmark MessageID and acceptance time. Statuses are pending, sending, accepted,
skipped and failed. Immutable invitation/removal receipts are unchanged. No TTL
or destructive migration is added; accepted/skipped/failed records are retained.
The dedicated delivery cursor is an operational record, not project state. Neither
claims nor acceptance changes grants, publications, owner quota or reservations.
Previously pending events without delivery metadata start with zero attempts.

## Owner publication provenance and recovery intent

An acknowledged Owner session adds `cloudPublicationId`, `cloudPublishedName` and
`cloudPublishedAssetsFingerprint` alongside `cloudAccountId`, `cloudGroupId`,
`cloudProjectId`, `cloudDocumentRevision` and `cloudChangeFingerprint`. Revision,
group and snapshot fingerprint/title are committed together with an atomic JSON
replacement under the project-write lock. The fingerprint describes published
content, not edits performed during transfer. Asset fingerprints detect changed
bytes with unchanged JSON. Queued local saves preserve confirmed Owner provenance
and cannot lower its acknowledged revision. Verified replacement clears the Owner
publication marker so an old editor cannot overwrite a newly downloaded revision.
These fields are excluded from content fingerprints and removed in independent
copies/exports. Original/Frozen relationships are never rewritten by publication.

The version-one journal lives outside source directories at
`.cloud-publications/<account-hash>/<cloud-project-hash>/intent.json`; immutable
bundles live beneath operation UUIDs there. It binds account/cloud project, local
ID/directory, fixed base, snapshot title/fingerprint, size/MD5, owned bundle and
optional completed receipt. It is recovery evidence, never permission. Atomic
replacement precedes the first initialization request and local acknowledgement.
No bearer, signed URL or storage secret is persisted. Wrong binding, unsupported
version or corruption blocks recovery and retains files. Only operation-owned
files are removed after established closure or successful acknowledgement.

Shared-source duplication also excludes inherited recovery/undo directories and
embedded history. Its compatible projection receives independent identity and
no cloud/family metadata; it never rewrites the source. Canonical independent
copies discard stale optional renders in the destination instead of rebasing them
into apparently current audio. Missing-plugin rendered copies still require
verified current renders and preserve canonical plugin state in the source.

## Critical cloud correction pass (2026-10-11)

Legacy bundle completion and JSON/admin publication now create a fresh object
key per attempt before the existing conditional pointer/accounting transaction.
Stale or duplicate completions cannot overwrite the bytes selected by a winning
record. Existing mutable keys remain readable; S3 reads pin a recorded version
when present, while R2 reads omit version IDs. No migration or old-client request
change is needed, including uploads initialized before this backend change.
Published and uncertain objects are retained; this pass adds no destructive
orphan cleanup or revision-retention policy.

Verified recipient cache recognition and trusted read-only editor startup do not
depend on entry build flags. Disabling new Viewer delivery cannot make a cache
editable or prevent explicit matching-account On Device playback, copy or export.
Registry, association, revision and session validation remain mandatory.
## Retained Owner preparation across account changes

A retained `.cloud-publications/<account hash>/<cloud project hash>/intent.json`
protects the corresponding cloud association even when another account is signed
in or new entry flags are disabled. Manual and Auto sync select the session
protocol whenever any account partition retains that intent. Only its original
account may recover it; another account cannot create a replacement intent,
silently detach the source or publish through legacy fallbacks. Legacy cloud
deletion cleanup also preserves grouped or pending-intent provenance until normal
authoritative recovery/closure resolves it. Independent copies remain ordinary
local projects. These files contain no credentials and confer no authorization.

## Editor publication provenance

This backend increment does not change local project JSON or enable Editor app
opening. A project record's `user_id` remains its Owner; `updated_by_user_id` is
the actual publisher. Upload-session `user_id` is the operation's authenticated
uploader, `owner_user_id` is the Owner charged for reservations/published bytes,
and new sessions record `uploader_role`. Editor `grant_snapshot` captures the
canonical direct grant, including invitation identity when present, for final
transaction guards and retained receipt validation. Older Owner receipts without
these fields retain their original Owner-only interpretation.

Editor publication preserves the Original's ID, owner, group, scope and unrelated
metadata. Only its accepted content/revision/name and group title change. The
current source publication reference points to the winning completed session;
a historical uploader grant is not re-authorized when another permitted account
reads that committed revision. Current download authorization remains mandatory.
Owner ledgers count pending Editor reservations via `owner_user_id`, including
expired reservations until conditional closure. Copies/exports keep the existing
association-stripping behavior; historical uploader roles confer no local access.

## Editor device drafts

Managed recipient locations remain account-partitioned under
`.shared_cloud_cache_v1`. Access registry record version two retains imported
revision/size/MD5/ETag, source fingerprint, title and asset fingerprint separately
from `access_role` (editor/viewer/none) and `access_verified_at`. Existing version-one
Viewer records are read compatibly and cannot establish Editor permission.
Authorization refresh never writes project JSON or advances its imported base.
An authoritative denial persists read-only access in current and retained pending
records, even if destination resolution or transfer/import fails. A known final
Viewer downgrade is retained before importing content. Recovering a pending import
cannot resurrect the previous Editor role.

Editor persistence keeps cloud account/group/project association and the imported
revision/synced fingerprint. Undo/recovery belongs to this device draft; verified
Editor imports discard bundled Owner history. Committed recipient import finalization
and recovery strictly clear old device undo/recovery before exposing the new cache
baseline. Cleanup failure retains pending access bookkeeping; an uncommitted
import retains the old Editor history. Source snapshots/history remain Owner-only. Device saving does not initiate Editor publication; the manual path is described below. Copies/exports strip associations and
inherited history, and compatibility preserves canonical plugin state.

Private draft recovery lives in the account container's `.draft_recovery_v1/<uuid>`.
Its container has no project.json and is skipped by flat library readers. Each
snapshot contains project.json, required audio/compatibility assets and `.draft.json`
written last with versioned cache binding/base and timestamp. It consumes no copy
slot, survives cache removal, and has no automatic retention/deletion. Recovery
into an independent library copy checks account/session and normal creation limits;
the private descriptor is removed from the copy. At the full device-project limit,
explicit confirmation may replace the selected cache with an independent recovered
draft using the same slot. Both the selected snapshot and the current draft are
retained privately; cloud access is unchanged.

A `.replace_<cloud identity hash>/.replacement.json` marker records that local
replacement's old cache binding, reserved ordinary destination and fresh copy ID.
The candidate is staged outside counted library locations before moving the cache.
Restart recovery restores the exact old cache before commit, or finishes bookkeeping
for a validated committed copy without deleting it. Ambiguous/mismatched outcomes
keep their files and fail closed. Managed-cache enumeration and cloud recovery run
this check before retiring a missing binding. No credentials are stored.

Session invalidation stops recording/MIDI capture before private snapshotting.
An unfinished native take is retained among the snapshot's audio assets rather
than being published into the invalidated source. Such an uncommitted take may
require importing its retained WAV when recovering a copy; native microphone
capture/invalidation is not claimed from playback-only harness evidence.

Older Viewer records have no asset baseline. A fresh Editor upgrade preserves
those cached assets privately even when JSON has no detected changes. This avoids
discarding asset-only work while establishing the new verified baseline.

## Editor publication acknowledgement

Manual Editor publication adds version-two `.cloud-publications` intents with
Owner/uploader role and exact account/group/project/local binding. Credentials,
transfer tokens and signed URLs remain excluded. The immutable snapshot baseline
(content fingerprint, title and asset fingerprint) is distinct from current local
work. Private Editor undo/recovery and cloud/access metadata are excluded from the
published bundle; local records remain intact. Older Owner intents remain version one.

The existing access registry now tags a pending record with
`pending_kind: "publication"`. Untagged pending records retain import semantics.
The publication candidate includes the winning `publication_id`, verified
revision/size/MD5/ETag, uploaded baselines and retained access. Its previous baseline
is persisted before merging provenance into the latest project JSON. Finalization
updates only provenance/registry; it must not run import cleanup, clear private undo
or recovery, replace assets or create Owner snapshots. A pending or mismatched
binding stays protected until authoritative recovery. Wrong-account recovery fails
closed and observed Viewer/none access cannot be restored by an Editor receipt.

Project provenance uses the existing `cloudPublicationId`, accepted revision, synced
content fingerprint, published name and asset fingerprint. Local save/recovery
preserves the accepted base; newer content/title/assets remain unpublished. A live
DAW acknowledgement updates its trusted same-session context without native reload
or undo-stack reset. Source fingerprints exclude these provenance fields, and
independent copies/exports strip associations and inherited history.

A supported rollback app must recognize publication pending records separately
from imports. An older reader that treats them as imports is unsupported once
these records exist; preserve journals, receipts, registries, drafts and private
recovery when disabling/restoring. See the rollback runbook for recorded artifacts.

## Editor Auto publication and clean hydration

Auto publication adds no project, upload-journal or recipient-registry schema.
It uses the existing tagged publication acknowledgement and trusted imported or
accepted content/title/asset baselines. A winning receipt acknowledges only its
immutable snapshot; newer device work and private undo/recovery remain intact.

Loading a clean Editor bundle does not schedule a startup rewrite. An unchanged
Editor checkpoint, including Back, preserves the verified representation instead
of serializing native hydration defaults as edits. Real Editor mutations still
use the existing local autosave/checkpoint paths. Background flushes existing work;
it cannot invent an edit or initiate publication. Independent copies continue to
strip shared associations and use the ordinary local-project behavior.


The Editor Auto slice is locally verified against the unchanged protocol and
registry formats. Evidence: `/private/tmp/pro117-editor-auto-w6evaevo/checks.json`.
All nine native journeys and existing delivery/publication regressions pass;
default-off switches and protected rollback requirements remain in force.

## Retained access reductions while the editor is open

Permission refresh changes registry access fields/verification time only. It does
not stamp project JSON, replace assets, advance the downloaded base or replay
Owner history. `retainAccessCheck` serializes against existing registry mutations,
validates the cache/account/Owner/local-ID/directory binding, and merges the
least-permitted role across current and pending import/publication records.
Stale Editor responses and rollback of pending bookkeeping cannot erase a Viewer
or none reduction. Existing Viewer records remain compatible and protected.

There is no new registry/schema or recovery format. Private preservation rereads
authoritative publication bookkeeping, merges accepted association metadata into
the live model and stores model/undo/required assets outside the source. It may
finish a recorded publication acknowledgement; it cannot finish an incoming
import while the DAW is open. Playback and inspection do not write the source.
Recovery failures retain files and the window's state with writes frozen.

An upload cancelled by refresh retains its journal and immutable bytes until
authoritative conditional closure or receipt recovery. A completed save remains
committed. Acknowledgement may advance provenance while current access stays
Viewer/none, and cannot replace newer local draft content.

Access-loss preservation also captures live native hosted instrument and row/group/master effect state into private recovery only. Editor compatibility WAV rendering uses an operation-owned sibling staging directory and checks the policy again under the existing project-write lock before committing assets/metadata. Revoked continuations cannot publish late source renders. Missing-plugin listening projections retain packaged canonical state.

Legacy Viewer registry records retain optional `access_role` (`viewer` or `none`) and `access_verified_at` while keeping record version 1. They never carry Editor authority or invent title/asset baselines. Older protected readers continue treating them as Viewer caches and preserve the stored fields; current readers retain denial across refresh/restart. Version 2 Editor provenance is unchanged.

Permission-refresh retained-record compatibility is locally verified against
both current and preceding protected readers, including version-one Viewer
denial and a pending publication acknowledgement. Refresh changes no imported
baseline, source document or asset merely to record access. The complete local
evidence is `/private/tmp/pro117-access-refresh-n442qnir/checks.json`; protected
artifact hashes and disable/restore requirements are in `cloud_project_rollback.md`.

## Editor discovery does not change project provenance

Editor invitations and conditional removal reuse existing grants/receipts/events.
The app's optional `discoveryRole` belongs to a cloud descriptor, not project JSON
or the access registry. Listing refresh never advances a cached base or establishes
editable access. Shared Editor draft status uses the existing verified registry's
content, title and asset baselines; removal preserves downloaded files and private
drafts under the existing access-reduction policy. No project format migration or
automatic grouping accompanies the sharing UI.

## Direct-access request metadata

Role changes and Edit requests persist only in backend grant/request/operation/email
records. The app retains transient request/confirmation state outside the source
project and refreshes it from authenticated APIs. No project JSON field, cache
registry version or content fingerprint is added. A request, approval or list
refresh cannot stamp the downloaded base or enable editing. Existing verified
reopening supplies an upgraded context; access reduction preserves Editor work
privately using the established registry and recovery boundaries.

## Link capability and request provenance (2026-10-12)

Retained library bookkeeping resolves iOS application-container UUID changes while
preserving exact library-relative paths and subsequent account/identity checks.
CoreSimulator supports this only within the same user's same simulated device.
This changes no project content, permission, revision or persisted schema. See
[acceptance closeout](evidence/pro117_acceptance_closeout_20261015/README.md).

Retained version-one capabilities are scoped to account/group/Owner. Their
initial member identifies the historical link destination, not a restriction to
that member. Every selected member still requires current backend authorization.
Recent without a cache resolves its exact remembered member with the retained
capability; it never substitutes the current default or establishes permission.

The version-four Frozen creation journal keeps safe creation/member identities
in its completed receipt. Existing incomplete receipts recover from the same
operation's authoritative completed status before any local acknowledgement.
Recovery cannot initialize or transfer again after a recorded completion. The
private candidate and immutable bundle survive unavailable or mismatched status
and denied/disabled target download. Only current target authorization establishes
the imported cache role. Retry does not save/render its source; unsaved source
work remains open, and changed private candidate content is retained.

Shared-cache verified metadata may include `access_source: direct/link` and a
nonsecret `link_reference` containing hash locator and integral generation. These
fields describe the authenticated read; they never confer edit permission or
advance imported revision. Registry and copy/export protection remain unchanged.
A running Viewer still cannot upgrade from listing/request outcomes.

Raw share tokens are account-bound in existing SensitiveStorage, outside cache
registries/source folders. The pending share handoff is version two with token and
timestamp and expires at 24 hours; ordinary identifier-only version-one handoffs
remain compatible. The macOS storage fallback remains the documented preferences
implementation; no source-file or authentication-storage migration occurs.

Backend link identity/generation/hash lives on the group with retained immutable
hash locators. Current generation/enabled/mode governs fallback access. Version-two
link-authorized requests capture a nonsecret reference and direct grant snapshot,
including absence/revocation. Reset retains submitted request cycles; approval
compares their original grant state and creates direct access atomically.

## First publication and device-local Recent (2026-10-13)

No project format migration is introduced. A first Owner publication merges the
existing cloud account/group/project, accepted revision/publication reference and
synced snapshot fields into the current local document. Local `projectId`, folder,
Original/Frozen family and newer working content remain unchanged. Independent
copies remove these associations and bundled-Demo provenance, allowing an editable
copy to qualify as a new Original without making packaged Demos publishable.

Creation journals are version three, tagged `source_mode: create_original`, and
contain base zero, stable local/cloud binding and a retained immutable bundle.
Replacement journals keep their existing interpretation. No credentials or signed
URLs enter either journal. An acknowledgement failure retains its receipt/bundle;
recovery cannot erase an accepted association through a queued older local save.

`<library>/.project-library/recent-v1.json` is a serialized, atomically replaced
version-one history outside source project directories. Rows contain source kind,
local ID/directory, optional account/cloud/group IDs and last-opened time. They
contain no revision, role, grant, capability or credential. Names/freshness/roles
come from current library and verified cache records. Managed recipient bundled
timestamps never bootstrap history; ordinary legacy `lastOpenedAt > createdAt`
can bootstrap once. First publication changes a local reference to its account/cloud
identity without advancing recency. History failure affects Recent only and cannot
turn a successful editor load into a failed load or make a protected cache editable.

Managed recipient Originals do not participate in ordinary local family grouping.
An Owner's packaged `familyId` cannot merge a recipient cache with an Owner folder
or another account's cache on the same device. The files and Owner Original/Frozen
relationship remain unchanged; cache identity still comes from verified registry
bindings. Shared Frozen-member grouping uses the verified registry membership
contract below, rather than trusting bundled local family fields.

## Shared family members

Verified grouped documents retain `cloudMemberKind` (`original` or `frozen`) with
account/group/member identity and accepted publication provenance. Verified import
also establishes `mixKind`; bundled family fields cannot establish membership or
access. Cloud provenance is preserved through saving/recovery, excluded from
content fingerprints and stripped from independent copies/exports. Managed
Editor renames change only the document title under its write lock; cache folders
and working bases stay fixed. Original publication updates the group title; a
Frozen publication does not.

The existing managed-cache registry uses record version three for Frozen members,
with `access_schema_version` retaining the existing Viewer/Editor access format.
Old versions one/two continue describing Originals. Missing/unknown member
provenance blocks opening. Cached membership is grouped only from verified
registry bindings; Frozen-only caches need no local Original. Each account/group/
member has one cache. Owner local Original/Frozen relationships remain local.

A confirmed `GROUP_NOT_FOUND` is retained across every matching account/group
cache, including pending bookkeeping. A confirmed missing member reduces only
that member; it does not revoke siblings. These access writes change no source
JSON, accepted revision, assets or history. Failed retention blocks unrestricted
opening. Verified Owner imports commit their materialized asset baseline with
the incoming content, so unchanged downloads are not labeled unpublished work.

Whole-family preparation retains an account-scoped version-one inventory outside
source directories, alongside the existing individual publication journals. New
member journals use version four, a fixed base zero, Owner/uploader/source identity,
private candidate binding, immutable bundle and winning receipt. Editor candidates
stay private until current authorization and verified import establish a managed
cache. Failed/uncertain creation keeps candidate/receipt evidence. No family
metadata is written to the source recipient cache.

Recent history reads version one compatibly and writes version two. Cloud entries
deduplicate by account/group and remember the last successfully opened member;
association changes preserve the opening time. Retained member/group deletion
markers prevent a device reopen from recreating a deleted cloud reference. They
contain identifiers only, never permissions or tokens. Cloud deletion leaves
device files and private recovery intact; protected cached inspection and
independent copying remain available to the matching account.

## Sharing correction compatibility (2026-10-13)

Owner sharing portability update (2026-10-15): a compatible audio sidecar is
optional for sharing canonical source. Share in the active capable DAW attempts
to prepare it automatically; library sharing uses the saved source. Bundles retain
canonical plugin state and include only current compatible projections. Devices
without the required plugins/current audio retain the existing playback block,
while sharing/invitations remain available. This creates no Frozen member, changes
no family relationship or accepted baseline by itself, and adds no project-file
field. Editor publication/copy compatibility rules remain enforced. The Share
notice is presentation state, not permission or publication provenance.

Restrictive DAW contexts retain verified Original/Frozen kind, member/cache identity,
account/session, Owner and accepted revision. Historical Editor receipts may advance
accepted provenance but cannot restore editing. Access checks do not advance a base;
acknowledgement-driven status compares the known cloud revision with the accepted
context. An old save lacking newer association fields retains its work/identity and
unknown base; discovery must not invent provenance. See the compatibility evidence.

### Recipient card timestamps — 2026-10-13

Managed On Device cards display downloaded presence instead of interpreting the
bundle's lastOpenedAt as this recipient's opening time. Recent reads its existing
device-local history. This adds no project/registry field or source write. Green
Can Edit/red View Only badges remain display-only; trusted cached provenance and
current authenticated checks still determine DAW access.


## Audit correction persistence — 2026-10-14

Publication intents and managed-cache records optionally tag the asset baseline
`assets_fingerprint_scope: all_assets_v1`. This includes audio and retained
compatibility assets consistently during capture, acknowledgement and dirty
checks. Older untagged intents are upgraded only from a matching retained immutable
snapshot; unexplained current asset differences are never marked synced. This
local tag changes no initialized bundle bytes or public request fingerprint.

A relocation repair changes only an intent's directory binding after the old
path is absent and exactly one directory matches its account, local/cloud IDs,
group and base/confirmed revision. Ambiguity preserves the journal and blocks
acknowledgement. Directory-moving Owner rename serializes with publication.

Managed import keeps the canonical title even when its allocated directory needs
a collision suffix. Default Frozen display labels are separate from that title;
no heuristic strips previously edited draft names. Owner Frozen acknowledgement
may establish a missing Original family association; it never modifies Editor
source family metadata, and unchanged association merges do not rewrite files.

Completed private `.draft_recovery_v1` snapshots survive cache removal. On Device
lists valid same-account orphaned snapshots and recovers independent copies through
the existing copy boundary. Recovery grants no cloud permission and obeys local
copy capacity; full capacity leaves the private snapshot intact.

## Legacy cloud acknowledgement correction — 2026-10-15

A confirmed ungrouped legacy upload merges cloud provenance into the latest local document under the existing write lock. It preserves newer content, title, undo and family data; the synced fingerprint/title describe the uploaded snapshot. Bind account/session and local/cloud identity; reject grouped or managed-recipient use. Support historical project/cloud ID and revision aliases. Compare revisions only within the same cloud identity: an existing independent-copy fallback may legitimately start a new identity at revision 1. A late receipt for the same identity cannot lower an already accepted revision. This changes no project schema or upload API. [Verification](evidence/pro117_sharing_safety_review_20261015/README.md).

### Single-member family presentation (2026-10-16)

A cloud group remains the accounting/access identity even when it contains one
member, but the library renders it once. A surviving Frozen-only group retains its
group title and the member's distinct canonical title. This changes no registry,
project schema, publication, permission or local binding. Device status for Owners
is derived from ordinary associated local projects, while recipient status retains
the managed-cache registry. An absent baseline is never presented as cloud synced.

## Browse default — 2026-10-16

The library default is Browse / On Device. Entering Projects or switching tabs
records no successful open and advances no Recent history or cloud provenance.

## Saved sample-folder access (PRO-166)

Sample-library roots and access tokens remain device-local preferences scoped by
account, outside project bundles. Failed restoration preserves a saved reference;
successful restoration replaces an obsolete path instead of appending an alias.
Reselection renews access without duplicating the root and preserves the old token
if renewal fails. Superseded grants release only after replacement succeeds and
no retained root references them. Preference keys and legacy path-only records
are unchanged; no project-file migration is needed.
