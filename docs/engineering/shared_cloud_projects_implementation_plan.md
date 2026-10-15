# Shared cloud projects implementation plan

Owner: Engineering
Status: Reviewed backend corrections/localization deployed; automatic emails persisted enabled; normal sharing-enabled build defaults implemented; production routing verified. Exact released-client/mobile runtime acceptance and peer review remain open
Last reviewed: 2026-10-16
Update trigger: Update when shared-project scope, permission rules, group storage, publication, deep links, design states, or implementation progress changes.

Latest [acceptance closeout](evidence/pro117_acceptance_closeout_20261015/README.md):
current Mac save/reopen/access-loss journey passed; current iPhone simulator
navigation/Share/keyboard inspected and retained-container recovery corrected.
Simulator DAW audio, actual released-binary compatibility and independent approval
remain open. The PR update includes the latest backend/avatar/Share corrections;
no merge or release-completion claim follows from this evidence.

The subsequent [branded-link correction](evidence/pro117_branded_links_20261015/README.md)
adds compatible optional website destinations. The tested six-file website commit
`ac907c166340558aa91bed7ec5b05c258c360d06` reached website main after explicit
approval; Andrew deployed it with existing contributor access. The exact public
assets/routes/headers are verified live. The separately approved production
sharing/email update is `UPDATE_COMPLETE`, with branded URLs active and legacy
URLs retained. Actual settings pass the app parser/native classifier. No paid
seat, project/access mutation or manual email send was introduced. Existing
physical-device, released-client and peer-review gates remain separate.

## Current normal-build configuration

Plain Flutter run/build commands now include sharing for supported macOS, iOS
and Android clients. No sharing opt-in defines are required. The optional public
production profile matches the client defaults, including gateway/upload origins.
Backend switches, signed-in authorization, quota and retained-cache protections
remain authoritative. Test/rollback code may still disable entry explicitly.
The native harness restores normal defaults unless an explicit restore profile is
selected. Earlier dated disabled-build statements describe historical evidence.
An updated app must still be distributed; merging cannot replace installed clients.

Implement PRO-117 as complete asynchronous project sharing: one owner, directly invited Editors and Viewers, account-required View links, and independent local working copies. The ticket, Figma, and the decisions below define acceptance. Keep the implementation focused while delivering every required behavior.

Start with backend permissions and safe publication. Prove one complete owner-to-viewer journey early, then complete links, requests, Editor publication, permission transitions, and platform verification. The three-day target is an execution target; required behavior and verification remain the completion criteria.

## Sources and precedence

