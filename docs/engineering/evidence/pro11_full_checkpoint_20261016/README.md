# PRO-11 implemented-feature checkpoint — 2026-10-16

Tested the implemented local comments, backend operations and cloud read/root-post
foundation, plus adjacent music publication, sharing, cache, bundle and download
paths. This checkpoint does not mark the remaining ticket milestones complete.

## Findings and correction

The broad regression run found a real packaging regression: unconditional legacy
clip-ID normalization changed exported music JSON even without a discussion.
Owner/Editor/Frozen publication then compared that changed snapshot with unchanged
source music and reported local changes, which could cause another Auto upload.
Eleven existing publication/Frozen checks failed. Those eleven checks passed with the
pre-comments `ProjectManager` in an isolated temporary source copy.

`ProjectBundle` now derives legacy IDs only when it actually ships a portable
comments sidecar. Ordinary music snapshots preserve their fingerprint. A new test
reproduces the failure before this fix; a companion test verifies that an export
with comments still carries the correct derived clip target. Source music bytes
remain unchanged. See before (local artifact),
baseline comparison (local artifact) and
scoped change (local artifact).

Three pre-existing download tests assumed disabled Viewer/Editor defaults. The
isolated pre-comments comparison reproduced all three. Their test constructors
now set the disabled flags explicitly, retaining their original assertions and
leaving production defaults unchanged.

One broad-run Recent-history UI check timed out waiting for its Browse row. The
first run passed it; the final complete run with concurrency two passed it too.
No history/browser production code was changed. Both attempts remain recorded.

## Results

| Check | Result | Evidence |
| --- | --- | --- |
| Broad client regression: 50 suites | 1,100 passed; 11 opt-in journeys executed separately below | command (local artifact), machine summary (local artifact), full output (local artifact) |
| Real client/backend/Worker journeys | All 11 passed; 1,111 unique client cases passed across both commands | journeys (local artifact) |
| Real SDK/DynamoDB integration | 210 passed, including all 125 comments cases; two historical archive checks blocked | initial 212-case run (local artifact), five configured archive reruns (local artifact) |
| Full backend unit discovery | 874 passed; one previously documented billing failure, 875 total | backend units (local artifact) |
| Comments/API/IAM and rollout contracts | 21 passed | contracts (local artifact) |
| Actual Workers runtime/gateway tests | 21 passed | Worker tests (local artifact) |
| Native macOS/JUCE editor | All three workflows passed, including both recovery dialogs | native acceptance (local artifact) |
| Comments implementation and test analysis | No issues | analysis (local artifact) |
| Project manager, editor, timeline analysis | No errors; 255 inherited diagnostics; none on changed lines | analysis (local artifact), scope check (local artifact) |
| SAM/IAM template lint and Python 3.12 syntax | Passed | SAM (local artifact), Python (local artifact) |
| Ordinary debug app | Built successfully with normal default-off feature configuration | build (local artifact) |

The 11 opt-in journeys exercise actual handlers and the local Worker runtime:
Owner/Editor publication, automatic unchanged checkpoints, Viewer delivery,
Editor-to-Viewer downgrade, access refresh/removal, exact Frozen members,
compatible/missing renders, cache update and revoked access. They use synthetic
fixtures and loopback DynamoDB; no production deployment or account operation.

The initial DynamoDB run omitted historical archive environment variables. Five
checks passed after providing the existing verified artifacts. The exact archives
required by the two older tests below are unavailable; those checks remain blocked:

- `test_cloud_access_dynamodb.AccessManagementDynamoDBTests.test_previous_protected_backend_preserves_removed_reinvited_and_receipted_records`
- `test_cloud_sharing_dynamodb.CloudSharingDynamoDBTests.test_previous_protected_backend_retains_invites_pending_events_and_uploads`

The unrelated backend failure remains
`test_api_billing.ApiBillingTests.test_toss_same_plan_legacy_one_time_renewal_starts_billing_checkout`
(expected 200, actual 404). Its independently reproduced pre-comments baseline is
recorded in the earlier [backend acceptance](../pro11_backend_create_read_20261016/README.md).

## Native and visual checks

The posting workflow uses the real editor/JUCE, actual HTTP, backend handlers,
synthetic signed fixture sessions and DynamoDB transactions. It verifies a clip
root, lost acknowledgement/reopen, timeline root posted/reopened offline, resume
without an incoming read, and both corrupted-cache/journal restores through the
actual help dialog. Recovery retains own posts and restarts eligible delivery.
Final reopening sees all three roots. Account switching clears the visible view.
Local music, downloaded sidecar bytes and backend source/sharing rows are unchanged.

Native counters (local artifact): four reopen GETs, six POST attempts
using three stable operation IDs, exactly three threads and three receipts, with
source rows unchanged. Both isolated servers were stopped after testing.

The other native workflows verify shared reading/reopen-only refresh/cache failure
and signed-out offline local posting/reply/resolve/reopen, AI draft restoration,
clip movement and original context. The local visual-audit mode also captures
settings, pins, tool menu, thread/replies, list, profile preview and message actions.

Fresh screenshots were compared with the retained Figma exports:

- Phone thread/composer/list at 1:1 crop scale (local artifact)
- Landscape panel at 1:1 crop scale (local artifact)
- Native full-editor list (local artifact)
- Native full-editor tool menu (local artifact)
- Read-cache recovery (local artifact),
  outgoing-journal recovery (local artifact)

Reviewed actual images for alignment, pointer/pin attachment, menu placement,
card/list insets, status text, long Korean text and enlarged Japanese controls.
No additional UI change was needed. Native screenshots use a one-clip audio-ready
fixture without waveform peaks; phone screenshots are production widget renders.
Location/time/reply metadata follows the accepted plan, and existing editor chrome
is retained. Planned AI/translation/report controls and final complete-ticket
Figma/device acceptance remain outstanding. Physical iPhone/iPad keyboards and
deployed multi-user/two-device behavior were not executed here.

## Scope and reproduction

Production changes are confined to the packaging guard in `project_manager.dart`.
Added two portability regressions and native recovery steps; made three disabled
download-test flag assumptions explicit. UI, timeline, editor, backend, permissions,
feature flags and dependencies remain unchanged. Final source/artifact hashes are
in results.json (local artifact). Full branch docs freshness uses the actual current
working changes, including documentation updated during preceding increments.

The [prior posting acceptance](../pro11_cloud_post_20261016/README.md) records SDK,
loopback bridge and native commands. This run uses the same SDK/runtime and ports
49363/49364, enables `PRO11_VISUAL_AUDIT=true`, and runs the broader client list in
`client-final-command.json`. For the opt-in journeys, also provide:

```sh
CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:49363
DOWNLOAD_TEST_PYTHON=/private/tmp/pro117-gap-release-20261014/tooling/bin/python
DOWNLOAD_TEST_NODE=/Users/freedom764/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/bin/node
```

Run the three `*_cloud_download_journey_test.dart` suites with these variables in
the environment. Keep unit stubs separate from the real-SDK integration process.
