# PRO-11 own cloud comment editing/deletion — 2026-10-16

Implemented on `pro-11-project-comments`, based on HEAD
`34d9fd3d409128054f1d87e4d2ab00d7e965a917`. This is a client integration increment;
cloud comments remain default off and nothing was deployed.

## Behavior

- Own roots/replies use existing `edit_message`/`delete_message` backend commands.
  Personal owners, team members and authorized shared Viewers/Editors retain their
  existing music permissions. Other-author/imported attribution is ineligible;
  server authorization remains final.
- Explicit read/cache capabilities gate editing and deletion, including offline
  queuing. Missing older cache capabilities do not authorize offline mutations.
- Changes are committed durably before HTTP with immutable operation IDs and
  expected message versions. Optimistic text/tombstones remain view overlays;
  canonical versions change only after a validated receipt. Incoming updates
  remain reopen-only.
- Posted-root deletion retains surviving replies. Final-message deletion hides
  the thread with a tombstone. A never-dispatched creation can coalesce edits or
  cancel locally with its unsent dependents/reply draft. Potentially sent requests
  recover their original receipt before later changes. Dispatch history survives
  retry resets, and older rows without that history are treated conservatively.
- The sender claims/sends the latest persisted payload under the existing shared
  lock. Message/status changes wait behind earlier writes to the thread. Pending
  deletions gate later replies/status even when paused; independent threads continue.
- Conflicted edits retain their replacement text for help-dialog review/copy,
  including after remote deletion. Reopening onto a newer message permits an
  explicit replacement with a new UUID. Local save errors keep dialog input open.
- The phone report glyph opens the existing feedback flow; trash targets the
  selected own root. Filtering uses the labeled title affordance. The desktop
  header menu exposes the same report flow. No feedback was submitted in testing.
- Portable schema 1, bundle version 2, private journal schema 2, music/publication
  formats and backend implementation are unchanged by this increment.

## Verification

| Check | Result | Evidence |
| --- | --- | --- |
| Affected client regressions, 51 suites | **1,185 passed**, 12 existing opt-in skips, zero errors | `client-command.json`, `client.jsonl`, `client-summary.json` |
| Cloud-write suite | **86 passed**, including 19 new cases | `cloud-write-final.txt` |
| Focused cloud read/write + UI before final deletion-gating case | **116 passed**; final broad run includes the additional case | `focused-final.txt` |
| Real DynamoDB Local backend contracts | **128 passed** | `backend-command.json`, `backend.txt` |
| Actual macOS shared-Viewer journey | **1 passed** | `native-command.json`, `native.txt`, `native-control.json` |
| Scoped source/test analysis | No issues | `analysis.txt` |
| Documentation and whitespace | Passed | `docs-freshness.txt`, `whitespace.json` |
| Ordinary debug app restored without test defines | Built successfully | `restore-debug-build.txt` |

The final client run includes the cancellation draft-cleanup assertions, a held-lock
coalescing/claim race, old capabilities, late account-switched receipts, malformed
acknowledgements, competing edits, newer remote deletion, paused deletion gating,
and personal/team/shared Viewer/Editor round trips. Existing sharing, Owner/Editor/
Auto publication, bundle compatibility, persistence, copy and cache regressions pass.
The 12 opt-in skips remain release/native-specific checks with their existing gates;
this run does not replace the previously recorded older-source bundle verification.

The real native journey exercises actual edit/delete dialogs as a shared Viewer:
lost root-edit acknowledgement → close/reopen → verified edit; reply edit offline →
close/reopen → resume without another GET; posted-root deletion retaining the reply;
existing feedback composer opened/cancelled; lost final-reply deletion acknowledgement
→ close/reopen without resurrection. The fixture ends with 3 threads, 5 messages and
11 durable receipts from 20 POST attempts. All 10 GETs belong to opening/reopening;
retry assertions record zero incoming reads. Project JSON, downloaded sidecar and
backend music/source rows are unchanged. Fixtures stopped cleanly after capture.

## Visual verification

Inspected the actual images:

- `phone-header-report.png` and `phone-list.png`: aligned title/report/divider/trash,
  separate labeled filter, original card/list shape and typography.
- `native-edited.png`, `native-reply-edit-offline.png`,
  `native-deleted-root-with-reply.png`: existing thread geometry with edited text,
  durable state and a retained reply beneath the root tombstone.
- `native-comment-report.png`: existing feedback composer; cancel scroll interaction
  verified without submitting anything.
- `phone-edit-save-failure.png`: replacement input remains available after a real
  filesystem write failure.

The focused Figma header was inspected via design context and screenshot:
[file D69q61kQxsnUPSLCkQu9rb, node 858:15414](https://www.figma.com/design/D69q61kQxsnUPSLCkQu9rb/MIxroom-BETA?node-id=858-15414).
The exact existing report/trash SVGs are reused at reference dimensions. The phone
header retains its 48 px height and 24 px radius; title filtering adds a small
labeled affordance. Unrelated editor UI was not redesigned. Native macOS runs use
the desktop shell; phone geometry is covered by widget captures, not represented
as physical-device acceptance.

## Corrections and retained attempts

`native-initial.txt` exposed a genuine edit-dialog controller lifetime problem:
post-frame disposal could run before the route's closing animation finished. The
dialog now owns/disposes its controller in State and keeps it through failed saves;
the final native journey passes without lifecycle exceptions.

`native-resize-attempt.txt` records an invalid test setup: resizing the macOS desktop
shell to phone dimensions overflows existing desktop controls. The test now keeps
supported desktop dimensions and uses phone widget acceptance separately; no
unrelated production layout was changed. `native-report-scroll-attempt.txt` records
a test interaction that looked for the existing feedback dialog's offscreen Cancel
without scrolling. The final journey scrolls to it and cancels successfully.
Earlier cloud test logs retain fixture corrections for typed JSON maps/initially
absent journals; the final expanded suite and broad JSON run are authoritative.

## Scope and remaining boundary

`source-before.json` / `source-after.json` compare the same 153-file inventory:
16 changed, 137 unchanged. The changes are eight comments-related production
files, four tests/fixtures and four engineering documents. `audio_editor.dart`
changes only one line wiring the existing feedback callback. Backend, bundle,
publication and timeline implementation hashes remain unchanged. The increment's
full diff is `implementation.patch`; exact paths/versions are in `source-scope.json`.
Existing dirty work was preserved; no commit, push, deployment or activation occurred.

Historical cloud imports, canonical discussion materialization for exports/copies/
versions/Frozen, moderation controls, AI assistance, translation and remaining
avatar/ingestion work still follow the grand plan. Actual released-binary,
physical mobile and deployed multi-account acceptance remain release gates.
