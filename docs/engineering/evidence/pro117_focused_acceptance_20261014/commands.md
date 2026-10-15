# Focused acceptance — 2026-10-14

Current checkpoint: focused checks and consolidated native acceptance pass.
Automatic delivery and its one-minute rule are enabled; controlled approval and
request-to-Owner work-inbox receipts are observed. The remaining live email check
used normal synthetic-account sign-in and API requests, leaving the app signed in
as its Owner. No sender was manually invoked.
No push or remote PR.

Use the existing pinned Flutter 3.47.4, Node 24, Python virtual environment,
Java and DynamoDB Local toolchains. Normal real-account configuration remains
in its private file; no credentials are copied to repository evidence.

```sh
flutter test --no-pub test/viewer_automation_inspection_test.dart test/project_opening_notice_test.dart test/daw_viewer_effect_inspection_test.dart test/audio_editor_regression_policy_test.dart test/audio_project_persistence_test.dart test/editor_cloud_auto_save_test.dart test/editor_cloud_publication_test.dart test/owner_cloud_publication_test.dart test/shared_cloud_access_refresh_test.dart test/shared_cloud_cache_test.dart test/shared_project_notice_layout_test.dart test/shared_project_access_banner_test.dart test/cloud_project_ui_layout_test.dart
flutter test --no-pub test/daw_project_access_test.dart test/daw_project_copy_test.dart test/automation_snapshot_test.dart test/automation_point_sanitizer_test.dart
# In backend/app_api, with actual isolated DynamoDB endpoint:
python -m unittest discover -s tests/integration -p 'test_cloud_email*dynamodb.py'
python -m unittest discover -s tests -p 'test_cloud_project_email.py'
dart analyze lib/screens/audio_timeline_pro.dart lib/screens/audio_editor.dart test/viewer_automation_inspection_test.dart test/project_opening_notice_test.dart integration_test/owner_cloud_download_macos_test.dart
git diff --check
```

The first combined app run had one stale source-test delimiter. Its method
signature had acquired an optional argument before this pass; the delimiter
was corrected without removing any rollback assertions. All 38 policy tests
then passed. There are 264 distinct passing affected app checks; repeat runs
are recorded separately. Both new real-gesture automation tests pass.

The 26 actual DynamoDB cases include all nine event types through the production
scheduled handler and loopback HTTP provider, acceptance replay, cursor/lease
behavior and controlled retry/suppression/exhaustion. Delays are simulated.
No test sent live email.

The executed native command used `DAW_SHARING_CORRECTIONS_NATIVE_VERIFICATION=true`,
`DAW_EDITOR_AUTO_PUBLICATION_NATIVE_VERIFICATION=true`, and
`OWNER_NATIVE_RESTORE_DEFINES` pointing to the existing private real-account
configuration. Run the existing `tool/run_owner_cloud_native_verification.mjs`
with the pinned toolchains and operation-owned configuration. Final report
`mixroom_owner_native_evidence_JMAAxX` is completed; native and restore exits are 0.
The later harness-only flag wrapper preserves the prior correction mode; this
accepted run had the flag enabled and exercised its unchanged body.

Production activation changed only the existing dedicated Lambda delivery flag
and existing EventBridge rule; it did not deploy new code or invoke the sender
manually. Exact AWS account, package hash, environment revision, target and
concurrency guards were applied. Scheduled observations, strong event reads and
read-only Postmark tag queries verify accepted outcomes, supersession and no
normal accepted-event resend. Operator scripts/configuration stay in the private
operation directory. Never put secrets, signed URLs or raw share tokens in evidence.

To stop delivery, disable `mixroom-cloud-project-email-prod` first, then set
`CLOUD_PROJECT_EMAIL_DELIVERY_ENABLED=false` in the dedicated email Lambda while
preserving every other environment value and using the current RevisionId.
Retain all events, leases, MessageIDs and receipts. Do not requeue accepted or
terminal events. Future infrastructure deployment must explicitly preserve the
selected runtime activation; repository/SAM defaults remain disabled. Uncertain
external acceptance can rarely duplicate a message.

Screenshots are production widget renders, including enlarged text; they are
layout evidence and do not establish mobile runtime compatibility.


UI correction follow-up: run `cloud_project_link_sharing_test.dart` (22),
`cloud_project_ui_layout_test.dart` (4), plus sharing/banner/notice suites (84).
After the menu-padding correction, banner/notice rerun (16), the compact-density
link rerun (22), and keyboard/last-row capture rerun (4) pass. These overlap:
110 unique checks within this follow-up, 42 repeated executions, not 152 new tests.
`flutter build macos --debug --no-pub --dart-define-from-file=<existing private real-account configuration>`
passes. The restored app was restarted normally; real Share and post-Copy states
were inspected and captured without exposing its raw capability. Corrected
widgets/tests analyze without findings. The production Auto timer source remains
unchanged, so its previous completed timer evidence is reused.

The final controlled request used only `POST /v1/auth/sign-in`, authenticated
`POST /v1/cloud-projects/share/resolve`, `POST /v1/cloud-projects/groups/{group_id}/requests`
and `GET /v1/cloud-projects/groups/{group_id}/requests/me`. Persist the operation ID
before creation; reuse it after uncertainty. Supply the retained share capability
privately, reject redirects and keep bearer/password values in memory. No bundle
download or grant request was made. Observe the existing schedule with read-only
event/metric checks and Postmark outbound tag search; never substitute a manual
Lambda send. Inspect only the matching work-inbox message. Sanitized results and
the actual Owner Review Requests panel are retained alongside this file.
