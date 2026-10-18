# Backend comment editing and deletion — 2026-10-16

The gated comments route now supports verified-author `edit_message`, own or
moderated `delete_message`, and moderator-only `delete_thread`. This completes
the ordinary backend mutations after create/read and replies/resolve. No app/UI,
AI/translation, historical-import, physical cleanup, deployment or activation is
included. Existing source-write, account, sharing and music behavior is unchanged.

Edits/deletes use the affected message version; unrelated replies or independent
message changes retry against HEAD without false entity conflicts. Edits preserve
author, original creation and musical context. Root deletion preserves surviving
replies. Last-message deletion atomically tombstones the empty parent; its
paginated sibling query is guarded by HEAD so a racing reply is retained or
correctly rejected after deletion. Explicit thread deletion uses the parent
version and current moderation authority, retaining child rows while suppressing
their bodies from every snapshot/receipt response.

Receipt recovery now reads HEAD before/after its affected entities and retries
on a concurrent change. It returns the original acknowledgement plus current
entities, preventing stale pre-deletion bodies or status from resurfacing. Stored
receipts contain no body copies. Fresh responses use existing safe author
projection. New entities reserve deletion timestamp/version bytes so deletion
works at capacity. Older pre-reserve rows remain readable/mutable with their
original accounting; the new full-cap deletion reserve applies to new rows.
No production retained table or migration is claimed. See the
[retention/rollback requirement](../../cloud_project_rollback.md#editdelete-retention-requirement).

| Check | Result | Evidence |
| --- | --- | --- |
| Real DynamoDB comments suites | 76 passed: 28 foundation + 21 thread + 27 edit/delete | comments-dynamodb-tests.txt (local artifact) |
| Focused contract/handler units | 19 passed | unit-tests.txt (local artifact) |
| API/IAM and existing rollout contracts | 19 passed | infrastructure-tests.txt (local artifact) |
| Existing sharing/download DynamoDB suites, including protected replay readers | 37 passed | sharing-dynamodb-tests.txt (local artifact) |
| Full backend unit discovery | 870 total, 869 passed, one unchanged billing failure | full-backend-tests.txt (local artifact) |
| Actual edited/deleted snapshots through unchanged Dart model | Passed | dart-contract.txt (local artifact), validator (local artifact) |
| SAM lint / Python 3.12 syntax | Passed | sam-lint.txt (local artifact), python312-syntax.txt (local artifact) |
| Scoped whitespace, docs and unchanged ACL/handler/SAM/config | Passed | results.json (local artifact), docs-freshness.txt (local artifact) |

The known billing failure is
`test_api_billing.ApiBillingTests.test_toss_same_plan_legacy_one_time_renewal_starts_billing_checkout`
(404 instead of 200). It was reproduced before comments in the
foundation evidence (local artifact).
No billing code was changed here.

The new transaction cases cover author/moderator isolation, imported attribution,
workspace roles and expiry, grant removal/link reset, actual Frozen-member access,
competing/independent edits, resolution/deletion races, root/last-message/whole
thread deletion, paginated empty detection, lost responses and duplicate commits,
receipt redaction during concurrent deletion, safe unavailable profiles, retained
old roots/receipts, stale cursors and byte/entity caps. Saved JSON is synthetic
fixture data only. These backend checks make no new visual/native-runtime claim.

Use the same isolated SDK/harness and protected sharing archives as
[replies/resolve acceptance](../pro11_replies_resolve_20261016/README.md), with a
fresh in-memory loopback DynamoDB Local on port 49356. Test AWS credentials are
`localtest`; disable instance metadata. Unit and real-SDK runs must use separate
interpreters. No dependency was added to the repository.

```sh
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=backend/app_api/tests python -m unittest -v test_project_comments
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=tool/test python -m unittest -v project_comments_backend_contract_test cloud_rollout_contract_test
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=backend/app_api/tests/integration CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:49356 python -m unittest -v test_project_comments_dynamodb test_project_comment_threads_dynamodb test_project_comment_changes_dynamodb
dart --packages=.dart_tool/package_config.json docs/engineering/evidence/pro11_edit_delete_20261016/validate_changes_contract.dart docs/engineering/evidence/pro11_edit_delete_20261016/edited.json docs/engineering/evidence/pro11_edit_delete_20261016/message-deleted.json docs/engineering/evidence/pro11_edit_delete_20261016/all-deleted.json docs/engineering/evidence/pro11_edit_delete_20261016/root-deleted.json docs/engineering/evidence/pro11_edit_delete_20261016/thread-deleted.json
dart tool/check_docs_freshness.dart --changed-file-list docs/engineering/evidence/pro11_edit_delete_20261016/changed-files.txt
```

`PRO11_COMMENT_CHANGE_CONTRACT_OUTPUT` can export fresh JSON to an existing
temporary directory. The existing sharing suites retain the same archive paths
and SHA checks as earlier acceptance; all four suites passed with those readers.
Exact source/baseline/artifact hashes and scope boundaries are in
results.json (local artifact). Cloud comments remain default off; the isolated
server was stopped after verification.
