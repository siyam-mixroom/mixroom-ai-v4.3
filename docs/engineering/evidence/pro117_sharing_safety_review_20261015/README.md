# Sharing safety corrections — October 15, 2026

## Status

Source corrections and focused regressions pass. The running Mac and iPad still use the preceding build. Device/native acceptance of these corrections remains pending; this report does not assert release completion or exhaustive absence of defects. No deployment, live data/account mutation, email send, push or remote PR occurred in this pass. Existing production email scheduling/configuration was left unchanged. Repository feature defaults remain disabled; the existing explicit personal-test profile is unchanged.

The user reproduced an Owner save loop on Mac: local work was present, but another device did not receive it. Read-only diagnosis established a newer accepted local/cloud base with an obsolete uninitialized upload intent. The earlier Owner-only evidence remains historical; the correction below also covers Editor replacement intents.

## Findings and corrections

| Finding | Correction | Regression boundary |
| --- | --- | --- |
| P01 — A replacement intent can retain an obsolete base after verified Open latest. | Only an authoritative `SESSION_NOT_FOUND`, a newer accepted local base, matching account/local/group/member binding, and no saved receipt permit archiving the uninitialized intent. Keep immutable bytes and operation evidence. Pending/completed/uncertain/creation/recovery-only operations retain their existing recovery path. | Owner and Editor verified replacement, unchanged base, pending status and unavailable status. |
| P02 — Owner publication was absent from existing project activity tracking. | Enter/leave the existing reference-counted sync activity around the queued publication, through acknowledgement. Existing opening/removal guards can observe it. | Suspended PUT, acknowledgement, failure and nested activity. |
| P03 — A successful cloud listing from an old account/session could repopulate Projects after account change. | Bind listing to the existing account/session operation; clear visible cloud state immediately; generation-check list/cache/refresh application and keep completion ownership distinct. | Delayed service response, account replacement, stale Owner row and late refresh. |
| P04 — Legacy Owner upload acknowledgement could call the disposed DAW write policy after Back, while exit could outlive preparation. | Await immutable preparation before leaving, then merge only confirmed provenance under the existing project lock using account/session and local/cloud binding checks. Preserve newer content/title/history, old identity aliases, ordinary workspace scope and legacy independent-copy behavior. Same-cloud older results cannot lower an accepted revision. | Disposed editor, newer work, replaced session, changed binding, wrong Owner/local result, older receipt, workspace and foreign-copy identities. Existing policy/startup checks also run. |
| P05 — A generic older/missing endpoint `NOT_FOUND` incorrectly cleared a pending destination as if the project were deleted. | Only recognized terminal project/group/link outcomes clear it; generic unsupported endpoints retain Retry/Switch account/Cancel without download fallback. | Exact-member, group and share destinations, Retry and explicit Cancel. |
| P06 — Default Frozen labels rejected indices 10–19 and other valid indices starting with 1. | Accept canonical indices >=2 without leading zeroes. Preserve canonical titles, custom names and receipt/request fingerprints. | Plain/parenthesized default labels, rename display, invalid/custom labels. |

No routes, schemas, uploader, permission framework, conflict rebase or storage fallback were added. Revision and authorization guards remain strict. This is a critical-path code review with targeted evidence, not proof of every possible line/interleaving.

## Executed verification

- 534 affected app checks passed together, sequentially, in 53 seconds; suites are in `affected-app-suites.txt`.
- 79 sharing UI checks passed separately, including three unsupported-endpoint regressions.
- Final lifecycle/legacy acknowledgement/service subset: 67 passed, overlapping those runs except one added legacy-alias case. Aggregate non-overlapping reported count: 614 app checks; do not add the repeated subset again.
- 349 focused backend checks passed. The only backend production change in this pass is the pure Frozen-label parser; transaction, authorization, Worker and storage code are unchanged.
- Wider App API: 838 executed, 837 passed, one inherited failure: `test_toss_same_plan_legacy_one_time_renewal_starts_billing_checkout` (404 versus expected 200). Focused backend checks overlap this run.
- 10 rollout/infrastructure contract checks passed. These are not a new deployed IAM or live-provider validation.
- Affected Dart analysis: 193 inherited findings (49 warnings, 144 info), zero errors and zero added diagnostics compared with an isolated pre-correction source baseline.
- Whitespace check passes.

An earlier concurrent app run was not accepted: three tests timed out/failed after a large runtime interruption and fixture cleanup. Their three complete suites subsequently passed (94 checks), followed by the clean 534-check sequential run. No timeout thresholds or assertions were relaxed. The first infrastructure attempt lacked PyYAML; rerunning with the existing tooling dependency path passed all ten cases. Raw local logs retain those unsuccessful attempts.

## Reused and pending evidence

Prior DynamoDB Local, SDK, Worker, email and native evidence remains scoped to unchanged source/configuration. No new actual DynamoDB integration, SDK, Worker, provider or native/audio test is claimed here. This pass changes Owner save preparation/exit and acknowledgement: prior native Auto/exit evidence is insufficient to validate the new lifecycle behavior.

Next acceptance is to rebuild/relaunch Mac and iPad safely, then exercise one Owner edit/Auto exit/reopen, confirmed cross-device delivery, Editor manual/Auto exit, and a competing same-base save. Preserve the losing draft and recover the accepted receipt. Do not treat source test success as execution of those device scenarios. Physical Android, exact released-client binaries, broader mobile runtime, live deployment of this parser correction and peer review remain separate gates. The earlier incomplete live harness was not promoted to a completed native acceptance result.

## Repeatable local commands

Use Flutter 3.47.4 and the existing project dependencies. Set `FLUTTER_SUPPRESS_ANALYTICS=true CI=true` and a test-owned `XDG_CONFIG_HOME`.

```sh
flutter test --no-pub --concurrency=1 --reporter expanded $(cat docs/engineering/evidence/pro117_sharing_safety_review_20261015/affected-app-suites.txt)
flutter test --no-pub --concurrency=1 --reporter expanded test/cloud_project_sharing_ui_test.dart
python -m unittest discover -s backend/app_api/tests -p 'test_cloud_project*.py'
python -m unittest discover -s backend/app_api/tests
python -m unittest discover -s tool/test -p 'cloud_rollout_contract_test.py'
git diff --check
```

Run backend commands with the existing App API test environment and PyYAML dependency. No production transport/profile is used by these regressions. The final lifecycle subset is also included in the listed suites; its extra alias regression brings the current consolidated suite count to 535.

## Recovery and rollout

The retired-intent archive stays beside its existing immutable snapshot as `superseded-intent.json`; it grants no permission and is not evidence of a server publication. Only a strictly matching newer accepted local base plus authoritative absence permits retirement. Retain initialized, uncertain and completed evidence. There is no data migration or deletion.

A compatible app build must retain managed-cache recognition, restrictive access, receipt recovery and fixed-base safeguards. Keep account/session-bound acknowledgement and preparation waiting together; restoring the earlier disposed-policy callback would reintroduce the Owner exit defect. Do not erase old snapshots or force a cloud rebase as repair. Source hashes are recorded separately; the refreshed cloud-only archive is private/local and excludes credentials, private logs and unrelated work.
