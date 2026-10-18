# PRO-11 cloud Resolve/Reopen review — 2026-10-16

Two concrete workflow gaps were reproduced and fixed. No further blocking issue
was found in the reviewed cloud status scope. The correction changes one
production file, its regression tests and three engineering documents. UI,
permissions, backend/API, music handling and bundle formats are unchanged.

## Findings

1. **Rejected status actions could leave permanent attention notices.** If a
   teammate or shared commenter had already made the requested change, or deleted
   the thread, the rejected intent stayed pending even after reopening showed the
   completed outcome. A fresh authorized snapshot now retires that definitively
   rejected intent when its newer thread state matches or is deleted. It creates
   no acknowledgement and keeps other pending/acknowledged work. A missing entry
   is not a tombstone, and an older snapshot cannot supersede newer known metadata.
2. **A paused status action stopped gating replies.** After repeated offline
   failures, a user could queue a reply that might overtake the unresolved status
   action during retry. Both the controller capability and atomic enqueue check
   now keep replies gated while any status action remains pending, including a
   paused one. The reply draft remains intact.

The first issue fails in four workflow cases in before.txt (local artifact), covering
team resolve, shared reopen, deletion and acknowledged reply/draft retention.
The paused case initially had a fixture typing error; after correcting that
fixture, paused-before.txt (local artifact) reproduces the actual gating
failure. Both issues pass after the correction. Seven new cases also verify that
missing targets stay retained and uncertain matching-state writes still recover
their original receipts rather than being discarded.

The fix stays inside the existing canonical journal reconciliation and queue
checks. There is no new operation, schema, retry framework or UI flow. Different
status conflicts still require fresh review and an explicit new command. Lost
acknowledgements retain their immutable request and UUID.

## Verification

| Check | Result | Evidence |
| --- | --- | --- |
| Affected client regressions, 51 suites | 1,164 passed; 12 opt-in cases skipped | command (local artifact), summary (local artifact), output (local artifact) |
| Focused cloud-write suite | All 67 passed, including seven review cases | output (local artifact) |
| Real-SDK/DynamoDB comments integration | All 128 passed | output (local artifact) |
| Current native shared-Viewer journey | Passed posting/replies, recovery, offline reopening, Resolve/Reopen and unchanged music | command (local artifact), output (local artifact) |
| Scoped Dart analysis | No issues | output (local artifact) |
| Documentation/whitespace checks | Passed | docs (local artifact), whitespace (local artifact) |

The backend run rechecks actual conditional transactions, resolver races,
personal/team/shared access, Viewer/Editor behavior, revocation and legacy music
write retention. The native journey uses real handlers and DynamoDB fixtures;
it finishes at thread version 3 with no incoming read during the outgoing status
retry. Final counters show seven receipts for seven unique operations, three
threads, five messages and unchanged source music/sharing rows:
counters (local artifact).

The 12 broad-run skips are the existing 11 opt-in live publication/download cases
and older-source compatibility driver. Those were not repeated in this review.
The preceding increment's shared-reading and local export/import/JUCE playback
native journeys remain recorded in [status acceptance](../pro11_cloud_resolve_20261016/README.md);
this review reruns the native shared-Viewer write/status journey against the final
queue fix. Current bundle and older-reader contracts are unchanged.

## Scope and completion

Of 153 checkpoint source/document files, 148 remain unchanged:
scope (local artifact), incremental diff (local artifact). Default cloud flags,
account/member binding, server authority, independent thread progress, queue
recovery, private drafts and original request routes are preserved.

The ordinary macOS debug app was restored without test defines, and the isolated
bridge/DynamoDB services were stopped. No activation or deployment occurred.
This review completes the implemented cloud Resolve/Reopen slice. Cloud editing/
deletion remains next; the rest of PRO-11 and signed-release/physical-device/
deployed multi-account acceptance remain open.
