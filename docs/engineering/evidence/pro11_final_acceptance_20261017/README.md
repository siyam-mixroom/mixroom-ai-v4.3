# PRO-11 final acceptance — 2026-10-17

Branch: `pro-11-project-comments`, based at
`34d9fd3d409128054f1d87e4d2ab00d7e965a917`, with the existing uncommitted feature work
preserved. This run checks the current implementation against PRO-11, the grand
plan and all 14 freshly rendered Figma comments screens.

**Available automated and isolated native acceptance passes. Release acceptance
is still open.** The deployed service does not yet contain the new comments,
assistance or comment-capture routes. No deployment, feature activation, migration,
paid provider call or private live-project mutation was performed.

## Evidence and outcome

- Figma/current UI comparison (local artifact), fresh screen manifest (local artifact)
  and [C01–C25 matrix](coverage.md).
- Machine-readable summary (local artifact), initial source hashes (local artifact),
  final source delta and check results recorded alongside the logs.
- Current ticket (local artifact), live-route preflight (local artifact),
  deployment comparison (local artifact) and storage preflight (local artifact).

| Check | Result | Evidence |
| --- | --- | --- |
| Broad affected Flutter run, 108 suites | 2,106 passed, 17 opt-in tests skipped, zero failures | `client.jsonl`, `client-exit.json`, `client-command.json` |
| Complete LLM backend regression run | 440 passed | `llm.log`, `llm-exit.json` |
| Actual DynamoDB Local comments authorization/import/lifecycle integrations | 129 passed | `comments-dynamodb.log` |
| App profile/capture/unit checks | 87 passed | `app-unit.log` |
| Backend/resource compatibility contracts | 22 passed | `contracts.log` |
| Final profile/template-policy regressions | 15 passed | `profile-policy-regressions.log` |
| Dedicated visual/UI checks | 50 passed | `ui-visual.log`, `widget-visuals/` |
| Dart service → real local assistance handler | Passed | `assistance-client-handler.log` |
| Native local discussion/export/import/reopen/playback | Passed | `native-local.log` |
| Native phone → landscape layout journey | Passed on macOS host with mobile policy; physical iOS untested | `native-phone-visuals.log`, `native-phone-visuals-exit.json` |
| Native cloud posting/retries/publication/cache replacement/restoration/Frozen | Passed | `native-cloud.log` |
| Native private AI/Apply/Undo/Redo/rollback/translation/profile/capture | Passed | `native-ai.log` |
| Fresh-process offline restoration | Passed, zero assistance and V3 requests | `native-ai-cold.log`, `native-ai-cold-exit.json` |
| Native moderation/explicit deletion/lost receipt/offline/restart | Passed | `native-moderation.log` |
| Two unchanged older-source bundle readers and mixed-version music round trips | Passed | `older-readers/older-source-results.json` |
| Unchanged released-source cloud client against current handler/Worker fixture | Passed | `released-cloud/result.json`, `released-cloud/consumer.log` |
| Both SAM templates | Validate/lint passed | `sam-app.log`, `sam-llm.log` |
| Scoped Dart analysis, 40 files | Zero errors/new diagnostics; 264 existing warnings/infos | `analysis-summary.json` |
| Python parse, docs freshness and diff whitespace | Passed | `python-parse.json`, `docs-freshness.log`, `diff-check.log` |
| Ordinary debug build restored | Passed | `debug-build-exit.json` |

Counts overlap and must not be added. Suite-loading and setup/teardown events
are excluded from the 2,106 count. The 17 opt-in skips are retained in the JSON
report; the relevant native, real-handler and older-source paths were exercised
separately. A first sandboxed LLM run could not bind its loopback socket; the
authorized rerun passes all 440 tests. Failed attempts are retained, not counted
as passes.

## Concrete issue corrected

Review of the author-photo policy found that the comments Lambda could inherit
the general R2 upload credential and read its writer secret. It now overrides
those settings with the existing download-only credential pair. Its S3 read is
restricted to `profile-avatars/users/*`, with no S3 music-object or write grant.
The added contract test fails before that credential correction and passes after
it (`profile-readonly-before.log`). No handler or client runtime code changed in
this acceptance run. The other code changes are the contract assertion and an
opt-in native layout harness.

