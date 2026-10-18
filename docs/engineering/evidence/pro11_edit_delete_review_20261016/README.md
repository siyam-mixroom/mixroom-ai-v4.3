# Comment editing/deletion follow-up review — 2026-10-16

No new correctness or regression issue was found. All seven production source,
OpenAPI, SAM and configuration hashes match the accepted
[edit/delete implementation](../pro11_edit_delete_20261016/README.md). Only two
focused regression tests and review documentation were added.

The review checked verified authorship vs imported attribution, current owner/team
moderation, actual member access and ACL transaction conditions, message/thread
version isolation, stored body deletion, root/reply preservation, final-message
parent tombstones, bounded sibling pagination and capacity reserves, duplicate
and uncertain-delivery recovery, snapshot consistency, and parent redaction over
child versions. Pre-reserve retained rows keep their previously documented byte
accounting; this review introduces no migration or broader activation claim.

Two additional boundaries now have deterministic real-DynamoDB coverage:

- Editing and deleting the same message race in both commit orders. Exactly one
  succeeds at that version; a stale deletion cannot erase the winning edit, and
  an edit cannot restore deleted text. A fresh deletion using the current version
  succeeds. Old receipts return the current tombstone.
- Receipt recovery reads a message, then another request deletes it while its
  parent and reply remain live. The revision guard retries and returns the
  current redacted version with the original acknowledgement, rather than the
  stale body. This checks message deletion independently of parent redaction.

Both pass with production unchanged.

| Check | Result | Evidence |
| --- | --- | --- |
| Comments real DynamoDB suites | 78 passed: 28 foundation + 21 thread + 29 edit/delete | comments-dynamodb-tests.txt (local artifact) |
| Focused contract/handler units | 19 passed | unit-tests.txt (local artifact) |
| API/IAM and existing rollout contracts | 19 passed | infrastructure-tests.txt (local artifact) |
| Sharing/download DynamoDB suites, including protected rollback readers | 37 passed | sharing-dynamodb-tests.txt (local artifact) |
| Fresh actual edited/deleted snapshots through unchanged Dart model | Passed | dart-contract.txt (local artifact) |
| Unchanged production, scoped whitespace and docs | Passed | results.json (local artifact), docs-freshness.txt (local artifact) |

Full backend discovery was not repeated because production did not change. The
prior 870-case run, with 869 passes and one independently reproduced existing
billing failure, is retained in the implementation acceptance. These local
SDK/handler checks add no deployed IAM, native/UI or live-service claim. Cloud
comments remain default off; no deployment or activation occurred.

The harness uses a separate in-memory loopback DynamoDB Local on port 49357 and
the same SDKs, test credentials, protected sharing archive paths/hashes and
environment as the implementation acceptance. Keep unit and real-SDK runs in
separate interpreters. Set `PRO11_COMMENT_CHANGE_CONTRACT_OUTPUT` to an existing
temporary directory to export the synthetic JSON fixtures.

```sh
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=backend/app_api/tests python -m unittest -v test_project_comments
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=tool/test python -m unittest -v project_comments_backend_contract_test cloud_rollout_contract_test
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=backend/app_api/tests/integration CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:49357 python -m unittest -v test_project_comments_dynamodb test_project_comment_threads_dynamodb test_project_comment_changes_dynamodb
dart --packages=.dart_tool/package_config.json docs/engineering/evidence/pro11_edit_delete_20261016/validate_changes_contract.dart docs/engineering/evidence/pro11_edit_delete_review_20261016/edited.json docs/engineering/evidence/pro11_edit_delete_review_20261016/message-deleted.json docs/engineering/evidence/pro11_edit_delete_review_20261016/all-deleted.json docs/engineering/evidence/pro11_edit_delete_review_20261016/root-deleted.json docs/engineering/evidence/pro11_edit_delete_review_20261016/thread-deleted.json
dart tool/check_docs_freshness.dart --changed-file-list docs/engineering/evidence/pro11_edit_delete_review_20261016/changed-files.txt
```

Source/baseline/artifact hashes are in results.json (local artifact). Saved JSON
contains synthetic fixture data only. The isolated server was stopped after
verification.
