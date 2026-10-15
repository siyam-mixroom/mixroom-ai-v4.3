# Focused save/reopen verification — 2026-10-14

Use the pinned existing Flutter 3.47.4 / Node 24 / Python / Java / DynamoDB Local
toolchains. Keep normal real-account configuration in its existing private file;
no credentials belong in repository evidence.

```sh
flutter test --no-pub test/editor_cloud_draft_test.dart --reporter expanded
flutter analyze --no-pub integration_test/owner_cloud_download_macos_test.dart test/support/cloud_bundle_fixture.dart test/editor_cloud_draft_test.dart
DAW_EDITOR_TIMER_NATIVE_VERIFICATION=true node tool/run_owner_cloud_native_verification.mjs
git diff --check
```

Set `OWNER_NATIVE_FLUTTER`, `DOWNLOAD_TEST_PYTHON`,
`OWNER_NATIVE_DYNAMODB_HOME`, and `OWNER_NATIVE_JAVA` to the explicit toolchains.
`OWNER_NATIVE_RESTORE_DEFINES` points to the existing private normal real-account
defines file. Omission retains the runner's disabled-build default. Use a
temporary `XDG_CONFIG_HOME`; Flutter needs its local loopback test socket.
No concurrent accessibility/computer-control session during the native run.

Executed: 53 fast app checks and one completed 2:44 native journey; normal build
restored. Reused: 190 matching-source affected checks, with 52 overlapping this
53-check suite. No broad reruns, backend deployment or live email sending.
Inspect the saved native screenshots after the run. The fixture's disabled link
configuration is expected and is not production configuration evidence.
