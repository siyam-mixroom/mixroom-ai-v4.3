# PRO-11 cloud Resolve/Reopen — 2026-10-16

Cloud Resolve/Reopen now uses the existing thread controls, canonical device
journal and backend `set_resolved` operation. Personal owners, authorized team
members and shared Viewers/Editors can change discussion status independently of
music edit permission. Cloud comments remain default-off; no deployment occurred.

## Behavior and safeguards

- A status action is saved atomically before HTTP. It retains its original UUID,
  expected server thread version, desired state and opened request route through
  retries/restarts. A new unsynced root is known to start at server version 1.
- Resolve/Reopen waits for all earlier writes to its thread, including root and
  reply creation. Independent threads can continue. A thread has at most one
  pending status action; another toggle and new replies wait for its completion.
- Pending status is a view overlay with a private local timestamp, separate from
  acknowledged metadata. Pausing a rejected action removes the optimistic display
  state. The original server base remains available without a new incoming read.
- Status receipts contain one thread entry. The client validates the command,
  document, identity, version and immutable anchor/context before acknowledging it.
  Merging retains fetched/own replies and newer reopened/deleted server state.
- Lost acknowledgements retry the exact request. Confirmed version conflicts stay
  saved with a reopen/review notice and are not blindly retried. After reopening,
  an explicit action on a newer displayed thread version replaces the rejected
  command with a new UUID. No uncertain request is rewritten.
- Resolution requires both the explicit server capability/operation and the
  client feature switch. Older caches without a retained resolution capability
  need a fresh authorized read before offline use. Actual cloud writes always
  recheck server access. Account changes reject late acknowledgements.
- Main/reply drafts remain intact. Incoming comments still refresh only on project
  reopening; outgoing retries introduce no GET or music save.

Private journal v2 and portable comments schema v1 remain unchanged. The journal
adds a typed status command and private `queuedAtUtc`; member read caches add an
optional `canResolveComments` field. There is no new endpoint, replacement cloud
document, migration, bundle change or permission system.

## Verification

| Check | Result | Evidence |
| --- | --- | --- |
| Affected client regressions, 51 suites | 1,157 passed; 12 opt-in cases skipped | command (local artifact), summary (local artifact), output (local artifact) |
| Cloud write cases | All 60 passed, including 18 added cases | focused output (local artifact) |
| Real-SDK/DynamoDB comments integration | All 128 passed | output (local artifact) |
| Native shared-Viewer posting/status and shared-reading journeys | Both passed | command (local artifact), output (local artifact) |
| Native local export/import/reopen/playback | Passed in isolated retry | command (local artifact), output (local artifact) |
| Scoped Dart analysis | No issues | output (local artifact) |
| Docs freshness and whitespace | Passed | docs (local artifact), whitespace (local artifact) |

Focused cases cover offline root → multiple replies → resolve ordering; frozen
requests after restart; lost status receipts with newer reopened/deleted state;
explicit conflict review; composer retention and filesystem failure; missing
cached capability; sparse receipts beside fetched replies; personal/workspace/
Viewer/Editor routes; cross-member history boundaries; account switching;
independently gated status support; and invalid requests/acknowledgements.

Backend integration exercises actual authorization and DynamoDB transactions,
including resolver races, reply/status races, revocation, link access, team
isolation and legacy personal/workspace music-write retention. Backend production
code is unchanged.

The native shared-Viewer journey taps the existing Resolve/Reopen controls,
recovers a lost resolve receipt, reopens offline across closing/reopening, then
resumes outgoing work without an incoming GET. Final thread version is 3. Real
handler counters show 7 receipts for 7 unique operations, 3 threads and 5 messages;
source music/sharing rows are unchanged: counters (local artifact).

The combined native command completed both cloud journeys, then Flutter failed to
establish the debug connection for the local app launch, before its test ran.
That failed launch remains in the output. The isolated local retry passed without
code changes: one admitted clip, transport 2.2 → 3.070748 seconds and 75 additional
audio callbacks. All three native workflows therefore pass across those runs.

Native captures were inspected: resolve action (local artifact),
resolved (local artifact), offline reopen (local artifact),
acknowledged reopen (local artifact). The existing resolve glyph and card
geometry are reused, with no layout redesign. Local comments, bundle persistence,
sharing/publication and permissions regressions pass. Eleven live publication/
download cases and the opt-in older-source compatibility driver were not rerun
in this broad command. Bundle/older-reader evidence remains in the
[preceding packaging review](../pro11_bundle_compat_review_20261016/README.md).

## Scope and remaining work

The incremental diff (local artifact) changes seven production files,
three test/fixture files and four engineering documents. Of 153 checkpoint
source/document files, 139 are unchanged: scope and hashes (local artifact). Music editor,
timeline, exporter/importer, backend production/API/IAM, configuration and
dependencies are unchanged by this increment.

Both isolated services were stopped after recording counters. The ordinary macOS
debug app is restored without test defines: build (local artifact).

Next is cloud editing/deletion through the same operation path. Historical import,
complete cloud discussion materialization, AI assistance, translation, profile
integration, capture/ingestion and final release acceptance remain open. Signed
released binaries, physical iPhone/iPad and deployed multi-account/two-device
journeys remain explicit release gates; this increment does not complete PRO-11.
