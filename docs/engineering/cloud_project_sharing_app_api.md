# Shared cloud project app consumer

Owner: Engineering
Last reviewed: 2026-10-18
Update trigger: Sharing flags, invitation/access/listing contracts, Projects state, or recipient opening change.

PRO-11 readiness (2026-10-18): cloud comments are included in ordinary builds
and enabled in the deployed backend. Read-authorized Viewers, Editors and team
members can comment without music-write permission. The per-device Comments
visibility toggle remains available in Project Settings. Historical default-off
read-client notes below are superseded. [Current acceptance](evidence/pro11_viewer_readiness_20261018/README.md).

The Projects sharing workflow uses the existing App API and authenticated download
Worker. The corrected backend is deployed as recorded in
[October 15 deployment evidence](evidence/pro117_gap_closure_20261015/README.md).
Normal Flutter builds now include all supported sharing entries, current access
refresh, Owner/Editor publication and final navigation, with the verified public
production routing. No build opt-in or special account setup is required.
`config/cloud_project_sharing.production.json` is an optional matching profile.
Explicit false overrides and service injection remain for isolated recovery tests;
they cannot grant permission or bypass protected caches. Alternate routing must
stay HTTPS and must not introduce production loopback routes.
Invitations and discovery do not check paid-plan or upload capabilities.

## Requests and trusted results

`CloudProjectService.inviteViewer` posts to
`/v1/cloud-projects/groups/{group_id}/grants` with `operation_id`, a username or
email `recipient`, and fixed `role: viewer`. It validates the returned invitation
ID, owner/group/project, public recipient identity, outcome, and email-event
status. `granted` records access; `already_has_access` records an unchanged grant.
An identical recorded retry confirms the original invitation and does not imply
that later revocation was undone. No UI claims email delivery. Pending/skipped
email bookkeeping is consumed by the separately gated delivery handler. A receipt
continues to describe access, without claiming provider acceptance or inbox delivery.

`CloudProjectService.listSharedProjects` requests
`/v1/cloud-projects/groups/me?view=shared&limit=25`, passing the opaque signed
`cursor` on subsequent pages. A successful empty page can still have a
`next_cursor`. Rows must describe an active personal Original with Viewer role,
matching owner/profile IDs, positive publication revision/size, and a verified
publication-reference ID. Unsupported or malformed rows fail the response;
Editor descriptors never default to editable access.

Sharing operations use existing app bearer/token refresh, reject redirects, bound
response bodies and requests (20 seconds), and check the account/session
generation before sending and applying results. Logout, session replacement,
panel closure, and screen disposal cancel owned requests. Ordinary token refresh
preserves the generation. Structured failures expose safe codes/messages and
`Retry-After`; raw bodies and credentials are not displayed or logged. Disabled
or unsupported endpoints remain unavailable without legacy fallbacks.

Discovery descriptors establish neither DAW permission nor cached revision.
Only authenticated download authorization and retained verified cache provenance
establish Viewer access. The manifest pins downloaded bytes and revision.

## People listing and safe removal

`listProjectAccess` calls `GET /v1/cloud-projects/groups/{group_id}/access` with
25 candidates per page. Its typed result requires matching Owner/group identity,
public profile availability, Viewer/Editor roles and opaque SHA-256 grant versions.
The group index supplies keys only; the backend transactionally checks current
group/grant records. Missing or inactive profiles remain visible as Unavailable
account. Empty filtered pages retain pagination; expired-cursor Retry refreshes
page one while keeping loaded rows until success. No download, publication
readiness, storage location or paid-plan check is needed.

`removeViewer` sends `DELETE /v1/cloud-projects/groups/{group_id}/grants/{user_id}`
with `operation_id` and the selected `expected_grant_version`. Owner access is
fixed. The backend atomically revokes the expected active Viewer, advances group
access version and writes the completed result plus email intent. Missing/revoked
grants produce `already_removed` without another transition/event. The request
records email intent; the separately gated handler sends it. A stale or re-invited active grant returns `ACCESS_CHANGED`: refresh and
confirm the new row; never retarget the old request. Removal changes no content,
publication, quota or cached bytes. Empty groups stay active.

Removal attempts are in-memory, scoped to the Projects account/session/group and
selected user/version. Pending submissions disable duplicates. An uncertain Retry
or panel close/reopen retains both the UUID and expected version. A completed
retry confirms past removal; it cannot remove a later invitation. Dismissal and
session change cancel the request and reject late UI results, but do not undo a
committed backend outcome. Success refreshes the authoritative list; receipts do
not manufacture people rows. The confirmation explains that future cloud access
is blocked while downloaded content may remain available read-only.

## Projects state and actions

The current On Device, Cloud, and Demos navigation remains. Shared with Me is
appended when its entry gates are enabled. One visible-tab list drives the
segmented control, pages, and swipes, including `demoOnly`, hidden Demos, and
cloud-disabled cases. The enabled strip scrolls horizontally on narrow screens.
The final Recent/Browse/Shared with Me structure remains unfinished.

Owner Share project appears for a supported grouped personal Original in cloud menus and exact
account/group/project-associated On Device menus. It is distinct from OS
Share (.mixroom). The panel authorizes an Owner manifest without downloading
content before accepting input. It implements the supported Figma invitation
portion: title, username/email input, send icon, fixed View label, and close/error
controls. The People in this Project section independently authorizes access
management through the access endpoint. Storage/manifest readiness failure can
block invitation input without blocking people listing or removal. Owner is fixed;
Viewer rows use the existing glass menu and removal confirmation. Existing Editor
rows are labeled accurately with management disabled. Links, role changes and
requests remain deferred.

An in-memory invitation attempt belongs to the current Projects session, account,
session generation, and group. One UUID identifies each intent. Duplicate clicks
are blocked; an uncertain Retry or close/reopen retains that UUID. Changing the
recipient or choosing New invitation creates another UUID. Closing cannot undo a
committed grant. No persistent queue or background sender is introduced.

