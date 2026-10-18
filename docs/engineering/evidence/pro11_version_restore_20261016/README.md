# PRO-11 — comments in Restore Copy

Date: 2026-10-16. Exact branch/source baseline: `source-version.json`.

Restore Copy now restores historical music with the current readable discussion
as an independent project. Production changes are confined to
`ProjectVersionStore.restoreVersionAsCopy` and its existing library caller.
The restored document/entities receive fresh IDs and historical attribution through
the existing portable-copy helper. Source music, version history, canonical comments,
pending operations/retry metadata and both private composers remain untouched.

## Verification

| Check | Result | Evidence |
| --- | --- | --- |
| Reproduce original omission | Failed before implementation: restored discussion missing | `before.log` |
| Focused restore/version tests | **24 passed**: 23 new cases plus existing version test | `focused.log` |
| Complete affected client regressions | **1,316 passed**, 12 existing opt-in skips, zero failures, 56 suites | `client-command.json`, `client-summary.json`, `client.jsonl` |
| Core helper/tests/native analysis | Clean | `analysis.log` |
| Library caller analysis | Five existing infos, zero changed-line findings | `analysis-library.log`, `analysis-library-scope.json` |
| Native complete journey | **Passed**, 3 publications/PUTs and 19 durable comment receipts; restored copy/source reopening/retry/playback verified | `native-command.json`, `native-exit.json`, `native.log` |
| Backend comments/publication/sharing regressions | **160 passed**, real DynamoDB Local | `backend-command.json`, `backend-exit.json`, `backend.log` |
| Documentation | Branch freshness passed; unrelated scoped watch matches assessed explicitly | `docs-freshness.log`, `docs-freshness-scope.log`, `documentation-applicability.json` |
| Final source/scope, whitespace, build and fixture cleanup | See final record | `source-verification.json`, `final-verification.json` |

The 12 opt-in client journeys retain their existing skip gates. No claim is made
that those ran. Older-source compatibility evidence from the unchanged bundle
packaging increment remains applicable; no exporter, bundle/schema, public wire
format or backend endpoint change is introduced here.

## Implementation and focused coverage

- Local discussion is captured under the same project lock used by comment/music
  writes. Cloud callers capture only retained authorized data, before acquiring
  that lock, through the existing account/session/binding/incomplete-history guard.
- JSON music versions and legacy bundle versions converge on one independent-copy
  boundary. Legacy bundles use the existing music-only update helper inside a
  fresh reserved destination, so stale/missing/damaged/unsupported bundled comments
  cannot resurrect old text or replace today's discussion.
- Valid current roots, replies, resolution, tombstones, Korean text and audio/MIDI/
  timeline anchors/context survive. Origin references and historical authorship
  follow existing copy behavior. Private drafts, recovery files, credentials,
  device state and cloud/family ownership stay with the source.
- Legacy clip IDs normalize in the historical/source namespace before assigning
  a fresh restored project ID. The focused tests caught and corrected a fresh-ID
  namespace mismatch in the initial implementation. Original source IDs/files are
  unchanged; removed clips use existing unavailable-location handling.
- Readable local annotation corruption/unsupported schema/unreviewed recovery keeps
  the existing explicit copy guard. Failures/cancellation remove the partial copy
  and preserve original bytes. Cloud annotations never fall back to an untrusted
  working sidecar, including absent account authority.
- Music-only restoration still works for projects without annotations and when
  today's project JSON is missing/damaged. The latter regression was detected
  during implementation (`damaged-current-before.log`) and corrected. Without a
  readable source association, annotations remain in the source; the recovered
  music copy receives no inferred cloud discussion. Filesystem errors still surface.
- Comment-only work neither changes music snapshot bytes nor creates a new music
  version. Personal, workspace and shared-owner tests retain a fetched view, real
  pending outbox operation, retry metadata and both private composers; restoration
  sends no comment requests and changes no canonical bytes. Account replacement
  invalidates the captured operation rather than creating another copy.

## Native acceptance and fixture boundaries

The existing full macOS journey retains its earlier Viewer CRUD/status, lost
receipts, recovery, portability, historical import, real publication and verified
music-cache replacement checks. Its new tail creates a music version on an actually
published project, posts another comment offline after that version, retains both
private source composers and closes the editor. It restores through the production
version-store helper using the same retained-cloud snapshot helper as the library.
It opens the independent copy in the real editor, checks complete current history,
fresh discussion identity, imported attribution, excluded private inputs and native
playback. It reopens the source offline with its pending comment/drafts, explicitly
retries once, and confirms a second retry creates no duplicate receipt.

The actual library button wiring was code-reviewed; this native journey invokes
its production helper sequence directly and opens the resulting project. It does
not claim an automated library version-sheet button tap. Music gateway fixture
boundaries from cache replacement remain unchanged: checksum-valid synthetic
manifest/content over isolated loopback; publication/comment requests use real
handlers, DynamoDB Local and synthetic object-store fixtures. No deployed services,
real accounts, user library, feature activation or UI redesign.

An initial native run stalled before reaching restoration, in the unchanged earlier
journal-recovery journey. A stale owned `Test finished` process from the prior
acceptance run was also present. The incomplete run was stopped, its log/counters
retained as `native-attempt-1*`, and only owned app/handler fixtures were reset for
a fresh complete rerun. Assertions and product code were unchanged. The clean full rerun passed. This records
observed fixture state; it does not establish the stale process as the cause.

## Completion boundary

This increment completes comments handling for the existing restore-as-copy
workflow. Same-family Frozen integration remains the next lifecycle increment;
moderation UI follows it. AI, translation, profiles, ingestion and released-binary/
physical-device acceptance remain separate work. Cloud comments stay default-off;
no deployment, bulk migration, backend service or synchronization layer is added.

The two new native captures were visually inspected. Final verification confirms
all other pre-existing files are unchanged, no implementation/test source changed
after the complete client/final native runs began, zero added-line whitespace
findings, ordinary debug restoration and stopped owned fixture ports.
