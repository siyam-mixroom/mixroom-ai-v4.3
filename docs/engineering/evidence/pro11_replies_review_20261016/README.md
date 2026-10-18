# Replies and resolve/reopen follow-up review — 2026-10-16

No new production defect or regression was found. Production comments code,
OpenAPI and SAM match the accepted [thread-operation increment](../pro11_replies_resolve_20261016/README.md).
Only two focused regression tests and review documentation were added.

The review traced parent/status version checks, atomic HEAD/entity/receipt writes,
current account/session and both-member authorization, immutable anchors/context,
receipt recovery, root-first/commit ordering, capacity and paginated snapshots.
It also added two scenarios absent from the original matrix:

- An Editor is downgraded to Viewer between authorization and transaction commit.
  Reply and resolution retry successfully under current viewing permission,
  without retaining music-write or moderation rights.
- A thread is resolved and reopened while a reply is in flight. The reply retries
  against the current open parent and succeeds at its new status version, without
  losing messages or producing a false version conflict.

Both pass with the production implementation unchanged.

| Check | Result | Evidence |
| --- | --- | --- |
| Real DynamoDB comments suites | 49 passed: 28 foundation + 21 thread cases | comments-dynamodb.txt (local artifact) |
| Contract/handler unit suite | 17 passed | unit-tests.txt (local artifact) |
| API/IAM and existing rollout contracts | 19 passed | infrastructure-tests.txt (local artifact) |
| Existing affected sharing/download suites, including protected replays | 37 passed | sharing-dynamodb.txt (local artifact) |
| Fresh open/resolved/reopened/deleted-parent reply snapshots through unchanged Dart model | Passed | dart-contract.txt (local artifact) |
| Unchanged production hashes, documentation and whitespace | Passed | results.json (local artifact), docs-freshness.txt (local artifact) |

The full backend suite was not rerun because no production code changed. Its
previous 868-case result, including the separately reproduced existing billing
failure, remains in the [implementation evidence](../pro11_replies_resolve_20261016/README.md).
No new claim of deployed IAM, production availability or native/UI verification
is made. Cloud comments remain default off; nothing was deployed or activated.

The review uses the same SDK/test harness and exact protected sharing archives
as the implementation acceptance, with a separate in-memory loopback DynamoDB
Local on port 49355. Set test-only AWS credentials, disable instance metadata and
set `CLOUD_UPLOAD_DYNAMODB_ENDPOINT` to that loopback address. Keep unit and real
SDK test runs in separate interpreters. Optional snapshot export uses an existing
directory in `PRO11_COMMENT_THREAD_CONTRACT_OUTPUT`.

```sh
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=backend/app_api/tests python -m unittest -v test_project_comments
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=tool/test python -m unittest -v project_comments_backend_contract_test cloud_rollout_contract_test
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=backend/app_api/tests/integration python -m unittest -v test_project_comments_dynamodb test_project_comment_threads_dynamodb
dart --packages=.dart_tool/package_config.json docs/engineering/evidence/pro11_replies_resolve_20261016/validate_thread_contract.dart docs/engineering/evidence/pro11_replies_review_20261016/thread-open.json docs/engineering/evidence/pro11_replies_review_20261016/thread-resolved.json docs/engineering/evidence/pro11_replies_review_20261016/thread-reopened.json docs/engineering/evidence/pro11_replies_review_20261016/thread-deleted.json
dart tool/check_docs_freshness.dart --changed-file-list docs/engineering/evidence/pro11_replies_review_20261016/changed-files.txt
```

Saved JSON contains synthetic fixture data only. Source/artifact hashes and the
production comparison are in results.json (local artifact).
