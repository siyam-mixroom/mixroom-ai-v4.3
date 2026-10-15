# Sharing workflow audit — October 15, 2026

## Result and scope

All 28 workflow categories from the pre-code inventory were traced to production boundaries and regression coverage. The [matrix](workflow-matrix.md) records each category, source paths, representative suites and limits. This is a workflow-focused audit with concrete executed evidence; it is not a guarantee of every possible event ordering or device/OS condition.

Two additional production defects were reproduced and corrected locally (W01/W02). Current source passes the affected automated suites and one complete macOS Owner publication journey. No deployment, live account/content change, email send, remote push or PR was performed. Production sending/configuration and repository feature defaults were left unchanged. The normal real-account macOS build was restored successfully.

## W01 — Older cloud Originals could not be prepared for sharing

The real app's Prepare action supplied an explicit family inventory, including an empty inventory for an Original with no Frozen mixes. Existing legacy cloud records legitimately lack `member_kind`. The existing upload context already accepts that representation as Original, but the later inventory guard required an explicit `original` value and returned `OWNER_REQUIRED` to the actual Owner.

Correction: use the existing absent-field Original default at that same guard, after source/Owner/scope validation. Explicit invalid kinds, Frozen source restrictions, accounting readiness, fixed bases and authentication remain unchanged. No migration or automatic grouping is introduced. Source attachment still occurs only at successful publication.

New HTTP and actual DynamoDB regressions both failed before the correction and pass afterward. They verify that preparation does not stamp the old source, completion records revision 5/Original, the group remains owner-only preparing, the Owner retains one slot, the reservation closes and disabled status still returns the winning receipt. The complete native journey now prepares that same older representation successfully.

**The backend correction is local and has not been deployed.** The existing live backend still needs the reviewed package before this particular older-source preparation case is corrected there. Other previously deployed behavior/configuration was not changed by this audit.

## W02 — Recent briefly displayed a false empty state

The restored normal app could show the empty-history message after local enumeration finished but before the first serialized history read returned. Recent now keeps its existing loading state until that read succeeds or fails, resets the loaded state on account changes, and exposes a library error rather than waiting indefinitely. Existing rows stay visible during later refreshes. No sync, history format, scheduler or permission behavior changes.

A regression deliberately holds the history lock while Browse has loaded, verifies that Recent shows loading rather than false emptiness, then releases the lock and verifies the correct project. It failed before the correction and passes afterward. The adjacent navigation test now waits for the authoritative history result before asserting its empty-list state; the initial adjacent-suite run exposed that outdated immediate-render assumption.

## Executed checks

| Check | Executed result |
| --- | --- |
| Affected app workflows, 63 suites | 1,167 passed; 11 integration cases initially skipped because the local endpoint was not set |
| Those real Dart/Worker/DynamoDB delivery cases | All 11 subsequently executed and passed, zero skips; aggregate reported app count 1,179 including the new W02 regression |
| Recent/Projects follow-up | 114 passed across three affected suites after W02, overlapping the app total except the new case |
| Focused backend | 350 passed after W01, including the new regression |
| Actual DynamoDB Local | 199 passed, zero executed-case skips; two historical artifact-dependent replays explicitly blocked below |
| S3/R2 SDK contracts | Two passed |
| Worker | 21 passed, including real link reauthorization and fixture cleanup |
| Runner cleanup/error/signal contracts | Four passed; synthetic host tests, not audio evidence |
| Rollout/infrastructure contracts | Ten passed |
| Newly packaged protected backend source replay | Four passed, overlapping the DynamoDB cases; not four additional unique cases |
| Wider App API | 839 executed: 838 passed, one inherited Toss billing failure |
| Production layout rerender | 21 passed, overlapping the app run; Japanese font-specific rerender four passed, also overlapping |
| Analysis | Affected sources and native harness freshly analyzed: 193 inherited findings, zero additional findings and zero errors; comparison ignores line-number movement. |
| Whitespace | Passed |

The inherited wider-suite failure is `test_toss_same_plan_legacy_one_time_renewal_starts_billing_checkout`, returning 404 instead of the existing expected 200. No new backend failure remains after W01. No API/schema/infrastructure definition was changed; earlier SAM/OpenAPI evidence remains scoped to its matching source, including its previously recorded findings.

The Worker command was initially run without its required local endpoint; two fixture prerequisites failed. The complete rerun with DynamoDB Local configured passed all 21 cases. Do not count the first command as a successful run. Raw unsuccessful and successful logs remain in the private operation directory.

## Complete native Owner journey

The final isolated macOS run passed the test and framework cleanup, produced `completed: true`, and the runner recorded `native_exit: 0` and `ordinary_build_exit: 0`. See [safe native result](native-result.json).

It exercised production UI/services for legacy Original preparation, Viewer invitation, verified download/opening, manual publication, same-cache recipient update, Auto exit publication, editable independent copy with source preservation, server disable/restore, edits during upload, uncertain completion followed by receipt recovery without another PUT, and preservation of losing stale-base work. Six publications produced revisions 5 through 10; recipient cache identity remained stable.

