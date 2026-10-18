# PRO-11 — same-family cloud Frozen comments

Started 2026-10-16, completed 2026-10-17 (Asia/Seoul). Exact branch/base is in
`source-version.json`; this increment preserves the existing dirty feature work.

New shared Frozen creation now packages the current readable source discussion
without allocating a duplicate conversation or making it eligible for historical
import. Existing locally authored Owner Frozen discussions use the existing
first-publication handoff. Production changes stay in three existing helpers;
there is no UI, backend endpoint, public schema or bundle-version change.

## Verification

- Focused family and comments-import suites: **83 passed**, including **8 new cases**.
- Full affected client suite: **1,324 passed**, 12 existing opt-in skips, zero errors,
  56 suites. Exact command/results: `client-command.json`, `client-summary.json`,
  `client.jsonl`. The opt-in Worker/Node journeys did not execute in that run.
- Scoped production/test/native analysis: clean (`analysis.log`).
- Contained native Frozen journey: **passed**, 2 actual publications/PUTs, 3 durable
  comment receipts, 2 threads and 3 messages. First publication/sharing/verified
  download, offline member switching, private composers, retry exactly once and
  native playback all pass. `native-command.json`, `native-exit.json`, `native.log`,
  `native-stats.json`.
- Backend: **199 passed**, zero failures/errors/skips among executed tests. One
  exact historical Editor-sharing rollback replay is unavailable because its
  SHA-256-pinned archive is missing. It is recorded separately, not replaced with
  a newer reader (`backend-unavailable.json`). Family and corrected exact-member
  rollback readers did execute from their verified available archives.
  `backend-command.json`, `backend-executed-command.json`, `backend-summary.json`.
- Ordinary build restoration and owned fixture cleanup: see final record.
- Branch docs freshness passed. Seven broad scoped watches were assessed in
  `documentation-applicability.json`, as permitted by the checker; unrelated docs
  were not edited solely to satisfy broad file-name patterns.

## Implementation and coverage

`shared_cloud_frozen_creation.dart` captures source discussion before file locks,
using the active registered editor or retained account/member cache. It passes an
explicit null discussion into the independent music-copy helper, suppressing stale
working/downloaded sidecars and independent discussion-ID allocation. The candidate
then receives portable discussion with the original document/entity IDs and source
context. Inherited locations are source-member-labeled and unavailable in the new
member. This includes unbound local-history threads without a prior member label.
Source drafts, queues, receipts, recovery data and credentials are excluded. The
candidate is not a local-history source; normal authenticated opening supplies its
canonical discussion. Prepared publication retry bytes and verified import/recovery
remain the established PRO-117 paths.

`owner_cloud_publication.dart` includes comments in member-creation snapshots and
runs its existing finite post-publication handoff for Owner members. The handoff
helper no longer excludes Frozen members. Existing source eligibility, fresh
owner-only import capability, stable IDs, private draft conflict handling and
independent comment-operation failure recovery continue to govern import. New
same-family candidates are ineligible and never reseed the canonical conversation.
Editor creation retains its existing verified-cache acknowledgement route and
never acquires owner historical-import authority.

New focused cases cover actual Owner/Editor Frozen creation from both live and
cached canonical views, a damaged stale project-folder annotation, unchanged
canonical journal/private composer, original identities/anchors/context, no incoming
comment HTTP during publication, source-member labeling of unstaged local history,
portable publication of existing local Frozen history, unavailable bootstrap keeping
music publication successful, idempotent import, and canonical context never being
selected for import. Existing suites retain rendered-audio/permission/receipt recovery,
family preparation, member queue isolation, replies/status/tombstones, team access,
copy/export/version/cache and music-persistence coverage.

Local-only independent copy/compatible-edit semantics remain independent. This
increment concerns same-family **cloud member** creation/publication; it does not
invent a local multi-file discussion merger or deduplicate independently authored
historical documents by text/anchor similarity.

## Native fixture boundaries and rejected attempts

The contained `PRO11_FROZEN_ONLY=true` path in the existing macOS journey exercises
real editor screens, the native audio engine,
production Frozen creation/publication/verified downloader helpers and actual
comment/upload/sharing handlers against DynamoDB Local. The new member's manifest
and content authorization call the real download service. The loopback bridge
stands in for the deployed HTTP gateway and reads checksum-validated bytes from
the existing in-memory object provider; it is not a claim of deployed Worker or
released-binary/device coverage. Synthetic accounts/tokens, dummy AWS credentials,
isolated libraries and mapped HTTPS test origins stay within the existing harness.

The initial Viewer cache remains the earlier synthetic verified-opening fixture;
new Frozen publication and canonical binding are not assigned by hand. The new
journey activates sharing through the real invitation endpoint, creates/uploads/
downloads the member, checks canonical identities/source-pin isolation, switches
members offline with durable pending work and distinct drafts, retries the Frozen
post exactly once, reopens the Original and advances playback.

All failed/interrupted native attempts are retained. Attempt 1 stalled at the
unchanged first screenshot before the new journey and was stopped. Attempt 2
correctly rejected the new fixture's expired manifest: the inherited upload fixture
froze global Python time in 2023. The bridge now aligns that fixture clock with the
device clock without changing production expiry validation. Attempt 3 correctly
rejected Frozen creation from the still-preparing personal group. The final harness
uses the real existing invitation call to activate sharing before shared-member
creation. Attempt 4 reached actual Frozen publication/download and offline switching,
then exposed a harness assertion that read a thread-specific reply composer before
selecting its thread. The final harness opens the original thread before checking
that draft. Attempt 5 stalled in the unchanged earlier Viewer recovery prefix.
The publication-focused attempt 6 stalled at optional PNG capture; attempt 7
subsequently stalled in the older bootstrap/replacement sequence even without
capture. These interrupted runs are not counted as completed native acceptance.

The accepted run isolates first publication plus the exact same extracted Frozen
journey, keeping all its assertions. It passes in 8 test seconds (42.4 seconds
including build), using an owned temporary keep-awake assertion and no optional
PNG capture. Control requests now have a bounded 20-second timeout. The original
full journey still calls the same Frozen helper; its complete Viewer/bootstrap/
replacement/version sequence was not successfully rerun as a single test in this
increment. Earlier full prefix runs and the prior completed native checkpoint are
retained as evidence, with the affected client regressions rerun here.

The source-member Frozen screenshot from attempt 4 was visually inspected; it is
not presented as an image from the accepted run. No production validation or
assertions were relaxed for these harness corrections.

No backend code changed. Earlier actual older-source readers at `34d9fd3d` and
release source `6a22d97d` remain applicable: this increment retains the exact same
metadata-based portable format and root-sidecar omission. They were not rerun here.
Actual released-binary/physical-device compatibility remains an explicit release gate.
Cloud comments remain default-off. No deployment, migration, commit or push.


The first backend run found three unavailable archive inputs. Configuring the
available verified family and corrected member archives allowed those two replays
to execute. The remaining exact `cloud-editor-sharing-2026-10-12` archive
(`2ec09837f50684d149aad5c2ffc198b18f77513729112b313e9bd56ed056301a`) could not be
found. The recorded runner executes the other 199 checks and explicitly reports
that one unavailable gate; the original failed run is retained. No backend test
or protected reader was patched.

All three production helpers and both unit-test files are unchanged after the
1,324-test run started. Subsequent changes concern only the native harness and its
loopback fixture, and the accepted native run uses their final source.