Shared rows and cursors remain separate from legacy Owner/workspace projects,
entitlements, and storage summaries. Refresh happens on tab entry, explicit
refresh, and return from the DAW, with no polling. Account/session changes clear
rows, cursors, and invitation attempts immediately. Pagination deduplicates by
group/project and preserves loaded rows after a failed page. An expired cursor's
Retry starts a fresh first page while retaining those rows until refresh succeeds.
Search includes project name and owner; sorting follows the existing
name/publication ordering.
Cards show owner, View Only, and device/cloud freshness without calling a
publication time the recipient's last-opened time.

Explicit Shared opening always requires current authorization. The cache
coordinator rereads the account/group/project cache and reuses unchanged verified
content; it updates only after verified import. Cloud denial does not open cached
bytes implicitly. Explicit On Device opening retains its established read-only
offline behavior. Copies and audio exports enter the protected editor with their
initial action; they never enter an editable source session. Cached rows also
allow Remove from Device, which removes only local content/binding. Rename,
history, sync, detachment, cloud deletion, and multiselect deletion are absent.

## Verification and remaining work

See the testing playbook's sharing UI section for the real macOS invitation →
Shared with Me → verified JUCE journey and the disabled-build restoration commands.
Cache integrity, crash recovery, source comparisons, plugin renders, local limits,
and independent copy identity continue using existing foundation coverage.

The complete sharing ticket remains unfinished: Editor access/publication,
complete Manage Access/role changes, links/requests, live Postmark/inbox verification,
Frozen cloud members, device-only first publication, app upload sessions, the DAW
Share/Export entry, and final navigation. Live providers/IAM, released-app
compatibility, other platforms, deployment, and public activation are separate gates.


## Authenticated invitation destinations and project email

`CLOUD_PROJECT_INVITATION_LINKS_ENABLED` defaults true in the app; the backend
template retains an explicit activation parameter whose current production value is true.
App entry additionally needs the existing global cloud, sharing, authenticated
download and Viewer switches. Configure `CloudProjectPublicApiBaseUrl` explicitly
with the HTTPS App API origin **and deployment-stage path**. Email links never use
an incoming Host header. GET `/v1/cloud-projects/open?group_id=…&project_id=…`
returns a generic no-store/no-referrer HTML page with explicit Open in Mixroom and
Get Mixroom actions. It performs no authentication, private lookup, grant change,
acceptance or download; scanners cannot activate anything. The official website
installation action remains `https://www.mixroom.ai/`.

`CloudProjectService.resolveInvitation` authenticates GET
`/v1/cloud-projects/groups/{group_id}/members/{project_id}`. The backend validates
current group/project/grant/publication records transactionally and returns only
an Owner or directly authorized Viewer descriptor by default. With explicit
`include_editor=true`, a directly authorized Editor is also supported. Workspace,
Frozen and unpublished records remain unsupported. Resolution returns no transfer token,
object key or storage URL. Both destination routes reuse the sharing handler code
under a dedicated read-only SAM role, without grant/project writes or storage
permissions. The subsequent authenticated manifest still controls
current access and the publication actually imported.

Native `mixroom://projects/{group_id}/members/{project_id}` URLs contain identifiers
only. Typed classification runs before education acceptance and rejects unrelated
or malformed URLs. macOS, iOS and Android forward the destination through the
existing open-file channel; file/audio, social-auth and typed education routes
remain separate. A version-one preferences record stores only group/project IDs
and time. It survives sign-in/profile completion/relaunch, expires after 24 hours,
and deduplicates repeated delivery. A different target cancels outstanding work;
an open editor is left in place until its existing back/local-work flow returns.
Projects resolves the exact target and uses the existing verified cache/opening
coordinator. No Shared pagination search or separate importer is introduced.

Cancellation, account/session replacement and disposal reject late responses.
Retry retains the destination; Switch account retains it while starting fresh
session-bound work; Cancel, successful navigation and terminal missing/deleted
results clear it. Explicit invitation opening never falls back to cached bytes,
legacy storage URLs or editable local access. Explicit On Device read-only
reopening and independent copies retain their existing behavior. A preferences
read failure does not disable ordinary native file ingress.

`CloudProjectEmailDeliveryEnabled=false` keeps the dedicated one-minute scheduled
handler disabled. It uses the existing type index, strongly rereads at most 100
candidates, attempts at most ten messages per invocation, and stores a guarded
cursor. A repeated sweep sees previously omitted GSI candidates. Five-minute
conditional leases and reserved concurrency one prevent normal duplicate sends.
Claims condition the associated completed operation, group, current grant and
recipient account/profile. Replaced/revoked invitations, removals superseded by
re-invitation and changed/unverified destinations become skipped; old events are
never redirected to another email address. A destination must be one plain address;
recipient lists, control characters and display-name syntax are skipped without
changing access. Missing display fields use generic
copy. Database failures prevent provider calls. Malformed events are retained
failed so they cannot indefinitely starve later valid events.

