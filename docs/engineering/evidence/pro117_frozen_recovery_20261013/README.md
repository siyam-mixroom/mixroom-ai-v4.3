# F01–F03 correction evidence — 2026-10-13

[Checks and hashes](checks.json) distinguishes executed, overlapping and reused evidence. [Native report](report.json) and [pre-restart report](before-restart-report.json) form one completed journey with a real process restart. [Runner outcome](runner-result.json) confirms disabled-build restoration. The three source-comparison files contain exact recursive checksums, inventories and modification times; every before/after map agrees.

The desktop recovery/Recent/reset screenshots and 320/768/1280 recovery-menu renders were visually inspected. These renders do not establish mobile runtime behavior. Fixtures use synthetic accounts and isolated libraries, preferences, DynamoDB, Worker/storage and provider transports. No credentials, share URLs/tokens or user projects are included. Native output proves processing; audible listening, installed plugins, released clients and live providers remain separate gates.

Repeat the focused native cycle:

```sh
DASH__SUPPRESS_ANALYTICS=true DAW_FROZEN_RECOVERY_NATIVE_VERIFICATION=true \
OWNER_NATIVE_FLUTTER=/private/tmp/mixroom-flutter-3.47.4/bin/flutter \
DOWNLOAD_TEST_PYTHON=/private/tmp/mixroom-sharing-review/permissions-venv/bin/python \
OWNER_NATIVE_DYNAMODB_HOME=/private/tmp/mixroom-sharing-review/dynamodb-local \
OWNER_NATIVE_JAVA='/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/java' \
/private/tmp/mixroom-sharing-review/node-v24.21.0-darwin-arm64/bin/node tool/run_owner_cloud_native_verification.mjs
```

Keep the desktop awake/unlocked. The runner owns its temporary keep-awake assertion, services and URL/config files, checks both process status and completed reports, restarts once only at the recorded boundary, and restores the ordinary disabled build.

Fast reproduction/regression commands:

```sh
DASH__SUPPRESS_ANALYTICS=true /private/tmp/mixroom-flutter-3.47.4/bin/flutter test --no-pub test/cloud_owner_upload_status_test.dart test/cloud_project_family_preparation_test.dart test/cloud_project_link_sharing_test.dart
PYTHONDONTWRITEBYTECODE=1 /private/tmp/mixroom-sharing-review/permissions-venv/bin/python -m unittest discover -s backend/app_api/tests -p 'test_cloud_project_*.py'
```

Actual DynamoDB/SDK execution uses the operation-owned `run_transactions.py` in the root recorded by `checks.json`, with the prior version-pinned rollback archives and `CLOUD_FROZEN_RECOVERY_ROLLBACK_ARCHIVE` for the corrected exact-member reader. It creates an in-memory Local database, runs 67 transaction and two SDK checks, then stops only its Java process. No integration skips count as evidence.

Earlier incomplete runs are retained outside this directory as diagnostics, not passing journeys. They exposed the unwanted recovery autosave flush and test-harness route/menu/cold-start initialization issues. Full Auto intervals and unrelated native/proxy checks are reused; their production boundaries did not change.
