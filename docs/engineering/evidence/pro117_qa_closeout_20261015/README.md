# Focused Share QA closeout — 2026-10-15

The focused native journey is complete and the minimal legacy-Owner upload guard
is deployed. No PR update, push, permissions/configuration change, invitation or
live email send occurred in this closeout. Failed attempts remain retained and
are not counted as successful journeys.

## Executed acceptance

One completed isolated macOS journey used production publication, invitation,
exact resolution, verified import/cache and DAW paths, actual DynamoDB Local,
the Worker and real JUCE audio. It verified:

- Existing ungrouped Original revision 4 → 5 through DAW Share, same local ID.
- Reopening Share enters access management without another upload.
- A new local Original reaches Share after first publication at revision 1.
- Device and constrained cloud scrolling beneath compact quota/sync controls.
- The invited Viewer downloads the accepted revision, plays, opens row FX in the
  side inspector with Volume readable, then leaves with unchanged recursive
  source contents/inventory/mtimes. Parameter controls remain read-only.

Playback: **0.5689 seconds, 60 added callbacks, peak 0.02268**. The two intended
publications made two initializations, PUTs and completions in total. Share
reopening added none. `native-results.json` retains the report/checksum summary.

Actual screenshots show no rectangular bands in settled device/cloud scrolling.
Viewport-edge clipping is expected; no speculative shader changes were made.
The unavailable original QA bundle still prevents identifying its exact earlier
packaging exception. Known render/damaged-file failures retain their regressions.

Subsequent source-audit correction: malformed snapshot containers and family
journal write failures now retain actionable diagnostics, including after a
member has committed. [Focused evidence](../pro117_preparation_diagnostics_20261015/README.md)
records five new regressions and 104 affected passing checks. This correction is
local source only; it does not identify the unavailable QA bundle's exception.

The unavailable Share reopening was a fixture mismatch: app invitation entry was
enabled while backend exact-destination entry was disabled. The focused runner
now enables its existing fixture configuration on both sides. The inspector test
waits for the actual asynchronous parameter instead of assuming 600 ms is enough.
Earlier frame timeouts are retained, not retroactively counted as passes.
Temporary diagnostics were removed; no production lifecycle/scheduling/rendering
behavior changed in this closeout.

## Minimal deployment and live checks

Exactly one ZIP entry changed: `common/cloud_project_upload_sessions.py`, which
defaults an absent legacy kind to Original after existing ownership/scope checks.
Explicit invalid/Frozen kinds and foreign ownership stay rejected. The upload
Lambda update used matching code hash/RevisionId guards; all other functions,
configuration, flags and IAM are unchanged. Lambda is Active/Successful.
`deployment.json` records artifact hashes and deployment time.

On the approved disposable QA Owner, an existing synthetic legacy Original and
a new-Original reservation both passed live initialization, status, identical
retry, conditional abort and closed-status read. Both are aborted; publication,
name/size/receipt, cloud count and quota/storage summaries match before/after.
There were zero live PUTs/completions, grant changes, invitations or mail calls.
The legacy operation may retain an owner-only preparing group and aborted receipt
as designed. `live-verification.json` records the scope. These are live protocol
checks, not a fresh live object-transfer or released-client compatibility claim.

## Verification and restoration

- **15 focused backend checks** against the exact candidate's extracted module.
- **Four runner exception/signal cleanup checks**, all passing without skips.
- **One completed native journey** and **two closed live protocol cases** above.
- Native harness analysis has no findings; affected whitespace/hash checks pass.
- Reused: preceding **190 affected app checks, six actual DynamoDB checks and 19
  overlapping layout executions**, with relevant source hashes checked unchanged.
  These are not fresh totals. Phone/tablet renders remain layout evidence; no new
  mobile runtime or full Auto-timer run is claimed.

Owned fixtures/keep-awake assertions stopped; normal real-account build restoration
and native exits are zero, with no cleanup error. Source/normal executable hashes
are retained. The previous ZIP and guarded rollback script are private; reverting
it reintroduces the legacy rejection. Existing protected rollback floors remain.

Commands, logs, before-copies and deployment/rollback scripts:
`/private/tmp/pro117-qa-closeout-20261015`. Native mode:
`DAW_QA_CORRECTIONS_NATIVE_VERIFICATION=true` with existing explicit toolchain and
restore-defines variables. Backend scope: `python -m unittest test_cloud_project_owner_uploads`
with `PYTHONPATH=backend/app_api/tests:backend/app_api/src`.
No tokens/signed URLs/auth records are included here. PR unchanged.
