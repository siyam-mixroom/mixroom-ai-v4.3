# PRO-11 cloud discussion export/independent-copy acceptance — 2026-10-16

Implemented on `pro-11-project-comments` at HEAD
`34d9fd3d409128054f1d87e4d2ab00d7e965a917`, preserving the existing uncommitted work.
Cloud comments remain default off. No deployment, commit or push occurred.

## Implemented boundary

User-initiated file exports and independent copies accept an explicit
`ProjectCommentsPortableSnapshot`. It freezes the already readable document,
source identity and current-session check. Export/copy checks the source/session
before preparation and before returning; a late failure removes its owned result.
The existing exporter still writes optional `meta.json.projectComments` in bundle
version 2, portable schema 1. It does not add a root sidecar.

The active editor can capture its currently readable view after an in-flight
local write settles. Library operations read only the current account/member's
retained authorized cache and merge canonical own pending/acknowledged work using
the existing outbox overlay. Reading does not refresh incoming comments, send
queued commands, repair files or create an empty cache. Missing verified history
is an explicit empty snapshot, so an untrusted downloaded sidecar is not selected
as fallback. Damaged/recovery-limited state fails visibly rather than omitting
known discussion. The caller retains its operation through the whole copy/export.

The snapshot includes durable posted work and view state, including queued roots,
replies and active edits. Private drafts, queue payloads, receipts, retry metadata,
credentials, cache locators and recovery files are excluded. JSON transformation
and encoding run in a worker. Canonical discussion, source project and audio are
not modified by materialization.

Independent copies/imports allocate fresh document/thread/message IDs with origin
references and historical author/resolver attribution. Copies cannot write back
to the source. Cross-member history remains readable but carries optional
`locationUnavailable` when that member's geometry is absent. Rendered-copy clip
anchors are likewise unpinned without an established exact source mapping. Original
anchors and creation facts are preserved; coincidentally retained clip IDs are
not treated as a mapping.

Editor/library exports, ordinary/owner-conflict independent copies, explicit
Keep Both and device-draft recovery copy paths use the same boundary. Existing
publication/Auto, cache replacement, music-version and same-family Frozen creation
paths do not acquire canonical snapshots implicitly. Those integrations and
historical cloud seeding remain subsequent increments. No new endpoint, storage
system, incoming refresh policy or UI layout was introduced.

## Results

| Check | Result | Evidence |
| --- | --- | --- |
| Affected client regressions, 53 suites | **1,209 passed**, 12 existing opt-in skips, zero errors | `client-command.json`, `client.jsonl`, `client-summary.json` |
| Cloud/local portability + DAW copy | **53 passed** | `focused-final.txt` |
| New cloud portability cases | **16 passed**, included above | `test/project_comments_cloud_portability_test.dart` |
| Existing focused read/copy/Frozen contracts before new cases | **62 passed** | `existing-focused.txt` |
| Actual macOS shared-Viewer journey | **1 passed**, including export/import/copy/reopen | `native-command.json`, `native.txt` |
| Both unchanged older-source readers + current mixed-version round trips | Passed | `older-readers.txt`, `older-readers/older-source-results.json` |
| Scoped helper/test analysis | No issues | `analysis.txt` |
| Large editor/library/manager analysis | 198 inherited diagnostics; none on modified lines | `analysis-ui.txt`, `analysis-ui-scope.json` |
| Whitespace and documentation | Passed | `whitespace.json`, `docs-freshness.txt` |
| Normal macOS debug build without test service defines | Built successfully | `restore-debug-build.txt` |

The broad set covers comments, local/cloud copies, bundles/import/update, cache
and persistence, sharing/access, Frozen contracts and Owner/Editor/Auto publication.
The 12 opt-in skips retain their existing gates; the older-source compatibility
check is executed separately here. Backend production files are unchanged, so the
preceding 128 real DynamoDB contracts were not repeated. The fresh native journey
uses the actual backend handlers and DynamoDB Local fixture.

New tests exercise personal/workspace/shared Viewer/Editor snapshots, untrusted
sidecar suppression, missing bindings, account separation, pending roots/replies/
edits, resolved/edited/deleted history, private-data exclusion, damaged cache and
journal preservation, source/session changes, cleanup after a late failure, legacy
missing/duplicate clip IDs, cross-member geometry and rendered-copy unavailability.
Original project and journal bytes remain unchanged in the relevant assertions.

## Native and visual evidence

The real macOS editor opens the shared Viewer fixture with three threads and five
messages. It captures its readable snapshot, exports/imports it and creates an
independent copy through the existing DAW copy helper. Both destinations have new
discussion identities, historical attribution, no private comment state and no
cloud associations. Their audio bytes match the source. They reopen in the actual
editor with the native audio clip admitted and comments visible:

- `native-cloud-bundle-imported.png`
- `native-cloud-independent-copy.png`

Both images were inspected: existing cards, pins, typography, panels and editor
controls remain consistent. The detached projects use their normal editable local
UI. This increment adds no comment screen or layout requiring a new Figma design.
The native assertions confirm zero GET/POST calls during materialization and
retained original music, downloaded sidecar and canonical journal bytes.
The complete journey also reruns creation/replies, status changes, lost receipts,
offline reopening, editing/deletion and report cancellation, finishing with 11
durable backend receipts and unchanged source rows.

These are native macOS fixture checks, not physical phone/tablet, deployed
multi-account/two-device or signed released-binary acceptance. The older readers
are unmodified production sources at `34d9fd3d409128054f1d87e4d2ab00d7e965a917`
(version 1.4.0+64) and `6a22d97d71e1afdb01e77c15b1fc64afc97a3de7`
(version 1.3.10+61). The driver records source hashes, old root-sidecar rejection,
metadata acceptance and music edit/save/re-export round trips for new/legacy
projects. It does not execute installed released binaries.

## Attempts, cleanup and scope

`native-compile-attempt.txt` retains the initial compile attempt that caught a
nullable promotion error in the final copy guard. That guard now uses a final
local snapshot; scoped analysis, native acceptance and all regressions pass.
The first cloud test run also caught a non-UUID message ID in the test fixture;
that fixture was corrected before the final run. No production test was weakened.
The initial older-reader command was interrupted during loading and was then run
to completion. Verification logs are retained. The interrupted native fixture
servers were confirmed stopped; the normal debug build has been restored.

`source-before.json` compares 159 existing files with `source-after.json`:
16 existing files changed, 143 unchanged, and two files were added (one small
cached-snapshot helper and its test suite). The total change is ten production
files, three tests and five engineering documents/manifest files. Exact paths,
versions and the incremental patch are in `source-scope.json` and
`implementation.patch`. Backend, feature flags, public cloud contracts, publication,
version and same-family Frozen production helpers retain their prior hashes.
Unrelated editor layout and audio implementation are unchanged.
