# Ordinary-build sharing readiness — 2026-10-16

The PR previously required explicit true defines plus public download/upload routing.
Normal builds now use the same enabled public configuration as the checked-in
production profile. `flutter run` and ordinary release builds require no feature
opt-in. macOS/iOS/Android share these Dart defaults; installed users still need the
updated app. This does not change plan limits, Auto/Manual user choices or permission.

Optional false overrides remain for isolated tests and rollback. The native runner
now restores the normal configuration instead of silently reinstalling a disabled
build. Server authorization, revision checks, cache protection, email controls and
server-first rollback switches remain in force. No backend change or deployment
was required: production stack/runtime metadata confirms applicable switches true.
TLS-verified public API/Worker unauthenticated requests return 401/no-store; the
branded website handoff returns 200/no-store/no-referrer. No objects, customer data,
live grants or emails were touched.

## Executed evidence

- 562 distinct affected app checks: 550 passes in the main batch, one separately
  executed preparation widget, and 11 genuine Dart/Worker/DynamoDB cases. The
  initial integration startup errors were local Python SDK setup failures; all
  11 pass after correcting that path. No skipped required integrations.
- 11 additional legacy contract/acknowledgement checks. These are reconstructed
  source/current reader checks, not actual released-binary runtime evidence.
- One separately compiled explicit-disabled configuration check.
- 13 infrastructure contracts and four runner cleanup/restoration checks.
- Nine-file affected analysis: no findings. Documentation freshness passes.
- The three default-config checks pass again in the actual dirty workspace;
  they overlap the 562. Scoped whitespace and actual-worktree docs checks pass.
- A complete unflagged debug Dart application bundle compiles successfully.
- A fresh native macOS build was attempted but failed from disk exhaustion in
  Xcode outputs. Generated task-owned scratch outputs were cleaned; no fresh
  native build/runtime pass is claimed.

The prior 360 UI checks/renders are retained in the adjacent UI report and are not
added to these counts. Full Auto/native journeys are not repeated: scheduling,
publication and lifecycle source did not change; effective defaults match the
previously verified enabled build profile. Those prior results retain their scope.

## Repeatable commands

Use the local SDK/tool paths from the testing playbook. No sharing defines are
passed for these commands:

```sh
flutter test --no-pub test/cloud_project_default_config_test.dart
flutter test --no-pub test/legacy_cloud_upload_acknowledgement_test.dart test/released_project_file_compatibility_test.dart
flutter build bundle --debug --no-pub --target=lib/main.dart
flutter build macos --debug --no-pub --target=lib/main.dart
python3 -m unittest discover -s tool/test -p cloud_rollout_contract_test.py -v
node --test tool/test/native_verification_runner_test.mjs
dart run tool/check_docs_freshness.dart --changed-file-list <changed-files.txt>
```

The full affected test file list and exact source/log/artifact SHA-256 values are
in [results.json](results.json) and local scratch evidence. The genuine delivery
cases require `CLOUD_UPLOAD_DYNAMODB_ENDPOINT`, `DOWNLOAD_TEST_NODE`,
`DOWNLOAD_TEST_PYTHON` and the actual boto SDK on `PYTHONPATH`; the runner requires
`OWNER_NATIVE_DYNAMODB_HOME`. Test-owned DynamoDB processes are closed in `finally`.
For disabled compilation, select only `default service honors build settings and
secure routing` and supply false values for the 11 booleans in the production
profile. Keep public routes explicit for alternate environments.

This pass preserves the existing ready-owner reconciliation evidence (1,380
owners) and atomic ready-ledger creation for new accounts. It performs no new bulk
reconciliation. Mobile runtime, exact released-client compatibility and final
peer review remain separate gates. A source merge alone is not app distribution.
