# Historical comment import backend — 2026-10-16

The gated operations route now accepts owner-only `import_thread` and
`import_reply`. Each appends one historical message and bounded metadata, reusing
the existing access adapter, HEAD/entity/identity/receipt transaction, capacity,
ordering and retry protocol. There is no generic document replacement or bulk
reply transaction, and no new endpoint, table, IAM permission or dependency.
No app/UI wiring, training ingestion, physical cleanup, deployment or activation
is included. Cloud comments remain default off.

Import authority comes from the actual source project owner. Workspace owner/
admin/manager moderation, Viewer/Editor grants and authenticated View links do
not grant imports. Existing project snapshots condition ownership at commit,
along with current account/session/scope/member access. Historical author/display/
resolver references are observations only; they never grant editing or become
live profile lookup keys. The server stamps the actual importer/import time,
current server creation time, versions and provenance separately.

Historical text/language, creation/edit/deletion times, origin labels, original
anchor/context and initial resolution are preserved. Imported parent source UUIDs
are privately bound; imported replies require the same source document and
historical parent. They may append to resolved history without changing current
thread status/version. Historical resolution is marked separately from later
verified resolution. A deleted root can remain a placeholder before live replies;
a deleted parent imports its root tombstone only. Deleted bodies are discarded
before storage. Existing IDs, changed server versions and tombstones are never
overwritten. Old receipts return current affected entities and cannot restore
old text/status. Receipt recovery uses current read access; it never imports again.

| Check | Result | Evidence |
| --- | --- | --- |
| Real DynamoDB comment suites | 99 passed: 28 foundation + 21 thread + 29 changes + 21 imports | comments-dynamodb-tests.txt (local artifact) |
| Contract/handler units | 22 passed | unit-tests.txt (local artifact) |
| API/IAM and existing rollout contracts | 20 passed | infrastructure-tests.txt (local artifact) |
| Existing sharing/download transactions and protected rollback readers | 37 passed | sharing-dynamodb-tests.txt (local artifact) |
| Full backend unit discovery | 873 total, 872 passed, one unchanged billing failure | full-backend-tests.txt (local artifact) |
| Actual imported open/resolved/placeholder/deleted snapshots through unchanged Dart v1 model | Passed | dart-contract.txt (local artifact), validator (local artifact) |
| Python 3.12 syntax / SAM lint | Passed | python312-syntax.txt (local artifact), sam-lint.txt (local artifact) |
| Scoped whitespace, docs, unchanged handler/config/SAM | Passed | results.json (local artifact), docs-freshness.txt (local artifact) |

The 21 import cases cover project owner vs team moderation/View/Editor/link
access, workspace project ownership without admin roles, personal-to-group
identity, actual Frozen members, ownership/membership/account/session changes
at commit, source/project deletion, resolved/status races, placeholders and
parent tombstones, historical vs verified authorship, concurrent duplicate roots
and independent replies, lost responses/changed payloads, ID collisions, capacity,
cursor invalidation and safe historical profile handling. Actual bounded finite
musical facts outside DynamoDB decimal range remain JSON, including `1e-200` and
`1e200`. Imported target IDs keep the existing lowercase UUID contract; later
client mapping must preserve valid IDs and map older noncanonical IDs consistently
with origin labels. Unsupported fields are rejected, not silently dropped.

The known full-suite failure is
`test_api_billing.ApiBillingTests.test_toss_same_plan_legacy_one_time_renewal_starts_billing_checkout`
(404 instead of 200). It was independently reproduced before comments in the
foundation evidence (local artifact).
No billing code changed. These local SDK/handler checks make no new live IAM,
native/UI or deployed-service claim. Parent/account physical cleanup and app
sync remain activation prerequisites; import UI/client conversion is not wired.

Use the same SDK/harness and exact protected archive paths/hashes as the
[edit/delete acceptance](../pro11_edit_delete_20261016/README.md), with a fresh
in-memory loopback DynamoDB Local on port 49358. Test AWS credentials are
`localtest`, region `us-east-1`; disable instance metadata. Keep stubbed unit and
real-SDK runs in separate interpreters. No dependency was added to the repository.

```sh
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=backend/app_api/tests python -m unittest -v test_project_comments
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=tool/test python -m unittest -v project_comments_backend_contract_test cloud_rollout_contract_test
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=backend/app_api/tests/integration CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:49358 python -m unittest -v test_project_comments_dynamodb test_project_comment_threads_dynamodb test_project_comment_changes_dynamodb test_project_comment_imports_dynamodb
dart --packages=.dart_tool/package_config.json docs/engineering/evidence/pro11_imports_20261016/validate_import_contract.dart docs/engineering/evidence/pro11_imports_20261016/import-open.json docs/engineering/evidence/pro11_imports_20261016/import-resolved.json docs/engineering/evidence/pro11_imports_20261016/import-placeholder.json docs/engineering/evidence/pro11_imports_20261016/import-deleted.json
dart tool/check_docs_freshness.dart --changed-file-list docs/engineering/evidence/pro11_imports_20261016/changed-files.txt
```

`PRO11_COMMENT_IMPORT_CONTRACT_OUTPUT` exports fresh snapshots to an existing
temporary directory. Saved JSON is synthetic fixture data only. Source, baseline
and artifact hashes are in results.json (local artifact). Retained staged history
requires an import-capable reader/writer as described in
[rollback guidance](../../cloud_project_rollback.md#historical-import-readerwriter-requirement).
No retained production table/migration or live rollback floor is claimed. The
isolated server was stopped after verification.
