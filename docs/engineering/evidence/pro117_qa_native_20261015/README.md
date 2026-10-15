# Focused sharing QA follow-up — 2026-10-15

**Later status:** the [focused closeout](../pro117_qa_closeout_20261015/README.md)
records a completed native journey, corrected fixture gate, minimal deployment
and two closed live protocol cases. The incomplete attempts below remain
historical evidence and are not counted as passes.

No deployment, feature/default/configuration change, live-account mutation, email
send, push or PR update. Unrelated working-tree changes are preserved.

## Established and outstanding results

- The isolated macOS run opened the existing ungrouped legacy Original through
  the production app. Explicit DAW Share published revision 4 → 5, acknowledged
  the same local identity, and entered invitations without a second Prepare
  action. One upload initialization was recorded. The subsequent View invitation
  completed through the production sharing handler and real DynamoDB Local.
- The screenshot shows actual native rendering, with no publication prompt.
  Its link-settings warning is expected: this isolated mode does not configure
  link signing/delivery. It is not evidence of a production link outage.
- **The native journey did not complete.** The first attempt lacked a required
  test-service invitation opt-in; the focused mode was corrected. Two later
  attempts encountered a 20-second Flutter frame-pump stall at Share interaction.
  The last reached publication/invitation before stalling on Share reopening.
  Native activation also reported failure. These observations do not establish
  the stall's root cause or a successful full Share/reopen journey.
- New-local Share, Viewer FX selection/playback and list scrolling were not
  reached in the final attempt. No new audio measurements or successful native
  glass-band reproduction are claimed. The original QA project's exact packaging
  failure and reported rectangular bands remain unconfirmed.
- Every attempt stopped its owned services/keep-awake resource and restored the
  normal real-account build using `config/cloud_project_sharing.production.json`.
  All three restoration exit codes are zero, with no reported cleanup errors.
  This restores the build artifact; it does not launch a user's project/session.

## Backend candidate and focused regressions

Prepared a private candidate ZIP from the user-approved deployed source archive.
Exactly one archive entry differs: `common/cloud_project_upload_sessions.py`.
The only functional change defaults an **absent** legacy `member_kind` to
`original` after the existing ownership/scope checks. No environment or IAM
changes are included. It has **not** been uploaded to AWS.

The module extracted from that candidate passes **15 focused checks**. The new
regression explicitly rejects null/empty/Frozen/unknown kinds, foreign ownership,
workspace scope and deleted sources when declaring preparation; rejected requests
create no group or quota change. The other 14 checks overlap the prior upload
suite. This is artifact-module execution against repository dependencies, not a
deployed Lambda execution claim. Candidate/deployed hashes and exact changed
entry are in `candidate-comparison.json`. Recheck the live code revision/hash
before any later deployment; never overwrite an intervening deployment blindly.

The prior **190 affected app checks, six real DynamoDB transaction checks and 19
overlapping layout executions** are reused from the immediately preceding QA
correction. Relevant production/test source hashes were checked unchanged before
adding the new backend regression; they are not counted as freshly rerun.
The focused native harness analyzes with no findings; affected whitespace checks
pass. No production scheduling, authentication, receipt or rendering logic was
changed in this follow-up.

## Repeatable native scope

Use the existing runner with `DAW_QA_CORRECTIONS_NATIVE_VERIFICATION=true`, explicit
Flutter/Python/DynamoDB toolchain paths, and the normal restore-defines file.
This opt-in mode covers legacy and new-local Share, no extra publication on
reopening Share, Viewer row FX inspection, source protection and native list
scrolling. A complete `report.json` and zero native exit remain mandatory; these
attempts are intentionally reported incomplete. Automated foregrounding was
disabled; computer-use window observation/raising was attempted separately.

Logs, before-copies, the artifact verification script and private candidate ZIP:
`/private/tmp/pro117-qa-native-20261015`. Raw deployed source remains private.
Source hashes: `source-sha256.txt`; attempt/restoration results:
`native-results.json`. The PR remains unchanged.