English/Korean plain-text and escaped HTML copy uses the existing Postmark sender,
reply-to, transactional stream and secret loader. Invitation copy identifies View
access and Shared with Me; removal copy explains downloaded bytes may remain.
The focused adapter requires HTTPS, rejects redirects, times out after ten seconds,
disables open/link tracking, and attaches the deterministic event ID as tag and
metadata. A valid MessageID is recorded as **accepted by Postmark**, not delivered.
Existing authentication, billing, education and contact senders are unchanged.
The provider fields and classifications follow the [Email API](https://postmarkapp.com/developer/api/email-api)
and [API overview](https://postmarkapp.com/developer/api/overview).

Transient/uncertain attempts retry at most six times, after 1 minute, 5 minutes,
30 minutes, 2 hours and 12 hours (or a longer valid provider delay). Expired leases
use the same uncertain-outcome policy. Suppression skips permanently; validation
errors fail; configuration/authentication errors retain pending events and stop
that invocation. Accepted bookkeeping is retried without sending again in the
same invocation. If provider acceptance cannot be recorded, later lease recovery
may send a rare duplicate. No exactly-once external delivery claim is made.
Records, including accepted/skipped/failed outcomes and immutable access receipts,
remain retained without TTL. Email failure never removes access. Logs contain safe
event/attempt/outcome identifiers, without addresses, bodies, credentials or URLs.
The new destination and delivery functions explicitly select Lambda JSON/INFO
logging so those safe structured fields are emitted; unrelated logging is unchanged.
This uses [Lambda Python logging controls](https://docs.aws.amazon.com/lambda/latest/dg/python-logging.html).

There is no public resend API, queue, webhook, notification inbox or automatic
suppression reactivation. General links/requests, Editors, Frozen members, app
publication wiring and final Projects navigation remain unfinished. Live Postmark
acceptance/inbox delivery, mobile runtime links, Windows registration, live IAM,
released-app compatibility and activation are separate gates.

## Owner publication consumer

In addition to the existing sharing/download/Viewer/global switches, explicit
preparation requires `CLOUD_PROJECT_UPLOAD_SESSIONS_ENABLED=true`. Configure
`CLOUD_PROJECT_UPLOAD_STORAGE_ORIGINS` as comma-separated HTTPS origins accepted
for staging PUTs; its default is empty. The normal default build exposes no new
preparation entry. People removal remains independent of upload/storage readiness.

`POST /v1/cloud-projects/{project_id}/upload-sessions` accepts UUID operation ID,
fixed expected revision, snapshot name, byte count and base64 Content-MD5.
`GET .../{operation_id}` retrieves authoritative state; `POST .../complete`
publishes or returns the winning receipt; `POST .../abort` conditionally closes
pending work. Completion/abort accept no payload. Status and abort require current
app authentication even while publication is disabled. Responses whitelist
owner/group/project/Original identity and pinned integrity/revision metadata.
Only initialization returns a staging URL and required PUT headers.

The coordinator stores no credentials or URLs. It streams the immutable bundle
with socket backpressure, rejects redirects and unconfigured origins, and forwards
only signed upload headers (never the app bearer). API requests use 20 seconds;
PUT uses a ten-minute ceiling and 60-second inactivity limit. A fresh guard on
Retry checks status first, reuses pending bytes/operation or applies a completed
receipt. Logout stops client work but retains uncertain intent for the same account.

First-time preparation needs the exact saved associated local Original and known
working revision. Share offers Open first when that copy is absent. Choosing Share
starts required preparation without a second Publish/Prepare confirmation. A
prepared project opens access management directly for its published snapshot,
without scanning assets or uploading newer local edits. Manual and existing Auto
preferences continue to use the same coordinator independently. Save-on-exit finishes durable packaging before DAW teardown
and allows account-bound network publication to finish without disposed callbacks.
Conflicts keep the old base and offer Open latest, Save a copy or Cancel.
A cloud-committed/local-acknowledgement failure is reported as “Published; local
sync metadata needs recovery,” retaining its receipt rather than publishing twice.

The 2026-10-11 correction rejects explicitly inactive/deleted recipient account
records even when their profile/username claim remains active, and transactionally
conditions lifecycle fields so deactivation cannot race a grant. Legacy account
records without these optional fields remain eligible. Durable operation retries
still describe their recorded past outcome; they do not grant access again.
Managed-cache On Device opening remains read-only and usable in disabled app
builds after registry/session validation. New invitation, discovery and download
entry points retain their existing gates.
## Retained Owner upload protection

The second audit adds no API contract or gate. A pending preparation intent is
recognized across account partitions before manual/Auto protocol selection. A
different signed-in account receives an actionable original-account recovery
message; it cannot detach the source, start a replacement intent or call legacy
upload fallbacks. Legacy deletion cleanup retains pending/grouped provenance.
Normal local editing and independent copies remain usable. Intent presence is
only a local recovery guard; backend authentication and revision checks still
authorize every cloud publication.

## Backend Editor publication contract

The four existing upload-session routes also accept a directly granted Editor
when both backend upload switches are enabled. Editor sessions require an active,
already-published grouped personal Original; only Owners may prepare a group.
The request shape and public 512 MiB limit are unchanged. No app Editor consumer
or role-management UI is activated by this contract.

Responses add `uploader_user_id` and historical `uploader_role` (owner/editor),
while `owner_user_id` and the cloud descriptor's `user_id` remain the fixed Owner.
The completed descriptor retains `can_write: false`. A receipt is recovery evidence,
not current access; download authorization still establishes the caller's role.
Only caller-owned initialization can return a staging PUT URL, with current grant
checks before renewal. Status/abort remain authenticated and available after
disable/revocation; recorded completion survives later saves or source deletion.
With the global upload switch enabled, an already-completed Editor completion
can return its receipt when the Editor switch is off; pending completion cannot.

`EDITOR_PUBLICATION_DISABLED` is retryable unavailability. `ACCESS_DENIED` rejects
missing/revoked/downgraded direct Edit access; `ACCESS_CHANGED` rejects a changed
grant or access generation; `REVISION_CONFLICT` retains the fixed working base.
Owner accounting/capacity errors describe the Owner's constraint, never a required
Editor subscription. No Editor cloud ledger or additional replacement slot exists.

A supported backend rollback must understand Editor receipts and Owner-charged
Editor reservations even with entry switches off. The preceding Owner-only reader
is not a supported rollback target once an Editor revision has been committed.

## Editor destination opt-in and device drafts

App `CLOUD_PROJECT_EDITOR_OPENING_ENABLED=false` gates new Editor entry together
with the existing invitation/sharing/download/Viewer/global cloud gates. An enabled
consumer sends `include_editor=true` on the existing exact-member resolution GET.
The parameter defaults to false, accepts only one true/false value, and changes no
Shared-list or invitation/removal contract. A directly authorized active Editor
gets the same safe descriptor shape; its role is discovery, never DAW authority.

The authenticated downloader explicitly accepts Editor manifests for this entry.
It verifies pinned bytes, then refreshes current access without fetching another
object before enabling editing. A newer manifest does not rebase downloaded bytes.
Managed-cache provenance and retained access are independent; downgrade/revocation
persists before offline opening, and malformed identity/authorization fails closed.
Local saves, Auto mode, backgrounding and exit make no Editor upload requests.
Backend Editor publication remains a separate, disabled capability awaiting app
integration. Older/disabled endpoints retain pending destinations and local drafts.


Resolution and manifest/content denial update retained recipient access separately
from imported provenance. Post-transfer Viewer downgrade persists before import,
so corrupt/incomplete incoming bundles cannot restore an older offline Editor role.
A finished HTTP denial remains actionable for that bookkeeping; cancellation,
malformed responses and account/session guards still prevent late import/navigation.

## Manual Editor publication consumer

App `CLOUD_PROJECT_EDITOR_UPLOADS_ENABLED` defaults true. It combines with the
existing upload and Editor-entry gates; no new backend interface is introduced.
`OwnerUploadStatus` validates fixed Owner identity separately from the authenticated
uploader and historical role. Missing uploader fields are valid only for older
Owner receipts. Editor receipts must match operation, group/project, fixed base,
packaged title, size/MD5, publication reference, ETag and accepted revision.
Owner quota errors explicitly identify the Owner's capacity.

The existing publisher accepts a trusted managed-cache record. It refreshes current
authorization without content retrieval, flushes valid device/native state, packages
an immutable operation-owned snapshot and durably journals before initialization.
Retries read status first and reuse the same bytes/operation. Closed unsuccessful
work permits a fresh intent only on explicit Retry, retaining the device base.
Status/abort and winning-receipt acknowledgement remain available when publication
is disabled; pending initialization, PUT and completion do not.

The DAW access/status menu adds Save to cloud; outside-project Editor menus remain
copy/export focused. In Manual mode, device checkpoints do not publish. In Auto
mode, the existing scheduler and exit boundary use the same guarded publisher. A prepared manual save can continue without disposed UI
callbacks. Edits during transfer stay dirty without an automatic second save.
Cloud success with failed local acknowledgement is shown as “Published; local
sync metadata needs recovery”; its winning receipt and bundle remain retained.
Conflicts preserve the base/draft; permission loss freezes mutations, privately
preserves work and retains Viewer protection. Historical receipts never grant Edit
access. Disabled or older endpoints cannot trigger legacy upload/storage fallbacks.

## Editor Auto consumer

`CLOUD_PROJECT_EDITOR_AUTO_UPLOADS_ENABLED` defaults true. It enables only app
scheduling through the same four upload-session routes and the existing backend
Editor gate. The API contract and receipt provenance are unchanged. The ordinary
Auto/Manual preference is available in the Editor DAW access menu; local checkpoints
do not mean a cloud publication succeeded.

Automatic calls set `automatic: true` and `onlyIfChanged: true` on the existing
role-aware coordinator. The trusted registry, not bundled project metadata,
provides content/title/asset baselines. Transient transport/dependency failures
carry typed retryability and optional Retry-After. Validation, permissions, quota,
conflict and recovery outcomes pause scheduling. An uncertain retry first reads
status and keeps the original operation ID, base and bundle. A closed session
requires explicit manual recovery before a fresh intent. No Auto request starts
from Back, background or exit.


The Editor Auto slice is locally verified against the unchanged protocol and
registry formats. Evidence: `/private/tmp/pro117-editor-auto-w6evaevo/checks.json`.
All nine native journeys and existing delivery/publication regressions pass;
default-off switches and protected rollback requirements remain in force.

## Foreground / explicit access refresh

`CloudProjectService.accessRefreshEnabled` follows the false-by-default
`CLOUD_PROJECT_ACCESS_REFRESH_ENABLED` app switch. An open, validated managed
Viewer/Editor uses `SharedCloudAccessRefresh` and the existing manifest endpoint
for foreground or Refresh access. Ordinary local/Owner editors do not request it.
The helper owns one coalesced request, uses the existing six-second opening
budget and account/session generation, and cancels on Back/disposal/session
replacement. A foreground transition during loading defers one check until ready.

No content is fetched and no transfer token is persisted. Account, Owner, group,
Original/project and supported role must match the current binding. Same-role
checks update access verification only; current revision is display metadata.
Only recognized authentication/access/deleted-source outcomes reduce retained
access. Unstructured 403/404 pages, unsupported endpoints, disabled delivery and
dependency failures are unavailable, not evidence of revocation. Malformed or
mismatched success responses confer no authority and pause publication.

Confirmed Viewer/none outcomes use one shared DAW access-loss path, also used
by prepublication checks. It freezes writes before awaiting files, stops new
publication/Auto preparation, cancels active client work, retains the reduction
and preserves the live draft privately. Historical receipts can acknowledge
committed provenance without restoring Edit access. Each cloud publication
still performs its existing fresh permission check. No live upgrades or polling
are introduced.

The refresh consumer is locally verified through real authorization, native
foreground/manual reduction and publication receipt recovery. Exact outcomes
and limitations are recorded in the implementation plan's In-DAW permission
refresh section and `/private/tmp/pro117-access-refresh-n442qnir/checks.json`.
The wire contract is unchanged; no backend route or permission service is added.

## Editor invitation and discovery consumer

`inviteProjectUser` accepts a supported requested role and validates the receipt
against that exact role. `inviteViewer` remains the Viewer-default wrapper.
`removeProjectAccess` handles both roles; `removeViewer` remains compatible.
Editor invitations and listing opt-in require the existing Editor-entry gates;
removal only requires access-management eligibility, independent of Editor upload,
opening, download availability and paid entitlement. No new production switch.

The recipient list sends `include_editor=true` only for explicitly enabled Editor
entry. False/omitted requests retain Viewer-only behavior. Cursors are mode-bound;
changing the mode requires a fresh page. Older missing-mode cursors remain valid
for Viewer-only listing. The optional `discoveryRole` field is display metadata,
never an access context. Authenticated opening rechecks the actual role and bytes.

The Share panel's View/Edit selector preserves recipient, role and operation UUID
through uncertain Retry/close/reopen. Changing either input starts a new intent.
`EXISTING_ACCESS_DIFFERS` explains explicit removal and re-invitation; it never
falls back to a Viewer invitation. Editor removal uses the same confirmation,
expected version and durable receipt as Viewer removal. Loaded people rows always
come from the authoritative access endpoint. Owner rows remain fixed.

An Editor Shared card separates cached revision freshness from device draft
status, computed from retained content/title/asset baselines. Matching revisions
do not imply a changed device draft is cloud-synced. Outside-project actions stay
Open, Save a copy, Export to Audio and Remove from Device; publication stays in DAW.

The role-selection, opted-in discovery, publication and conditional removal flow
is locally verified through the actual Owner/Editor/Viewer UI and native engine.
Existing active View↔Edit transitions still require explicit removal and a fresh
invitation; no role-change endpoint or selector is provided.

## Direct roles and Edit requests

All five routes use the existing sharing switch, consistent bearer validation and
HTTPS consumer. Body limit is 4096 bytes; operation IDs have a 128-character limit.

| Route | Input / result |
| --- | --- |
| PATCH `.../groups/{group_id}/grants/{user_id}` | operation ID, expected grant version, viewer/editor; durable changed/already_has_role receipt |
| POST `.../groups/{group_id}/requests` | operation ID, kind=edit; requested/already_pending receipt |
| GET `.../groups/{group_id}/requests/me` | only caller's current safe request, or null |
| GET `.../groups/{group_id}/requests` | Owner pending page; limit 25/default, 100/max, signed 15-minute cursor |
| PATCH `.../groups/{group_id}/requests/{request_id}` | operation ID, expected request version, approve/decline; durable decision |

`CloudProjectService.changeProjectRole`, `requestEditAccess`, `myEditRequest`,
`listEditRequests` and `decideEditRequest` validate typed identities and outcomes.
Role/request results are historical information, not DAW authorization. Refresh
current people/request state after success or Retry. `ACCESS_CHANGED` and
`REQUEST_CHANGED` require a fresh confirmation; unknown/older endpoints show an
actionable unavailable/update state with no fallback. Requests confer no editing
until the existing verified reopening/import boundary succeeds.

Current request records use `cloud_project_edit_request#` identities and a fresh
cycle per request. Completed `cloud_project_access_operation#` records preserve
immutable input fingerprints/results. The optional grant `access_change_id` is
included in canonical version and upload snapshot checks. No-op roles and pending
duplicates create no further email or access-version change. A pending request
keeps View permission. Manual promotion fulfills it; grant removal/replacement
closes it. Approval cannot target a changed/re-invited grant.

Self-status may report closed when an old approval/decline has been superseded.
Its historical operation receipt remains unchanged. Pending listing uses only
the existing group index for discovery and transactional current-record checks.
Database failures do not return partial success; filtered pages retain cursors.

New email types are `project_edit_request`, `project_edit_request_approved`,
`project_edit_request_declined` and `project_access_changed`. Requests notify the
Owner; decisions/changes notify the recipient's current verified destination.
Exact cycle/change checks suppress stale mail. Approval sends one approval email,
not a second role-change email. The existing acceptance/retry/suppression protocol
is unchanged, and email success is independent of the access result.

## Account-required links and no-access requests

The existing sharing and invitation-link gates control the additive endpoints:

| Method/path | Contract |
| --- | --- |
| GET `/v1/cloud-projects/groups/{group}/link` | Owner settings, opaque version and configured URL; no mutation. |
| PATCH same path | Operation ID, expected version, restricted/anyone, enabled. |
| POST same path + `/reset` | Operation/version; new identity, preserved selected mode/enabled. |
| POST `/v1/cloud-projects/share/resolve` | App bearer, share token, optional Editor opt-in; authorized descriptor or minimal Access state. |
| GET `/v1/cloud-projects/share/open?token=…` | Generic public handoff, no lookup, grant or download. |

`CloudProjectService` validates stage-aware HTTPS destinations, safe settings,
roles and minimal no-access results. Owner receipts are historical: reload current
settings after mutation. Retain the same UUID/version/input for uncertain retry;
a settings conflict requires refresh and fresh confirmation.

### Optional branded handoff URLs

`CloudProjectPublicLinkBaseUrl` / `CLOUD_PROJECT_PUBLIC_LINK_BASE_URL` is an
empty-default HTTPS origin setting on the sharing and email functions. Keep it
empty until the website routes have been deployed and checked. It introduces no
new permission or backend API. Existing `share_url` keeps its API/stage origin,
query token, and required contract for older consumers. When configured, enabled
settings additionally return optional `branded_share_url` in the form
`https://www.mixroom.ai/share#<token>`, with exactly the same capability and link
version. New apps prefer that address after validating the trusted website origin
and exact capability match; absent optional data retains the previous behavior.
Copying or changing the presentation origin neither rotates a link nor grants
access. Reset/disable/restriction remain the existing authoritative operations.

New email destinations use `/projects/<group>` or
`/projects/<group>/members/<member>` at the configured website origin. Previously
sent API-hosted links remain valid. The static English/Korean/Japanese website
handoff uses explicit Open in Mixroom/Get Mixroom actions and preserves the
existing `mixroom://share/...` and `mixroom://projects/...` destinations. It performs
no access lookup, download, analytics or persistent storage. Share capabilities
stay in the URL fragment, outside website HTTP requests; the handoff requires
no-store, no-referrer and restrictive CSP headers. Never replace the API base
with the website origin or put a real capability in logs/screenshots.

The prepared website branch and local checks are recorded in
[branded-link evidence](evidence/pro117_branded_links_20261015/README.md).
The website routes and exact tested assets are now verified live. The production
sharing/email functions use `https://www.mixroom.ai`; required legacy URLs remain
unchanged. A controlled authenticated settings response passes the current app
parser and native destination classifier. No new invitation or live email send
was needed for this URL-only validation.

Manifest initialization alone receives `X-Mixroom-Share-Token`. The Worker forwards
it to backend authorization only. The transfer token binds a nonsecret locator and
generation; content rechecks current access without forwarding capabilities to
storage. Direct Owner/grants take precedence. A valid Anyone fallback supplies
View after direct removal, so removal UI explains that general access may remain.
Malformed grants or failed permission reads cannot become link fallback.

Share resolution retains validated capabilities in `CloudProjectShareCapabilities`,
account/group/project/Owner-bound, using existing SensitiveStorage. Raw tokens
never enter project JSON, cache records, copies/exports, logs or evidence. macOS
currently uses SensitiveStorage's existing SharedPreferences fallback; it is not
Keychain confidentiality. Keep this limitation explicit before activation; this
increment does not rewrite authentication storage.

Typed `mixroom://share/{token}` routing precedes education handling and uses the
existing pending-destination service. No-access UI sends `kind: access` with the
link in a header. Edit requests support direct and link Viewers. Approval accepts
View/Edit only for Access requests, defaults View, and keeps Edit requests fixed
to Editor. Request outcomes cannot establish DAW permission: verified reopening
is required. Requests modify no source files and create no duplicate cache.

Owner DAW Share | Export reuses preparation and the Share panel. Opening the
chooser is side-effect free. Choosing Share shows a dialog immediately while
authorization resolves; required first preparation checkpoints hosted state,
packages and publishes automatically. Already-published projects manage access
without another publication. Verified local acknowledgement enters the invitation
panel without waiting for library refresh. Copy/export and conflict choices retain existing limits,
compatibility behavior and source protection. No new paid-plan sharing gate,
notification framework, polling or scheduler is added.

## Device-only Original publication and library navigation

First publication reuses the four Owner upload-session routes. Initialization
adds `source_mode: create_original`, `local_project_id` and fixed
`expected_revision: 0`; the route ID is `personal-` plus the first 24 hexadecimal
SHA-1 characters of `account:localProjectId`, matching existing personal identity.
The backend validates that ID and requires both source and group keys absent.
A missing replacement source never selects creation. Existing replacement payloads
and fingerprints remain unchanged.

Creation requires explicitly prepared Owner accounting. Initialization reserves
one project slot and the full bundle size without listing a provisional project
or group. Publication creates revision one and its owner-only preparing group
atomically, converts reserved bytes to published usage, and retains the reserved
slot. Completion rechecks both byte and slot limits. Conditional abort/expiry/conflict
release both reservations once; status and abort remain available with publication
disabled. Publication alone invites nobody and sends no email.

`OwnerCloudPublication` uses a version-three tagged creation journal outside the
source, with immutable bytes, operation ID, account/local binding and base zero.
Explicit Prepare is required. The same status/retry/transfer pipeline applies the
winning receipt under the project lock, preserving local identity, directory,
family and edits made during transfer. Another account's retained creation intent
for that physical source blocks a second creation. Recovery-only opening checks
status without initializing or completing a pending upload. An established cloud
commit whose metadata cannot be acknowledged is reported as published with local
recovery required, rather than republished or routed into legacy upload.

`CLOUD_PROJECT_LIBRARY_NAVIGATION_ENABLED=false` independently gates the final
Recent/Browse/Shared with Me layout. Browse sources are On Device/My Cloud/Demos.
Flag-off navigation retains the existing layout; sharing/publication have their
own gates. Recent stores device-local identifiers and account-scoped cloud bindings,
never authority or a revision. Only successful DAW startup advances it. A valid
cached Recent row uses the existing protected opening/offline policy; an uncached
cloud row needs current authenticated resolution. Explicit denied cloud/link
opening never falls back to cached bytes. Empty/stale listing results are not
proof of deletion and cannot erase Recent history.

## Verified project families

Frozen creation receipts retain the validated `member_kind` and
`source_project_id`, including the published member's source identity. The safe
representation still excludes storage URLs, upload headers and credentials.
An incomplete retained receipt is repaired atomically from the same authenticated
operation's completed status before acknowledgement. A recorded receipt whose
status is missing, pending, closed, mismatched or unavailable never starts another
initialization, PUT or completion. Its journal, bundle and private candidate stay
available for recovery.

The DAW offers **Retry Frozen mix recovery** for one matching account/source intent.
Recovery runs before fresh-creation eligibility, uses status even when publication
is disabled, and does not save or render the source. Current target download
authorization determines the opened role; the historical uploader role grants no
editing permission. Multiple matching candidates remain blocked. If source work
is unsaved, recovery keeps that editor open instead of forcing a source save.

Version-one retained link capabilities keep their account/group/Owner binding.
Their initially resolved member is historical information. Exact-member resolution
accepts optional `X-Mixroom-Share-Token`; Recent uses it to resolve its remembered
member after device removal without substituting the current default. Current
Owner/direct grants retain precedence even when that retained link is invalidated;
link-only access requires a currently enabled Anyone link. Resolution fetches no
object or transfer token, and delivery still reauthorizes the selected member.

Removal messages describe removal of **direct access**, possible View through an
enabled Anyone link, and retained downloaded content. This wording introduces no
delivery-time storage or extra permission lookup and does not change event identity,
supersession, claims, leases or accepted receipts.

The existing upload routes accept explicit `source_mode: create_member`,
`member_kind: frozen`, `group_id`, `source_project_id`, `local_project_id` and
base revision zero. The route ID is the personal identity of the Owner plus the
canonical JSON tuple `["frozen", group, uploader, local]`. Replacement remains
explicit; a missing member never becomes creation. New Frozen members reserve
full bytes and zero slots on the Owner ledger. The original group consumes one
slot, including when only Frozen members survive.

An explicit Original preparation may send `required_frozen`, a sorted inventory
of at most 128 stable Owner member/local IDs. Omission preserves older request
fingerprints. Its remaining IDs are durable; first invitation/link activation
requires all declared members to publish. Each member has its own immutable
bundle, receipt and revision. A partial preparation does not roll back published
content. Already-active groups continue exposing their completed members.

Upload initialization permits a bounded 64 KiB JSON body so the maximum declared
inventory fits; subsequent action bodies retain their existing 4 KiB limit.

`GET /groups/me?view=owned&include_members=true` returns Owner group summaries.
Shared discovery opts into members with `include_members=true`; older shared
consumers keep their Original-only default. `GET /groups/{group}` resolves the
current verified default; `GET /groups/{group}/members` pages verified members.
Candidate pages default to 25 and max out at 100, including filtered empty pages.
Cursors bind the account, group/listing mode and Editor opt-in. Descriptors and
manifest responses carry verified `member_kind`, never a writable default.

Sharing a Frozen row manages its whole group. Invitation receipts retain the
default member captured when the operation committed, including historical
Original receipts after deletion. Frozen-row consumers validate the receipt's
group, Owner, requested role, recipient and safe member identifier; they do not
require that historical member to be the currently selected row. Receipts confer
no DAW authority. Original-only consumers retain their existing identity check.

Current manifests also expose the authenticated `account_user_id`. Consumers
reject a present value that differs from their session-bound account; older
manifests without this additive field remain compatible. The Worker forwards
verified kind and account identity without exposing storage routing.

Requests and access upgrades condition the default member and its current
completed publication receipt in the same transaction. This remains independent
of storage routing/availability; downgrade, removal and decline still need no
publication or object request.

Owner-only `DELETE /groups/{group}/members/{member}` and `DELETE /groups/{group}`
require `operation_id` and the corresponding expected opaque version. Same-input
retries return historical receipts. Stale versions require fresh confirmation.
These bounded transactions tombstone identities and adjust authoritative group
and Owner totals; they fetch no storage objects and delete no published object,
receipt, local file or private draft. Pending reservations remain until the
existing conditional session lifecycle closes them. Last-member deletion releases
the group slot; whole-group deletion uses group totals rather than a GSI page.

Group-only `mixroom://projects/{group}` and the generic HTTPS landing are supported
alongside exact-member destinations. New family invitations use the group target.
Original is preferred while present; otherwise the current verified default is
used. Deleted exact-member destinations require an explicit remaining-members
action. In-progress transfers never switch members or revisions.

App opening, access refresh and publication recovery distinguish a missing
member from a missing group. Confirmed group deletion latches denied access for
all matching managed member caches; single-member deletion preserves siblings.
Device files and private drafts remain available for protected inspection/copy.

## Correction-pass compatibility (2026-10-13)

No production route, required payload field or protocol changes were added. Family
search reuses authorized member pagination and account-scoped in-memory metadata;
lookup never downloads bundles or authorizes an editor. Android registers the typed
share handoff; Dart validation remains authoritative. Legacy shared Owner writes
return the existing actionable update error without foreign-account fallback.
See [executed compatibility evidence](cloud_project_compatibility.md).

The 2026-10-13 [app UI review](evidence/pro117_ui_review_20261013/review.json)
aligns these surfaces with existing glass dialogs/menus and responsive typography.
Request fields, response parsing, gates, operation identities, authorization and
publication scheduling are unchanged. Owner group/member deletion remains available
before downloading; canceled confirmations send no deletion request.

### Card and action presentation — 2026-10-13

Library Editor badges use Figma's Can Edit label; DAW status continues to say
Edit access. View Only remains consistent across both. Role, device-draft status,
cloud freshness and opening time stay separate. Managed device cards identify
Shared Cloud and downloaded presence. Only Recent's local history supplies a
recipient last-opened time. These are presentation changes; authenticated opening,
request, publication and access-management contracts remain unchanged.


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


## Audit correction compatibility — 2026-10-14

Member/group descriptors may include optional `display_name` for a verified
family-relative default Frozen label. `name` remains the canonical published
title and all existing request fingerprints keep their meaning. Custom titles
remain custom; changing the Original/group title does not republish siblings.
Old clients may ignore `display_name`.

The exact-member destination function needs the same configured signing-key
parameter and conditional narrow SSM read as group/link resolution. Owner/direct
grant precedence remains authoritative. This wiring correction is local and
requires a later separately authorized deployment. Upload errors retain structured
codes/status without download-header assumptions. No public route or required
field was added by this correction pass.

Clients preserve canonical cloud titles when reserving collision-safe directories,
route grouped Owner Frozen Share/Sync through verified publication services, and
retain uncertain intents instead of falling back to legacy writes. Historical
receipts recover outcomes, not current permissions. See the A01–A18/R01 evidence.

## Sharing localization — 2026-10-14

The supported app languages are English (`en`), Korean (`ko`) and Japanese (`ja`).
Sharing, access requests, role/link management, family preparation/recovery,
Projects navigation/cards, and shared DAW status/actions use the existing `L10n`
API. Feature resources live in `lib/l10n/cloud_project_translations.dart`;
context-free coordinator messages are localized only when presented. Operation
IDs, canonical titles, names, checksums and stored provenance remain unchanged.
Unknown presentation keys retain the existing fallback behavior.

Project emails use the destination account's authoritative `locale_code` (or
legacy `locale`), normalize regional tags, and fall back to English for unsupported
values. All nine event types have English/Korean/Japanese text and escaped HTML
copy. Recipient selection, eligibility, leases, provider acceptance and replay
semantics are unchanged. Existing accepted events are never reformatted or resent.
Copy resources are in `backend/app_api/src/common/cloud_project_messages.py`.

Public direct/group/share landing pages negotiate supported browser languages
using bounded `Accept-Language` parsing, return `Content-Language` and
`Vary: Accept-Language`, and retain generic no-lookup, no-store handoff behavior.
Malformed/disabled public responses retain their structured codes with localized
safe descriptions. Private API codes/contracts remain locale-independent; app
presentation translates known safe messages. No locale query parameter or new
route was added. These source changes are local; deployed sending/configuration
was not modified.


## QA corrections: older Originals and local preparation (2026-10-15)

Sharing public profiles optionally include `avatar_url`, using the existing
profile-photo contract and expiring read URLs for uploaded avatar objects.
Object signing requires the configured bucket and that account's avatar prefix;
raw storage metadata is never included in the public DTO. Missing/inactive/mismatched profiles omit it. The app
ignores invalid URLs and shows profile photos in existing People circles with the
same initials/color fallback for absent or failed images. Older responses/clients
remain compatible; no new route, account lookup permission or project-file field
is required. Image requests include no app bearer token or session cookie.
Generated URLs have a 2,048-character consumer bound; externally supplied profile
URLs retain their existing validation. The two public-profile consumers reuse
existing read-only R2 download credentials, with S3 GET restricted to profile
avatars. No storage writes are added. Optional photo failures preserve the
profile and initials. The Users profile-normalization helper preserves uploaded
avatar references during refresh. These backend changes are deployed; see
[runtime alignment evidence](evidence/pro117_backend_alignment_20261015/README.md).

Older personal cloud Originals may omit `member_kind`. The upload boundary
accepts that omission as Original only after its existing identity, Owner, scope
and group guards pass. It does not default unknown explicit kinds or weaken
Editor/grant checks. The deployed artifact inspected on 2026-10-15 still used
`source.get("member_kind") != "original"` in Original inventory declaration,
causing an authenticated Owner's `required_frozen` initialization to return 403.
The corrected branch uses `source.get("member_kind", "original")`; its unit and
actual DynamoDB Local HTTP/transaction regressions cover publication, unchanged
slot count and disabled receipt recovery. The later
[QA closeout](evidence/pro117_qa_closeout_20261015/README.md) records its minimal
live deployment; the portability UX changes below remain local.

Owner first-time sharing preserves and publishes canonical plugin source without
requiring a separate Frozen/compatible mix. From an open capable editor, Share
attempts optional compatible-audio preparation before capturing a new snapshot;
Projects shares directly without opening a native graph. Missing audio produces
a localized playback notice in Share. Current renders are included; stale
projections are omitted. Recipient opening still checks actual plugin/audio
availability and cannot silently play an incomplete mix. Editor publication and
independent-copy compatibility requirements remain unchanged. Safe local packaging
errors, verification, fixed bases and initialized-intent recovery remain intact.
Retained operations reuse their immutable bytes without another render. This
2026-10-15 UX decision supersedes the earlier Owner-sharing compatibility blocker;
it changes no backend route, permission or stored schema. See the
[focused verification](evidence/pro117_share_playback_ux_20261015/README.md).

Owner family discovery retains cursor pagination. The library loads the next page
near the visible bottom and presents failures/Retry in the list, outside quota
and sync settings. Three consecutive empty/non-visible-progress continuations
require an explicit Load more, preventing an unbounded background scan. Repeated
cursors fail visibly; timeout cancellation cannot cause silent retry loops.

### Single-member library cards (2026-10-16)

The client uses the existing authoritative `published_member_count` and default
member to show one card when a group has one published mix. Multiple-member groups
keep paginated member discovery/expansion. This changes no payload, listing access,
grant, revision or opening authorization. Owner presence uses ordinary associated
local projects; recipients continue using protected caches. Menu Open uses the same
local/cloud conflict path as the card. See the [regressions](evidence/pro117_family_card_20261016/README.md).

## Browse default — 2026-10-16

Projects defaults to Browse / On Device (2026-10-16 product decision). Recent and
Shared with Me remain available; the initial page and selected tab agree. This
changes no service call, download authorization or publication contract.

## Sharing progress presentation — 2026-10-16

Routine progress shows a short title, bar, project name and Cancel. Detailed
snapshot/publication phases remain available for failed-result recovery instead
of filling the normal progress view. Failure/Retry and cancellation semantics
are unchanged. This adds no API/DTO, progress percentage or backend behavior.

PRO-11 read-client review (2026-10-16): `CLOUD_PROJECT_COMMENTS_ENABLED=false`
gates the new comments reader independently of sharing delivery/publication.
It reuses verified shared opening and retained capability headers. Comment GET
responses now include the authorized `project_binding`; no sharing grants,
music-write roles, invitations or publication contracts change. Cloud comment
writes remain disabled in this first client slice.

PRO-11 outgoing root increment (2026-10-16): the client now sends `create_thread`
through the existing typed comments POST API for authorized shared Viewers/Editors,
personal owners and workspace readers. Stable operation/entity UUIDs and durable
receipts preserve uncertain delivery. Share-link tokens remain header-only and
sharing/music-write permissions remain unchanged. Other cloud comment actions and
cloud portable sidecars remain later work; the client flag stays off by default.


## Workspace sharing (PRO-214)

PRO-214 adds opt-in workspace results with `include_workspace=true` on modern cloud discovery requests. Scoped descriptors, manifests and upload receipts carry matching `workspace_id`/`organization_id`; `can_manage_access` describes the current caller independently of actual `owner_user_id` and content role. Workspace grants cover the existing Original/Frozen family, target active eligible members only, and reject public links/external recipients. Clients retain scope in publication journals and verified caches and never fall back to a Personal Cloud copy.

The workspace-only `POST /v1/cloud-projects/{project_id}/prepare-sharing` accepts an operation ID for administrator preparation. It hashes/copies the unchanged canonical snapshot through the existing upload-session protocol and never returns a PUT credential. Teachers can prepare and manage sharing without receiving music-edit authority. Public upload requests cannot set the internal preparation marker. Existing local owner preparation retains its locks and saved Frozen inventory.

The client blocks publication of advanced MIDI performance projects while older-writer compatibility remains unverified. An independent compatible copy can use the existing sharing flow.
