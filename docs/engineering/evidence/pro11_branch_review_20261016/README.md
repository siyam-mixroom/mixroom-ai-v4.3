# PRO-11 branch review — 2026-10-16

Reviewed the implemented comments work on `pro-11-project-comments`, based on
`34d9fd3d409128054f1d87e4d2ab00d7e965a917`. This reviews the existing working tree;
it does not implement the next milestone or claim the full ticket is complete.

## Findings and changes

One production wiring gap was corrected. Editors opened directly into cloud
comments did not register with the finite publication handoff helper. Following
personal-to-shared preparation, their active controller could retain its previous
target, forcing a reopen for portable export and causing unnecessary headless
work. Both local and cloud editor openings now share the existing registration
and the same disposal/project/session guards. Confirmed conversion retains the
same canonical document, open view and cached capabilities without an incoming
read or historical reseed. The functional association test covers both a locally
adopted controller and a reopened cloud controller. No new background service,
permission, wire format, queue format, feature flag or UI layout was added.

The older native owner-history fixture also restored a pre-open music snapshot
when adding its cloud binding. The actual editor migrates and saves legacy music,
so that fixture could compare schema 1 against the normal saved schema 6. It now
reads the current saved music before adding its fixture association. The strict
music byte-equality assertion remains in place and passes in the complete native
journey. Earlier failed attempts remain in the publication-handoff evidence;
this successful broad run supersedes that fixture limitation.

No other critical correctness issue was found in the reviewed implemented scope.

## Review coverage

- Local schema validation, atomic persistence, explicit recovery, drafts and
  separation from music writes.
- Clip/timeline anchors, legacy identity handling, original creation context,
  clip following and unavailable locations in independent/compatible copies.
- Backend personal/team/shared authorization, actual-member checks, own-message
  changes, moderation boundaries, tombstones, immutable operation receipts,
  concurrent changes and bounded parent/account cleanup.
- Account/session-bound caches, reopen-only incoming snapshots, durable outgoing
  operations, backoff, dependencies, historical imports and first-publication
  source freezing, draft transfer, restart and account/project changes.
- Portable discussion packaging, missing/corrupt/unsupported annotations,
  device-data exclusion, independent identities and destination preservation.
- Publication, library/editor uploads, sharing and existing music-write policy.
- Current native comment card/composer captures visually checked against the
  retained Figma tablet thread reference. No unrelated UI changes were made.

## Verification

- `focused.txt`: **122 passed** across historical import/handoff, canonical
  portability and Owner publication.
- `client-command.json`, `client-summary.json`, `client.jsonl`: **1,259 passed**,
  12 existing opt-in skips, no failures, 54 affected client suites; completed.
- `backend-command.json`, `backend-exit.json`, `backend.txt`: **160 passed** using
  actual DynamoDB Local and real comments/Owner/Editor/sharing handlers.
- `native-command.json`, `native-exit.json`, `native.txt`: **complete native macOS
  journey passed**, default broad entrypoint (`publication_only: false`). This
  includes shared Viewer root/reply/status/own-change/report workflows, offline
  recovery, copy/bundle import, owner history, two actual publications, lost
  completion acknowledgement, private drafts, reopen, initial offline bootstrap
  and advancing native playback. Assertions do not manually assign publication
  metadata in the two actual publication journeys.
- `native-fixture-final.json`: 2 publications, 2 bundle PUTs, 17 durable comment
  receipts; backend music source rows remain unchanged after publication baseline.
- `analysis.txt`: helpers/test/native harness clean. `analysis-editor.txt` has 192
  existing diagnostics; `analysis-editor-scope.json` finds none on changed lines.
- `docs-freshness.txt`: passed. `restore-debug-build.txt`: ordinary debug app
  rebuilt with no acceptance defines. Owned loopback fixtures were stopped.
- `implementation.patch`, source hashes and final verification record the review
  scope and distinguish documentation edits from tested production source.

The prior unchanged older-source checks remain applicable: actual unpatched
readers at `34d9fd3d409128054f1d87e4d2ab00d7e965a917` and
`6a22d97d71e1afdb01e77c15b1fc64afc97a3de7` reject root-sidecar bundles, accept
metadata bundles, and preserve supported mixed-version music round trips.
See [publication handoff evidence](../pro11_publication_handoff_20261016/README.md).
This review changes no bundle reader/exporter code and does not claim those source
checks are signed released-binary execution.

## Remaining scope

Publication snapshot/version/cache replacement and same-family Frozen canonical
discussion materialization, moderation UI, Ask AI, translation, profile completion
and consent-aware ingestion remain planned increments. Whole-feature physical
device, signed older-binary and deployed multi-account acceptance remain release
gates. Cloud comments stay default-off; no deployment, activation, commit or push.
