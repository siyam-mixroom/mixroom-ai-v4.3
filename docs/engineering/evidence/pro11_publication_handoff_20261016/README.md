# PRO-11 first-publication comments handoff — 2026-10-16

## Result and scope

Connects confirmed Original publication and guarded legacy personal/workspace
upload acknowledgement to the existing comments reader, historical import and
canonical outbox. Library manual upload now shares the editor's guarded legacy
acknowledgement instead of separately rewriting association fields.

`project_comments_publication_handoff.dart` captures the publication's account,
session, local identity and cloud destination, then runs outside publication/file
locks. A live local controller adopts the prepared cloud state without replacing
its composers, selected thread, surface, visibility or timeline tool. Current
author drafts transfer privately once; existing cloud drafts win and conflicts
remain in the original file and the existing saved-edits review. Historical author
attribution stays unverified, and existing fresh owner import capability is required.

A closed-library publication drains immediately eligible work once, preserving
existing backoff/paused commands and disposing the finite attempt afterward. No
new background synchronization service is introduced. New editor openings wait
for an in-flight library handoff before choosing local versus canonical storage,
preventing a competing local writer after the history fingerprint freezes.
Pending state includes the remainder of prepared history between acknowledgements.

Before successful staging, an eligible independent local source remains usable
offline after reopening. After staging, normal canonical cache/outbox recovery
applies. Copy/export refuses silently omitting eligible history before staging,
while an untrusted downloaded sidecar never supplies canonical export data.
Confirmed same-owner personal-to-shared association updates retain the open
snapshot and capabilities without incoming reads or reseeding discussion.

Comment failures cannot change successful music publication into failure.
Original annotation files remain the recovery source. Bundle version 2,
portable comments schema 1 and outgoing journal schema 2 remain unchanged.
Optional `localDraftImports` and `localDraftConflicts` are device-only journal
fields and never enter portable discussion.

## Verification

| Check | Result | Evidence |
| --- | --- | --- |
| Affected client suites, one worker | **1,258 passed**, 12 existing opt-in skips; final fixed-source run | `client-command.json`, `client.jsonl`, `test-source.json` |
| Focused handoff/import/portability/legacy acknowledgement checkpoint | 73 passed before the final pending-history status adjustment; covered again by the final full run | `focused-final.txt` |
| Actual DynamoDB Local comments and Owner/Editor publication/sharing | **160 passed** | `backend-command.json`, `backend.txt`, `backend-exit.json` |
| Native macOS actual publication, state preservation, offline bootstrap/restart and playback | **1 focused journey passed**: two actual publications, lost completion receipt, drafts, offline restart/retry, reopen and playback | `native-command.json`, `native.txt`, `native-exit.json` |
| Both unchanged older-source readers and current mixed-version round trips | Passed | `older-readers.txt`, `older-readers/older-source-results.json` |
| Scoped helpers/tests/native analysis | No issues | `analysis-final.txt`, `analysis-final-queue.txt` |
| Large editor/library callers | 197 diagnostics outside changed lines; no changed-line findings | `analysis-callers.txt`, `analysis-callers-scope.json` |
| Engineering documentation freshness | Passed | `docs-freshness.txt` |
| Ordinary macOS debug build / fixture cleanup | Restored without test defines; owned loopback fixtures stopped | `restore-debug-build.txt`, `fixtures-stopped.json` |
| Incremental scope/whitespace | 19 source/doc files; no whitespace findings | `implementation.patch`, `source-scope.json`, `whitespace.json` |

Two broader native checkpoints retain the existing shared Viewer root/reply/status/
own-change/report/copy/export checks. The final focused invocation selects the new
publication journeys with `PRO11_PUBLICATION_ONLY=true`; the default invocation
still includes every earlier journey. It performs actual initialize, audio-bundle PUT,
complete and recovered-status requests through the real backend handlers and
DynamoDB Local. The actual app remains open during first publication; the same
comment controller adopts cloud state and both composers survive. Reopening
retains discussion/drafts and native playback advances the transport.

A second actual publication deliberately makes only comments unavailable. Music
publication still succeeds; offline reopening restores local history and its
draft, another offline comment can be posted locally, and explicit retry imports
both once. The final reopened discussion and account-switch clearing are checked.
The native fixture uses synthetic accounts and a checksum-validating object-store
contract fixture; HTTPS/origin checks in production publication code are unchanged.
The test transport maps only synthetic hosts to loopback.

The new publication acceptance does not manually assign cloud metadata. The earlier
historical-import journey remains separately present in the same native test.
Retained first-publication and offline-recovery captures were visually inspected;
this increment does not change comment layout or surrounding product UI.

Older readers are exactly `34d9fd3d409128054f1d87e4d2ab00d7e965a917`
(pre-comments, `1.4.0+64`) and `6a22d97d71e1afdb01e77c15b1fc64afc97a3de7`
(release source, `1.3.10+61`). Neither production reader was patched. Both reject
the old root-sidecar layout, accept metadata bundles and preserve supported music
edit/save/re-export round trips. Current discussion round trips also pass. These
checks use installed dependencies; they are not signed released-binary execution.

## Boundaries

- Music publication snapshot materialization, version/cache replacement and
  same-family Frozen discussion integration remain subsequent increments.
- No new permission or moderation rule, backend endpoint, dependency, deployment,
  commit, push, bulk migration or production feature activation.
- `CLOUD_PROJECT_COMMENTS_ENABLED` remains false by default on client and backend.
  Test-only injected services enable the isolated acceptance paths.
- Incoming updates remain reopen-only after initial binding. Ordinary music
  publication retains an already open cloud discussion without refreshing it.
- Workspace membership or moderator rights alone cannot import historical text.
  Every actual import is independently owner-authorized by the backend.
- Signed older binaries, physical devices and deployed multi-account/device
  checks remain whole-feature release gates.

## Retained attempts

The initial portability regression run caught an over-broad source guard: it tried
to parse an untrusted downloaded sidecar. Canonical export now ignores that
annotation format failure while preserving its original bytes; filesystem failures
still surface. The existing portability assertions were retained.

Early fixture corrections separate personal/workspace server namespaces and
initialize SharedPreferences for the Owner publication unit test. The first
expanded backend invocation lacked three required protected rollback artifacts;
its log is retained. The final command supplies the existing protected workflow
and exact Editor-sharing archives, with all 160 tests passing.

An initial native run stalled closing the first fixture editor and was stopped.
Its log records incomplete tests even though Flutter returned exit zero; completion
markers are therefore required in `native-exit.json`. Later native checkpoints
pass actual publication, offline bootstrap and playback. One further broad run
failed its legacy-owner fixture byte comparison on music schema version 1 versus
version 6 (`native-legacy-fixture-attempt.txt`); another broad repetition was
stopped. The final focused native entrypoint separates publication acceptance
from that older fixture, preserving all new publication assertions. Production
code and the 1,258 client checks remained unchanged during this test-only selection.

The initial broad client run overlapped the final upload-to-open guard edits and
is retained as `client-source-edit-attempt.jsonl`. It also exposed the transient
empty-queue gap between historical messages; pending state now includes remaining
prepared history. The final full run uses fixed source recorded in
`test-source.json`; no assertions or existing test timeouts were weakened.
`source-verification.json` confirms all production and client-test sources still
match that successful run. Only native test selection was subsequently refactored,
and that final harness passes analysis and focused native acceptance.

Final focused native backend state: **2 publications, 2 bundle PUTs, 4 durable
comment receipts, 3 threads and 4 messages**. Music source rows remain unchanged
after the publication baseline. The ordinary debug app was restored with no test
defines; both owned loopback listeners are stopped.
