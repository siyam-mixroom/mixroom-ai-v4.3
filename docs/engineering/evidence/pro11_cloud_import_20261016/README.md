# PRO-11 owner historical cloud client import — 2026-10-16

## Result and scope

Connects existing owner-only `import_thread` / `import_reply` backend commands to
client reading, durable queuing and editor opening. No new backend endpoint,
production deployment, cloud-comment activation or comment UI layout is included.
The implementation reuses outgoing journal schema 2 and comments schema 1.

A fresh server response must advertise `canImportComments` and both import
operation names before selecting local history. Actual project ownership remains
backend controlled; team/moderator/Viewer/Editor access alone is insufficient.
Only independently created local device provenance or a pre-marker local draft
envelope qualifies. Exported/verified-cloud device state is never inherited;
legacy cloud downloads explicitly suppress the new local marker and managed
shared caches cannot seed. Standalone copies/imports create a new private
`localHistorySource` marker, which never enters exported bundle discussion.

Worker preparation canonicalizes valid UUIDs and deterministically maps legacy
thread/message IDs, retaining origin labels and audio/MIDI/timeline creation
context. Historical author/resolver data remains unverified; server importer/time
are separate. Only bounded name/username display observations are submitted;
photo URLs, drafts, credentials, queues, receipts and device details are excluded.
Deleted bodies are redacted. A deleted parent needs only its root tombstone; a
deleted root in a live historical thread retains its placeholder before replies.

One historical message is queued at a time, root before replies. Stable operation
IDs, frozen payloads and an atomic member/source fingerprint/cursor permit lost
receipt/restart/offline recovery and another device's safe replay without duplicate
entities. Acknowledgement and cursor advancement commit together. Full eligible
history stays readable/exportable from the active editor while waiting. A library
copy/export asks to reopen when the staged source is not fully represented in the
journal/cache, preventing a silently incomplete discussion. That guard performs
no network request or journal write; completed history materializes normally. Replies and status changes wait
until the selected thread's history has imported; historical messages cannot
become authenticated editable messages. Newer canonical versions/tombstones win.

The source file stays intact throughout. Changed, invalid, unsupported, oversized,
recovery-limited or unmappable history remains local for review. Local-source
recovery failures are separate from a healthy canonical cache, so the cloud Restore
action is not routed to an unrelated file and cloud posting remains available.

## Verification

| Check | Result | Evidence |
| --- | --- | --- |
| Affected client suites (54) | **1,237 passed**, 12 pre-existing opt-in skips; fresh single-worker run | `client-command.json`, `client.jsonl`, `client-exit.json` |
| Final import/local/cloud portability regressions | **71 passed**, after the library partial-history guard | `focused-final-command.json`, `focused-final.txt` |
| New historical-import coverage | 27 cases: owner scopes, permission denial, source provenance, offline/restart/receipts, collisions/tombstones, replay, full pending view, context, history state and failures | `test/project_comments_cloud_import_test.dart` |
| Legacy download classification | Portable discussion is retained without acquiring local source eligibility | `test/project_comments_portability_test.dart` |
| Real DynamoDB backend contracts | **128 passed** | `backend-command.json`, `backend.txt` |
| Actual macOS shared-Viewer + owner transition | **1 journey passed**, including local UI authoring, binding, lost import receipt, offline reopen, outgoing retry and canonical reopen | `native-command.json`, `native.txt`, `native-exit.json` |
| Native backend final state | **13 receipts**, 4 threads / 7 messages, music source rows unchanged | `native-fixture-final.json` |
| Both unchanged older-source readers + current mixed-version round trips | Passed | `older-readers.txt`, `older-readers/older-source-results.json` |
| Scoped helpers/tests analysis | **No issues** on final source | `analysis.txt` |
| Large import callers | 6 inherited diagnostics; none on changed lines | `analysis-callers.txt`, `analysis-callers-scope.json` |
| Whitespace/scope | No incremental whitespace errors | `implementation.patch`, `source-scope.json`, `whitespace.json` |
| Ordinary macOS debug build and fixture cleanup | Final logs retained | `restore-debug-build.txt`, `fixtures-stopped.json` |

The native run posts local owner history through the actual editor UI before
binding that same working project to the fixture's existing owner member. This
isolates the comments boundary; it does not pretend to test a new publication
integration. Source project and local comments bytes remain identical after import.
The existing shared-Viewer journey also covers root/reply delivery, resolve/reopen,
own edit/delete, report cancellation and cloud export/import/independent copies.
The retained owner-history pending/offline/reopened captures were visually reviewed.
Native clips were admitted by the real engine on each opening. This increment
adds no playback-engine or visual-layout changes.

