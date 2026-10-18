# Historical comment import follow-up review — 2026-10-16

No new correctness or regression issue was found. All seven production source,
OpenAPI, handler, configuration and SAM hashes match the accepted
[historical import implementation](../pro11_imports_20261016/README.md). Only two
focused regression cases and review documentation were added.

The review traced actual-owner authority vs workspace moderation, source/member
binding, historical attribution vs verified importer identity, safe display and
timestamp validation, parent status/provenance, append-only ID guards, atomic
HEAD/capacity/entity/receipt writes, original ordering/context, deleted placeholders,
and current-access receipt recovery. No new endpoint, service, dependency or
permission change was needed.

Two additional transaction boundaries are now covered:

- An imported reply is in flight when another request deletes the thread, either
  explicitly or by deleting its final surviving message. The import rejects the
  tombstoned parent, leaves no message/identity write, and cannot revive its body.
- A root/reply import commits, its response is lost, and workspace project ownership
  changes before retry. The previous owner still has current workspace read access.
  Recovery returns the original receipt without importing again, while new imports
  are denied because that actor no longer owns the project.

Both pass with production unchanged.

| Check | Result | Evidence |
| --- | --- | --- |
| Comments real DynamoDB suites | 101 passed: 28 foundation + 21 thread + 29 changes + 23 imports | comments-dynamodb-tests.txt (local artifact) |
| Focused contract/handler units | 22 passed | unit-tests.txt (local artifact) |
| API/IAM and existing rollout contracts | 20 passed | infrastructure-tests.txt (local artifact) |
| Existing sharing/download transactions and protected rollback readers | 37 passed | sharing-dynamodb-tests.txt (local artifact) |
| Fresh imported open/resolved/placeholder/deleted snapshots through unchanged Dart model | Passed | dart-contract.txt (local artifact) |
| Python 3.12 test syntax / unchanged production / scoped docs and whitespace | Passed | python312-syntax.txt (local artifact), results.json (local artifact), docs-freshness.txt (local artifact) |

Full backend discovery was not repeated because production is unchanged. The
previous 873-case run, with 872 passes and one independently reproduced existing
billing failure, remains in the implementation acceptance. These local SDK/handler
checks add no native/UI, live IAM or deployed-service claim. Cloud comments remain
default off; client conversion/outboxes and physical lifecycle cleanup remain later
work. The documented retained-data/reader requirements are unchanged.

This run uses a separate in-memory loopback DynamoDB Local on port 49359 and the
same SDKs, test credentials and exact protected sharing archives as the implementation
acceptance. Keep unit and real-SDK runs in separate interpreters. Set
`PRO11_COMMENT_IMPORT_CONTRACT_OUTPUT` to an existing temporary directory to export
fresh synthetic snapshots. No repository dependency was added.

```sh
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=backend/app_api/tests python -m unittest -v test_project_comments
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=tool/test python -m unittest -v project_comments_backend_contract_test cloud_rollout_contract_test
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=backend/app_api/tests/integration CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:49359 python -m unittest -v test_project_comments_dynamodb test_project_comment_threads_dynamodb test_project_comment_changes_dynamodb test_project_comment_imports_dynamodb
dart --packages=.dart_tool/package_config.json docs/engineering/evidence/pro11_imports_20261016/validate_import_contract.dart docs/engineering/evidence/pro11_import_review_20261016/import-open.json docs/engineering/evidence/pro11_import_review_20261016/import-resolved.json docs/engineering/evidence/pro11_import_review_20261016/import-placeholder.json docs/engineering/evidence/pro11_import_review_20261016/import-deleted.json
dart tool/check_docs_freshness.dart --changed-file-list docs/engineering/evidence/pro11_import_review_20261016/changed-files.txt
```

Source/baseline/artifact hashes and limits are in results.json (local artifact).
Saved JSON contains synthetic fixture data only. The isolated server was stopped
after verification; no deployment or activation occurred.
