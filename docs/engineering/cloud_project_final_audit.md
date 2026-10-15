# PRO-117 final critical audit — 2026-10-13

Status: F01–F03 and A01–A18/R01 remain corrected. The latest
[pre-PR verification](evidence/pro117_final_pr_20261015/README.md) records fresh
app/backend/transaction/Worker checks and the subsequent iPad and layout fixes.
The [backend alignment](evidence/pro117_backend_alignment_20261015/README.md)
records current deployed cloud packages and avatar configuration, preserving
automatic email activation. The [acceptance closeout](evidence/pro117_acceptance_closeout_20261015/README.md)
records the current passing Mac save/reopen/reduction journey and iPhone Share UI.
Simulator DAW audio, exact released-client compatibility, complete physical mobile
acceptance and independent peer review remain separate gates.
The original audit below records the reproduced failures. The correction pass is
documented separately with current evidence. Nothing was pushed or deployed
during that local audit. The subsequent authorized live setup is recorded in
[compatibility readiness](cloud_project_compatibility.md#authorized-real-account-setup--2026-10-14).

The active working tree is `pro-117-shared-cloud-projects`, HEAD
`d6697834e4aa26ad8666fa11f1f7ff541120bb66`. A read-only remote check confirms
main at `b959440369199ee8959eb9938622416b49fe900f`, already integrated here.
The original local review commit `ccdedc7cf3e7411aeb7de582b667ab53a50a24f3`
is retained as the parent of the refreshed local review snapshot.

## 2026-10-16 — reported single-member card correction

The preceding UI acceptance missed an unnecessary family wrapper for a single
published member. Expanding it repeated the title/Owner in a complete nested
card. Its shared-row helper also tested only recipient caches, incorrectly showing
an Owner's ordinary associated local project as absent from the device.

Single-member groups now render one existing-style card without expansion or a
member-count row. Multiple-member families keep expansion, with identity/role
shown once on the parent. A lone surviving Frozen member retains both its group
name and distinct member name. Owner availability uses its ordinary verified local
binding/freshness; an unknown baseline remains unknown. Group actions and normal
local/cloud conflict choices remain available. No backend data/grouping changes.

Both original UI regressions failed before the correction. The affected run passes
156 distinct checks including 16 new cases, across two affected runs; repeated
checks are counted once.
Production-widget renders were inspected; this is not fresh native runtime evidence
or a blanket assertion that every UI state is cleared. The large-text inspection also exposed English tab-word fragmentation. The
existing accessible full-width fallback now triggers before splitting a Latin word;
normal-size navigation and CJK character wrapping remain unchanged. See [exact scope/results](evidence/pro117_family_card_20261016/README.md).

## Original findings (resolved by the correction pass)

### F01 — P1: committed Frozen-creation receipts cannot round-trip through the journal

`OwnerUploadStatus.parse` requires `member_kind` and `source_project_id` for
`source_mode: create_member`, but omits both from its safe JSON whitelist in
`lib/models/cloud_owner_upload.dart:212`. The coordinator durably saves that safe
JSON as `intent['receipt']` before local acknowledgement, then parses the retained
receipt before asking the backend for status on Retry/restart.

When cloud completion succeeds but local member acknowledgement fails, the
retained receipt cannot be parsed. The publication and files survive, but normal
recovery gets stuck with `INVALID_RESPONSE`. This affects Owner and Editor Frozen
creation, not just a display state. Two isolated tests successfully parse valid
winning receipts, then fail when parsing their journal representation.

Correction: retain the validated, non-secret creation identities in safe receipt
serialization. Recover already-written incomplete receipts through authoritative
same-account status, validating them against the immutable intent. Cover cloud
commit → local acknowledgement failure → restart/Retry for both roles, including
disabled publication. Recovery must not initialize, PUT or publish a second time.
The retained family-aware app artifact contains the same model implementation;
refresh and replay its protected floor after this correction.

### F02 — P2: retained link access is member-scoped instead of group-scoped

`CloudProjectShareCapabilities.read` rejects a requested member different from
the member used when resolving the link (`lib/helpers/cloud_project_share_capabilities.dart:38`).
Backend Anyone links authorize the group and its supported members. A link-only
recipient therefore cannot reuse the retained capability to authorize a Frozen
sibling. The focused production-service probe returns null for that sibling.

There is a second part in `Projects._openRecent` (`lib/screens/projects.dart:3462`):
after local cache removal, it requires the link's current default member to equal
the last-opened member. A valid group link can therefore fail Recent reopening
when the remembered member is a sibling or the default has changed. This branch
is source-traced; no new native reproduction was claimed for it.

Correction: bind retained capability to account/group/Owner, keeping backend
authorization authoritative for each selected member. Resolve the exact remembered
member through existing authorized endpoints; do not silently substitute the
default or manufacture a descriptor. Verify Frozen opening/reopening and Recent
after Remove from Device, plus restriction/reset, wrong account/group/Owner,
revocation and direct-grant precedence.

### F03 — P2: removal mail incorrectly promises all cloud access is blocked

The English and Korean removal templates in
`backend/app_api/src/common/cloud_project_email.py:234` state that future cloud
access is blocked. Removing a direct grant deliberately leaves View possible
through an enabled Anyone link. A controlled production-boundary probe creates
that valid link, removes the direct grant, accepts the removal message through a
test sender, and then obtains current `viewer`/`link` authorization.

Correction: describe removal of direct access and explain possible View access
through an enabled Anyone link. Preserve the existing event/receipt/claim behavior;
add English/Korean copy coverage with link fallback. No additional notification
architecture or provider lookup is needed.

## Critical boundaries reviewed

The review follows the current ticket and accepted increments through backend
permissions and conditional writes, immutable upload/copy/receipt handling,
Owner byte/slot accounting, creation/family deletion, Worker manifest and content
reauthorization, streaming verification, managed-cache classification, import and
publication acknowledgement, restrictive access refresh, DAW mutation/persistence,
independent copy/export, URL/auth return, requests/outbox and rollback controls.

The reviewed guards retain fixed bases, current direct Editor grants and access
versions; recipient roles never come from listing or project JSON. Content and
quota changes commit conditionally, while uncertain outcomes retain evidence.
Group/member tombstones preserve objects and device/private work. Managed caches
remain protected with entry flags off. No additional unauthorized-write or
source-work-loss defect was reproduced in these reviewed boundaries. Passing
checks establish their covered behavior, not an exhaustive proof for every
possible interleaving or platform.

## Ticket and plan acceptance

The ticket was reread from Linear, including PRO-83 and PRO-108. Accepted choices
remain explicit: account-required View links, no pre-signup grants, asynchronous
editing, verified reopening for upgrades, local-first drafts, Owner-only source
history/deletion and no notification inbox. PRO-108's advisory diagnosis does not
authorize a legacy-sync rewrite.

| Requirements | Current implementation/evidence | Remaining completion requirement |
| --- | --- | --- |
| R01 navigation | Recent/Browse/Shared with Me and Browse sources; flag-off navigation and local Recent checks pass. | Local F02 correction verified; platform/release execution remains. |
| R02 group sharing | Original/Frozen membership, partial preparation, shared ACL/link, Frozen-only direct opening and one-slot accounting are implemented. | F01/F02 corrections verified locally; external gates remain. |
| R03 immutable Owner | Server identity and transaction guards; Owner quota remains authoritative. | Live IAM/provider validation before activation. |
| R04 View/Edit invitations | Current verified username/email lookup, Free recipients and durable retries. | Actual provider/platform release verification. |
| R05 people/role/removal/review | Conditional versions, request decisions, role cycles and historical retries are covered. | No new functional gap identified here. |
| R06 Restricted/Anyone/reset | Stable signed identity, conditional settings and current reauthorization. | Local retention/reopening verified; live key/IAM setup. |
| R07 authentication return | Typed cold/warm macOS routing, retained destinations and cancellation. | Android/iOS runtime and released-client execution. |
| R08 Access/Edit requests | One current cycle, no permission before approval, stale-grant decisions blocked. | Platform/provider execution remains separate. |
| R09 Shared discovery/email | Authenticated pagination, transactional outbox, leases and bounded provider retries. | F03 copy verified; live Postmark acceptance/inbox verification. |
| R10 Owner/role clarity | Figma/app UI review and responsive renders completed. | Mobile runtime/accessibility QA. |
| R11 useful Viewer mode | Native playback, inspection, transient listening, source comparisons. | Audible listening and installed third-party plugins. |
| R12 Viewer mutation blocking | Central policy, undo, controls, recording/MIDI, source persistence and async guards. | Supported-platform runtime QA. |
| R13 independent copies | Fresh identity, current work/assets, stripping, capacity/private recovery and compatibility. | Committed-member recovery verified; platform/plugin gates remain. |
| R14 Editor publication | Owner-charged fixed-base saves; manual/Auto and Owner-only restrictions. | Frozen receipt recovery verified; release gates remain. |
| R15 access loss | Foreground/explicit/pre-save reduction freezes writes and preserves private work. | Live upgrades deliberately require reopening; mobile runtime remains open. |
| R16 concurrency | Same-member one winner, sibling independence, immutable bytes, receipt/status recovery. | Acknowledgement/restart recovery verified locally. |
| R17 rename/identity | Revision-checked Original/Frozen title isolation and stable group/link/cache identity. | No new critical gap identified here. |
| R18 backend enforcement | Current transactional permission/publication snapshots and guarded legacy routes. | Actual IAM and deployed routing validation. |
| R19 central DAW enforcement | Trusted context precedes load/startup; guarded undo and write boundaries. | Native mobile/platform verification. |
| R20 revocation | Each new manifest/GET/HEAD/range checks current access; retained bytes stay protected. | Removal wording verified; live/release gates remain. |
| R21 deletion | Conditional member/group tombstones, surviving defaults, retained work and Recent markers. | Link/default-member reopening verified locally. |
| R22 Owner quota | Group totals, member reservations, slot/byte closure and guarded reconciliation. | Live provider/IAM and signed-release rehearsal. |
| R23 no duplicates | Account/group/member binding, in-place clean update and pinned transfer/import. | Recovery/opening edges verified locally. |
| R24 legacy/plugins | PRO-83 paths, canonical plugin state, valid/stale render behavior; reconstruction evidence. | Exact released binaries, mobile and installed-plugin checks. |
| R25 asynchronous scope | No presence, merge, distributed lock or notification inbox added. | No additional implementation requested. |
| R26 Figma/UI/export/history | Complete app UI audit; source-preserving Viewer audio/bundle export; Owner-only source history. | Mobile runtime/accessibility QA. |
| R27 backward compatibility | Current/reconstructed-source and actual legacy transaction cases pass. | Exact released macOS/mobile execution remains partially verified. |

Full ticket completion is not established while these corrections and required
release checks remain open. Windows, workspace sharing, transient Viewer AI
explanations and live in-DAW upgrades remain outside the accepted current scope.

## Executed and reused verification

Fresh audit execution passes **270 affected app checks**, **339 focused backend
checks**, **66 actual DynamoDB Local checks**, and **two S3/R2 SDK checks**, with
no integration skips. The transaction modules cover families, Editor publication,
direct requests/roles, links and retained-record rollback. The first transaction
run supplied incorrect version-pinned artifacts to two tests; that diagnostic is
retained separately. The corrected run uses the exact recorded artifacts and
passes all 68 transaction/SDK cases.

Three isolated audit tests fail: Owner and Editor receipt round trips (F01), and
the retained sibling capability (F02). F03's permission/email probe confirms the
incorrect statement. These failures are new acceptance gaps, not inherited suite
failures. The temporary probe files were removed from the repository and retained
under the audit's owned evidence directory for reproduction.

Reused evidence: the completed 23-step current macOS journey, 350 reviewed layout
renders, disabled build/restoration, and unchanged backend/Worker/Auto/proxy scopes.
The correction manifest has 160 matching files; subsequent UI changes have their
own current hashes and passing native/UI evidence. Reused checks are not added to
fresh counts. No unnecessary native build, Auto timer or unrelated UI repetition
was introduced by this read-only source audit.

Inherited Toss billing and OpenAPI findings remain separate. The last affected
analysis/UI review records 232 inherited findings with no additions; this audit
does not introduce runtime code or claim a fresh global analysis pass.

Local evidence: `/var/folders/rj/z5s4167d3lqdjlk57nqb0xt00000gn/T/pro117-final-audit-8s6tz93s`.
It records the initial source/index checkpoint, exact source reuse, focused logs,
transaction results/cleanup, receipt probes and sanitized email outcome. No
credentials, real-user data or share capability values are included in this report.
The in-memory DynamoDB process exited and its test tables are gone. The ordinary
disabled macOS build remains restored; unrelated changes and the index are preserved.

Repeat the fast checks using the pinned toolchains:

```sh
DASH__SUPPRESS_ANALYTICS=true /private/tmp/mixroom-flutter-3.47.4/bin/flutter test --no-pub \
  test/authenticated_cloud_download_test.dart test/daw_project_access_test.dart \
  test/shared_cloud_access_refresh_test.dart test/editor_cloud_auto_save_test.dart \
  test/shared_cloud_cache_test.dart test/editor_cloud_publication_test.dart \
  test/owner_cloud_publication_test.dart test/cloud_project_family_preparation_test.dart \
  test/daw_project_copy_test.dart test/project_recent_history_test.dart \
  test/project_invitation_destination_test.dart test/released_project_file_compatibility_test.dart
PYTHONDONTWRITEBYTECODE=1 /private/tmp/mixroom-sharing-review/permissions-venv/bin/python \
  -m unittest discover -s backend/app_api/tests -p 'test_cloud_project_*.py'
```

The operation-owned `run_transactions.py` records the isolated database, exact
protected artifacts, six test modules and cleanup. Do not substitute an arbitrary
archive for version-pinned rollback checks. Preserve sending/publication controls,
status/abort, reservations, receipts, tombstones, caches and drafts during any
subsequent correction or rollback.

## Verified F01–F03 correction pass

F01 now serializes validated Frozen creation/source identities and repairs old
incomplete receipts from the same authenticated operation's completed status.
Recorded completion cannot enter initialization, PUT or completion again. Pending
intents can resume only with current write permission and publication gates. Retry
does not save/render its source; unsaved source work remains open. Current target
authorization determines the imported role. Ambiguous bindings retain files.

F02 keeps capabilities account/group/Owner scoped and resolves the exact remembered
member with the optional existing share header. Native link-only Frozen opening,
Remove from Device → Recent reopening, restriction/reset and direct-grant precedence
pass. F03 uses permission-neutral English/Korean removal copy; accepted/superseded
event behavior and source/quota behavior remain unchanged.

Executed: 361 affected app checks plus one pending-Retry regression; three focused
responsive renders; 342 focused backend checks; 67 actual DynamoDB and two SDK
checks; 200 extracted protected-app checks (overlap). The wider backend suite passes
824 of 825; only the inherited Toss billing case fails. SAM passes. Analysis retains
192 existing findings and OpenAPI eight inherited findings, with no additions.

The complete focused native journey passes in two actual app processes with one
real restart and 14 recorded steps. Every measured playback exceeds 250 ms,
increases callbacks and produces nonzero output. Full recursive contents/inventory/
mtime comparisons are saved for Owner and Editor recovery and link-Viewer listening.
Completed recovery makes no additional initialization/PUT/completion. The ordinary
disabled build is restored and operation-owned services/keep-awake assertions released.

[Sanitized correction evidence](evidence/pro117_frozen_recovery_20261013/checks.json)
records source/artifact hashes, exact executed versus reused checks, commands,
native measurements and diagnostics. Earlier incomplete runs are diagnostics only:
one reproduced an unwanted source autosave flush, which was removed; others required
harness updates for route-animation timing, the current menu and URL initialization.

F01–F03 no longer block local review. Mobile runtime, exact released-client execution,
live providers/IAM/Postmark, installed third-party plugins/audible listening and signed
release validation remain open. Deployment and public activation require separate
authorization. See the current acceptance checklist and rollback instructions.

## Complete UI follow-up — 2026-10-13

The [complete UI review](evidence/pro117_ui_complete_20261013/review.json) supersedes
the earlier visual snapshot for changed components. It records the live Figma and
provided card comparison, owner/permission/divider corrections, inset People/family
surfaces, disabled states, readable recovery actions and honest recipient device
metadata. Responsive rendering and current macOS journeys are executed separately;
mobile runtime, released-client compatibility and external activation gates remain
open. Everything remains local with production entry flags disabled.

## Real-account client corrections — 2026-10-14 (focused native verification complete)

The preceding local-only statements describe the earlier review checkpoint.
The separately authorized live setup is recorded in
[live setup evidence](evidence/pro117_live_setup_20261014/checks.json).
These client corrections introduce no backend or gateway changes.

Reported issues were traced to four existing client boundaries:

- Dirty Editor Auto work left before the 60-second quiet interval had its timer
  canceled on Back. Back now checkpoints and prepares a durable immutable intent,
  then allows the existing account-bound transfer/acknowledgement to finish.
  Manual mode, terminal pauses and provider backoff retain their behavior. No
  automatic follow-up starts after exit. Closing continuations avoid native
  snapshot reads. Account replacement still cancels client work and retains
  uncertain evidence; finish the cloud save before switching accounts.
- Recent was populated after cloud listing. Valid local rows now appear before
  that response, with a visible loading state during initial enumeration. Legacy
  cloud rows await an authoritative Owner association; delayed bootstrap preserves
  deletion markers, timestamps and account isolation.
- An opening remained busy during post-Back listing refresh. Route completion now
  releases its own opening state first. Managed caches wait only for actual
  publication/opening coordination, with an actionable message during saves.
- Shared family surface padding lay outside the opening hit area. The full glass
  card is now tappable while nested expansion/menu/member actions retain their
  controls. Actual save/open activity is visible on the card.

Executed: 212 affected scheduling/sharing/publication/draft/access-refresh checks;
40 layout/cache/history checks; 16 latest history checks (overlapping the prior
history cases); two overlapping screenshot cases. All pass. The three desktop
renders were inspected. Affected analysis reports 193 warnings/info and no errors;
the retained analysis baseline also records 193 findings. Whitespace passes.
Backend, Worker and unrelated native evidence is reused because those boundaries
are unchanged. This is not evidence of a new full-suite run.

The existing Editor Auto native journey is extended with immediate Back, held PUT,
one accepted revision and same-cache reopening. Its bounded exit/delivery mode
passes with a completed seven-step report: revision 6→7, stable Editor cache ID,
124 BPM, one initialization, Owner/Viewer verified downloads, native playback and
unchanged acknowledged Editor files during delivery. Playback advances 569 ms for
Editor and 557 ms for Owner/Viewer, with 60/58/58 callbacks and positive output.
The real-account main build is restored successfully and launched at Projects.
Operation-owned fixtures and keep-awake assertions are released.

The full-timer retries are incomplete, not additional passes: one frame timeout,
one input/frame stall after the immediate-exit and Manual suppression cases, and
a listener interruption with ENOSPC while writing results. Old generated compiler
caches were removed (no user projects or protected artifacts); the final bounded
journey then passes. Earlier full-timer evidence remains separately retained.
These corrections do not claim another completed full baseline or new mobile/
released-client/live-provider proof. See the
[sanitized evidence and artifact hashes](evidence/pro117_client_corrections_20261014/checks.json).

## Glass action consistency follow-up — 2026-10-14

The [current UI consistency evidence](evidence/pro117_ui_consistency_20261014/review.json)
records the follow-up to default blue text actions. New cloud actions reuse
`AccountGlassAction`: white Pretendard labels, primary blue glass, neutral Cancel
and secondary actions, and red destructive confirmations. No global theme or
permission/publication implementation was changed. Compact dropdown triggers keep
explicit white styling. Loading indicators in the new surfaces use white.

The pass covers sharing/preparation, People and role/removal confirmations,
Restricted/Anyone/link controls, requests and approvals, opening/conflict notices,
Projects navigation/cards/families, and DAW role/save/access/recovery menus. It
also fixes offscreen confirmations in long lists, moves Review Requests ahead of
the People rows, preserves readable Pending/approved statuses without making them
actions, and aligns Share | Export spacing and the existing exact close SVG with
Figma. Existing request IDs, async/session guards, access gates and callbacks are
retained.

The evidence separates 356 production-widget renders from actual macOS inspection.
Phone/tablet renders include constrained height, keyboard insets and 160% text;
they do not establish mobile runtime validation. The six affected suites pass 162
checks. A subsequent 68-check library rerun and two deletion-confirmation checks
overlap that total. Analysis retains 193 findings on unchanged lines, with no
errors or new diagnostics on edited lines. The current real-account macOS build
succeeds; it is left at Projects after read-only Share/People/confirmation/Requests
inspection. No grant, link, request or deletion action was committed during inspection.
The user identified the open library projects as synthetic; its unnamed local
project was saved under its existing name before the restart; its card later showed
Cloud synced through existing save/sync behavior.

The earlier backend, audio, Auto timer and protected-cache evidence remains
separate. These presentation changes do not justify repeating those expensive
journeys. Existing unchanged effects, shell and shared-banner source hashes are
recorded for evidence reuse. No backend deployment, sending, push or remote PR
was performed in this follow-up.

## Compact access overlay — 2026-10-14

The subsequent user-requested [compact overlay correction](evidence/pro117_ui_consistency_20261014/compact-access.json)
supersedes the earlier multi-line DAW banners. The persistent overlay contains
only View Only/Edit access and one Owner line; it is at most 320px wide, normally
56px high. Long names truncate with a full-name tooltip. Save/access/recovery
status is an informational label in the existing action menu and remains exposed
to accessibility. Permissions, save scheduling and recovery actions are unchanged.
Nine focused tests pass across phone/tablet/desktop widths and larger text;
widget/test analysis is clean and the normal macOS debug build succeeds. No
backend or full Auto/native-audio rerun is required for this presentation change.

## Ticket recheck — 2026-10-14 (acceptance incomplete)

Re-fetched PRO-117, its comments, PRO-83 and PRO-108 from Linear. The ticket
remains In Progress. This is a requirement-to-code/evidence review, not a new
full regression run or a proof that every runtime interleaving works. The earlier
claim that everything ticket-related was done was too broad.

The personal-project core has production code and retained local verification:
final navigation, Original/Frozen groups, immutable Owner, View/Edit invitations,
People/role changes/removal, Restricted/Anyone links/reset/disable, authenticated
handoffs, Access/Edit requests and decisions, Shared discovery, central Viewer
protection, copies/exports, Editor Manual/Auto publication, restrictive permission
refresh, revision conflicts, stable identity, conditional deletion and Owner
quota. No additional wholly absent core personal-sharing surface was found in
this targeted review. Presence and local evidence do not close ticket acceptance.

The essential outstanding work is:

1. **Email delivery (R09):** transition/outbox/provider code exists, but deployed
   `CloudProjectEmailDeliveryEnabled=false` and its disabled schedule mean users
   do not receive the required invitation/request/outcome messages. Safely review
   retained events, enable delivery in a controlled step, and verify actual
   provider acceptance/inbox/link behavior. This is incomplete user-facing
   functionality, not merely a missing optional integration test.
2. **Owner Share reopening (sharing-current-snapshot requirement):** the user
   reports an unchanged project showing upload UI after sign-in/reopening.
   Read-only production fingerprint probes of synthetic Originals #167/#169
   show matching content/title/assets and no unpublished file changes. In
   `_shareOwnerFromDaw`, a local autosave dirty flag also selects preparation UI;
   startup schedules a routine local save. This establishes a false-prompt path,
   not a complete reproduction of every reported sequence. Correct and regression
   test it. Already-published access management must not require republishing;
   the existing panel's Manage access action is a workaround, not completion.
3. **Latest normal Auto interval (R14/local-first saves):** the latest immediate
   Back/save/reopen/Owner-Viewer delivery journey passed. Subsequent full-timer
   attempts were incomplete due to frame/input stalls and ENOSPC. Retained older
   timer results do not establish a newly completed current timer run. Complete
   one targeted normal Auto interval against the current lifecycle boundary.
4. **Supported older clients (R27):** actual transaction and release-source
   reconstruction tests exist, but exact released-binary execution against the
   upgraded backend remains incomplete. Ordinary personal/workspace workflows
   and safely rejected unsupported shared saves must be exercised without loss
   or duplicate associations. Do not call this fully backward compatible yet.
5. **Supported mobile runtime (R07/R10–15/R19/R24/R26):** iOS/Android forwarding,
   Android registration/compilation and responsive renders exist. Real cold/warm
   links/auth return, protected editing/persistence, publication and relevant
   layout behavior on iPhone/iPad/Android remain unexecuted. Renders are not
   runtime evidence.
6. **Live acceptance:** the backend/gateway were deployed and user testing is
   underway. Local DynamoDB/Worker/JUCE journeys are not a recorded complete
   real-account family/link/request/conflict/revocation acceptance run. Finish
   that bounded checklist and installed-plugin/provider checks rather than
   claiming all live behavior from fixtures.

The agreed scope still excludes workspace sharing (ordinary workspace behavior
must remain compatible), Windows runtime/registration, live Viewer-to-Editor
upgrade, pre-signup grants and a notification inbox. These are explicit limits,
not extra features to add during the correction pass. PRO-108's diagnosis remains
advisory and does not authorize an unrelated legacy-sync rewrite.

No feature code, deployment, email send, remote ticket update, push or PR was
performed by this recheck. The active checklist above is updated to keep these
outcomes visible. F01–F03 and the compact-banner corrections remain recorded
separately; the Owner Share prompt is not marked fixed by those earlier passes.


## Focused readiness correction — 2026-10-14

The recheck above is historical. Owner Share now compares actual working content,
title and assets with the accepted baseline rather than treating a routine local
checkpoint as unpublished work. Editable missing-render MIDI hydration preserves
its saved file identity; protected listening retains private render targets.
The current native MIDI reopen and Owner Share UI confirmation remain open.

A reproduced Editor save defect was corrected: an optional authorization refresh
after cloud commit canceled the publication operation on transport failure,
preventing local acknowledgement of the winning receipt. The refresh now has a
child operation; parent cancellation and session replacement still prevent late
acknowledgement. Tests cover transport cancellation, caller/session cancellation,
retained-receipt recovery and unchanged publication count. Live observation saw a
retained receipt recover, followed by another publication after MIDI filename
churn; it does not prove zero additional live publication.

The focused run passed 190 app checks. The earlier 100 publication checks overlap.
Analysis retains the same 188 diagnostics with no new findings. Ordinary macOS
restoration succeeded and includes the corrected source. Four incomplete native
attempts are excluded from passes; do not infer complete timer acceptance from
their partial playback observations. See [exact evidence](evidence/pro117_share_readiness_20261014/review.json).

One explicitly labelled email test was accepted by Postmark with status Sent.
Inbox receipt and the real invitation/request-outbox destination journey are not
confirmed. General email delivery and its schedule remain disabled. Released
binary/mobile runtime and complete live acceptance gates above remain open.


## Save/reopen acceptance closed — 2026-10-14

The focused current macOS journey now completes (native exit 0, completed report,
ordinary app restoration exit 0). Clean startup with live MIDI preserves exact
project JSON and initiates no upload. A 120→126 edit publishes once after 65.346
seconds; the winning revision 7 is acknowledged despite the simulated optional
post-commit manifest outage. On Device reopening retains the same cache/local
identity, revision, tempo and saved MIDI filename; the registry reports no local
changes and clean Back/reopening adds no upload. Owner and Viewer receive and
play revision 7, and Owner Share opens without preparation/republication.

All three JUCE observations advance more than 250 ms, increase callbacks and
produce nonzero output. The current run took 2:44 excluding build/restoration.
It used controlled grants and synthetic accounts with actual local transactions,
Worker, production services and native audio. It does not establish a complete
real-account acceptance run, cold-login sequence, mobile runtime or exact released
binary compatibility. Earlier interrupted runs remain failures, not retroactive
passes. No production source or backend change was necessary in this pass.

Executed: 53 draft/cache checks including one new MIDI baseline regression;
190 prior affected checks reused with matching production source hashes (52
overlap; 191 unique across the two sets). Scoped changed-test analysis is clean.
[Completed evidence and screenshots](evidence/pro117_save_reopen_20261014/checks.json)
record exact results and restored debug/source hashes. General email delivery
remains disabled; real invitation/request mail acceptance is the next functional
gate.


## Controlled real invitation mail — 2026-10-14

The approved production invitation/outbox send reached the recipient work inbox;
its HTTPS landing/native handoff opened the correct verified Viewer project.
The provider metadata-length defect was reproduced, regression-tested and fixed
in the dedicated email Lambda package without changing configuration or scheduling.
Accepted-event Retry made zero provider calls and seven historical events remained
unchanged. [Sanitized evidence](evidence/pro117_real_invitation_email_20261014/checks.json)
distinguishes guarded operator delivery from scheduled Lambda execution. General
sending remains disabled; automatic scenario acceptance and deliberate backlog
activation remain unfinished. Earlier statements that inbox receipt is unconfirmed
are superseded only for this controlled real invitation, not for other scenarios.

## Focused Viewer and automatic-email acceptance checkpoint — 2026-10-14

A real Viewer automation gap was reproduced: the shared lane did not receive the
current access-policy callback, allowing an empty-space long press to add a point
through the older lane callback. The lane, point actions, drag continuations and
paste actions now check the current policy. Inspection, target selection, copying
and navigation remain available. Tests cover Viewers and permission loss while a
drag/menu is active. This pass also replaces blanket “recovery notice” wording
with the actual single issue title or neutral plural “loading notices.”

[Evidence and exact execution scope](evidence/pro117_focused_acceptance_20261014/checks.json)
include 264 distinct app checks, 37 email unit checks and 26 actual DynamoDB
checks, including all nine event types through the scheduled handler and an HTTP
provider fixture. One stale source-test signature anchor was corrected; its
rollback assertions remain intact. Analysis has no errors; existing editor and
timeline warnings/information remain separate from acceptance.

The consolidated native report is complete: native process/test exits 0, ordinary
real-account build restoration exits 0, and runner-owned services were cleaned.
It exercises clean Owner Share, Viewer Track/FX/Mix and automation inspection,
immediate Editor Auto exit/reopen, manual publication, downgrade during completion,
winning-receipt recovery through the actual action, independent-copy editing and
Owner/Viewer delivery. Playback advances 0.53–0.57 seconds, with increased JUCE
callbacks and nonzero output. Source comparison checks pass. Earlier failed
harness diagnostics are retained and not counted as successful evidence.

The deployed metadata correction, invocation permission, exact target and reserved
concurrency of one were verified. After native acceptance, the existing production
email flag and one-minute schedule were enabled. Repeated real scheduled cycles
show zero errors/throttling and complete bounded sweeps. Three eligible backlog
events were accepted, two superseded events skipped, and existing accepted records
remained unchanged. Read-only provider searches show one submission per accepted
event. The controlled approval email was observed in the approved work inbox at
18:35 KST with the correct Edit-access/reopening wording and group destination.
The remaining request-to-Owner work-inbox check also passed at 19:52 KST. The
synthetic second account used normal API authentication and the existing Restricted
link; the request appeared in the actual Owner Review Requests UI. Postmark
accepted it on attempt one as `fbb6740c-f808-46bc-bed8-220fb2c28b91`, and Gmail
showed the correct requester, project, instructions and authenticated group link.
No sender was invoked manually. All nine event types have scheduled-handler
fixture coverage; only the recorded controlled workflows establish live inbox
receipt, rather than every event/locale.

Mobile runtime, exact released-client compatibility and peer review remain open.
No push or remote PR was made. Source defaults remain disabled; runtime email
activation is recorded separately from release completion.


## Link-control correction and expanded visual review — 2026-10-14

Personal testing found an omitted post-Copy state: oversized glass Disable/Reset
buttons sat directly against the primary Copy action. The secondary controls now
use the existing neutral dark action styling, 44-pixel targets, quieter 14-pixel
text, a 12-pixel gap between controls and clear vertical spacing. Copy retains
its Figma 48-pixel primary size, Pretendard label and exact existing 18-pixel SVG.
No shared account-button defaults or permission behavior changed.

Review of the branch's sharing renders also reproduced bottom clipping in the
DAW action menu, including Frozen recovery at larger text. Its fixed viewport
omitted part of the existing menu's 12-pixel end padding and 2-pixel item gaps.
The calculation now includes those dimensions. All six rendered geometry cases
failed before correction and pass afterward; no lifecycle/scheduling change was
needed. Ordinary inspection, copy and recovery actions remain available.

This pass executed 26 link/responsive checks and 84 sharing/menu/card/notice
checks, then 16 repeated menu/notice checks after the clipping correction. These
counts overlap previous affected evidence and are not a new total baseline.
Analysis of the corrected widgets/tests has no findings. Review includes link
modes/confirmations, request states and approval roles, invitation outcomes,
people/role controls, family cards and search states, cloud deletion confirmations,
preparation failures, compact banners, access-loss/recovery/save menus and notices.
Production phone/tablet renders are layout evidence, not mobile runtime acceptance.
The exact Figma Copy-link SVG matches the retained local asset byte-for-byte.


## A01–A18 and runner R01 correction pass — 2026-10-14

This is the authoritative status for the later literal-code audit. Changes remain
local: no deployment, push, remote PR, account mutation or email send occurred in
this pass. Production scheduling/configuration was left unchanged. Existing
release/platform gates remain open.

| Finding | Correction and regression boundary |
|---|---|
| A01 | Exact-member destination has the existing signing-key parameter and conditional exact-parameter SSM read. Infrastructure contract test and SAM validation cover local wiring; live deployment is unchanged. |
| A02 | Owner-created Frozen acknowledgement establishes a missing Original family association under the project lock. A settled merge performs no write, preserving source mtimes. Editor source caches are excluded. |
| A03 | Grouped Owner DAW Share uses exact authenticated member resolution, including Frozen members. A retained draft can manage the existing publication without uploading. |
| A04 | Viewer export ceiling is session-only and adjustable; project mutation protection remains. |
| A05 | Canonical-root allocation serializes unique destination reservation for every importer/creator. Concurrent same-name import tests verify separate directories, identities and canonical cloud titles. |
| A06/A07 | Owner family/default/member cards use the existing dirty-work choices. Grouped Keep Both establishes an independent copy before verified replacement and preserves the associated source/family. The ungrouped legacy flow remains unchanged. |
| A08 | Verified default Frozen labels use optional family-relative display metadata. Canonical titles, sibling bundles, revisions and receipts remain unchanged; custom/ambiguous labels are preserved. Real transaction tests cover rename and accounting. |
| A09 | Directory-moving Owner rename shares publication serialization and refuses retained intents. Explicit recovery relocates only a unique matching binding with an absent old directory. Completed recovery performs no new transfer; ambiguous bindings remain blocked. |
| A10 | New intent/cache asset baselines use `all_assets_v1`, including retained compatibility assets. An old intent is repaired only from its matching immutable snapshot. Edits remain dirty; upload bytes are unchanged. |
| A11 | Row clearing, clip removal and asset normalization recheck current write policy after suspension and before subsequent mutations/copying. Normalization also runs under the project-write boundary. Extracted-current-method probes and policy regressions cover suspension; connected native checks cover retained work. |
| A12 | Managed import retains the canonical bundle title independently of collision-safe directory names. Ordinary local import naming is unchanged. Existing edited titles are not stripped. |
| A13 | A damaged cache's metadata/asset checks are isolated per row; unrelated library entries remain. Cancellation is preserved. |
| A14 | Authoritatively deleted uncached groups remove their Recent reference. Availability failures retain it. |
| A15 | On Device offers Recover device drafts for completed account-bound private snapshots without a usable cache. Existing recovery-copy limits/protection apply; malformed entries are isolated and snapshots remain available. |
| A16 | Upload errors serialize their own structured status/code without assuming download-only headers. |
| A17 | Project Settings dismissal is available to Viewers. |
| A18 | Verified grouped Owner Frozen Sync Now reaches the existing coordinator before the ungrouped-Frozen restriction. |
| R01 | One idempotent finalizer handles completion, exceptions and handled signals. It attempts all owned process cleanups and ordinary-build restoration, reports failures separately, and never treats an incomplete native report as success. Forced termination/power loss cannot guarantee cleanup. |

The native report and final completion status are recorded in
[evidence](evidence/pro117_audit_corrections_20261014/checks.json). Failed attempts
are retained as diagnostics, never counted as successful journeys. This pass does
not establish mobile runtime, exact released-client compatibility, live deployment
validation or peer-review completion.


Completed local evidence for this pass: **406 affected app unit/widget checks,
11 real Dart/Worker/DynamoDB delivery cases, 346 focused backend checks, 68 actual
DynamoDB transaction checks, 213 independent protected-app replay checks, four
runner failure/finalization checks and eight infrastructure contracts** pass.
These overlap retained behavioral coverage and are not added to historical totals.
The wider App API result is 834/835, with only the recorded Toss renewal failure.
Affected static analysis matches its preserved 193-finding baseline with no added
findings or errors. OpenAPI retains eight inherited missing-response findings;
SAM lint, documentation freshness and new-correction whitespace checks pass.

The completed native journey records 25 post-restart steps, one real process
restart and seven real JUCE observations: 0.522–0.580 seconds advancement, 55–63
added callbacks and nonzero output (minimum peak 0.0200). Source content/inventory/
mtime comparisons match for Owner recovery, Editor recovery and link-Viewer
inspection. Owner conflict Keep Both preserves the draft before replacement;
completed-receipt recovery retains Viewer access and newer work. The removed-cache
private snapshot reopens as an editable independent copy. Final runner and normal
real-account build restoration both exit zero, with no owned cleanup error.
Four incomplete attempts are retained as diagnostics, not counted as passes.

Recovery entry/dialog renders were inspected at phone, tablet and desktop widths,
and actual native recovery/conflict/downgrade screens were inspected. Full Auto
timer evidence is reused because Owner/Editor scheduling and foreground lifecycle
regions match the checkpoint exactly; affected publication/recovery boundaries
were rerun. SDK/Worker evidence is reused only for matching recorded boundaries.
The refreshed local review is a source archive plus text patch based on the prior
local review commit; Git index/branches remain unchanged and nothing is pushed.
See [checks](evidence/pro117_audit_corrections_20261014/checks.json) and
[review snapshot](evidence/pro117_audit_corrections_20261014/local-review.json).

### Localization follow-up — 2026-10-14

Sharing presentation now goes through existing L10n resources in English, Korean
and Japanese, including dynamic save/recovery errors and accessibility labels.
Project emails cover all nine event types; public handoffs use supported browser
language negotiation without permission lookup or side effects. User-entered
names/titles and stored operations/provenance are not translated. Focused evidence
is in [localization checks](evidence/pro117_localization_20261014/checks.json).
This adds presentation coverage; it does not convert prior mobile/released-client
or live deployment gates into passes. Existing production sending remains untouched.

## Sharing safety follow-up — 2026-10-15

Six additional reproduced/critical-path findings are corrected in source: obsolete replacement intents, Owner publication activity, account-switch listing results, Owner exit acknowledgement/preparation, unsupported destination endpoints and default Frozen labels. [Current evidence](evidence/pro117_sharing_safety_review_20261015/README.md) records 614 affected app checks, 349 focused backend checks, inherited failures and exact limits. The running Mac/iPad builds have not received these corrections; save/exit/device delivery acceptance remains pending. This supersedes blanket claims that all save/reopen paths are established. Production configuration was not changed in this pass.

## Workflow inventory audit — 2026-10-15

All 28 workflow categories were traced against code/tests. One further reproduced compatibility defect (W01) blocked explicit preparation of legacy Originals without `member_kind`; it was corrected locally with HTTP/actual-DynamoDB regressions. The complete native Owner preparation/manual/Auto-exit/delivery/recovery journey passes and the normal build is restored. [Matrix, exact executed counts and limits](evidence/pro117_workflow_audit_20261015/README.md). The later [focused QA closeout](evidence/pro117_qa_closeout_20261015/README.md) records W01's minimal live deployment and protocol checks. Two missing historical rollback archives, broader physical-mobile/two-device acceptance, exact released binaries and peer review remain explicit gaps. No remote Git action occurred in either pass.

Workflow-audit UI follow-up W02: Recent retains loading until its first authoritative history read, with account-change/error handling; regression and affected Projects suites are recorded in the current workflow evidence. This changes no stored format or publication/lifecycle behavior. Fresh affected analysis retains 193 inherited findings and adds none. The current normal Mac build includes this follow-up; the iPad has not been updated in this pass.

## Share screenshot QA closeout — 2026-10-15

The [completed focused journey](evidence/pro117_qa_closeout_20261015/README.md)
verifies legacy/new-local Share, no extra publication on Share reopening, native
Viewer FX inspection/source protection and device/cloud scrolling. Known local
preparation failures are actionable, pagination stays outside quota controls, and
the legacy guard fix is deployed with unchanged configuration. Two live
initialization/retry/status/abort cases closed without publication or quota change.
The original unavailable QA bundle's exact exception and reported rectangular
bands remain unconfirmed; bands did not reproduce in settled native captures.
Platform/released-client/peer-review gates remain separate.

The subsequent [preparation diagnostics correction](evidence/pro117_preparation_diagnostics_20261015/README.md)
closes the limited source-audit gap for malformed snapshot containers and family
journal write failures. Five new regressions and 104 affected checks pass,
including completed-receipt recovery without republishing. The changes are local;
the unavailable original QA bundle and historical band report remain unconfirmed.

Owner Share portability follow-up: first-time sharing no longer requires a
separate compatible/Frozen mix. The active capable DAW attempts optional audio
preparation; library sharing remains direct. A localized notice explains missing
plugin audio without blocking invitations. Recipient playback, Editor publication,
immutable retry and authorization protections remain enforced. [Focused evidence](evidence/pro117_share_playback_ux_20261015/README.md)
records executed/repeated suites, final multilingual renders and the outstanding
capable-host automatic-render check. This supersedes the earlier mandatory-audio
rule for Owner sharing only. No app installation, deployment or PR update occurred.

## iPad sandbox relocation follow-up — 2026-10-15

Physical iPad installation exposed stale absolute sandbox prefixes in Recent/cache metadata. The iOS-only guarded path resolution is corrected across existing cache, intent and private-recovery readers; 194 focused checks pass with zero affected analysis findings. Current device build/install passed; final user UI confirmation remains separate. See [iPad correction evidence](evidence/pro117_ipad_container_recovery_20261015/README.md).

Physical iPad follow-up: the user confirmed Recent and shared-project opening work after the sandbox-path correction. The prior closure/debugger disconnect remains unexplained; this confirmation does not establish longer-session or cross-device save acceptance.

Mobile header follow-up: the reproduced clipping/hidden-tab defect is corrected with full-width phone navigation and a separate action row. Enlarged labels remain readable and search text grows correctly. 111 affected checks pass, five inherited analysis infos remain and no new findings were introduced. Actual iPhone 16 simulator header inspection passed with user confirmation; physical Android/iPad builds still require this update. [Evidence](evidence/pro117_mobile_header_20261015/README.md).