Real JUCE measurements:

- Initial Viewer playback: 580 ms transport advancement, 62 additional callbacks, peak 0.01999.
- Updated Viewer playback: 557 ms advancement, 60 additional callbacks, peak 0.01999.
- Three downloaded bundles had matching verified identity, revision, length and MD5.

The harness's old flat-card locators were updated to accept the current family card while preserving the unprepared legacy card path. Root replacement now has the existing 20-second frame budget. Final execution retains the original only-pumps policy and uses the existing operation-owned foreground activation. No test assertion was relaxed.

Earlier native attempts are retained as unsuccessful evidence: the first exposed W01; later attempts hit stale locators or missing host frames; an otherwise completed run failed its semantics-handle invariant after concurrent accessibility inspection. A continuous-frame experiment was removed. The accepted run performed no accessibility inspection during execution and passed the original invariant. These attempts are not counted as completed native journeys. The finalizer restored the normal build after failures and success; test-owned keep-awake assertions and services were released.

The accepted native journey predates W02 and uses legacy navigation; W02 changes only the separately tested Recent loading presentation. Save/opening/scheduler code is unchanged by W02. This is one freshly executed native Owner journey, not a rerun of every historical native journey or an Editor native editing acceptance. Editor publication/access reduction/family delivery did execute through the real Dart/Worker/DynamoDB cases and focused suites.

## UI observations

Phone (320/640), tablet (768) and desktop (1280) production-widget layouts were rendered for English/Korean/Japanese, including constrained viewports, keyboard state, conflicts, long People lists and request decisions. Representative narrow conflict/keyboard/People states and Japanese request controls were visually inspected, along with actual desktop native preparation/playback states. The final restored-app inspection reproduced W02; the narrow loading correction and regression are described above. Visual styling remains unchanged.

Japanese widget screenshots require the existing `CLOUD_UI_REVIEW_LOCALE=ja` font seam because widget tests do not inherit normal host CJK fallback. The initial combined-locale renders showed fallback blocks on Japanese buttons; dedicated Japanese rerendering displayed the actual labels correctly. This was an evidence-font setup issue, not a confirmed production glyph defect. Production mobile runtime remains unverified.

## Explicit gaps and reused evidence

- Two oldest exact-source rollback replays could not execute because their required archives are absent: the sharing floor SHA-256 `3f070e0d65039ded86f00cb89f71d186b589ca5d167710a2cafd8b02ccf922c8` and invitation floor `702a497f8bd49f794b3d00925594881bd8c233b280613a69e78d3d74995bf0d7`. Their full test IDs are retained in `checks.json`. They were deliberately excluded and reported, not silently skipped. Available family/Editor/link/request/creation protected floors were replayed.
- Actual signed released-client compatibility, full two-physical-device acceptance, physical iOS/Android runtime, installed third-party plugin behavior and peer review remain open. Source reconstructions, fixtures and renders do not establish these gates.
- No new live IAM/provider/Postmark/inbox validation is claimed. Existing automatic email configuration remained untouched; all scheduled email lifecycle cases in this audit used the local provider fixture.
- Current imported bases remain fixed. A participant must refresh/reopen through the verified boundary to receive newer bytes; the app does not silently replace an already-open working draft.
- Quiet-period scheduler evidence is reused only for unchanged scheduling behavior. This audit freshly exercised Owner Auto exit, not every full Owner/Editor timer/backoff interval.

## Reproduction and artifacts

Private operation directory: `/private/tmp/pro117-workflow-audit-20261015`. It contains logs, isolated runner configuration, the protected source archive, exact source hashes and the local cloud-focused review snapshot. No private fixture credentials/headers or raw logs were copied into this evidence folder.

Run app suites with Flutter 3.47.4, sequentially, using `app-suites.txt`. Run the three real delivery suites again with `CLOUD_UPLOAD_DYNAMODB_ENDPOINT`, `DOWNLOAD_TEST_NODE` and `DOWNLOAD_TEST_PYTHON` pointing only to test-owned loopback services/toolchains. `run_transactions.py` records actual executed versus blocked cases and rejects skips. SDK checks require `RUN_CLOUD_UPLOAD_SDK_TESTS=1`. Worker tests require the same local endpoint. Native verification uses the existing Owner publication mode, operation-owned app activation, a test-owned keep-awake assertion and the explicit normal-build restoration profile. Do not inspect accessibility while the automated native test is active.

The corrected protected backend archive is a deterministic source snapshot, not a deployed or signed release. Its hash is in `checks.json`. Four retained-record replays passed through it. Preserve the existing family/accounting/receipt/cache rollback floors and all committed data; this correction introduces no new record format.

Final normal macOS build succeeded after W02. Actual restored-app observation showed Loading projects followed by the existing Recent rows; the app is left at Projects. The iPad was not rebuilt. No further native or broad suite rerun was performed for this presentation-only correction.