Older sources are exactly `34d9fd3d409128054f1d87e4d2ab00d7e965a917`
(pre-comments, `1.4.0+64`) and `6a22d97d71e1afdb01e77c15b1fc64afc97a3de7`
(release source, `1.3.10+61`). Their production readers were not patched. They
reject the historical root-sidecar layout and accept current metadata bundles;
new/legacy project music edit/save/re-export and current discussion round trips
pass. This is source-reader evidence using installed dependencies, not execution
of signed released binaries.

## Boundaries

- Imports start on the owner's next authorized editor opening after a stable
  cloud binding exists. Publication callbacks/version/Frozen materialization
  remain the next integration increment.
- Cached permissions can resume an already staged source; they cannot select a
  new one. Portable-only pre-marker history without local device provenance is
  preserved and is not silently adopted from an unverifiable download.
- `locationUnavailable` history remains local for review; this step does not
  invent geometry or source-member mappings. Actual ownership is rechecked by
  every backend operation.
- Original annotation files are not deleted, rewritten, migrated in bulk or
  replaced by an empty discussion. A changed source fingerprint pauses further
  preparation; an already durable frozen command remains recoverable.
- Comments retain reopen-only incoming reads, bounded outgoing retries and
  default-off production flags. No deployment or new sync/storage service.
- Signed older binaries, physical devices and deployed multi-account/device
  validation remain release gates for the whole feature.

## Documentation review

Updated the implementation plan, app architecture, file model, testing playbook
and watch manifest. The increment-only freshness check also flags seven existing
docs due broad watch paths; their existing guidance still applies:

- Local setup: SDKs/dependencies and the existing loopback fixture setup are unchanged.
- Audio architecture: native audio, routing, rendering and playback are unchanged.
- Auth/account flows: credentials, sessions and account retention use the existing boundaries; backend owner authorization is reused.
- Build/release: flags remain default-off and no release/deployment changes occur.
- Rollback: retained local source and separate canonical storage preserve the existing rollback boundary.
- Sharing API: routes, grant/link permissions and PRO-117 write restrictions are unchanged; only downloaded annotation provenance is classified.
- Compatibility: bundle v2/schema 1 packaging and music workflows are unchanged and both older-source readers were rerun.

`docs-freshness-scoped.txt` retains that automated scope warning; the branch-wide
freshness check includes the existing documentation updates from preceding
increments. No unrelated document or UI polishing was added to silence the warning.

## Retained attempts

Initial focused test attempts include fixture compile/type mistakes and immutable
fixture edits; these were corrected without weakening production contracts.
Resolved/deleted history exposed a real merge issue: a deleted pending message
must advance to a newer deleted acknowledgement without becoming live. The merge
now permits that tombstone version advancement.

The first native attempt was stopped during a slow reopen; read-only VM/binding
diagnostics are retained. Its retry completed the shared-Viewer checks, then the
new synthetic owner encountered onboarding (recipient-only preference setup).
`native-owner-onboarding-attempt.txt` records it; setting the existing onboarding
preference for both test accounts allowed the final full journey to pass. This
was a fixture change, not an app UI change.

An initial broad run expected a format error when an oversized primary had a
retained recovery; the assertion was corrected to the actual recovery boundary.
The final review then separated local-source recovery from healthy canonical
comment recovery; the latest regression run checks that cloud posting remains
available and no source bytes are consumed. Earlier logs are retained explicitly.

During final verification, one existing link-Viewer case hit its polling deadline
under concurrent load and passed immediately in isolation (`link-viewer-repeat.txt`).
An unchanged family-preparation UI case later hit its two-second wait. Neither
product code nor those test deadlines were changed; the final full run uses one
worker to reduce contention. An earlier in-flight run spanned source edits and is
retained separately; the fresh settled-source run is the final regression evidence.

The final closed-project copy/export review added a preservation guard for a staged
history prefix. The active editor retains the complete source view; a closed
library operation asks to reopen until all historical messages are represented.
Focused import/local/cloud portability regressions verify both refusal without
network/journal changes and successful complete materialization afterward. The
full 54-suite run passed before this narrow guard; focused reruns cover its final
implementation. No unrelated UI or test-timeout changes were made.