1. The user's accepted decisions in this planning session take precedence where they update the ticket or Figma.
2. [PRO-117 Share Cloud Projects](https://linear.app/mixroom/issue/PRO-117/share-cloud-projects) defines required behavior.
3. [Figma sharing section](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=858-22077) and the newer mobile, tablet, and desktop screens define the visual direction.
4. Preserve the applicable cloud safety behavior from [PRO-83](https://linear.app/mixroom/issue/PRO-83/on-device-ignores-newer-cloud-version-and-downloads-create-duplicate) and [merged PR 67](https://github.com/andrewlee116/mixroom-app/pull/67).
5. Preserve the local-first cloud model described by [PRO-108](https://linear.app/mixroom/issue/PRO-108/clarify-cloud-project-sync-model). Its suggested diagnosis is advisory; reconcile it with the actual implementation before making changes.

The active checkout is `pro-117-shared-cloud-projects`, HEAD
`d6697834e4aa26ad8666fa11f1f7ff541120bb66`. It contains current main
`b959440369199ee8959eb9938622416b49fe900f`, confirmed against the remote on
2026-10-13. The verified increments and UI corrections remain in this local
working tree. Foundation checkpoints `f8088c94` and `5f63eeb0` remain historical
checkpoints. The prepared local review commit `ccdedc7cf3e7411aeb7de582b667ab53a50a24f3`
is retained as the parent of the refreshed local review snapshot. Nothing
has been pushed. Unrelated modifications and artifacts remain outside the cloud
review scope. The pre-feature main baseline is not a supported cloud rollback
version. PRO-108's Done status does not independently establish its behavior;
its advisory diagnosis is reconciled against accepted code, not treated as a
request to rewrite legacy syncing. Dated milestone sections below are historical;
the active checklist and final audit define current acceptance status.

## Latest pre-PR verification (2026-10-15)

The subsequent [backend alignment](evidence/pro117_backend_alignment_20261015/README.md)
compared all deployed stack packages and updated the seven cloud consumers to
current branch source, plus a minimal Users avatar-reference preservation patch.
Uploaded and URL-based profile photos now use the existing display/fallback path.
Live APIs, parameters, project data and automatic-email scheduling were preserved;
the download Worker already matched. This update did not push or update the PR.

The [final review evidence](evidence/pro117_final_pr_20261015/README.md) supersedes
older operational/progress statements below where later corrections are involved.
It records executed versus reused checks, the two unavailable historical rollback
artifacts, inherited billing/OpenAPI/analysis findings and remaining platform gates.
The sharing-only review branch is `pro-117-sharing-review`; unrelated local work
stays in the original checkout. This review performs no deployment or live email
send. Dated implementation and deployment sections remain historical evidence.

## Agreed product decisions

| Area | Required direction |
| --- | --- |
| Navigation | Recent, Browse, Shared with Me. Browse dropdown: On Device, My Cloud, Demos. |
| Eligibility | All Mixroom accounts support sharing and receiving View/Edit access. Existing owner storage and creation limits still apply. |
| Recipient lookup | Resolve existing accounts by unique username or verified email. Recommended first-release default: unknown email produces a clear account-not-found result; invite again after signup. Pre-signup email grants are outside the selected default. |
| Link-only projects | Enter Recent after successfully opening. Direct invitations populate Shared with Me automatically. Opening a link does not create a direct invitation. |
| Copy scope | Copy the currently opened variant and its required assets, including current unsaved work. Create independent ownership and identity. |
| Editor rename | Allow from an in-project entry point. Keep the pictured outside-project Editor menu compact. Rename is a revision-checked content/metadata change. |
| Version History | Owner-only for the shared source across all entry points. Preserve existing local Restore Copy behavior; a complete cloud-history service is not added by this ticket. |
| Variants | Sharing covers Original, compatible playback data, and published Frozen members. Editors can add/edit appropriate Frozen members; only the owner deletes a shared member or group. |
| Viewer export | Allow audio and .mixroom export without changing the source. Add audio export to the Viewer menu while retaining Request Edit Access. |
| Offline | Cached Viewers remain read-only. Cached Editors may retain local drafts under their last verified role; publication requires current backend authorization and a valid base revision. |
| Public-link fallback | Removing a direct grant leaves View access possible through a still-valid public link. Explain this to the owner; Restricted and link reset/disable are separate controls. |
| Email | Invitations, requests, approval/decline, and direct access changes use existing email delivery. No ordinary-save emails or notification inbox. |
| Request duplication | One active request per user/group. A pending Edit request does not replace View permission. Allow a later request after decline with ordinary rate limits. |
| Local cache removal | Remove from this device preserves the grant, Shared with Me, and recent cloud entry. Owner deletion removes the cloud group from collaborators' Shared and Recent on refresh. |
| Sharing local changes | A device-only group needs its first cloud publication. For an existing cloud group, show which published snapshot is shared and offer Upload latest changes for unpublished work. |
| Browser handoff | Minimal landing with Open in Mixroom and Get Mixroom. Preserve the destination through app authentication. Reopening the original link after installation is sufficient; no browser DAW or custom deferred-install tracking. |
| Concurrent publication | Accept only when the cloud revision still matches the working copy's base revision. Preserve stale work and offer Open latest, Save a copy, or Cancel. |

Compatible playback data belongs to its Original snapshot; it is not a separate editable Frozen member. Historical saves are also distinct from current group variants.

### Permission contract

| Operation | Owner | Editor | Viewer |
| --- | --- | --- | --- |
| List and download authorized group members | Yes | Yes | Yes |
| Playback, seek, navigation, inspection | Yes | Yes | Yes |
| Solo/mute for this listening session | Yes | Yes | Yes, without persistence |
| Change project content | Yes | Yes, subject to device compatibility | No |
| Save locally and publish shared changes | Yes | Yes, revision checked | No |
| Rename inside the project | Yes | Yes, revision checked | No |
| Add/edit a shared Frozen member | Yes | Yes, subject to compatibility/quota | No |
| Save an independent editable copy | Yes | Yes | Yes |
| Export audio or .mixroom | Yes | Yes | Yes, without source mutation |
| Open shared-source Version History | Yes | No | No |
| Invite, manage roles, review requests | Yes | No | No |
| Change general access, disable/reset link | Yes | No | No |
| Delete a shared member or group | Yes | No | No |
| Request Edit access | Not applicable | Not applicable | Yes |

No-access users cannot fetch new project data. A valid restricted landing permits an authenticated access request. Previously downloaded work can be preserved independently after revocation.

## Architecture and state ownership

Use existing services, persistence, authentication, and UI components. Add only the feature boundaries that the current code lacks.

### Backend group and member model

Extend the existing collaboration repository and table with explicit group metadata and records for grants, requests, upload sessions, and email delivery. Use existing user indexes where appropriate; add a group index only for records that must be enumerated by group. Use pagination and avoid whole-table scans.

| Record | Minimum responsibilities |
| --- | --- |
| Group | Stable group ID, immutable owner user ID, name, preparing/active/deleted status, storage scope, general access, enabled link identity/generation, access version. |
| Member | Existing cloud project ID, group ID, Original/Frozen kind, stable member identity, unpublished/published/deleted status, current document revision, published object pointer, size and compatibility metadata. |
| Grant | Group/user identity, View or Edit, active/revoked status and version. Owner derives from the group; never create a second Owner grant. |
| Request | Group/requester identity, access or Edit request, requested role, pending/approved/declined status and timestamps. |
| Upload session | Unique upload ID, caller, group/member, base revision, staged object, expected size/integrity, quota reservation, authorization version, expiry and final result. |
| Email delivery | Stable event ID, related grant/request transition, recipient, pending/sent/failed/suppressed status, retry state. |

Reuse one .mixroom bundle per project member. Original includes its compatible playback assets; Frozen members have their own bundles. A group descriptor lists all members under one owner/permission/link. Opening a selected member downloads only what is needed for that member; it does not duplicate every sibling.

Keep `document_revision` per editable member. Saving a Frozen member must not upload an old Original or replace another member. Group ACL/link changes have their own access version and must not be overwritten by content publication.

The group title is independent of whether Original is still present. An Original rename updates its member metadata/revision and the group title atomically; a Frozen rename changes that member's label. Default Frozen display names can follow the group title without republishing siblings' content; preserve custom labels. A Frozen upload cannot replace the group title with its own name.

For existing cloud projects, retain their cloud IDs and object references. Create an idempotent group association, with the original cloud ID usable as the canonical legacy group's ID. Attach Frozen members through verified group membership; do not infer membership from names or accept a client-supplied owner.

Use a caller-scoped operation ID for new group/member creation and upload initialization. Retrying after a lost response must recover the same identity/session rather than allocate another project or cloud slot. Keep an initial group owner-only and preparing until all required members are published; invitations and readable share links become available only after that boundary. Adding a later Frozen member does not hide an already-ready group.

For owner deletion, preserve the existing choice of one mix versus the whole song. Deleting only Original leaves the group, link, and surviving Frozen members intact. Deleting the last member deletes the group. Tombstone deleted member IDs as well as groups, so an old upload cannot recreate them; local cache removal is a separate operation.

Before converting workspace-backed projects, reconcile the existing organization/workspace role and storage rules. Preserve legitimate legacy access, make the group owner explicit, and require the direct-sharing contract on shared endpoints. A workspace role alone must not become permission to manage project access. Define and test the mapping before enabling those groups; do not introduce a silent authorization exception.

### Client models and services

Extend `CloudProjectService` and cloud access models with group/member identity, verified role/capabilities, request status, and upload-session results. Keep quota/entitlement data distinct from project authorization.

Introduce a small project-open context containing account scope, source/group/member IDs, owner, effective role, base revision, access source, and verification status. Establish it before loading the DAW. Unknown shared access fails closed; editable project JSON cannot supply authorization.

A central project access policy combines the verified/cached role with compatibility constraints. It drives menus and the actual mutation/persistence boundaries. A Viewer with all plugins remains a Viewer; an Editor without the required plugins still cannot modify the protected Original.

Resolve Owner first, then a current direct grant, then View through a valid public-link capability. A link never downgrades a directly invited Editor. Generate an unguessable link token, store its verifier/generation server-side, and revalidate link-derived access on cloud reads. Knowing a group ID is not a View grant. Restricted links still permit the authenticated request-access landing; disabled/reset tokens no longer authorize that landing.

Apply sharing permission before compatibility behavior. A blocked Viewer edit must not enter the existing automatic Frozen-copy/replay path. Viewer solo/mute uses transient playback state rather than source undo actions. Do not treat that listening state as unsaved project work or include it in a saved project copy.

Maintain Recent and shared access/cache metadata outside source project content. Store shared recent entries and retained link capabilities by account. Record a recent entry only after successful opening; invitation and no-access landing screens do not count as opening. An owner's shared-out projects remain in My Cloud and Recent, while Shared with Me lists projects owned by others. Last-opened tracking, permission refresh, and listening-state changes must not cause Viewer project saves.

| Transition | Required session behavior |
| --- | --- |
| Access/Edit request pending or declined | Keep the actual role; never unlock editing because a request exists. |
| Viewer becomes Editor | Clear listening overlays and blocked actions. Verify/load the current published snapshot before enabling shared editing; never replay a previously blocked edit automatically. |
| Editor becomes Viewer or loses access | Freeze source mutation/persistence, preserve unsaved work separately, and offer Save a copy. Full removal also prevents new downloads. |
| Conflict | Keep local editing/work available and pause cloud publication until the user resolves it. Cancel does not acknowledge the newer revision or discard work. |
| Member/group deleted | Prevent further source publication and preserve local work; no implicit re-creation. Surviving group members remain accessible when only one member was deleted. |
| Account/session changes | Cancel or ignore old requests/callbacks and account-scoped metadata updates; never apply an old role or upload result to the new session. |

### Identity and quota

Use group/member IDs for matching and one local cache mapping per account/group/member. Preserve the local directory and identity on a clean newer-cloud update. A known cloud Frozen member can remain grouped when Original is not downloaded; legacy orphan Frozen projects without a verified cloud group retain existing behavior.

The execution default is one owned cloud group per cloud-project slot, with all member bytes charged to the owner's storage allowance. Preserve PRO-83's physical-member counting for local project limits. Existing-member updates work at the local project limit; creating an independent copy or a new local Frozen member requires a slot.

An invited project consumes no recipient cloud-project slot. Owner storage allocation and personal/workspace scope come from backend group metadata. Reserve and reconcile quota atomically; an Editor's identity, plan, or upload path cannot replace the owner's.

Charge current published member bytes and reserve additional capacity for pending growth. A same-size or smaller replacement must not require a second project slot or double the owner's charged bytes. Concurrent reservations, completion, abort/expiry, and deletion must reconcile exactly once. Recheck actual final size; a pending group reserves its group slot once. Recipient plan gates must not prevent an authorized shared open/save, while their independent copies follow normal local creation limits.

## Safe cloud publication

The existing optional pre-upload revision comparison and single pending-upload field are insufficient for concurrent saves. Replace that shared pending slot with request-specific upload sessions.

1. Capture an immutable local snapshot and its base revision, including matching JSON, audio, plugin state, and any valid compatibility assets. Use operation-specific staging/bundle paths so different projects with the same name cannot overwrite each other's uploads. The base starts at the downloaded revision and advances only after this user's successful publication or loading a newer snapshot. Merely observing a newer cloud revision during refresh must not change it.
2. Authorize Owner/Edit and valid nondeleted group/member, resolve owner storage, check/reserve quota, and create a unique upload session. Only Owner may publish into an initially preparing group; Editors require an active group. Updates require a base revision; new-member creation requires a conditional nonexistence check.
3. Upload to a private staging key unique to the session.
4. At completion, validate session/caller, size and supported integrity checks. Recheck current access, deletion, membership, expiry, and owner quota.
5. Copy staging data into a final object key unique to this completion attempt, never exposed through a writable upload URL. Validate the copied bytes/size against the captured upload; never recopy over an already-published key.
6. Atomically check the base revision, valid nondeleted member/group state, authorization, and uncompleted/unaborted session; update only the member's content fields/pointer/revision, reconcile quota, and record the completed session result. Include group/permission conditions in the transaction so revocation cannot race the commit. Preserve unrelated ACL and group metadata.
7. Return the committed revision. Repeating or concurrently retrying completion returns the recorded winning result without publishing twice. A losing upload leaves the current pointer/content unchanged and releases its reservation exactly once; cleanup must never delete the winning attempt's object. Abort/expiry cannot undo a completed publication.

DynamoDB transactions support atomic conditional operations. Durable completed-session records are still needed for retries beyond the service's finite request-token deduplication window. [AWS transaction reference](https://docs.aws.amazon.com/amazondynamodb/latest/APIReference/API_TransactWriteItems.html)

Do not point a committed document at `pending-uploads/`, which currently expires after one day. Keep published and staging paths separate. Presigned PUT URLs can be reused before expiry and replace the object at their key; copying to a private final key prevents a reused upload URL from modifying already-published content. [AWS presigned URL guidance](https://docs.aws.amazon.com/AmazonS3/latest/userguide/using-presigned-url.html)

Apply the same conditional write rule to relevant existing JSON/metadata update routes; they cannot bypass shared publication safety. Remove the client behavior that silently retries a foreign-cloud 403 as a new owned cloud project. Copying is an explicit user action.

In `audio_editor.dart`, audit `_hasCurrentCloudRevisionForAutoSync` specifically. Shared publication must not use its fingerprint/desktop-plugin rebasing exceptions, or its missing-list-entry path that clears the cloud ID and creates a fresh personal project. An omitted listing row is a reason to verify the group's status, not evidence that ownership changed. A lost successful-save response is recovered through the upload session's recorded result.

Coordinate DAW manual save, autosave, library Sync now, and retry through one local publisher per account/group/member, reusing the existing in-flight/dirty coordination. Coalesce later edits into a follow-up immutable snapshot. A successful upload advances the base for that lineage, but marks only its captured snapshot as published; edits made during upload remain dirty. Do not rebase on someone else's revision, retry a conflict indefinitely, or introduce a distributed edit lock.

Return structured outcomes: revision conflict, permission changed, project/member deleted, owner quota exceeded, upload expired/invalid, and retryable transport failure. Distinguish these from local-save success.

### Download authorization and revocation

The current download API gives the client a raw presigned URL valid for 900 seconds. Removing a Mixroom ACL cannot immediately invalidate that issued bearer URL. Shortening its lifetime alone would relax the ticket's future-access guarantee. [AWS presigned URL lifetime](https://docs.aws.amazon.com/AmazonS3/latest/userguide/using-presigned-url.html)

For shared groups, the default contract is an authenticated streaming download gateway that checks current group access on each new GET/range request. Keep the bucket private and raw storage credentials/URLs server-side. The gateway must stream large bundles and preserve integrity/revision information; it must not buffer an entire project through a size-limited JSON API handler.

Pin a transfer and its retries/range requests to one immutable object/revision, with size/integrity metadata. Never combine bytes from different publications or label an older downloaded bundle with a newer revision. Keep temporary files operation-specific and commit cache identity/access metadata with the validated bundle; failed/revoked transfers cannot replace the working cache. Cleanup of superseded blobs must allow the supported transfer window to finish.

The selected gateway is the separate plain JavaScript Worker in `cloudflare/cloud-project-downloads-worker`, following the existing installer Worker's deployment pattern. Python retains authentication and current permission resolution. There are no storage credentials, permission caches or database bindings in the Worker. The existing public installer Worker and legacy presigned download route remain unchanged. Deployed S3/R2 and IAM checks remain required before activation.

A transfer authorized before removal may finish; already transferred bytes cannot be recalled. New transfers/resume requests after removal are denied. Reset/disable revalidates link-derived access while direct invitations continue to work.

## Proposed API contract

Keep existing namespaces and response conventions. Final route naming must be reflected in `backend/app_api/openapi.yaml`, handlers, infrastructure, and client tests together.

| Operation | Proposed route or existing extension | Authorization |
| --- | --- | --- |
| Owned/shared group listing | GET `/v1/cloud-projects/groups/me`, with `view=owned` or `view=shared` | Signed-in account; authorized rows only |
| Group/member descriptors | GET `/v1/cloud-projects/groups/{group_id}` | Owner/direct grant or valid View-link capability |
| Manage Access | GET `/v1/cloud-projects/groups/{group_id}/access` | Owner; people and pending requests |
| Invite/change/remove a grant | POST `.../groups/{group_id}/grants`; PATCH/DELETE `.../grants/{user_id}` | Owner; recipient resolved server-side |
| General access and link lifecycle | PATCH `.../groups/{group_id}/link`; POST `.../link/reset` | Owner |
| Resolve a share link | POST `/v1/cloud-projects/share/resolve` | Account required for project access; validated token |
| Create/request status | POST `.../groups/{group_id}/requests`; self status in descriptor/landing | Authenticated requester with a valid destination |
| Approve/decline | PATCH `.../groups/{group_id}/requests/{request_id}` | Owner; approval creates/changes a direct grant |
| Initialize upload | POST `/v1/cloud-projects/{project_id}/upload-sessions` | Owner/Editor; group/member, base revision, owner quota |
| Complete/status/abort upload | `/v1/cloud-projects/{project_id}/upload-sessions/{operation_id}` with `/complete` or `/abort` for POST actions | Session owner with current write access |
| Download manifest | Worker POST `/v1/cloud-projects/groups/{group_id}/members/{project_id}/downloads` | Current app session and transactional group/member/grant/publication snapshot |
| Download bytes/metadata | Worker GET/HEAD `/v1/cloud-projects/downloads/content` | App bearer and account-bound transfer token; current permissions on every request |
| Private download authorization | Backend POST `/v1/internal/cloud-project-downloads/authorize` | Gateway service secret plus actual app bearer; no client-facing storage URL |
| Delete member/group | DELETE `/v1/cloud-projects/groups/{group_id}/members/{project_id}` or `/v1/cloud-projects/groups/{group_id}` | Owner; explicit scope |
| Minimal browser landing | Public GET `/v1/cloud-projects/share/open?token=…` and `/v1/cloud-projects/open?group_id=…` with optional `project_id` | Landing can open the app; private metadata/bundles require current account authorization |

Use existing profile email/username lookup and rate-limit helpers. Invite retries are idempotent. Do not interpret duplicate invites as permission to silently downgrade an existing Editor; route role changes through Manage Access.

Keep a direct-invitation destination independent from the public share token. Resetting the public share link invalidates that token, while directly invited users can still open through Shared with Me or their authenticated group destination.

Proposed native counterparts are `mixroom://share/{share_token}` and `mixroom://projects/{group_id}`. Confirm the HTTPS hosting domain in Phase 0 and keep parsing allowlisted/typed. The direct destination carries no permission; it resolves the signed-in account's current grant. Use URI constructors for encoding, and retain the pending destination until resolution succeeds, the user cancels, or the app shows a terminal invalid/deleted result.

All new requests are bounded/paginated where needed. Return only owner/current-role information to recipients; people/grant/request administration belongs to the owner. Recheck candidate listing rows against active group/access state so eventually consistent indexes cannot return deleted or revoked access as valid.

## Implementation phases

Each phase ends with working behavior and targeted checks. Implement inside the existing architecture; do not rewrite the DAW or create a general collaboration framework.

### Focused personal-testing acceptance checkpoint — 2026-10-14

The current pass corrects a reproduced Viewer automation-lane mutation path
while retaining saved automation inspection, copying and navigation. Single
opening warnings now name their actual issue; multiple warnings use “loading
notices.” Existing missing-asset/plugin details remain available.

[Focused acceptance evidence](evidence/pro117_focused_acceptance_20261014/checks.json)
records 264 distinct affected app checks, 37 email unit checks, and 26 real
DynamoDB/email integration checks. All nine email event types use the production
scheduled-handler path against the isolated HTTP provider. Production code,
concurrency, target and EventBridge invocation permission were inspected read-only.

The consolidated native report completes with real JUCE audio, protected Viewer
automation/effect inspection, clean Owner Share without republishing, immediate
Editor Auto exit/reopen, manual publication and winning-receipt recovery after
downgrade. The normal real-account debug build was restored successfully.

After that gate, the existing production delivery flag and one-minute schedule
were enabled. Repeated scheduled cycles have zero errors/throttling and complete
bounded sweeps; three eligible historical events were accepted, two superseded
events skipped, and the prior accepted record retained unchanged. The controlled
approval reached the approved work inbox automatically. A separate request-to-Owner
work-inbox check remains pending. Mobile runtime and exact released-client
compatibility stay open. Normal client defaults now include sharing; the optional production profile is an explicit
production email activation, not public release completion.

### Phase 0 Establish the baseline and contracts

- [x] Preserve the existing working tree. Record relevant baseline failures; use a feature branch without discarding or committing unrelated user changes. The primary checkout now uses PRO-117; the seven overlapping UI edits and viewport test are already retained through main. Unrelated files are preserved and the prior checkout is backed up.
- [x] Locate and verify the project-compatible Flutter/Dart toolchain. Use `/private/tmp/mixroom-flutter-3.47.4/bin/flutter` (Flutter 3.47.4, Dart 3.13.3); the default shell launcher points to an older SDK. Leave the project SDK constraints intact.
- [x] Reconcile accepted PRO-83 behavior and the PRO-108 advisory diagnosis against current code. In-place updates/family identity remain covered; this correction pass does not rewrite legacy Auto/Manual syncing. See the compatibility evidence below.
- [x] Deploy/configure the authorized App API, storage and authenticated download gateway for real-account testing (2026-10-14 evidence).
- [x] Finish controlled automatic-email scenario acceptance. Delivery and the one-minute schedule are enabled; complete sweeps, superseded-event skipping, unchanged accepted records and controlled approval and request-to-Owner work-inbox receipts are verified. The synthetic second account used normal authentication and the existing Restricted link; the request appeared in the actual Owner Review Requests UI. No sender was invoked manually. All nine event types passed the actual DynamoDB/HTTP scheduled-handler fixture; those fixtures are not live inbox evidence for every event type. See [current acceptance evidence](evidence/pro117_focused_acceptance_20261014/checks.json).
- [ ] Complete supported mobile runtime and exact released-client execution; widget renders/source reconstructions do not close these gates.
- [ ] Confirm legacy workspace ownership/access/storage mapping and old-client compatibility.
- [x] Finalize locally verified group/member, upload-session, capability, error and typed destination contracts. Authenticated delivery uses the separate streaming Worker; live/released-client checks remain release gates.
- [x] Isolated Owner, Editor, Viewer, unauthorized and Free-account fixtures cover canonical plugins, compatible renders and Frozen members.
- [x] Run the focused existing baseline tests before behavior changes: 34 collaboration-repository tests, 29 collaboration-API tests, and 69 Flutter cloud/freshness/cache/family/compatibility tests passed on 2026-10-07.

Exit: required integrations and compatibility boundaries are known; schema/API fixtures support the first complete journey. External setup gaps are explicit and do not become omitted requirements.

Baseline notes: these are existing unit/contract tests, not proof of future shared-mode or atomic-publication behavior. Flutter tests used `--no-pub`, disabled analytics, and a temporary configuration directory; their localhost test runner required loopback access outside the sandbox. Source code, dependency versions, and existing user changes were preserved. PRO-108 integration and deployment-specific checks above remain open.

### Phase 1 Backend permissions and publication foundation

Implement Phase 1 as small reviewed increments. The first code increment is stable group ownership plus one backend Owner/Editor/Viewer/no-access resolver, applied through the existing collaboration access boundary, with permission-matrix and legacy-owner/workspace regression tests. Keep its diff limited to the necessary backend model/repository/handler code and tests. Direct grants are keyed by group and account; no client-supplied role or owner is authoritative. Do not enable shared Editor publication until the subsequent upload-session/atomic-revision increment passes. Follow with owner quota and authenticated download delivery; Phase 1 is complete only when all of these checks pass.

- [x] First permission increment: server-owned group preparation and direct grant/change/revoke records in the existing CollaborationTable; one effective-permission resolver; conditional creation and atomic access-version/grant updates; closed legacy collaboration entry points for grouped records.

First-increment verification (2026-10-07): 22 new permission/storage/API tests and all 63 existing cloud repository/API tests pass. The full backend suite passes 499 of 500 tests; `test_toss_same_plan_legacy_one_time_renewal_starts_billing_checkout` also fails against the original backend with the same 404-versus-200 result. Cloud database reads now propagate failures, preventing upload initialization from overwriting a record mistaken for a missing project and preventing false revocation success. Missing `ijson` was resolved in a temporary virtual environment only. Real boto3 serialized both new transactions successfully with interception before network delivery; no AWS writes or deployment occurred. Existing [SAM DynamoDBCrudPolicy](https://docs.aws.amazon.com/serverless-application-model/latest/developerguide/serverless-policy-template-list.html#dynamodbcrudpolicy) includes the condition-check permission, so this increment adds no infrastructure or public routes. Deployed behavior still needs verification before activation.

Sharing stays unavailable to clients. Preparation does not bind or migrate existing members, and no activation method is exposed. Ungrouped personal/workspace projects keep their existing behavior; explicitly grouped records validate the group, allow owner-only legacy reads, and reject legacy writes/deletion. Workspace-backed group mapping remains unfinished. Member binding must be part of the conditional publication increment so a legacy save cannot erase its association. That increment must also address stale index candidates when enforcing lists; the foundation tests do not prove migration, shared publication or client View mode.

- [x] Stable Original group association, immutable Owner, direct grants, one permission resolver and idempotent replacement sessions are locally verified. Frozen membership is verified in the latest family milestone below.
- [x] Enforce Original listing/descriptor/download/publication/access-management permissions and reject unsupported grouped legacy writes/deletion. Conditional member/group deletion is locally verified in Phase 6 and the family milestone.
- [x] Owner accounting, growth reservations, legacy reconciliation and conditional expired-session closure are locally verified.
- [x] Internal owner accounting for one existing personal Original: guarded reconciliation, atomic session growth/release, mixed legacy mutation accounting, and conservative scheduled cleanup. Remaining member/scope flows are still gated.
- [x] Internal authenticated delivery for one published personal Original: verified receipt reference, transactional authorization, revision-pinned transfer token and separate streaming Worker. Both enable switches default to disabled; link and Frozen member access are now verified below.
- [x] Original upload sessions use private immutable final objects, atomic publication and durable results; completion/closure/cleanup concurrency is locally verified.
- [x] Bounded internal Owner upload protocol for one existing personal Original: idempotent sessions, checksum-bound staging, immutable final candidates, atomic publication/group attachment, durable retry results, closure/cleanup races and guarded legacy mutation paths. Owner/Editor Original and Frozen app publication are now verified below.
- [x] Conditional legacy JSON/admin mutations and fixed-base shared publication protect grouped records.
- [x] Original routes, discovery indexes, maintenance and the authenticated Worker path are locally validated; deployment remains separate.
- [x] Existing personal/workspace formats and behavior are covered by explicit regression tests; released-client/live-provider checks remain open.

Exit: two simultaneous saves have one valid publication; the other gets a conflict. Viewer/unauthorized calls cannot publish or manage access. Revocation/deletion during upload prevents commit, and late PUT reuse cannot modify published bytes.

### Phase 2 Complete groups and transactional cache identity

- [x] Bounded owner consumer: one personal grouped Original, verified streamed size/MD5/metadata, account/session cancellation, atomic local content/provenance commit, exact cache identity and legacy publication guards. Gate off by default. Plugin compatibility/local recovery and shared Viewer/Editor Original caches are verified below; Frozen cloud members are now locally verified below.
- [x] Native macOS owner verification: actual Projects → AudioEditor → JUCE playback and local saving, pinned/update/cache/family/conflict cases, compatibility renders, cancellation and delivery disable/restore/re-enable. Local fixtures remain isolated; public activation and other-platform/provider checks remain gated.
- [x] Verified Original/Frozen upload, listing and download share the group Owner/ACL. Unknown kinds and unsupported scope fail closed.
- [x] Original compatibility packaging preserves canonical plugin state and validates current WAV renders; it never publishes a flattened projection. Shared Frozen creation uses the existing independent/rendered-copy and verified publication/import boundaries.
- [x] Packaged Original compatibility assets are checked against canonical content. Stale/missing renders retain blocked/preparation behavior. Published Frozen members are verified below; Original canonical plugin state remains intact.
- [x] Device-only Original/compatible data publishes through explicit Prepare with one reserved slot and durable recovery; publication alone grants no access.
- [x] Explicit saved-family preparation and pre/post-commit Retry pass, with activation held until required members publish. F01 old/incomplete Frozen receipts recover from status without another upload; native Owner/Editor recovery and source comparisons pass.
- [x] Explicit Original preparation retains the existing cloud ID and attaches its verified group atomically. The panel shows member progress and retained partial preparation; activation remains explicit.
- [x] Original caches match account/group/project and local binding; verified bytes/base, clean replacement, dirty choices and interrupted bookkeeping are locally verified.
- [x] Verified account/group/member caches support Frozen-only opening without downloading Original; legacy orphan behavior is preserved.
- [x] Independent copies and exports strip cloud/access/family associations and inherited source history; private recipient work remains intact.

Exit: Original/compatible/Frozen access is consistent; repeated opening and downloading produces one logical group and one cache per member. Failed downloads leave the previous working project intact.

### Phase 3 Library and the first owner to viewer journey

- [x] Gated final navigation is Recent/Browse/Shared with Me, with On Device/My Cloud/Demos inside Browse. Legacy flag-off navigation is retained.
- [x] Device-local Recent records successful Original/demo/local opening, account-scoped cloud bindings and safe protected reopening. One account-scoped group entry remembers its last successfully opened member; confirmed deletion markers prevent resurrection.
- [x] Direct Viewer/Editor invitations populate Shared with Me; link-only default-member opening adds Recent without creating a grant or Shared row.
- [x] F02: retained capabilities are account/group/Owner scoped; exact remembered-member resolution, Frozen Recent reopening after device removal, default changes, restriction/reset and direct precedence pass.
- [x] Original cards separate Owner, verified/discovery role, request state, device draft and cloud freshness without duplicating pending-request rows.
- [x] Original role-driven menus, search/sort, loading/error states and supported source-only selection are verified. Owner local family expansion is preserved; managed recipient caches remain separate. My Cloud and Shared with Me expand verified Original/Frozen rows; managed recipient grouping remains separate from ordinary local families.
- [x] Actual Owner invitations, people/review-request UI and verified recipient discovery/opening pass through production services.
- [x] Implement disabled backend Viewer invitations and authenticated discovery for one verified personal Original, with atomic first activation, durable operation receipts and email intent. The gated Owner invitation and Shared with Me Viewer slice is implemented below; final navigation and direct/link access management are now verified below.
- [x] Establish the central Viewer policy before DAW load; block mutation and persistence from initial-load/background paths. The gated recipient opening path now supplies verified access before loading.
- [x] Implement the central R11/R12/R19 Viewer enforcement foundation: recording, row/clip/MIDI/effect/settings edits, shortcuts, drag/drop/imports, undo/redo, AI execution, autosave, undo/version persistence, background flushes, compatibility preparation, and cloud writes.
- [x] Connect verified direct-Viewer Original downloads and recipient-cache opening routes, including On Device/reopen and library copy/export, to the policy. Missing listing or permission information never selects an ordinary editable editor. Editor Original opening is now verified below; Frozen opening is now verified below.
- [x] Keep Viewer solo/mute transient. Project-changing AI commands and persisted project chat are blocked. Viewer edit attempts never trigger compatibility Frozen-copy/replay.
- [ ] Keep any future Viewer AI explanation transient; new explanation support remains a later increment.
- [x] Keep read-only effect inspection from opening an uncontrolled interactive native plugin window. Existing parameter inspection has disabled mutation controls.
- [x] Prove playback, seek, solo/mute, effect inspection, and an independent editable copy in the isolated native Viewer journey. Both journeys passed again on 2026-10-10 after safe cache cleanup, as recorded below.

Exit: owner publishes a group, invites a Viewer, the recipient sees one Shared card and opens read-only. Source JSON/assets/history remain unchanged by Viewer listening/inspection, and the copy is independently owned.

### Phase 4 Share and Manage Access

- [x] Owner DAW Share | Export and Share/Manage Access use existing Figma glass components; opening them does not publish.
- [x] Username/current verified email resolution, View/Edit invitations, safe retries/outcomes and authoritative people listing are locally verified.
- [x] The Owner row is fixed; conditional role changes/removal and Anyone-link fallback messaging are locally verified.
- [x] Account-required View links support Restricted/Anyone, stable Copy retries, confirmed disable/reset and invalidated-link failures.
- [x] Direct/link Viewer Edit requests and restricted-link Access requests have one current cycle, review/decision/outcome UI and safe historical retries.
- [x] Request approval and the exact direct-grant transition commit atomically.
- [x] Recipient copy/export and Viewer Project Access/request surfaces are locally verified without source persistence.
- [x] Cloud Share remains distinct from Share (.mixroom).

Exit: all owner operations work with backend enforcement and clear failures. Editor/Viewer entry points cannot expose owner operations, including source Version History.

### Phase 5 Links authentication and email

- [x] Typed project/share destinations use the existing URL channel with authenticated current resolution.
- [x] Android/iOS/macOS forward typed project/share destinations; macOS cold/warm native delivery is verified.
- [ ] Execute Android/iOS cold/warm/auth-return runtime checks. Android share registration and native compilation are now verified; Windows remains explicitly outside the supported scope and deferred.
- [x] Typed URI classification precedes education handling and preserves social/file/audio behavior.
- [x] Pending typed destinations survive authentication/profile return and relaunch with expiry, deduplication and session-bound cancellation.
- [x] Resolution rechecks current link generation and permission after authentication; reset links cannot authorize opening.
- [x] Generic no-store/no-referrer/CSP browser handoffs reveal no private project data and have no grant/download side effects.
- [x] The durable gated Postmark handler reuses existing sender/secrets with claims, bounded uncertain retries and acceptance receipts; local provider fixtures pass. Live acceptance/inbox checks remain required.
- [x] Invitation/request/approval/decline/removal/role-change mail has role-correct English/Korean copy and supersession checks; sending never changes access.
- [x] Email intents commit with their transition; historical operation retries do not duplicate logical events and accepted events are retained.

Exit: cold/warm signed-out links return to the correct permission-checked group. Required emails reach controlled test inboxes, requests appear in Manage Access, and grants appear in Shared without requiring email acceptance.

### Phase 6 Editor saves and permission transitions

- [x] Gated backend Editor publication for one active grouped personal Original: direct grant and fixed-base checks, Owner quota, historical uploader receipts, safe status/abort and maintenance. Editor app publication and restrictive permission refresh are now verified below; live upgrades remain deferred.

- [x] Verified Editor exact-destination opening and local drafts for one active personal Original: pinned import, role/provenance separation, protected reopening, local save/undo/recovery, dirty version choices, independent copy/export and zero Editor app uploads. Editor discovery, invitation selectors, publication and restrictive refresh are now verified below; live upgrades remain deferred.
- [x] Owner/Editor publication keeps a fixed working base and immutable journal, then acknowledges the winning snapshot without overwriting later edits.
- [x] One role-aware publication pipeline coordinates manual/Auto/recovery, immutable snapshots, later dirty work and lost-response recovery.
- [x] Grouped and managed caches are guarded from legacy rebasing, detachment and foreign-account replacement/copy fallbacks, including without listings/entitlements.
- [x] Owner/Editor Manual/Auto and device/cloud/recovery statuses are locally verified; device persistence never implies publication.
- [x] Opening/prepublication and gated foreground/explicit access checks reauthorize without polling, content fetch or base advancement.
- [x] Running access reductions reuse the central policy and preserve playback/private work; upgrades require verified reopening and cannot replay denied actions.
- [ ] Live in-DAW Viewer-to-Editor upgrade remains outside the chosen increments.
- [x] Confirmed access loss freezes mutations/source writes, cancels publication work and rejects stale asynchronous continuation; backend transactions recheck access.
- [x] Private account-bound model/undo/assets recovery preserves unsaved work at full copy capacity; failed recovery keeps writes frozen with Retry.
- [x] Conflict choices preserve fixed-base drafts through Open latest/private recovery, independent copy or Cancel; no silent overwrite.
- [x] Managed Editor rename preserves the cache folder/base; shared Frozen creation writes only to staged destinations. Owner-only deletion preserves group title and surviving members, with one-slot/group accounting.
- [x] Remove from Device removes only the selected cache/binding; direct grants and retained private recovery survive.
- [x] Conditional member/group tombstones, durable retry receipts, surviving defaults and reservation closure pass locally. Group denial protects all matching retained caches; device/private work remains intact.

Exit: the 4:46/4:48 scenario preserves both people's work. Repeated saves by one editor succeed normally. Removed access never silently creates a new owned cloud project.

### Phase 7 Complete Figma states and release verification

- [x] Correct the routine-checkpoint false Owner Share upload prompt using the actual working snapshot/content/title/assets against the accepted baseline. Focused regressions and the completed current macOS journey pass. Missing-render editable MIDI hydration preserves its saved filename through actual DAW opening and same-cache device reopening; unchanged Owner Share opens without publication.
- [x] Complete the focused current normal Auto-timer/save/reopen check. One real 65-second interval produces one publication and acknowledges revision 7 despite a post-commit authorization outage. Editor On Device reopening preserves identity/base/MIDI filename and clean state without another upload; Owner/Viewer receive the revision and unchanged Owner Share opens without republication. [Completed evidence](evidence/pro117_save_reopen_20261014/checks.json). Earlier interrupted attempts remain excluded from passes.

- [x] Review final Owner/Editor/Viewer app surfaces against the Figma references with current macOS screenshots and production phone/tablet/desktop renders. Mobile runtime remains separate.
- [x] Verify long lists, keyboard-safe/scalable panels, role and Owner labels, disabled controls, and readable large-text menus in the focused UI audit. Platform runtime/accessibility QA remains an explicit release gate.
- [ ] Finish Android and iPhone/iPad runtime verification with supported released artifacts/devices. macOS sharing is verified in the isolated current native app; released-binary compatibility remains open. Windows is explicitly deferred, not a current supported shipping target.
- [x] Execute local permission/concurrency/cache/auth/email/quota and relevant regression scenarios, including native export/copy/playback. Live providers, audible listening and installed third-party plugins remain separate gates.
- [x] Update OpenAPI, API consumer, auth/project/bridge and repeatable local QA documentation for implemented behavior; external release execution stays open.
- [x] Prepare additive server-first disable/rollback/recovery instructions and protected floors. The corrected backend is deployed (October 15 evidence); signed-client rollback, store release and broader activation remain separate gates.

Exit: every requirement below passes; platform or integration failures are reported as remaining work, not hidden by a completed checklist.

## Figma implementation map

Keep the existing dark/blue background, translucent rounded panels, Pretendard text, compact avatar rows, and role colors. Use text alongside color. The newer four-tab navigation and sharing upgrade gates are superseded by the approved navigation and all-account eligibility.

| Surface | Source frame | Final behavior |
| --- | --- | --- |
| Library | [Newer Recent](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=956-12496) | Three top-level tabs; Browse source menu; group-aware cards and independent freshness/status. |
| Shared list | [Shared states](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=956-29500) | One card per group; View Only and Edit request pending can coexist. |
| Owner menu | [Owner menu](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=956-29135) | Preserve owner actions/history; Review Requests opens Manage Access at requests. |
| Editor menu | [Editor menu](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=956-12740) | Save a Copy, Export to Audio. In-project rename remains available. |
| Viewer menu | [Viewer menu](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=956-12872) | Save a Copy, Export to Audio, Request Edit Access/pending. |
| Owner Share | [Share panel](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=858-29892) | Recipient/role/general-access/people UI plus required validation and link lifecycle. |
| Dropdowns | [Role and link menus](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=858-32416) | Public link remains View only; direct grants select View/Edit. |
| Owner requests | [Request actions](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=858-31571) | Approve/decline access or Edit; counts and correct pending/error states. |
| Viewer DAW | [Persistent View Only banner](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=858-26204) | Retain visible role/owner; disable recording/undo/redo/edit affordances while retaining inspection. |
| Viewer actions | [Request and copy](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=858-27635), [pending](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=858-28370) | Pending is request status; keep Save a copy usable. |
| Editor export | [Export panel](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=858-25429) | Export without owner sharing controls; persistent Edit/sync status elsewhere. |
| Larger layouts | [Tablet Share](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=956-34765), [desktop library](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=956-102003) | Reuse the panel/sidebar layout; same access states across form factors. |

Create the missing states in the application using these existing patterns: first publication/progress/failure, no-access/request pending, auth return/wrong account, disabled/reset/deleted link, many people/requests, copy name/limit/error/success, downgrade/revocation, owner quota failure, offline status, and revision conflict.

## Existing code change map

| Area | Files and intended change |
| --- | --- |
| Backend group ACL and publication | [collaboration_repository.py](../../backend/app_api/src/common/collaboration_repository.py): group/member/grant/request/session records, effective authorization, transactional publication, owner quota, tombstones and cleanup. Extract a small sharing module only if it clarifies this boundary. |
| API and contract | [api_collaboration.py](../../backend/app_api/src/handlers/api_collaboration.py), [openapi.yaml](../../backend/app_api/openapi.yaml), [template.yaml](../../backend/app_api/template.yaml): routes, structured outcomes, indexes, gateway integration and delivery/cleanup workers. |
| Recipient lookup and email | [repository.py](../../backend/app_api/src/common/repository.py), [email_delivery.py](../../backend/app_api/src/common/email_delivery.py), existing rate-limit helpers: unique account lookup and focused project email templates/delivery; event records commit with grant/request state. |
| Storage | [cloud_object_storage.py](../../backend/app_api/src/common/cloud_object_storage.py): reuse S3/R2 adapter; separate staging/final paths and support authenticated delivery. |
| Client transport and access models | [cloud_project_service.dart](../../lib/helpers/cloud_project_service.dart), [entitlement_models.dart](../../lib/models/entitlement_models.dart), [entitlement_service.dart](../../lib/helpers/entitlement_service.dart): group/session APIs, explicit role/capability parsing, correct storage owner, no foreign-403 fallback. |
| Local identity and copies | [project_manager.dart](../../lib/helpers/project_manager.dart), [project_family.dart](../../lib/helpers/project_family.dart): member identity, family/cache mapping, current-state copy and metadata clearing. |
| Cloud freshness and recovery | [cloud_open_resolver.dart](../../lib/helpers/cloud_open_resolver.dart), [audio_project_persistence.dart](../../lib/helpers/audio_project_persistence.dart), [cloud_sync_preferences.dart](../../lib/helpers/cloud_sync_preferences.dart): reuse local-first and transactional recovery; coordinate publication entry points, gate source persistence and retain unsaved work. |
| Library | [projects.dart](../../lib/screens/projects.dart): tabs/source selector, Recent/Shared data, one logical row, role-driven menus, refresh/deletion and safe selection. |
| DAW | [audio_editor.dart](../../lib/screens/audio_editor.dart), [effects_panel.dart](../../lib/widgets/effects_panel.dart), existing editor UI/Undo helpers: centralized access policy, visible mode, transient playback state, guarded asynchronous operations and cloud statuses; remove shared-path revision rebasing and missing-cloud re-creation in `_hasCurrentCloudRevisionForAutoSync`. |
| Link routing | [open_mixroom_service.dart](../../lib/helpers/open_mixroom_service.dart), [auth_gate.dart](../../lib/screens/auth_gate.dart), [signed_in_shell.dart](../../lib/screens/signed_in_shell.dart): typed project destinations and durable authentication return. |
| Native URI entry | Android manifest/MainActivity; iOS Info.plist/AppDelegate; macOS AppDelegate; Windows runner/installer: project URI registration and cold/warm delivery while retaining file/education/OAuth behavior. |
| Focused new client boundaries | Proposed: a project access policy/open context, a Recent/cache metadata helper, and a shared Share/Manage Access widget. Avoid a new global state framework. |

## Requirement acceptance matrix

| ID | Required result | Verification |
| --- | --- | --- |
| R01 | Recent/Browse/Shared with Me and three Browse sources | Widget/UI checks plus opening local, cloud, shared and demo entries. |
| R02 | Whole group shares one owner/ACL/link | Original/compatible/Frozen API tests; initial partial publication is not share-ready; retries reuse identities; member-ID access cannot bypass group policy. |
| R03 | One owner; no implicit transfer | Owner field immutable; malformed grants/owner payloads rejected. |
| R04 | Username/email invitations with View/Edit | Registered-account lookup, repeated invite, invalid recipient and Free-account cases. |
| R05 | Owner changes/removes access and reviews requests | Role matrix through UI and direct API calls; atomic grant/request transitions. |
| R06 | Restricted/public View-only and disable/reset | Link lifecycle with direct grants preserved; old token held across login is rejected; Owner/direct Edit takes precedence over a View link. |
| R07 | Account-required links return after auth | Cold/warm launch, signup verification, auth expiry, wrong account and installation fallback. |
| R08 | Unauthorized access requests and Viewer Edit requests | No bundle fetch before grant; one pending request; role unchanged while pending. |
| R09 | Invitations automatically populate Shared; required emails | Listing independent of email click/delivery; controlled inbox and retry/suppression tests; crash after grant/request commit cannot lose the delivery event. |
| R10 | Owner/current permission always clear | Cards, DAW, access panels and larger layouts; color alone is insufficient. |
| R11 | Viewer playback/navigation/solo/mute/inspection | Runtime playback/FX tests with unchanged source-content hashes. |
| R12 | Viewer blocks every project-changing operation | Record/import/drop/shortcuts/undo/redo/AI/FX/manual save/autosave/background flush cases; assert source and persisted undo/history unchanged. |
| R13 | Save a copy is independently editable and owned | Current unsaved state/assets retained; fresh IDs and history baseline; source grants/tokens/family removed. On a plugin-incompatible device, use the existing flattened-copy path for an editable independent copy. |
| R14 | Editors publish; no access management/delete/history | Positive content saves and negative API/UI owner-only operations. |
| R15 | Edit loss switches mode and preserves unsaved work | Revoke/downgrade during an open session, AI task, local save and upload; copy/private recovery survives quota/full-slot failures. Upgrade verifies the snapshot and clears transient/blocked Viewer actions. |
| R16 | Concurrent saves never silently overwrite | Real conditional-store integration: simultaneous initialization/finalization, completion-versus-abort/expiry, late PUT reuse, lost completion responses, manual/autosave overlap, edits during upload, same-name projects packaging concurrently, and stale-base 4:46/4:48 case. Shared fingerprint/plugin rebasing cannot bypass the base check. |
| R17 | Rename/update preserve stable identity/link | Rename Original/Frozen and publish again; same group ID, cache and link; Frozen save cannot replace the group title. |
| R18 | Backend protects listing/download/upload/delete/manage | Owner/Editor/Viewer/no-access matrix; payload tampering and absent permission fields fail safely. |
| R19 | Central DAW enforcement covers all entry paths | Command/persistence tests plus native UI/manual QA; access context established before project load. |
| R20 | Revocation prevents new cloud access | Already-issued gateway URL after revoke/reset, resumed request, final upload commit and account switch cases. Downloaded files are not recalled. |
| R21 | Owner deletion removes Shared/Recent and prevents resurrection | Open-session/expired-cache/deletion races; tombstones filtered despite stale index rows. Original-only deletion preserves remaining Frozen access/group/link; last-member deletion removes the group. Missing-list detachment cannot create a replacement. |
| R22 | Shared storage uses owner quota | Editor on Free account, full owner quota, same-size replacement, concurrent reservations and all member bytes; recipient quota untouched; abort/expiry/delete release usage/reservations once. |
| R23 | Downloads do not duplicate | Repeat open/download, clean update at project limit, divergent copy with fresh identity, Frozen-only cache and account separation; publication during transfer cannot mix revisions or mislabel the base. |
| R24 | Existing cloud/plugin behavior remains safe | PRO-83/108 regressions, corrupt/failed download, plugin-less listening, matching source/compatibility assets, clear unprepared state, Frozen creation, Original plugin state intact. |
| R25 | No notification inbox/live editing | Shared, Manage Access and email provide required surfaces; no presence, locks, automatic merge, or notification subsystem introduced. |
| R26 | Approved Figma menus/exports/history match | Owner/Editor/Viewer menu checks, Viewer audio/.mixroom export without source mutation, owner-only history, keyboard-safe layouts. |
| R27 | Older supported app versions remain functional after deployment | Released-client payload/response fixtures and actual old/new app builds against the same upgraded backend; existing personal/workspace cloud and local workflows, an owner whose project becomes shared, in-flight uploads across deployment, and rollback. Unsupported sharing operations cannot lose local work, detach a valid cloud link or create an unintended copy. |

## Test execution

Reuse the existing suites and add behavior tests for the new contracts. Source-text assertions or mocked unconditional writes are insufficient proof of read-only enforcement or atomic publication.

Existing suites include cloud service/freshness/open resolver, bundle update, family grouping/linking, compatibility/Frozen editor, and backend collaboration/email/auth tests. Add focused role/API, transactional upload, group-list/cache, URI/auth-return, Viewer persistence, and multi-account sharing integration cases.

Compatibility tests must use the supported released clients' actual contracts, not only the modified checkout. Run an older app and the updated app against the upgraded backend, including the same owner's project before and after sharing. Include upload initialization before deployment and completion afterward. Old-client compatibility is a release condition alongside shared-mode correctness.

Typical commands from the repository root, using the project's configured environments:

~~~bash
python3 -m unittest discover -s backend/app_api/tests -p 'test_*.py'
flutter test test/cloud_project_service_test.dart test/cloud_open_resolver_test.dart test/project_cloud_freshness_test.dart test/project_bundle_update_in_place_test.dart test/project_family_link_test.dart test/project_family_group_test.dart test/project_compatibility_service_test.dart test/frozen_mix_editor_contract_test.dart
dart analyze
flutter test
./tool/run_integration_suite.sh
dart run tool/check_docs_freshness.dart --staged
~~~

Run focused tests after each phase. Before release, run the relevant wider suites and platform checks. Add DynamoDB Local or controlled staging tests that exercise actual conditional/transactional behavior. Test storage against the configured S3/R2 provider, including lifecycle survival and upload replay. Use designated test inboxes/accounts for delivery checks.

Record baseline failures separately from new regressions. A compile pass or a screenshot alone does not close runtime permission, audio, or concurrency requirements.

## Compatibility and rollout

- Prepare group metadata idempotently and preserve IDs. Keep existing projects on their supported legacy contract until explicit sharing/migration crosses a tested compatibility boundary. Backend deployment alone must not attach groups to every project or make ordinary owned cloud projects read-only. Do not group legacy lookalikes by name.
- Preserve existing routes, request/response fields and defaults for supported older clients. Add the sharing/upload capability contract alongside them; do not require new session fields or headers for ordinary legacy cloud operations. Missing new capability fields select the legacy contract and never imply shared editing or View-mode support.
- Older apps must retain sign-in, local open/playback/edit/save/export, and their existing personal/workspace cloud workflows after the feature is merged and deployed. New sharing behavior may require an updated app; it must not force an app-wide upgrade to continue unrelated work.
- Define and test legacy owner behavior after their project becomes shared. Use a compatibility adapter only where it can preserve authorization and revision safety. If an old client cannot safely perform a shared-project operation, limit the restriction to that operation, return an actionable update message, and preserve local work. Do not report a live owned project as missing/foreign or omit it in a way that triggers automatic link detachment or copy creation. Collaborator projects must not enter legacy DAW paths without View-mode support.
- Enable sharing only after backend ACL, publication, authenticated downloads, and client View mode are available together. A narrow server/client feature switch supports rollout without disabling unrelated cloud functionality.
- Reconcile initial owner usage and expired reservations; clean up uncommitted objects while never expiring the current published blob.
- Update project/auth/bridge and user-facing documentation for the new behavior. Keep production deployment and any external configuration changes reviewable as their own final execution steps.
- During rollback, retain published data and grants. Pause incompatible publication/sharing entry points rather than falling back to unchecked legacy writes.

## Execution checkpoints

| Continuous-work target | Deliverable |
| --- | --- |
| First day | Baseline/contracts, backend permission/publication foundation, group/cache plumbing, and the first complete owner-to-viewer path. Validate delivery infrastructure early. |
| Second day | Complete Share/Manage Access, requests, links/auth return, emails, library states, copy/export and group-variant behavior. |
| Third day | Complete Editor saves, downgrade/revocation/conflict recovery, Figma layout verification, platform checks, regression fixes and reviewable rollout materials. |
| Available buffer | Resolve integration/platform failures and repeat checks affected by fixes. Keep all required behavior in scope. |

These checkpoints depend on Phase 0 integrations being available. Reassess the schedule using the first working journey and critical concurrency/read-only checks; do not substitute a partial demonstration for a completed feature.

## Completion

The phase checklist above is the current scope status. The dated entries below are historical milestone evidence: their original “next/later” boundaries do not override the current checklist. Device-only creation and final navigation passed the consolidated native and regression checks on 2026-10-13, as recorded below. Whole-family preparation, Frozen publication/opening, Editor rename/creation and conditional deletion are locally verified below. Platform/released-client/live-provider verification and activation remain open.

The feature is complete when R01 through R27 pass, the required Figma states work on supported shipping platforms, older supported clients and existing cloud/plugin workflows remain functional, and the implementation/rollout changes are reviewable. Every remaining failed check or unavailable required integration stays visible as unfinished work.

The permission increment and internal owner upload-session increment are implemented and verified locally. The upload protocol covers one existing personal cloud Original: caller-scoped operation IDs, checksum-bound staging, fresh immutable completion keys, atomic revision publication and group association, stable completed results, and conditional abort/expiry. Groups remain preparing and the app has no public upload-session route or automatic migration.

Legacy record mutations now guard against late writes erasing an association. Organization storage purge also verifies current scope and conditionally deletes records before object cleanup; stale workspace candidates cannot delete a personal group. Listing candidates are read from authoritative records before exposing permissions, and unsupported grouped owner mutations return an update message under the same cloud ID. Existing personal/workspace request formats, bodyless completion, optional legacy revision fields and pre-deployment uploads remain supported.

Local verification includes the existing 85 focused cloud tests, session/storage/legacy race tests, actual DynamoDB Local transaction/concurrency checks, and real S3 SDK signing/adapter checks for S3 and R2. The wider backend suite still has the previously reproduced unrelated Toss renewal checkout failure. SDK stubs and DynamoDB Local do not verify deployed storage, IAM, or released applications.

The internal owner quota increment adds one ready/versioned accounting record per owner, explicit strongly consistent reconciliation guarded against concurrent mutations, and atomic reservation/publication/closure accounting. Legacy personal writes share that boundary once an owner's accounting is ready; unprepared accounts and workspace allocations retain their existing contract. Same-size and shrinking replacements require no additional bytes/slot. Owner entitlements are resolved by the backend at admission and completion, and read failures propagate.

The dedicated hourly maintenance schedule defaults to disabled. Each invocation processes up to 100 indexed sessions with authoritative rereads and a resumable cursor. Expiry and permanent conflicts release reservations conditionally. After a 24-hour terminal grace period, S3/R2 cleanup removes session staging and unused candidates while retaining all published objects and completion receipts. There is no TTL, legacy expiry change, public route or automatic group migration.

Local verification (2026-10-08): all 170 focused cloud tests, 16 DynamoDB Local transaction/concurrency tests, two real SDK S3/R2 signing/copy/paginated-cleanup tests, and 416 AI proxy tests pass. The wider App API suite passes 584 of 585 tests; the sole failure remains the previously reproduced Toss renewal checkout baseline. SAM lint validation, docs freshness and diff whitespace checks pass. Storage requests in the SDK tests are stubbed; these results do not verify deployed IAM, live S3/R2 or released applications. No deployment or activation occurred.

Deploy all accounting-aware project writers before explicitly preparing owner ledgers or enabling internal sessions. Pause internal publication and invalidate affected ledgers through `invalidate_cloud_project_owner_quota(owner_user_id)` before older writers resume; reconcile after restoring every accounting-aware writer. Older internal sessions without reservation metadata must be aborted/expired and restarted. Legacy uploads initialized before deployment remain supported.

Authenticated download delivery now records `document_upload_session_id` atomically on the source and its completed result, and `published_etag` on the completed receipt. New manifests use the current verified receipt. Existing transfer tokens remain pinned to that receipt across later publications; every GET, HEAD and resume checks the current app session and a transactional group/project/grant/receipt snapshot. Old receipts are not backfilled: an Original without this reference needs a fresh internal publication. Published-object retention, quota transactions and durable upload retry results remain unchanged.

The Worker exposes no bucket, object key or raw storage URL. It requests a server-only URL valid for 60 seconds, enforces opaque ETag/size/range metadata and exact streamed length, and never follows redirects or caches authorization. Transfer tokens expire after one hour; authorization times out after ten seconds. A stream authorized before revocation/expiry may finish, while every later request must authorize again. Recipients need no cloud slot, storage reservation or paid entitlement. Preparing groups remain owner-only; active direct Editor/Viewer fixtures exercise delivery without activating sharing.

The local delivery journey covers internal upload → actual DynamoDB publication → Worker manifest → verified bytes/checksum, then newer publication with an older pinned range and recipient revocation. Runtime checks also stream a bounded-memory 256 MiB object. See the [testing playbook](testing_debugging_playbook.md) for the final test matrix and limitations.

Download-increment verification (2026-10-08): 185 focused cloud tests (including all previous 170), 20 actual DynamoDB Local tests, two real S3/R2 SDK adapter tests, 17 Worker tests including the full local journey, and 416 AI proxy tests pass. The wider App API suite passes 599 of 600; the sole failure is the already-reproduced Toss checkout test (404 versus 200). SAM lint, Worker dry-run build, API/documentation syntax, documentation freshness and whitespace checks pass. The Worker runtime confirms GET/HEAD length metadata and interrupted-transfer failure; maximum 5 GB range metadata is tested without allocating a 5 GB buffer. SDK storage calls are stubbed. Live provider/IAM and released-app checks remain required.

Deployment order remains publication/accounting-aware backend first, disabled authorization handler, Worker/service-secret/allowlist configuration, controlled verification, and activation as a separate decision. Both download switches, production routes and preview URLs are disabled in the checked-in configuration. No deployment or activation occurs in this increment.

Verified owner download/cache integration is implemented for this Original. The manifest, not the list, determines imported bytes/revision; MD5/full size and metadata are checked before staging trusted association fields in project JSON. Repeated/concurrent opens share one account/group/project cache; local changes during transfer stop replacement. Local IDs/folders/Frozen links, dirty-work choices, recovery, canonical plugin state and current WAV renders remain intact. List refresh cannot stamp grouped revision metadata. Grouped caches cannot publish or detach through legacy fallbacks, even without listing/entitlement data. Local owner editing remains available; gateway failures do not fall back to storage URLs.

Owner consumer verification (2026-10-09): the related app regression set, real Dart/Worker/DynamoDB owner journey, 185 focused cloud tests, 22 DynamoDB Local checks, two S3/R2 SDK checks and 17 Worker checks pass. The local owner journey publishes a newer bundle between manifest and GET, imports the pinned revision, updates in place, disables/restores/re-enables delivery, and then denies a revoked owner session. macOS debug build validation passes. The wider retained-backend source suite passes 602/603; the sole failure remains the known Toss checkout baseline. See the [testing playbook](testing_debugging_playbook.md) for counts, commands and analysis limits.

Safe rollback is mandatory for this and every later increment. The [rollback runbook](cloud_project_rollback.md) identifies the tested source version and artifact hash, disable/restore/verification/re-enable operations, ledger invalidation/reconciliation and preservation of committed data, pending reservations and uncertain candidates. A pre-guard backend is unsupported. No deployment, schema migration, group activation or app upload-session wiring occurs.

Native macOS owner verification passes through the actual Projects UI, download/import/cache flow, AudioEditor and JUCE output using isolated loopback fixtures. It verifies local editing/reopening, pinned publications, updates at capacity, family links, conflict choices, cancellation, plugin renders and disable/compatible restore/re-enable. The [testing playbook](testing_debugging_playbook.md#native-macos-owner-verification) gives the runner and evidence contract. Test input/listing/auth/storage seams are explicit; native audio is not mocked. No production behavior change or activation was needed for this verification increment.

The complete local sharing implementation now covers real invitation/discovery and Manage Access UI, Viewer/Editor opening, publication, links/requests, device-only preparation, final navigation and Original/Frozen families. The increment notes below are historical evidence, not outstanding implementation scope. The acceptance matrix and latest correction/compatibility status remain authoritative. Released-app/mobile runtime compatibility, live providers/IAM, audible listening and installed third-party plugins remain external gates. Sharing remains inactive.


### Central DAW read-only foundation

The production editor accepts one trusted shared context before loading/native
startup. Explicit shared opening fails closed on missing/mismatched authorization;
local/Owner editing remains available. Permission and compatibility are separate.
Viewer attempts are denied before undo capture, compatibility Frozen-copy queues,
direct native mutation, persistence and AI execution. An established Viewer remains
protected when entry is disabled. The downloader now also accepts a directly
authorized Viewer when both app entry gates are enabled; Editor opening is rejected.

The Figma 356 × 48 View Only / Project Owned by glass banner is adapted to the
existing DAW layouts. Playback/navigation/selection, transient listening solo/mute,
read-only effect parameters, audio/.mixroom export and independent Save a copy are
available. Source history is Owner-only. Copies allocate independent identity and
history, strip cloud/access/family data, and promote valid rendered compatibility
only into their destination. Source family/history/assets are protected.

No invitation, Request Edit, Share panel, Shared with Me navigation, Editor publication,
live role refresh, migration or deployment is introduced. Viewer entry defaults
off. A future supported app rollback artifact must contain these protections;
an unrestricted old editor cannot safely open Viewer caches.

The verified recipient opening increment supplies a trusted shared context on
every managed-cache opening route, including On Device/library reopen. It never
routes a recipient cache through the ordinary local editable editor when its
listing or permission information is unavailable. Production entry remains gated.

Mutation/persistence coverage and repeatable native commands are recorded in the
[testing playbook](testing_debugging_playbook.md). Completion requires passing
native Viewer/Owner journeys, recursive source-file comparisons and the required
backend/app/Worker regression checks; build success alone is insufficient.

Local completion evidence: 595 app checks (including the prior 192), 185 backend
cloud checks, 22 DynamoDB Local checks, two S3/R2 SDK checks and 17 Worker checks
pass without integration skips. The complete native Owner and Viewer journeys
pass, including retained source recovery/undo/version records, plugin-render
playback, export, and editable independent copies. Both runs restore the ordinary
disabled debug build. Exact measurements, toolchains, repeat commands, analysis
findings and remaining activation gates are in the testing playbook. This is
foundation verification, not recipient navigation or public sharing activation.


## PRO-117 branch separation and main check (2026-10-09)

The cloud foundation is isolated in the dedicated PRO-117 worktree on main
`da697314`. All 91 selected source/test/documentation files were compared with the
preserved transfer snapshot. Main's liquid-glass refresh and newer macOS spacing,
scrollbar and popup fixes remain in the base. UI-only changes, generated podspec
checksums, signing material, prompt dumps and performance reports are excluded
from the cloud diff. Unrelated files in the primary UI checkout are preserved.

From this checkout, 661 app checks pass (the previous 595 plus main UI and relevant
source-contract checks), along with 185 focused backend tests, 22 actual DynamoDB
Local checks, two S3/R2 SDK checks and 17 Worker checks, without integration skips.
Worker dry-run build, documentation freshness and whitespace checks pass. Analysis
reports no errors and unchanged diagnostic messages in previously covered files;
five existing Projects async-context lints are included in this expanded run.

The initial fresh native Owner rerun stopped before application launch because
of disk capacity during Swift-package extraction. That environment blocker was
resolved on 2026-10-10: obsolete caches in the inactive verification checkout were
removed, missing task-local toolchains were restored, and both native journeys
passed from the active primary PRO-117 checkout at `065e8273`. Each restored the
ordinary disabled macOS debug build. The Owner run records 37 steps and 18 verified
transfers; the Viewer run records 22 steps, independently editable copies and an
identical recursive comparison of 12 source entries, including hashes and mtimes.
Evidence and repeat commands are in the testing playbook. No feature activation,
deployment, migration or remote push occurred during separation or cleanup.

The primary project folder was subsequently switched to PRO-117 at the user's
request. Before switching, its complete changed/untracked state was backed up.
Seven UI files and one viewport test exactly matched main and were restored
through the new branch's ancestry; all 91 cloud files matched `f8088c94`, and
63 other files were verified unchanged. The secondary cloud worktree is retained
as a detached verification snapshot. Plan checkboxes now distinguish the completed
central DAW foundation from unfinished recipient navigation and sharing surfaces.

## Verified Viewer downloads and protected reopening (2026-10-10)

The existing manifest/content protocol now supplies authoritative Owner or direct
Viewer access; Editor opening is unsupported. Both authenticated-download and
Viewer-entry switches remain false by default. Recipient authorization bypasses
personal paid-plan/upload gates; independent local creation still observes normal
limits. Listing remains discovery/display data. No backend runtime, public route,
invitation, automatic grouping, app upload protocol or sharing activation changes.

Managed recipient caches have one account/group/project binding in an external
versioned registry. Serialized verified imports record old/candidate provenance
before content commits, retain uncertain outcomes and recover exact old/new
results through existing file markers. Registry corruption or unknown provenance
blocks opening with files retained. Current permissions and the downloaded base
revision remain separate. Clean updates retain identity; intervening local work
prevents replacement. Viewer updates do not snapshot Owner source history.

Cloud, On Device, cached and library initial-action routes establish access before
DAW loading. Disabled/offline matching-account caches retain View Only; explicit
cloud denial never falls back. Managed paths cannot become ordinary editable
projects without a trusted context, even with missing listing or entry flags.
Library guards preserve source history/identity; copies and exports strip shared
associations. Older flat readers skip managed containers. Owner/local locations,
workspace behavior and physical-project limits remain compatible.

The native recipient harness uses actual authenticated responses and the production
Projects opening path, rather than injecting a Viewer context. It exercises real
JUCE playback, protected reopening, pinned publications, clean replacement,
canonical/rendered independent copies, exports, revocation, disable/restore and
session/disposal cancellation. Source comparisons treat verified replacement as a
separate expected change. Repeat commands, results and artifact hashes belong to
the testing playbook and rollback runbook.

This increment is complete locally: 690 app checks, 185 focused cloud backend
checks plus two object-adapter units, 22 actual DynamoDB Local checks, two SDK
checks and 17 Worker checks pass. The complete recipient native journey and both
prior native foundations pass with source-preserving playback/copy/export and
successful disabled-build restoration. The [testing playbook](testing_debugging_playbook.md#recipient-increment-completion-evidence-2026-10-10)
retains repeat commands, measurements, source comparisons and source/build hashes.
Public invitation/discovery, Share/Manage Access and the remaining activation
gates stay open in the phase checklist; they are not implied by this foundation.

## Gated Viewer invitations and discovery (2026-10-10)

The backend now exposes two independently disabled App API routes: Owner-only
`POST /v1/cloud-projects/groups/{group_id}/grants` and authenticated
`GET /v1/cloud-projects/groups/me?view=shared`. The supported scope is an existing
personal Original already published through the internal Owner protocol. Nothing
is automatically prepared, migrated, published or activated outside a successful
Viewer invitation. Existing accounts, including Free and username-only accounts,
can receive access without a recipient cloud quota change.

First activation, the direct grant, a caller-scoped durable operation receipt and
email intent commit atomically with source/receipt/group/account/session/claim
conditions. Recorded retries preserve the original recipient after identifier
changes and never reinstate a revoked grant. Already-Viewer invitations are
receipted no-ops; existing Editor access cannot be downgraded. Preparing groups
with prior access activity are rejected. Contention is bounded to three attempts;
uncertain outcomes return the authoritative receipt when established, otherwise
the caller retries the same operation ID without compensation.

Recipient discovery uses existing index candidates and current transactional
authorization. Safe descriptors contain public owner identity, Viewer role and
publication metadata. Signed 15-minute account/view-bound cursors preserve empty
filtered pages. No storage URL or transfer token is returned, and discovery never
advances a local cached revision. Email events are retained pending or
`skipped/no_verified_email`; Postmark delivery is the next email increment.

Local automated verification passes 690 app checks, 217 focused backend cloud
checks plus two object-adapter units, 37 actual DynamoDB Local checks, two SDK
checks and 17 Worker checks, with required integrations executed. App API passes
634 of 635 tests (the existing Toss billing failure); all 416 AI proxy checks pass.
SAM lint, Worker dry-run, new OpenAPI routes, affected Dart analysis, docs and
whitespace checks pass. Full OpenAPI has eight baseline billing/webhook response
declaration errors, with none added. Protected app runtime sources are unchanged.

The native recipient harness now uses real accounts, invitation and listing
handlers, without manual group activation, grant seeding or Viewer-context
injection. The initial native attempt was interrupted by a locked desktop and
was not counted as passing. It reproduced Flutter returning zero despite an
incomplete journey; the host runner now also requires a completed report. Two
negative host-runner checks pass. Complete invited-recipient, Owner and Viewer
foundation native reruns now pass on the unlocked desktop. Each restores the
ordinary disabled build and cleans its own resources. The recipient has 24
screenshots/seven verified transfers, the Owner 37 screenshots/18 transfers, and
the Viewer foundation 22 screenshots with all 12 source/history entries unchanged.
Native recipient playback advances 1.4048 seconds with 135 callbacks and peak
0.02001; rendered missing-plugin playback advances 1.3700 seconds with 128 callbacks
and peak 0.03998. Copies preserve editable 126 BPM and stripped associations.
Two obsolete harness expectations (JSON field order and display-name-only owner
label) were corrected at their assertions; production app/runtime sources are
unchanged. This bounded backend increment is complete locally.
Sanitized automated evidence and protected backend hashes are retained in
`/private/tmp/pro117-invitation-evidence-2tjjty0w/`; repeat commands are in the
testing playbook. No deployment, app sharing UI, email sending, Editor opening,
link/request handling, Frozen cloud members or public activation is included.

## Gated Viewer invitations and Shared with Me UI (2026-10-10)

The working Viewer slice connects the existing invitation/discovery API to
Projects. `CLOUD_PROJECT_SHARING_ENABLED` defaults to false and requires the
authenticated-download, Viewer, and global cloud switches. No subscription/upload
capability gates invitations or recipient discovery. Typed API parsing rejects
malformed or unsupported roles, redirects and stale-session results. Requests use
the existing authentication refresh and 20-second bound.

Owner cloud and exact associated On Device menus expose Share project separately
from Share (.mixroom). The fixed-View Figma invitation portion verifies Owner
readiness without content retrieval and retains a UUID through uncertain retries
and close/reopen within the Projects session. It records no email-sent claim.
Shared with Me has independent paginated state, safe retry/account clearing,
search, sorting, owner/View Only/freshness cards, and a readable scrolling tab strip.
Explicit cloud actions use current authorization and protected cache/editor entry;
copy/audio export and local removal preserve source permissions and identity.

The final Recent/Browse/Shared with Me layout, complete Share/Manage Access panels,
Editor invites/downloads/publication, links, requests, Postmark delivery, Frozen
cloud members, device-only sharing, app upload sessions and DAW Share/Export entry
remain required unfinished ticket work. This increment adds no backend routes,
migrations, grouping/publication automation, deployment or public activation.

See [the app consumer contract](cloud_project_sharing_app_api.md) and testing
playbook for current checks and sanitized native evidence. The native UI mode
uses real Owner input and production invitation/listing methods, then switches
to the recipient. It seeds no grant/active group/Viewer context and does not mock
native audio. Existing Owner, Viewer foundation and recipient journeys remain
separate regressions. Safe rollback follows the retained server-first procedure
and keeps protected cache recognition active even when entry flags are disabled.

This bounded Viewer UI increment is complete locally. Final checks pass: 741 app,
219 focused backend, 37 actual DynamoDB Local, two S3/R2 SDK, 17 Worker, two host
runner and 64 existing native lifecycle checks. The final actual invitation UI
and all three native foundations have completed reports and successful ordinary
disabled-build restoration. The UI run records 28 screenshots/seven verified
transfers; first playback advances 1.3932 seconds with 132 callbacks and peak
0.02001 at the existing 44.1 kHz output. Both recursive recipient comparison pairs
match, including contents, inventory and modification times. Shared-menu copy
reopens editable at 126 BPM; audio/bundle export preserves the source. Clean
updates reuse the cache identity and do not stamp revisions from listing data.

Verification reproduced and narrowly fixed a native CoreAudio shutdown lock
inversion. Repeated native playback/return and all existing Owner/Viewer flows
now pass; no DAW rewrite or device-setting change was introduced. Recorded
already-had-access receipts avoid current-access claims, and expired pagination
Retry refreshes page one while preserving loaded rows until success. Unrelated
Projects formatting was restored without changing semantic tokens or literals.
Backend runtime/configuration files remain byte-for-byte equal to the increment
baseline. Full runtime analysis has 406 unchanged findings, affected analysis is
clean, and the known Toss/OpenAPI baselines remain separate.

Final sanitized evidence, source/build hashes, screenshots, toolchains and
complete native paths are at `/private/tmp/pro117-sharing-ui-evidence-i87gmlom/`
(`checks.json`, `sharing-ui-report.md`). Repeat commands and the exact 49-file
regression manifest are recorded in the testing playbook. No deployment,
production flag activation, real email sending or completed overall sharing
ticket is implied. Postmark with a usable invitation destination follows; the
unfinished requirements and live/released-platform activation gates above remain.

## Owner people list and safe Viewer removal (2026-10-10)

The next bounded slice adds Owner-only GET access and conditional DELETE Viewer
grant routes to the existing gated sharing handler. A KEYS_ONLY group_entity_idx
supplies candidates; current transactional group/grant snapshots and authoritative
profiles produce the people list. Missing profiles remain visible. Editor rows
are inspectable only, Owner access is fixed, and management needs neither paid
entitlement nor publication/storage readiness.

The selected grant's opaque version and an Owner-scoped operation ID bind removal.
One transaction conditions the group, grant, account/session and notification
reads, then records revocation, access-version advance, durable receipt and email
intent. No-op absent/revoked removals change neither grants nor access version.
Identical receipt retries cannot remove a later invitation; ACCESS_CHANGED requires
fresh confirmation. Content, publications, ownership and quota remain untouched.

The existing Share panel adds Figma's People in this Project rows, fixed Owner,
glass Viewer menu, inline confirmation, safe loading/pagination/retry states and
account/session cancellation. Invitation readiness is separate from removal.
Both invitation and removal refresh authoritative rows. No email-sent claims,
role selectors, links or unsupported controls are added. Features remain disabled
by default. No deployment or migration occurs.

Local completion requires the actual Owner UI removal journey, revoked cloud
manifest/GET/HEAD/resume denial with no object fetch, protected On Device reopening,
editable independent copy, re-invitation with harmless old operation retries,
all existing regressions and ordinary disabled-build restoration. Verification
results and protected artifact hashes are recorded in the testing and rollback
runbooks after those checks finish. The next increment addresses an authenticated
invitation destination and Postmark delivery; Editor roles/publication, links,
requests, Frozen members, upload wiring, final navigation and public activation
remain unfinished ticket work.

Local completion is established for this bounded increment. All 769 app checks,
241 focused cloud backend checks, 48 actual DynamoDB Local checks, two S3/R2 SDK
checks, 17 Worker checks, two host-runner checks and 64 native lifecycle checks
pass with no required integration skips. All four native reports complete and
restore the ordinary disabled build with exit zero. The final UI run has 33
screenshots and seven verified transfers. Its first playback advances
1.4164 seconds with 134 callbacks and peak 0.02001
at the existing 44.1 kHz output. Viewer source/history (12 entries) and
both recipient content/inventory/mtime comparisons remain exact. Copies reopen
editable at 126 BPM; removal, denied manifest/GET/HEAD/resume, cached protection,
re-invitation and harmless old operation retries pass through the production UI/API.

The wider App API suite passes 656/657, with only the known Toss 404-vs-200 billing
failure; all 416 proxy checks pass. New OpenAPI routes, SAM lint, Worker dry-run,
affected new-file analysis, docs and whitespace checks pass. Runtime analysis
retains all 406 baseline findings with none added. The reproduced fallback-font
confirmation overflow was fixed with wrapping buttons and rerun successfully.
Conditional grant updates preserve unrelated concurrent metadata. Backend/app
baseline comparisons confirm changes are limited to this slice; native runtime
sources remain byte-for-byte unchanged.

Sanitized reports, checks, screenshots, source archives/hashes and repeatable
commands are retained at `/private/tmp/pro117-access-evidence-nilhdvs4/`
(`checks.json`, `access-management-report.md`). Sharing remains disabled by
default. No deployment, public activation or email delivery occurs. Live
provider/IAM, packaged/released-app rollback, audible listening, installed
third-party plugins and other platforms remain explicit gates.


## Authenticated invitation destinations and Postmark delivery (2026-10-10)

The bounded increment connects identifier-only native destinations to exact
current authorization and the existing verified Owner/Viewer opening flow. A
generic HTTPS landing page is served through the App API. It reveals no project
information and has no side effects or automatic launch. Typed routing preserves
education/auth/file ingress, retains one target through authentication/profile
completion/relaunch for 24 hours, and binds transfer/navigation to account/session
generation. Explicit destination denial cannot select cached/raw/editable fallbacks.
macOS, iOS and Android forwarding is additive; Windows registration is deferred.

The separately disabled one-minute delivery handler consumes existing invitation
and removal email events. It uses one guarded cursor, at most 100 candidates/ten
sends, conditional five-minute claims and current operation/grant/destination
checks. It writes event delivery outcomes only. Existing Postmark configuration
and secret loading are reused with repository EN/KO HTML/plain-text copy, tracking
disabled, HTTPS redirect rejection and ten-second timeout. Acceptance is durably
recorded; transient or uncertain failures retry at most six attempts. A rare
provider-accepted-but-unrecorded duplicate is explicitly permitted and tested.
Email failures do not change committed grants or immutable receipts.

No deployment, real user mail, migration, automatic publication/grouping, general
notification framework or share-link capability is included. Entry and delivery
flags default off. Local verification extends the existing isolated native
journey with production delivery against DynamoDB Local and a local HTTP provider,
then follows the generated URL through the macOS channel and AuthGate. Final
counts, complete reports, source comparisons and rollback artifact hashes are
recorded in the testing/rollback runbooks and sanitized increment evidence.

Next implementation work still includes Editor access/publication and role
changes, public links and requests, Frozen group members, app upload-session
wiring/device-only sharing, DAW sharing entry and final Recent/Browse/Shared with Me
navigation. Live provider/IAM/inbox, other-platform runtime and released-app
compatibility remain activation gates. This slice does not claim the ticket complete.


Local completion is established for the bounded destination/email increment.
All **794 app checks, 276 focused backend checks, 60 actual DynamoDB Local checks,
2 S3/R2 SDK checks, 17 Worker checks, 2 host-runner checks, 64 native lifecycle
checks and 3 additional authentication UI checks** pass. Required integrations
execute with zero skips. All five native reports complete and restore the
ordinary disabled build with exit zero: Owner, Viewer foundation, recipient,
sharing UI and generated-email destination.

The final email report has 39 screenshots and eight verified transfers. Its
first playback advances 0.5689 seconds, adds 60 JUCE callbacks and measures peak
0.02001 at the unchanged 44.1 kHz output. Cold/warm native URLs, AuthGate return,
repeated-link deduplication, protected reopening/update, independent 126 BPM copies,
removal email, denied old destination, re-invitation/old retries, disable/restore
and session cancellation pass. Source content/inventory/modification-time comparisons
remain exact during listening, copy and export. Verified replacements are separate
expected changes.

The wider App API suite passes 691/692 with only the already-reproduced Toss
404-vs-200 billing failure; all 416 proxy checks pass. Runtime analysis retains
all 406 baseline findings with none added. Eight OpenAPI findings remain unchanged;
the two new routes validate. SAM lint, Swift syntax, documentation and whitespace
checks pass. The existing Python 3.14 test toolchain is recorded; new backend modules
also parse with Python 3.12 syntax, matching the configured Lambda runtime.

Verification reproduced and fixed the idle warm-link scheduling, busy sign-in
return, listener-cleared preference write ordering and single-recipient delivery
boundaries. Malformed provider receipts remain uncertain. A native measurement
failure (232 ms from a fixed UI pump count) is retained; the harness now waits for
actual JUCE measurements within three seconds without lowering assertions. Earlier
incomplete runs are diagnostic evidence, not passes.

Sanitized evidence is at `/private/tmp/pro117-email-evidence-apw9e54f/`
(`invitation-email-report.md`, `checks.json`, source archives/diffs and hashes).
The runtime comparison preserves 318 unchanged pre-increment files, confines the
15 changed runtime/configuration files to this slice, and adds four runtime files.
The previous protected JUCE sources are byte-for-byte unchanged. The rollback
runbook records the current protected source hashes and actual prior-backend
restoration over retained pending/accepted/skipped events and committed grants/
publications. No deployment, real user email or public activation occurs.

Live Postmark acceptance/inbox delivery, mobile runtime links, Windows registration,
audible listening, installed third-party plugins, live IAM and released-app/
packaged rollback remain explicit gates. Email acceptance is not inbox delivery;
a rare duplicate after uncertain provider acceptance is still possible and tested.

## Owner preparation and app publication increment

Implemented entry points are opt-in (`CLOUD_PROJECT_UPLOAD_SESSIONS_ENABLED=false`
in both app and backend). Only an existing personal cloud Original owned by the
signed-in account can be prepared. Opening Share, listing refresh and enabling
flags do not group or publish projects. The explicit Prepare action captures a
verified local working base and snapshot; initialization prepares an owner-only
group, publication attaches it, and the existing first invitation activates it.
The owner ledger must already be reconciled by an operator. No public bootstrap
scan or additional project slot is introduced.

The four upload-session routes wrap the existing protocol. Initialization and
completion are gated; authenticated status and conditional abort survive disable.
Account/session conditions join existing revision, source/group, accounting and
receipt transactions. The app-facing compressed limit is 512 MiB; internal and
legacy limits are unchanged. Status reports a retained winning publication even
after later saves or source deletion, without exposing storage routing.

One focused coordinator handles preparation, manual sync and DAW Auto/exit saves.
It serializes against verified cache replacement, packages a stable canonical
snapshot and assets into a UUID-owned folder, and persists an account-bound intent
before requests. Retries keep the operation, bytes and working base. Completion
timeouts resolve through status. A receipt is durable before local acknowledgement;
acknowledgement merges provenance with current content under the existing lock.
Concurrent edits and title/asset changes stay dirty. Grouped/pending intents cannot
enter legacy rebasing, detachment or replacement-copy fallbacks.

Required completion evidence is the sixth native journey, all five preceding
journeys and regression suites. Incomplete diagnostic runs remain failures.
Device-only first publication, Editor app saves, Frozen cloud members, public links,
requests, final navigation and the DAW Share entry remain unfinished requirements.
Live provider/IAM, released-app compatibility, other platforms and activation
remain separate gates. No deployment is performed.

### Verified locally: Owner app preparation and publication

The sixth native journey and all five preceding journeys pass, each with a
completed report and restoration of the ordinary disabled macOS debug build.
The final publication journey uses a valid existing legacy Original, explicitly
reconciled accounting and the actual app Prepare/PUT/complete/invite/discovery
path. Its first Viewer playback advances 0.5805 seconds, adds 62 JUCE callbacks
and measures peak 0.01999 at the unchanged 44.1 kHz output. Manual 126 BPM and
Auto 128 BPM publications update the same recipient cache. The independent copy
reopens editable at 126 BPM. Edits during PUT, lost completion with unavailable
status, coordinator recreation, stale working-base conflicts and retained-intent
disable/restore/re-enable pass without rebasing or discarding work.

Regression results: 816 app checks (814 unit/widget plus two real delivery
journeys), 288 focused backend, 66 actual DynamoDB Local, two S3/R2 SDK, 17 Worker,
two host-runner, 64 native lifecycle and three additional authentication UI
checks. Required integrations execute with zero skips. The wider App API passes
703/704 with only the known Toss billing failure; all 416 proxy checks pass.
Runtime analysis retains 406 baseline findings with none added. New publication
code, tests and native harness analysis has no findings. Four new OpenAPI routes
validate; eight baseline findings remain unchanged. SAM, Worker build,
documentation and whitespace checks pass.

Sanitized evidence, source archives/diffs, toolchains and hashes are in
`/private/tmp/pro117-publication-evidence-yr_57upr/owner-publication-report.md`
and `checks.json`. The implementation starts from the recorded dirty primary
checkout at HEAD `5f63eeb09cb93a25fe3ab879e545e2d11ce8d241`; it does not discard
earlier increments or unrelated changes. Source archives identify reproduction
inputs, not deployed artifacts. Existing personal Original app publication is
now implemented and verified locally; device-only, Editor app and Frozen publication
remain unfinished. No deployment, real email sending or public activation occurs.

## Critical correctness pass (2026-10-11)

The audit identified three gaps in the existing foundation; this pass corrects
them without a permissions rewrite or new subsystem:

- Legacy bundle and JSON/admin writes use fresh immutable attempt keys before
  conditional record/accounting publication. Losing writes cannot alter winning
  bytes; S3 legacy reads also pin existing recorded versions, with R2 omitting
  unsupported version parameters. Older payloads, bodyless completion and
  pre-deployment pending uploads keep working.
- Trusted retained Viewer caches open read-only when entry build flags are off.
  Session, registry, local binding and revision checks remain enforced; new
  delivery remains gated. Native verification exercises Projects, JUCE,
  unchanged source files, exports and an editable independent copy in a build
  compiled with Viewer entry disabled.
- Invitation lookup rejects explicit inactive/deleted recipient accounts and
  conditions their lifecycle fields in the grant transaction. Legacy active
  records without those optional fields remain eligible. Recorded operation
  retries retain their original result and cannot restore access.

Use `/private/tmp/pro117-correction-evidence-i0ya6y0q/` for correction diffs,
regression outcomes, native reports and source hashes. Retain published and
uncertain legacy attempt objects; scheduled orphan/revision cleanup remains a
separate decision. Supported activation/rollback artifacts must include these
corrections. Public activation, deployment and remaining ticket scope are unchanged.

Correction regressions pass: 816 app checks, 294 focused backend checks, 71 actual
DynamoDB Local checks, two SDK checks, 17 Worker checks, two host-runner checks,
64 native lifecycle checks and three authentication UI checks. Corrected-archive
restoration passes six retained-record checks. Wider App API is 709/710 with only
the known Toss checkout failure; all 416 proxy checks pass. Selected runtime
analysis retains 193 existing findings and OpenAPI retains eight baseline
findings, with no additions. See the correction report for completed native
reports, interrupted-attempt status and the restored disabled build hash.
The four affected native journeys now have complete passing reports: retained
disabled Viewer cache, Owner downloads, recipient opening and app publication.
The first interrupted publication attempt is preserved separately; the fresh
run passes without changing production code or assertions. Ordinary disabled
build restoration, documentation and whitespace checks pass. No public feature
or additional ticket scope is activated by these corrections.

## Second correctness audit (2026-10-11)

The second pass reviewed the shared-cloud implementation and its changed legacy,
Projects, DAW, persistence, native-routing and infrastructure boundaries. It
reproduced and corrected two additional defects:

- R2 credentials can override the configured endpoint. Verified uploads now
  compare the actual SDK client endpoint with the session's captured route before
  signing, copying or publishing. Abort still releases its reservation when that
  route changes, while physical cleanup is skipped. Maintenance and downloads use
  the same route check. Restoring the captured route permits safe retry; uncertain
  candidates and published objects remain protected.
- An unfinished Owner preparation could be missed after switching accounts,
  allowing manual legacy sync to detach its cloud association. Protocol selection
  now checks retained intents across account partitions. Recovery and publication
  remain authenticated to the original account; manual/Auto sync and legacy
  deletion cleanup cannot discard the retained provenance. Intent presence grants
  no permission. No new registry, migration or upload implementation was added.

Maintenance IAM is also narrowed from table-wide CRUD to transactional upload
session/quota puts, its exact cursor put, authoritative reads and the existing
candidate index query. It cannot write project/group/grant/email records or delete
database records. Live IAM verification remains required before activation.

Final local evidence is `/private/tmp/pro117-second-audit-1k3mjail/`: 819 distinct
app checks (including both real Dart delivery journeys), 299 focused backend
checks, 71 actual DynamoDB Local checks, two SDK checks, 17 Worker checks, two
runner checks, 64 native lifecycle checks, three authentication UI checks and six
current protected-source retained-record rehearsals. The final app publication
native report is complete, including JUCE playback, invitation, Viewer update,
independent copy, Auto saves, lost responses, stale-base conflicts and
disable/restore recovery. Its ordinary disabled build restoration succeeds.
Earlier complete Owner/recipient/disabled-cache reports remain historical evidence.

The wider App API result is 714/715 with the existing Toss checkout failure only.
Runtime analysis retains 193 baseline findings and OpenAPI retains eight baseline
findings, with no additions. See `second-audit-report.txt` and `checks.json` for
the inspection scope, exact commands, source hashes and remaining verification
gates. This audit does not certify every unrelated legacy line or live providers,
released clients, other platforms or deployed rollback artifacts. No deployment,
real email sending or public activation occurs; unfinished ticket scope is unchanged.

## Backend Editor publication (2026-10-11)

The existing upload routes now support a controlled direct Editor grant for an
already-published active personal Original. `CLOUD_PROJECT_EDITOR_UPLOADS_ENABLED`
and `CloudProjectEditorUploadsEnabled` default to false; Editor initialization
and pending completion also require the existing upload switch. No app Editor
entry, invitation selector, role-management API or deployment is added.

Session `user_id` identifies the uploader; `owner_user_id` identifies the fixed
Owner and accounting ledger. New sessions capture `uploader_role`; Editor sessions
also capture the canonical `grant_snapshot`. Initialization/publication condition
the grant, source/base receipt, group/access version and account/session in the
same transaction as Owner reservations/usage and the durable outcome. Editors do
not prepare/activate groups or change scope, membership, ownership or access.
Current requester authorization remains separate from historical publisher
provenance; a revoked Editor's committed revision stays readable by authorized
Owners/Viewers. Older Owner receipts remain valid.

New Owner sessions also fence group identity/scope while retained older Owner
sessions keep their original snapshot field set. Recorded completion survives
later saves/source deletion without authorizing another download. Storage failures
racing abort/expiry report the established terminal session, and specific access
or revision conflicts retain their structured code.

Completion evidence is recorded in the testing playbook and rollback runbook.
Editor app opening/saving, released clients, live providers/IAM and public
activation remain separate gates.

The final identity audit also rejects a noncanonical stored Owner ID before
publication authorization/accounting. A reproduced whitespace alias could
otherwise be normalized for permissions while selecting another ledger. The
regression proves rejection without any record or reservation mutation.

Local evidence: `/private/tmp/pro117-editor-publication-p_mr_lib/`. The expanded
app run passes 821 checks (817 unit/widget and four actual Dart delivery cases),
with 64 native lifecycle and three authentication UI checks. Backend verification
passes 316 focused checks, 87 actual DynamoDB Local checks and two S3/R2 SDK
checks. All 17 Worker checks, both host-runner checks and six retained-record
source rehearsals pass without skips. All six existing native journeys have
completed reports; the Owner journey is repeated after final source review.
The testing playbook records the final publication rerun and disabled build.

Wider App API is 731/732 with only the existing Toss checkout failure; all 416
proxy checks pass. Runtime analysis retains 193 existing findings and OpenAPI
retains eight existing findings, with no additions. The changed Dart delivery
tests analyze cleanly. SAM, Worker dry-run and documentation checks pass. Exact
commands, toolchains, source/artifact hashes, native measurements and remaining
limits are retained in `checks.json` and `editor-publication-report.md`.

## Verified Editor opening and local drafts (2026-10-11)

This slice extends the existing exact-project destination and authenticated
recipient cache. `CLOUD_PROJECT_EDITOR_OPENING_ENABLED` defaults to false and
requires the existing cloud, invitation, sharing, download and Viewer gates.
Resolution opts in with `include_editor=true`; older callers remain Owner/Viewer
only. Shared discovery, invitation selectors and Editor cloud saving stay deferred.
No route, index, permission service or IAM scope is added.

Verified import alone advances the cache's publication base. Registry record
version two separates that provenance from last verified access, plus content,
title and incremental asset baselines. Editor local persistence and undo retain
the imported base and never acknowledge or upload a publication. Opening refreshes
access before editing; confirmed downgrade/denial persists read-only protection.
Explicit On Device availability fallback can retain the last Editor role, while
explicit cloud destinations require current authorization. Viewer upgrades require
a fresh verified snapshot and preserve changed work first.

Dirty replacements and invalidated sessions use account-scoped private recovery
outside caches, with required assets and a completion marker. Preservation takes no counted copy slot. An independent recovery obeys local limits;
at full capacity, explicit confirmation can replace the selected cache using its
slot, retaining private snapshots and leaving cloud access unchanged. A scoped
commit marker makes interrupted local replacement recoverable.
Managed caches cannot rename, add members, manage access, restore source history,
legacy sync/detach, or upload project-content telemetry. Missing-plugin rendered
playback remains protected; independent rendered copies use the existing helper.

Verification and the protected app rollback artifact are recorded in the testing
playbook and rollback runbook. No deployment or activation is included.


Local completion evidence: `/private/tmp/pro117-editor-opening-p_uilo_t/`. App checks
pass 870 cases (865 unit/widget and five real Dart/Worker/DynamoDB delivery cases).
Backend checks pass 318 focused cases, 88 actual DynamoDB cases and two SDK cases;
all 17 Worker, two host-runner, 64 native lifecycle and three authentication UI
checks pass. Six retained-record backend replays and 85 extracted protected-app
cache/draft/library checks pass. All six earlier native journeys complete successfully,
alongside the new Editor destination/edit/reopen journey and its final recovery
rerun. New failures found during verification were corrected at the responsible
boundary: offline error classification, committed-import stale undo, Editor name
control, full-capacity recovery, ordinary-library recovery loading and retained access after resolution/transfer denial.

The final Editor native report records 37 steps, positive JUCE callback/output
activity and 557 ms transport advancement. Local edits retain their original cloud
base and make no Editor upload requests; quota/publication receipts remain intact.
Full-capacity private recovery opens the independent 130 BPM draft with ten physical
projects and no remaining selected cache association. Wider App API is 733/734
with only the known Toss checkout failure; proxy is 416/416. Dart analysis retains
193 and OpenAPI eight existing findings, with no additions. Exact commands, source
hashes, screenshots, restoration outcomes and limitations are in the playbook,
rollback runbook and evidence manifest. No deployment or public activation occurs.

## Manual Editor cloud publication (2026-10-11)

The app's explicit **Save to cloud** action reuses `OwnerCloudPublication`, the
existing upload journal and four upload-session routes. App
`CLOUD_PROJECT_EDITOR_UPLOADS_ENABLED=false` additionally requires the global
upload switch and all established Editor-entry gates. Editor device save,
autosave, Auto mode, backgrounding and exit never start a publication. A manual
save already durably packaged may finish after normal Back; before that boundary
leaving cancels preparation. Logout/session replacement stops client work and
retains uncertain same-account intents. No deployment or real email occurs.

New Editor intents distinguish Owner and uploader, bind the exact managed cache
and fixed base, and retain immutable snapshot bytes. Current manifest authorization
precedes new publication without rebasing from its discovered revision. Packaging
preserves canonical plugin state/required valid renders and omits cloud metadata
and private Editor undo/recovery. Owner intents/receipts retain their earlier
contract. Separate account journals permit an Owner's valid associated copy and
an Editor draft to coexist. Quota remains charged to the Owner.

Winning receipts are saved before acknowledgement. A tagged publication pending
record in the existing registry fences project-provenance merge and registry
finalization. It updates snapshot content/title/asset baselines without replacing
working content, assets, undo or recovery. Newer edits remain dirty; this increment
schedules no follow-up publication. A newer revision observed during receipt recovery
remains a newer-cloud status without advancing the cached baseline. Live DAW acknowledgement advances only its
validated binding/base and does not reload native audio or upgrade a retained role.

Manual conflicts offer Open latest, Save a copy and Cancel. Open latest first
preserves private recovery and quiesces the old DAW; its native-engine handoff
prevents outgoing disposal from shutting down the replacement. Confirmed permission
loss freezes writes, preserves unsaved work privately, records retained Viewer/none
access and offers an independent copy. Access-version changes trigger authorization
refresh rather than being treated as proof of revocation. Availability failures
retain local draft behavior. Completed receipt recovery remains possible with
publication disabled, after revocation and after later cloud saves.

Role and sync status are separate and wrap on narrow layouts. The action is disabled
during playback, recording, compatibility preparation and rendered listening.
Same-cache open/replacement/removal uses the existing operation queue; opening has
a bounded wait and cannot expose partial acknowledgement. All legacy managed-cache
publication, detachment, source-history/access-management and telemetry guards remain.

Verification evidence and the publication-acknowledgement-aware app rollback floor
are recorded in the testing playbook and rollback runbook. Editor Auto publication,
broader permission refresh, invitation/discovery selectors, rename, member creation,
Frozen publication, public links/requests, final navigation and activation remain
unfinished ticket requirements.


Local completion evidence: `/private/tmp/pro117-editor-manual-0_49lobq/checks.json`.
The final result is **899 app checks** (893 unit/widget plus six actual
Dart/Worker/DynamoDB delivery cases), 318 focused backend checks, 88 actual DynamoDB
checks, two S3/R2 SDK checks, 17 Worker checks, two runner checks, 64 native lifecycle
checks and three authentication UI checks. All required local integrations execute
without skips. Six retained-record backend replays and 145 checks against the
independently extracted publication-aware app source pass. Wider App API is
733/734 with only the already-known Toss checkout failure; proxy is 416/416.
Analysis preserves the exact 193-finding multiset and OpenAPI the eight baseline
findings, with no additions. SAM, Worker dry-run, documentation and whitespace
checks pass.

All eight unique native journeys have completed reports and successful ordinary
disabled-build restoration. The final manual-publication repeat records
27 steps: 120→126 BPM publication, prepared saves after Back,
server disable/restore/recovery, interrupted acknowledgement and winning-receipt
recovery, consecutive saves, 132 BPM edits retained during a 126 BPM upload,
verified Owner/Viewer delivery, uncertain completion/restart, conflict
Cancel/Open latest, Viewer downgrade and an independent 126 BPM editable copy.
Positive JUCE output and callbacks accompany at least 533 ms
transport advancement in every measured playback case. The same Editor cache ID
is retained. Owner/Viewer download revision 12 has matching bundle size/MD5;
newer Editor work remains dirty. Recursive SHA-256 inventory and modification
comparisons retain all 8 source entries across
downgraded listening/copy. Raw before/after inventories and completed reports are
in `sanitized-native/`, with `editor-source-comparison.json` recording equality.

Actual macOS screens and 60 rendered banner/action images at 320/768/1280 pixels
were visually reviewed. Screenshot review found and corrected a recovery notice
that overlapped the access banner and incorrectly described publication
bookkeeping failure as a session change. The persistent recovery failure now wraps
inside the banner, exposes Retry draft recovery and clears after acknowledgement;
all six final recovery layouts and the native recovery-required/recovered screens
were checked. Phone/tablet coverage renders the production banner and representative
menus; it does not prove full mobile DAW or runtime behavior.

Earlier failed/incomplete attempts are retained separately and are not counted as
passes. A session interruption orphaned isolated test processes; they were cleaned
up only after ownership verification, and all affected journeys reran completely.
An initial acknowledgement fault injection was correctly rejected by normal
association protection. The final fixture simulates external corruption through a
test-owned file write under the existing lock, without weakening production guards.
The final native report is `/var/folders/rj/z5s4167d3lqdjlk57nqb0xt00000gn/T/mixroom_owner_native_evidence_Pyz4uj`. Source/debug hashes and supported
rollback floors are in the rollback runbook and evidence manifest. No deployment,
real user email, installed-app replacement or user-library modification occurs.
Live provider/IAM, audible listening, installed third-party plugins, other-platform
runtime, signed-release rollback and released-client compatibility remain gates.

## Current increment: Editor Auto cloud publication (locally verified)

The next slice reuses the manual Editor publication path while the DAW remains
open. `CLOUD_PROJECT_EDITOR_AUTO_UPLOADS_ENABLED=false` gates new scheduling; all
existing Editor upload/opening gates still apply. There are no backend routes,
backend switches, journal formats or access-registry versions added here.

The existing global Auto/Manual preference is loaded before scheduling. Editors
can select it in the DAW access menu without a recipient paid-plan requirement.
One existing DAW timer waits for 60 seconds of quiet; trusted cache content, title
and asset baselines decide whether a snapshot needs publication. One manual or
Auto upload runs at a time, with one coalesced follow-up for newer working changes.
Playback, recording, transport transitions, compatibility preparation, rendered
listening and background suppress initialization. Normal Back checkpoints a dirty
Auto draft and waits only for a durable immutable snapshot before closing; terminal
pauses and retry backoff remain respected. A prepared intent may finish after Back;
leaving cannot start its follow-up. Manual mode still initiates no exit upload.

Transient failures retry the same intent and bytes after 2/4/8/15 minutes, respecting
a longer Retry-After. Conflicts, permission loss, quota/configuration/integrity and
acknowledgement recovery pause Auto with persistent status. Conflict resolution
remains explicit. Auto never retires a closed intent to start another operation.
Status recovery, conditional abort and completed receipts retain their existing
semantics. No automatic rebasing, overwrite or legacy fallback is introduced.

Native verification reproduced a clean-startup upload caused by Editor hydration
being persisted as a draft. Clean Editor loading/checkpoints now preserve the
verified representation; actual mutations retain local autosave. Mobile background
flushes existing Editor work instead of manufacturing a dirty checkpoint. The
unchanged startup/listening/Back/reopening case is part of the real native journey.

Implementation and verification evidence is collected under
`/private/tmp/pro117-editor-auto-w6evaevo`. The native Auto journey, all eight existing journeys, regressions and protected
rollback replays pass. Invitations/discovery for Editors, role management and wider live permission
refresh, links/requests, Frozen members, first device publication, final navigation,
live-provider/released-client validation and activation remain unfinished.


Local completion evidence (2026-10-12): 937 app checks (930 unit/widget and seven
actual Dart/Worker/DynamoDB delivery cases), 318 focused backend checks, 88 actual
DynamoDB Local checks, two S3/R2 SDK checks, all 17 Worker checks without skips,
two runner checks, 64 native lifecycle checks and three authentication UI checks
pass. All nine native journeys produce completed reports and restore the ordinary
disabled macOS build. The independently extracted preceding protected app source
passes 145 cases; six retained-record backend replays pass. Wider App API is
733/734 with only the known Toss same-plan checkout failure; proxy is 416/416.
Analysis retains the exact 193-finding baseline; OpenAPI retains its eight findings.
The final native/visual test edits have no analysis findings. SAM, Worker dry-run,
documentation and whitespace checks pass.

The 44-step Auto native report is `/var/folders/rj/z5s4167d3lqdjlk57nqb0xt00000gn/T/mixroom_owner_native_evidence_TtWUl0`. Real 60-second waits prove
clean startup/Back/reopening, Manual suppression, playback and desktop
inactive/resumed lifecycle deferral,
automatic publication and one follow-up. A failed PUT retries the same operation
after approximately two minutes. The accepted 132 BPM revision is downloaded by
Owner and Viewer; that report records at least 522 ms advancement with native
callbacks and positive output in each playback case. Prepared completion after Back, lost-response
receipt recovery, nonmodal conflict resolution and permission downgrade pass.
The source inventory, bytes and modification times remain identical through
downgraded listening and independent copying; the copy's 126 BPM edit persists.
Actual desktop screenshots and 108 production banner/action renders at
320/768/1280 pixels were reviewed. Rendered phone/tablet components do not prove
the full mobile DAW or mobile runtime.

Earlier incomplete runs remain outside the pass count. Besides the reproduced
clean-startup defect, test-only corrections used valid desktop lifecycle
transitions and allowed 30 minutes for the real-time Auto scenario; other native
journeys retain their 20-minute deadline. An initially skipped Worker journey was
rerun with isolated DynamoDB Local and passed with no skips. No production
permission/integrity check or native audio assertion was weakened.

Repeatable commands, sanitized reports/screenshots, source comparisons, exact
counts and artifact manifests are under `/private/tmp/pro117-editor-auto-w6evaevo`.
No deployment, real user email, installed-app replacement or user-library change
occurs. Live providers/IAM, audible listening, installed third-party plugins,
other-platform runtime, signed-release rollback and released-client compatibility
remain explicit activation gates.

## In-DAW permission refresh (2026-10-12)

The current increment adds foreground and explicit access checks to an already
validated managed Viewer/Editor Original. `CLOUD_PROJECT_ACCESS_REFRESH_ENABLED`
defaults to false. It reuses manifest authorization, the existing access registry,
publication coordinator, private recovery and DAW policy. There is no polling,
new backend route, permission framework or deployment. Verification evidence is
recorded below when the native and regression checks finish.

The six-second, cancellable check coalesces overlapping triggers and fetches no
content. The returned role and current revision remain separate from imported
provenance. Typed denial/downshift freezes editing synchronously, retains the
most restrictive role in current/pending bookkeeping, preserves private working
content/undo/assets and applies Viewer controls without reloading playback.
Availability failures keep the same-account device draft usable; malformed
responses pause cloud publication. A running Viewer cannot gain Edit permission
through refresh or a historical publication receipt. Reopening remains the
verified upgrade boundary.

Source persistence, undo, native edits, MIDI/recording and Auto preparation use
the existing policy. Access loss closes hosted interactive plugin windows and
preserves unfinished takes privately. Recovery failure keeps editing frozen,
retains the window and exposes Retry draft recovery. Copy/export and destructive
Back are blocked until preservation succeeds. Cancelled publications resolve
through retained status/conditional abort; committed receipts win and uncertain
evidence remains. Disabling refresh/delivery cannot restore an observed reduction.

Unfinished ticket scope remains: Editor invitations/discovery and role management,
public links/requests, Frozen-member sharing, device-only first publication, final
Projects navigation, DAW Share UI, live upgrades and release/activation gates.

Access-loss preservation also captures live native hosted instrument and row/group/master effect state into private recovery only. Editor compatibility WAV rendering uses an operation-owned sibling staging directory and checks the policy again under the existing project-write lock before committing assets/metadata. Revoked continuations cannot publish late source renders. Missing-plugin listening projections retain packaged canonical state.

Back/audio shutdown wait for the complete access-reduction operation, including
registry retention and private preservation. An in-flight copy/export continuation
rechecks this recovery state before navigation. Successful Retry clears the draft
recovery warning only after the retained snapshot is established; publication
acknowledgement recovery remains a separate save status.

Native capture, held-note/live-input disarming and hosted-editor shutdown start
before registry waiting. The same coalesced shutdown is reused by private
preservation; an unfinished detached take survives a failed shutdown and Retry.
A shutdown failure still attempts restrictive registry retention and keeps the
window frozen with recovery required. The actual held-registry native case arms
Basic Synth, confirms input acceptance, downgrades, then requires native input
rejection before releasing the registry lock.

Local completion evidence (2026-10-12): **976 app checks** (968 unit/widget and
eight real Dart/Worker/DynamoDB delivery cases), **318 focused backend checks**,
**88 actual DynamoDB Local checks**, **two S3/R2 SDK checks**, **17 Worker checks**
without skips, two runner checks, 64 native lifecycle checks and three authentication
UI checks pass. All ten native journeys (the nine preceding journeys plus refresh)
produce completed reports and successful ordinary disabled-build restoration.
The final refresh journey is rerun after the desktop recovery-status and native
quiescence-order corrections. The real live-input target rejects notes before
blocked registry retention is released; affected native Editor journeys are rerun.
Its playback cases advance at least 522 ms, increase native callbacks
and produce nonzero output. Foreground downgrade, explicit revocation, no live
upgrade, unchanged loaded base, recovery failure/Retry, private native effect state,
active-upload closure, committed-receipt recovery, Back waiting for registry
retention, session replacement and editable independent copying pass.

The preceding protected source passes 145 cases and reads three actual newly
retained Viewer/none/pending-acknowledgement records; the current extracted source
passes 206 cases. Six retained-record backend replays pass. Wider App API is
733/734 with only the known Toss same-plan checkout failure; proxy is 416/416.
Analysis retains exactly 193 findings and OpenAPI retains its eight findings,
with no additions or removals. SAM, Worker dry-run, documentation and whitespace
checks pass. No required integration is counted from a skip or incomplete report.

Evidence and repeatable commands: `/private/tmp/pro117-access-refresh-n442qnir/`
(`checks.json`, `native-completed-evidence.json`, `sanitized-native/`,
`visual-review.json`, `correction-cases.md`, `run-app-final.py`,
`run-native-complete.py`, `run-refresh-final.py`, `run-auto-awake.py` and
`run-validation.py`).
Actual desktop screenshots and 156 production banner/menu renders at
320/768/1280 pixels were inspected, including 48 new refresh/recovery captures.
Exact source inventory, file bytes and modification times are compared after
settled reduction; expected winning-receipt provenance changes are recorded
separately. Failed attempts remain excluded from completion evidence. The final Auto rerun
requires an unlocked desktop: a locked-screen run timed out waiting for a UI frame
and was excluded. The retry uses a test-owned temporary idle-sleep assertion,
released at exit; no system settings or audio configuration are changed.

Production entry switches remain false and nothing is deployed. Native output
measurements do not establish audible listening or installed third-party plugin
validation. Live providers/IAM, full mobile/Windows runtime, released-client and
signed-release rollback compatibility remain explicit release gates.

## Editor invitations, discovery, and safe removal (2026-10-12)

Implementation connects the existing Editor foundations to the normal sharing UI.
The grant endpoint accepts Viewer/Editor without changing an existing active role:
same-role invitations are no-ops; different-role invitations return
`EXISTING_ACCESS_DIFFERS` and require explicit removal and a new operation. Both
roles use the same expected-grant-version removal, immutable receipts and atomic
email intents. Ownership, publications and quota are unchanged by these operations.

Shared discovery remains Viewer-only by default. A single literal
`include_editor=true` includes directly authorized Editors; signed cursors bind the
mode. Older cursors without a mode claim work only for Viewer listing. Listing is
discovery information; download authorization and retained verified provenance
establish DAW access. Existing entry switches stay disabled by default.

The Share panel defaults to View and exposes Edit only through the established
Editor-entry gates. Recipient/role changes create a fresh operation ID; uncertain
Retry and panel reopening preserve the original inputs and ID. People rows support
removal of both roles even when Editor opening/publication is disabled. Owner access
is fixed; active role-change controls remain deferred. Shared cards display role,
Owner, cloud freshness and registry-derived device draft state separately.

Invitation email wording follows the retained operation role and requires its
current matching grant. Accepted events are retained and never resent normally;
legacy Viewer events remain compatible. Removal email is permission-neutral. No
new routes, tables, indexes, production switches, permissions service or scheduler
are introduced. No deployment or real-user email sending occurs.

Verification and artifact evidence: `/private/tmp/pro117-editor-sharing-zymlur8u/`.
This increment is locally verified through the connected native, regression, visual and rollback checks.
Active View↔Edit changes, public links, access requests, Frozen members, device-only
first publication, final Recent/Browse navigation and DAW Share remain unfinished.

A focused error-state regression caught the old client wording that always claimed
existing Edit access. The safe client message now explains a different existing
role and explicit removal/re-invitation for either direction; older unsupported
servers show an actionable unavailable state. No authorization behavior changes.

Local completion evidence (2026-10-12): **993 app checks** (984 unit/widget and
nine actual Dart/Worker/DynamoDB delivery cases), **334 focused backend checks**,
**97 actual DynamoDB Local checks**, **two SDK checks**, **18 Worker checks**,
**two runner checks**, **64 native lifecycle checks**, and **three authentication
UI checks** pass. All **11 native journeys** complete, including the new real
Editor invitation/discovery/publication/removal journey. The final Editor-sharing
run captures the finished panel/card assets and compares actual recursive source
contents, inventories and modification times. No seeded grant, injected permission
context or mocked native audio is used for that new journey.

Protected source replays pass 145 preceding Auto, 206 preceding refresh, three
retained-reduction and 302 current-reader cases. Seven retained backend artifact
replays pass; the new floor reads Editor invitations/removals and preserves accepted
email records and re-invited grants. The wider backend passes 749/750, with only the
known Toss billing failure. Proxy passes 416 checks. Analysis stays at 193 existing
findings; OpenAPI retains exactly eight existing findings. Infrastructure, Worker
build, documentation and whitespace checks pass. Required integrations execute;
failed construction/fixture/pre-fix attempts are excluded from completion counts.

Evidence and repeatable commands: `/private/tmp/pro117-editor-sharing-zymlur8u/`
(`checks.json`, `run-app-final.py`, `run-backend-host.py`, `run-native-all.py`,
`run-editor-sharing-final.py`, artifact replays and sanitized native/UI reports).
No production deployment or real-user email occurs. Ordinary disabled macOS debug
build restoration passes. Live providers/IAM/Postmark, audible listening, installed
third-party plugins, other-platform runtime and released-client/signed-artifact
compatibility remain separate activation gates.

## Complete direct-access management (2026-10-12)

Owner View↔Edit changes and directly granted Viewer Edit requests are implemented
for the existing active personal Original. They reuse sharing authentication,
CollaborationTable, versioned grant checks and durable email delivery. No table,
index, scheduler, migration or production switch is added. Existing switches stay
off; no deployment or real-user sending occurs.

Role changes and approval share one conditional transition. Real changes advance
the group access version and optional grant access-change identity once; same-role
actions do not. Published title/content, ownership and quota remain untouched.
One current request per account/group records its cycle and captured grant version.
Decline changes no permission; promotion fulfills a pending request, and removal
or replacement closes it. Old operation receipts never change a later grant or
request. Self-status closes superseded approval/decline history without deleting
the recorded outcome. New requests use the existing 30/minute limiter.

The existing Share panel now has Edit/View/Remove and Review Requests. A Viewer
can request from the DAW or Shared card; Pending and outcomes remain outside the
project file. An approved running Viewer stays protected until verified reopening.
Downgrades use existing refresh, private recovery and publication closure. Email
events cover request, approval, decline and role change with cycle/change matching;
accepted records and old invitation/removal behavior are retained.

Local evidence: `/private/tmp/pro117-direct-access-ziwQxi/`. The combined native
journey exercises real preparation/invitations, decline/re-request, approval,
verified Editor reopening/publication, Owner/Viewer delivery, UI role changes,
removal/re-invitation, private copies, pending-upload downgrade and disable/restore.
It uses no seeded grant, injected DAW permission or mocked native audio. Failed
construction/pre-fix runs are excluded from completion evidence. Final counts and
artifact identities are recorded in the testing playbook and rollback runbook.

Public links/no-access requests, Frozen members, device-first publication, final
Recent/Browse navigation and Owner DAW Share remain unfinished. Live provider/IAM,
Postmark inbox, supported-platform runtime and released-client checks remain gates.

Completion checks pass locally: 1,020 unique app checks, 354 focused backend,
109 actual DynamoDB Local, two SDK, 18 Worker, two runner, 64 native lifecycle,
three authentication UI and the 41-step connected native cycle. Ordinary disabled
build restoration passes. Wider App API has only the known Toss failure (769/770);
analysis/OpenAPI retain their 193/eight inherited findings. Executed checks and
reused unchanged journeys are distinguished in the testing playbook and evidence.
Protected source/debug hashes and retained-record restore results are recorded
in the rollback runbook. This completes direct-access management, not the whole
ticket or public activation.

## Link sharing, access requests and Owner DAW Share (locally complete, 2026-10-12)

This increment connects the existing personal Original to account-required View
links. The Owner explicitly creates/enables a Restricted link or selects Anyone.
Reading settings and opening Share perform no cloud mutation. Disable preserves
identity and selects Restricted; reset replaces identity while retaining mode and
enabled state. Direct grants and submitted requests survive reset independently.
Owner/direct access takes precedence over link-only View; links never permit upload.

The existing sharing handler owns settings, exact authenticated resolution and
request decisions. A dedicated stable SSM key signs versioned capabilities;
CollaborationTable stores random identity/generation/hash, immutable hash locators,
and durable operation receipts, without raw tokens. Downloads use the existing
Worker and account-bound transfer token, rechecking current grants and any link
fallback on manifest, GET, HEAD and range requests. Receipt-pinned bytes remain
unchanged across later publications.

No-access requests through Restricted links and Anyone-Viewer Edit requests reuse
the current request cycle. Access approval defaults to View and may explicitly
choose Edit. An Edit request always approves Edit. The transaction compares the
captured direct grant, including absence/revocation, and exact request cycle.
Reset alone does not cancel review. Atomic outbox events use role-correct copy;
accepted events remain retained and sending remains disabled.

The app uses typed share destinations, existing authentication return and a
24-hour pending handoff. Validated account/group-bound capabilities stay in the
existing sensitive-storage boundary, outside project content and the access
registry. Direct/link openings share one managed cache. Explicit link failures
never fall back to cached bytes; On Device retains protected inspection.

Eligible Owners enter Share | Export from the DAW. Opening the surface does not
save; explicit Prepare/Upload latest flushes the live source before packaging
through the existing publication coordinator. Current published snapshots remain
shareable while device changes are separate. Conflict actions use existing copy
and Projects opening boundaries.

Local completion evidence is recorded at `/private/tmp/pro117-link-sharing-y_da2kqa/checks.json`.
The connected native report, visual review, retained-record rollback and required
regression checks pass. No deployment or real-user
email sending occurs. Frozen cloud members, device-only first publication, final
Recent/Browse navigation, Windows URL registration, live upgrades and release/live
provider gates remain unfinished.

Completion covers 1,041 unique app checks (1,011 retained unit/widget, 21 final
link cases, nine real Dart delivery cases), 378 focused backend, 121 actual
DynamoDB Local, two SDK and 20 Worker checks. Two runner, 64 native-lifecycle
and three authentication UI checks pass. The new 36-step native journey includes
a full Owner Auto interval, verified Owner/Viewer receipt of Editor revision 6,
link-derived Viewer copy/audio/bundle export, exact source comparisons, and
private preservation of a 128 BPM draft after access loss. Four measured playback
observations advance 0.546–0.557 seconds with 58–59 callbacks and a nonzero peak.
The ordinary disabled macOS build is restored.

The independently archived app passes 147 retained-record/recovery checks; the
archived Worker passes all 20 checks against the final backend, including a real
local Postmark-compatible request/decline/re-request/approval cycle. Accepted
events are not resent; no real-user mail is sent. Reset now checks verified
publication readiness, while restriction/disable remain available without it.
The wider App API retains only the known Toss failure (793/794). Analysis and
OpenAPI retain exactly 193/eight inherited findings. See the playbook for executed
versus reused evidence; this is local completion, not deployment or activation.


## Device-only sharing and final navigation (locally complete, 2026-10-13)

Explicit creation extends the same upload sessions and role-aware publication
pipeline. Account/local deterministic identity, absent source/group checks and a
ready Owner ledger reserve one slot/full bytes without provisional listing records.
Completion atomically creates revision one and its owner-only preparing group;
closure/reconciliation/maintenance understand retained creation slots. Replacement
and legacy personal/workspace contracts remain unchanged.

The app keeps one tagged creation journal and immutable bundle, applies the winning
receipt without replacing local content/identity/family, and blocks legacy fallback
through uncertainty. Status-only reopening can recover a committed receipt while
publication is disabled. Recent is device-local, account-scoped and outside source
content. The independent navigation gate selects Recent/Browse/Shared with Me;
Browse contains On Device/My Cloud/Demos, and flag-off navigation is retained.

The native milestone starts without a cloud source/group, uses actual Prepare,
streamed PUT/completion, invitation/link UI and production recipient authorization,
then proves Editor publication, Owner updates, same-cache delivery, exports, an
editable 130 BPM independent copy, the full Owner Auto interval and disable/restore.
A reproduced family-card defect was fixed at local grouping: bundled Owner family
metadata cannot merge a managed recipient cache into the device's Owner/Frozen
family. The recursive Viewer file inventory/hash/mtime comparison remains exact.
A small narrow-layout clipping correction preserves the tab strip's glass outline;
final production widget renders verify that adjustment.

Executed: 1,070 unique app checks (1,061 unit/widget plus nine real Dart/Worker/
DynamoDB journeys); 392 focused backend; 134 actual DynamoDB Local and two SDK;
20 Worker; two runner; 64 native lifecycle and three authentication UI. Additional
43 sharing UI and 27 family checks overlap the baseline and are not added again.
The wider App API has 807/808 passing, with only the reproduced Toss renewal
checkout failure. Analysis is 192 inherited findings versus 193 previously, with
no additions; OpenAPI retains exactly eight inherited findings. SAM, Worker dry-run,
documentation and whitespace validation pass.

The completed 18-step macOS report includes four JUCE observations: 0.534–0.557s
transport advancement, 56–59 additional callbacks and approximately 0.0200 output
peak at unchanged 44,100Hz. Six transfers match verified MD5/size/revision. Eighteen
native screenshots and production phone/tablet/desktop renders are reviewed.
The ordinary disabled build was restored. Evidence and protected artifacts are
in `/private/tmp/pro117-device-sharing-ndav3jv2`; the rollback runbook records hashes.
Unchanged prior native/proxy evidence is reused only within recorded file/method
hashes, while Owner Auto is rerun here. Failed setup/harness runs are diagnostics.

Frozen cloud members, Editor rename, member/group deletion, Windows registration,
live providers/IAM/Postmark, audible listening/installed third-party plugins, mobile
and other-platform runtime, released-client compatibility, deployment and public
activation remain explicit unfinished work. All production entry switches stay off.


## Shared families and lifecycle — locally verified 2026-10-13

The active checklist above is reconciled with the completed family milestone.
Explicit preparation captures the saved Original/Frozen inventory, publishes each
member through the existing immutable session protocol and retains partial results
for Retry. One live group uses one Owner slot; all member bytes/reservations are
Owner-charged. Same-member conflicts have one winner, while independent sibling
saves may complete. Original/Frozen title changes remain isolated.

The normal macOS UI prepares and invites, opens Frozen without Original, creates
and renames an Editor Frozen member, manually publishes/recoveries a lost result,
and completes full Owner/Editor Auto intervals. Owner/Viewer delivery verifies the
accepted revision. Owner deletion preserves surviving links, requests, invitations
and group title, then whole-group deletion retains device/private work and objects.
GET/HEAD/range denial fetches no object. An independent 132 BPM copy reopens editable.

Reproduced defects were fixed at their existing boundaries: Worker kind forwarding,
plugin-free versus rendered candidate selection, member-creation authorization,
Frozen-row invitation receipt scope, Owner import asset baselines, and group-wide
retained denial. Source/file/mtime comparisons remain exact during listening, export
and copying. Late work and retained receipts cannot restore reduced access.

Final counts, executed/reused scopes, native measurements, sanitized screenshots
and source/artifact hashes are recorded in the testing playbook and rollback
runbook, with the machine report at
`/private/tmp/pro117-family-sharing-vy1smrdv/checks.json`. Diagnostic failures are
retained separately and are not counted as passes. Production entry switches remain
off; the ordinary disabled build is restored. No deployment or real email occurs.

Remaining release gates are live providers/IAM/Postmark, audible listening and
installed third-party plugins, supported Android/iOS runtime (Windows deferred), released-client
compatibility, deployment and activation. Live in-DAW upgrades and workspace sharing
remain outside the chosen implementation scope.


## Sharing corrections and backward compatibility — 2026-10-13

Current main `b959440369199ee8959eb9938622416b49fe900f` is integrated at
`d6697834e4aa26ad8666fa11f1f7ff541120bb66`. PRO-124 instrument search is
preserved; its Viewer preset/native-window regression passes. The dirty checkout
was checkpointed before integration and unrelated files remain preserved.

The four audit corrections are implemented: restrictive Frozen contexts retain
verified member kind/binding; Android registers the share handoff; collapsed family
search follows authorized member metadata pages; public Owner identity remains
visible on collapsed cards. Search uses account-scoped memory, cancels stale work,
coalesces expansion/search reads, retains empty-page cursors/results on failure and
fetches no bundles. An incomplete indexed member count shows Retry rather than claiming no match. A native visual reproduction also corrected a stale newer-
revision banner after accepted publication acknowledgement; scheduling is unchanged.

R01/R10/R15/R19/R23/R24/R26 have focused current-app evidence. R07 has typed routing,
Android registration/native compilation and current macOS handoff evidence; Android/
iOS runtime remains open. R27 remains **partially verified**, never fully completed
from fixture or reconstructed source execution. See
[compatibility evidence](cloud_project_compatibility.md) for executed/reused checks,
release provenance, blocked cases and the confirmed old-app rule. No minimum
version/update policy changed. Windows is retained as deferred work outside current
supported scope. All production switches remain off; nothing is deployed.

## Branch UI review — 2026-10-13

The complete branch UI inventory is reviewed against the live Figma Share,
Project Access, People/role-menu, library and View Only references, plus the
user's Local / Can Edit / View Only card reference. The latest pass uses one
owner/permission row across Recent, managed On Device, cloud cards and families;
green Can Edit and red View Only pills; separate dividers, draft status and
freshness; inset family/People surfaces; visibly disabled invitation/link controls;
and readable recovery/copy actions. Managed cards identify Shared Cloud and do not
present bundled Owner timestamps as recipient opening history. Actual Recent times
remain device-local and authoritative only for display.

The earlier 193-check/350-render review is retained as historical evidence. The
[current complete UI review](evidence/pro117_ui_complete_20261013/review.json)
records 214 distinct affected app checks, final production layout renders, current
native outcomes, scoped analysis, source hashes, inspection inventory and limits.
Phone/tablet captures are rendering evidence, not mobile runtime verification.
No permission, storage, publication or Auto scheduling boundary was redesigned.
All work remains local and production entry switches remain disabled.

## Final critical audit — 2026-10-13

The [final audit](cloud_project_final_audit.md) checks the current ticket, accepted
plans, current main, critical implementation boundaries and evidence. The original audit found
three corrections, now resolved: F01 Frozen creation receipt recovery, F02 group-link
capability/Recent member reopening, and F03 removal-email wording when Anyone
View access remains. Existing happy-path/regression passes do not complete these
newly reproduced edge cases. No production fixes were made during this audit.

Fresh execution passes 270 affected app checks, 339 focused backend checks, 66
actual DynamoDB Local checks and two SDK checks. Three added audit probes fail
as expected for F01/F02; F03 is reproduced through the actual permission/email
boundaries with a test provider. Exact commands, results and evidence scopes are
recorded in the audit. Current native/UI evidence is retained with matching
source hashes. Full ticket completion additionally requires the platform, released-
client and external activation gates; production entry switches stay disabled.

## Final-audit correction closure — 2026-10-13

F01–F03 pass their receipt/recovery, exact family-link reopening and neutral removal-email regressions. The focused native journey includes actual process restart, Owner/Editor Frozen recovery, protected link-Viewer playback, exact Recent reopening after device removal, and restriction/reset/direct precedence. Full recursive file comparisons are retained. Source Retry neither saves nor renders; pending uploads retain current write gates.

[Executed/reused evidence](evidence/pro117_frozen_recovery_20261013/checks.json) replaces the historical open-correction status above. Required local integrations execute without skips. Production entry flags remain off; nothing is pushed, deployed or sent to real recipients. External platform/released-client/provider gates remain explicit unfinished acceptance requirements.

## Authorized real-account setup — 2026-10-14

The user subsequently authorized live setup instead of fixture-only testing.
The additive index is ACTIVE; the cloud-only backend and dedicated gateway are
deployed, and explicit live-test parameters are enabled. Source defaults remain
disabled. All existing tables and 168 transformed legacy API method definitions
were preserved. Existing identities received guarded accounting reconciliation;
new account birth atomically establishes an empty ready ledger without resetting
existing or migrated identities. SAM schedule transformation was corrected and
verified before execution. Project email delivery remains disabled.

The normal macOS sharing-enabled build succeeded and loaded Recent, Browse and
Shared with Me using the user's real library/authentication. The live shared
entry displays its empty state. Real-account publication/invitation/recipient
delivery is the next personal-testing boundary, not an already-passed journey.
[Live setup evidence](evidence/pro117_live_setup_20261014/checks.json) and
[compatibility readiness](cloud_project_compatibility.md#authorized-real-account-setup--2026-10-14)
record exact scope, hashes, commands, diagnostics and executed/reused checks.
No Git push or remote PR occurred. Released-client/mobile/runtime/provider gates
remain unfinished.


## Authoritative later audit correction status — 2026-10-14

The A01–A18/R01 pass corrects the reproduced import ownership, access-loss,
publication/recovery, family, title, library and runner issues. Refer to the
[final audit matrix](cloud_project_final_audit.md#a01a18-and-runner-r01-correction-pass--2026-10-14)
and its evidence for executed versus reused checks and the connected native
completion result. Earlier readiness summaries do not supersede these remaining
external gates: supported mobile runtime, exact released-client compatibility,
live validation of these local corrections and peer review. No deployment, push,
remote PR or live email/account change is part of this correction pass.

### Localization acceptance — 2026-10-14

- [x] Existing L10n coverage for sharing UI/status/errors in en/ko/ja, with user
  names/canonical project titles untouched and no new permission/persistence logic.
- [x] All project-email types and generic invitation/link handoffs localized;
  authoritative recipient locale/browser-language selection respectively.
- [x] Focused UI/backend/actual scheduled-DynamoDB regressions and responsive
  production-widget layouts pass. Normal real-account macOS build succeeds.
- [ ] Physical mobile runtime, exact released-client compatibility and peer review
  remain external gates. Localization has not been deployed or sent to live users.

See `evidence/pro117_localization_20261014/checks.json` for executed versus reused
checks and artifact hashes. Earlier correction-pass evidence is retained as its
own historical source baseline.

## Operational closure — 2026-10-15

- [x] Deploy the tested correction/localization package to the six existing cloud handlers.
- [x] Configure the exact-member destination's dedicated share-key read and preserve narrow IAM.
- [x] Persist existing automatic email activation in CloudFormation; observe five healthy scheduled cycles.
- [x] Check in a non-secret enabled profile shared by macOS/iOS/Android build commands; build macOS with it.
- [x] Verify unchanged API/table definitions and run old-source bridge/retained-record replay checks.
- [ ] Execute actual supported released-client binaries and current mobile runtime acceptance.
- [ ] Complete authenticated live corrected link-only acceptance and peer review.

Evidence and exact limits: [October 15 deployment evidence](evidence/pro117_gap_closure_20261015/README.md). No Git push, remote PR, account/content mutation,
migration or update-policy change was part of this closure. Existing production
email delivery continued normally; the health check created no event or send.

## Owner stale-intent correction — 2026-10-15

User testing reproduced an Owner save loop after verified Open latest. The local correction retains obsolete uninitialized snapshots while permitting saves from the newer accepted base. All 162 affected app checks pass; installation and user-led Mac/iPad verification remain pending. See [evidence](evidence/pro117_owner_stale_intent_20261015/README.md). This supersedes any blanket save/reopen completion claim for this edge case.

## Sharing save/account/destination corrections — 2026-10-15

- [x] Correct P01–P06 with focused regressions and preserved upload/draft evidence.
- [x] Run affected app/backend/infrastructure checks and compare analysis against the pre-correction baseline.
- [ ] Rebuild/relaunch the corrected Mac/iPad clients and verify Owner/Editor exit, same-cache reopening, cross-device accepted revision and competing saves.
- [ ] Complete exact released-client, remaining mobile runtime and peer review gates.

[Evidence and counts](evidence/pro117_sharing_safety_review_20261015/README.md). This extends the earlier Owner-only stale-intent correction; Editor replacement recovery now follows the same guarded rule. No deployment, email send, account mutation or remote Git change occurred.

## Workflow acceptance follow-up — 2026-10-15

- [x] Trace all 28 workflow groups and execute the affected app, real delivery, backend, actual transaction, SDK, Worker and runner checks.
- [x] Correct W01: retain the legacy Original default during explicit Owner family preparation, after existing validation.
- [x] Complete the native Owner manual/Auto exit, same-cache delivery, copy, conflict and receipt-recovery journey; restore the normal app build.
- [x] Deploy W01's minimal upload-only correction after focused native acceptance; verify live legacy/new initialization, same-operation retry, status and conditional abort with unchanged publication/quota. [Closeout evidence](evidence/pro117_qa_closeout_20261015/README.md).
- [x] Remove the first-time Owner Share compatibility blocker: share canonical source directly, optionally prepare audio in the active capable DAW, and show playback guidance when needed. Recipient playback and Editor-publication protections remain enforced. This 2026-10-15 UX decision supersedes earlier mandatory compatible-audio requirements for Owner sharing only. [Evidence](evidence/pro117_share_playback_ux_20261015/README.md).
- [ ] Complete physical mobile/two-device acceptance, exact released-client compatibility and peer review; recover missing oldest artifact evidence if those historical replays are required.

[Workflow matrix and evidence](evidence/pro117_workflow_audit_20261015/README.md). No new schema, endpoint, permission system or production switch was added.

Workflow-audit UI follow-up W02: Recent retains loading until its first authoritative history read, with account-change/error handling; regression and affected Projects suites are recorded in the current workflow evidence. This changes no stored format or publication/lifecycle behavior. Fresh affected analysis retains 193 inherited findings and adds none. The current normal Mac build includes this follow-up; the iPad has not been updated in this pass.

## Browse default — 2026-10-16

The current product default is Browse / On Device (2026-10-16), superseding the
earlier Recent-first decision. Recent / Browse / Shared with Me ordering stays
unchanged. Both the active tab and initial PageView use the same visible-tab list.
