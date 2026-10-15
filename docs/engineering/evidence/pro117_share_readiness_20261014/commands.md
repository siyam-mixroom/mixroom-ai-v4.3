# Share readiness verification — 2026-10-14

Use the pinned Flutter 3.47.4, Node 24 and existing isolated Python/DynamoDB
installations. Retain real-account configuration only in the existing private
operation file; never copy credentials, bearer tokens or signed URLs here.

```sh
flutter test --no-pub test/owner_cloud_publication_test.dart test/editor_cloud_publication_test.dart test/editor_cloud_auto_save_test.dart test/editor_cloud_draft_test.dart test/daw_project_access_test.dart test/daw_viewer_effect_inspection_test.dart test/editor_startup_failure_contract_test.dart --reporter expanded
cd backend/app_api
python -m unittest discover -s tests -p test_cloud_project_email.py
```

The focused native mode is `DAW_EDITOR_TIMER_NATIVE_VERIFICATION=true` with
`tool/run_owner_cloud_native_verification.mjs`. Set the explicit Flutter, Python,
Java and DynamoDB toolchain paths as in the testing playbook. Set
`OWNER_NATIVE_AUTOMATIC_FOREGROUND=false` when computer-control tooling is active.
Do not attach accessibility automation during this automated journey. The timer
mode preserves existing frame policy and uses real elapsed time. It requires the Mac awake and
unlocked. `OWNER_NATIVE_RESTORE_DEFINES` selects the existing private real-account
configuration for restoration; omission preserves the disabled-build default.
Completed `report.json` and successful restoration are mandatory.

Run the two runner-failure checks with `node --test
 tool/test/native_verification_runner_test.mjs` and the existing Python/DynamoDB
paths. These synthetic-CLI checks prove failure handling, not native playback.

Email preflight used bounded index discovery, strong record rereads and existing
eligibility logic, with an API guard prohibiting writes and provider calls. This
is advisory readiness evidence, not a claim or transactional delivery. One clearly
labelled test was sent through the existing adapter to the user-approved inbox.
No outbox record, access grant, delivery switch or schedule was changed. The first
attempt encountered local Python CA verification failure; provider metadata search
found zero messages before a retry using the installed trusted CA bundle. HTTPS
verification remained enabled. Acceptance, Sent status, non-sandbox operation and
disabled tracking are independently recorded. Inbox receipt and actual invitation
opening remain distinct acceptance gates.

Current backend/storage/protocol behavior is unchanged by this app correction.
Reuse the retained compatible-contract/transaction evidence; exact released
binary execution and mobile runtime are not inferred from it. The user deferred
mobile runtime testing while shared Dart fixes continue to apply to all platforms.


Final focused execution: 190 app checks passed; the earlier 100-check publication
subset overlaps. Analysis completed with the same 188 warning/info messages and
zero errors; direct Dart telemetry attempted a disallowed home-directory write
after reporting diagnostics. Flutter's test runner required local loopback socket
permission and used a temporary XDG_CONFIG_HOME. The initial sandbox load failures
are not app test failures; the permitted run passed. No repeated native run was
started after the fourth incomplete result. Ordinary restoration exited zero and
the built framework postdates the last source correction. No mobile runtime or
full native MIDI reopening claim is inferred from the build/policy regressions.