The previous checkpoint's off-screen auto-translation and 101-author-page fixes
are included in this run's broad, UI, backend and native checks. No unrelated UI
was redesigned or polished.

## What was exercised

The native app uses the real editor, JUCE audio engine, project persistence,
comment controllers/stores/outboxes, shared publication, checksum-valid production
downloader/cache replacement and Frozen/version workflows. It verifies drafts,
historical attribution, exact member locations, offline writes, lost receipts,
retry once, restart and advancing playback. Cloud incoming reads stay reopen-only.
Library/team/personal handoff and permission variants also have cross-layer tests.

AI uses the actual local handler and atomic entitlement/usage implementation with
deterministic OpenAI responses. The native journey checks a different selected
clip, a read-only preview, explicit Apply, compound Undo/Redo, partial-execution
rollback and a held transaction across opening teardown. Private output never
becomes shared comment/chat content. A separate fresh process restores saved
suggestions/translations offline without any new provider/planning request.

Capture goes through the real local handler/validator/repository/compression code,
with an in-memory S3 implementation. Fourteen events have the expected application
and persisted Undo-record joins, with zero fixture delivery failures. Tests cover
consent default-off/revocation, server preference checks, redaction, idempotency,
deletion fencing and alternate broad-capture exclusion. Photo hydration uses
synthetic accounts and an app icon as image bytes. These fixtures do not prove
deployed IAM, R2 signing, S3 conditional operations or an external provider.

## Design acceptance boundaries

Fresh Figma renders cover P01–P08 and T01–T06; their node IDs and hashes are in the
manifest. The comparison keeps reference and native screenshots separate, labels
host/viewport and includes additional translation/profile/AI states. Background
music, tracks and general editor chrome are fixture content, not a pixel-match
target. The confirmed Comments-on rule takes precedence over lingering Type/Usage
mock footers: Comment / All remains visible even in Select mode. Time/access labels
use actual verified facts rather than the sample producer-role text.

Phone/tablet component renders include long Korean/Japanese text and larger text.
Mac-hosted mobile-layout captures do not prove an iOS keyboard, system safe area,
rotation, touch, OS preferences or app suspension. Earlier failed native layout
attempts used incorrect desktop/late theme policy or desktop hover finders; their
logs are kept as harness diagnostics, not product failures or accepted screenshots.

## Live/release gates

1. Review a scoped, processed deployment change set, then deploy additive backend
   support before enabling the client feature. Read-only inspection finds all
   existing 114 app and 5 LLM routes retained, no existing table key/index/name
   changes and no author resource-type changes. The dirty app template also adds
   separate ProducerTraining resources; do not deploy unrelated work blindly.
   SAM-expanded generated resource differences are not deletion candidates.
2. With fresh verified QA accounts, run actual two-user personal/team/shared
   Owner/Editor/Viewer journeys against the deployed new contracts, including
   network loss, revocation and reopen-only incoming updates. The current live
   service has none of the four required new routes. Isolated two-account handler
   coverage is not a substitute for this deployment check.
3. Verify configured OpenAI, native token refresh, signed photo reads and actual
   encrypted storage conditional-write/deletion behavior. Read-only inspection
   confirms telemetry-bucket versioning is disabled, consistent with the current
   deletion algorithm; no live objects were read or written.
4. Run physical phone/tablet keyboard, safe-area, touch, rotation, preferences and
   suspension/reconnect journeys. An existing Mixroom install was detected on the
   connected iPad and was left untouched.
5. Exercise actual supported released binaries. Unchanged source readers passed
   at `34d9fd3d409128054f1d87e4d2ab00d7e965a917` (1.4.0+64) and
   `6a22d97d71e1afdb01e77c15b1fc64afc97a3de7` (1.3.10+61), using current installed
   dependencies. This is source compatibility, not released-binary execution.

Automatic approval rejected an optional profile-only check using a retained login
because its account ownership could not be verified. That command never ran; the
saved session remained unused. No workaround or live login/refresh was attempted.

## Cleanup

All owned loopback bridges and the in-memory DynamoDB process are stopped. Five
synthetic tables remained before database shutdown; they were in-memory only and
were released with that process. No cloud resources were created. The ordinary
debug build and final analysis/docs checks are recorded in their result files.
No commit, push, deployment, Linear update or feature-flag activation was performed.
