# Replies and resolve/reopen — 2026-10-16

This bounded backend increment adds `add_reply` and versioned `set_resolved` to
the existing comments operations route. The existing create/read foundation and
all three cloud access scopes remain in use. No client/UI wiring, visual change,
deployment, cloud enablement, edit/delete operation, import or cleanup workflow
is included. The comments flag remains false by default.

Replies require an open, undeleted parent and current access to both the route
member and the thread's actual member. A transaction conditions those project/ACL/
account/session snapshots and the parent, then writes HEAD, message, unique
message identity and durable receipt. Common authorization records are checked
once; each distinct member project stays conditioned. Replies advance document
revision/message count without advancing the thread's status version.

Root keys remain `THREAD#id#1#messageId`. Replies use
`THREAD#id#2#<16-digit-commit-revision>#messageId`, preserving root-first and
commit order through arbitrary UUIDs, offline timestamps and page boundaries.
Identity guards also point to the exact message key for future direct lookup;
old root keys remain derivable. No index, stream or new table is introduced.

All current commenters can resolve/reopen, including Viewers and eligible
ordinary workspace members. A transition requires the expected thread version,
increments that version and stamps/clears server-owned resolution metadata.
Anchor, creation context and messages remain unchanged. A matching-version
same-state operation preserves existing attribution/version while committing its
receipt and a document revision. Stale versions conflict. Metadata size changes
count toward document capacity; resolution consumes no message slot.

Receipts store acknowledgement IDs/versions and affected entry keys, without a
second copy of text. Retrying returns the original acknowledgement and current
affected entities, so an old resolve retry cannot reapply resolution after a
reopen. Original create receipts without entry keys still recover. Reply
responses contain parent metadata and that reply; resolution returns metadata
only. A future client must merge entity versions and preserve the root/reply
order from snapshot entries rather than sort messages by UUID/client time.

The only IAM extension is comment-table `ConditionCheckItem` for the reply parent
guard, within the existing `DOCUMENT#` key restriction. Existing source-write,
grant, auth, upload, quota and object-storage permissions remain unchanged.

## Verification

| Check | Result | Evidence |
| --- | --- | --- |
| Comments unit suite | 17 passed, including two new operation-contract cases | unit-tests.txt (local artifact) |
| Real DynamoDB comments suites | 47 passed: 28 foundation + 19 new thread cases | dynamodb-tests.txt (local artifact) |
| Existing affected sharing/download DynamoDB suites | 37 passed, including protected replays | sharing-dynamodb-regressions.txt (local artifact) |
| Route/IAM/schema and existing rollout contracts | 19 passed | infrastructure-tests.txt (local artifact) |
| SAM validation/lint | Passed | sam-validation.txt (local artifact) |
| Actual paginated thread snapshots through unchanged Dart model | Passed, open/resolved/reopened/deleted parent | dart-contract.txt (local artifact) |
| Existing timeline/MIDI/tombstone contract on fresh output | Passed | dart-foundation-contract.txt (local artifact) |
| Python 3.12 production syntax | Passed | python312-syntax.txt (local artifact) |
| Full backend discovery | 867 passed, one existing billing failure | backend-regressions.txt (local artifact) |
| Scoped production comparison and whitespace | Passed | scope-review.txt (local artifact) |
| Documentation freshness | Passed | docs-freshness.txt (local artifact) |

The 17 unit cases are included in the 868-case backend run. The full run is not
green: `test_toss_same_plan_legacy_one_time_renewal_starts_billing_checkout` still
fails with the same 404-versus-200 result, independently
reproduced without the comments source (local artifact).
No billing code was changed. The 37-case sharing result covers the four named
affected suites and their supplied archives; it does not claim every historical
sharing replay artifact is available.

The first development run exposed a duplicate-resolution race: another request
could commit between receipt and parent reads, making the successful operation
look like a stale version. The failing deterministic regression (local artifact)
is retained; the final implementation rereads its durable receipt before
reporting a true version conflict. All 47 final cases pass.

The thread cases exercise Owner/Viewer/Editor, ungrouped personal and locked
workspace access, Education privacy, authenticated links/reset, independent and
duplicate concurrent work, reply-versus-resolve ordering, competing resolvers,
lost responses, stale versions, same-state behavior, cross-Frozen target access,
revocation and account/session/source deletion at commit, message/byte capacity,
old receipt recovery, cursor invalidation and tombstone privacy. The real SDK
uses an isolated in-memory loopback database and synthetic users/tables. These
checks do not establish deployed IAM behavior or production availability.

## Reproduction

Use the [existing foundation environment](../pro11_backend_create_read_20261016/README.md#reproduction):
Python with boto3/botocore, PyYAML for tooling, and a dedicated DynamoDB Local.
This run uses loopback port 49354, DynamoDB Local 3.3.1, boto3 1.43.112 and Dart
3.13.3. Keep unit and real-SDK test runs in separate interpreters because unit
support installs SDK stubs. Set `PYTHONDONTWRITEBYTECODE=1` for each process.

```sh
PYTHONPATH=backend/app_api/tests python -m unittest -v test_project_comments
python -m unittest discover -s backend/app_api/tests -p 'test_*.py'
PYTHONPATH=tool/test python -m unittest -v project_comments_backend_contract_test cloud_rollout_contract_test
```

For integration, use test-only credentials and the loopback endpoint (the harness
rejects remote endpoints). Optional output directories must already exist:

```sh
export AWS_EC2_METADATA_DISABLED=true
export AWS_ACCESS_KEY_ID=localtest
export AWS_SECRET_ACCESS_KEY=localtest
export AWS_DEFAULT_REGION=us-east-1
export CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:49354
export PYTHONDONTWRITEBYTECODE=1
export PYTHONPATH=backend/app_api/tests/integration
export PRO11_COMMENT_THREAD_CONTRACT_OUTPUT=/tmp/pro11-thread-fixtures
export PRO11_COMMENT_EDGE_CONTRACT_OUTPUT=/tmp/pro11-thread-fixtures
python -m unittest -v test_project_comments_dynamodb test_project_comment_threads_dynamodb
```

The existing sharing regressions use the same four suites and exact protected
archive variables listed in the foundation evidence. The saved JSON files here
contain synthetic fixtures and can be validated without a running database:

```sh
SAM_CLI_TELEMETRY=0 sam validate --template-file backend/app_api/template.yaml --lint --region us-east-1
dart --packages=.dart_tool/package_config.json docs/engineering/evidence/pro11_replies_resolve_20261016/validate_thread_contract.dart docs/engineering/evidence/pro11_replies_resolve_20261016/thread-open.json docs/engineering/evidence/pro11_replies_resolve_20261016/thread-resolved.json docs/engineering/evidence/pro11_replies_resolve_20261016/thread-reopened.json docs/engineering/evidence/pro11_replies_resolve_20261016/thread-deleted.json
dart --packages=.dart_tool/package_config.json docs/engineering/evidence/pro11_backend_review_20261016/validate_review_contract.dart docs/engineering/evidence/pro11_replies_resolve_20261016/actual-anchors.json docs/engineering/evidence/pro11_replies_resolve_20261016/actual-tombstone.json
dart tool/check_docs_freshness.dart --changed-file-list docs/engineering/evidence/pro11_replies_resolve_20261016/changed-files.txt
```

Source/artifact hashes are in results.json (local artifact). After any environment
accepts reply rows, keep a reply-capable comments reader or disable comments
while retaining the table; foundation-only readers do not understand the new
reply keys. Existing sharing/music readers and portable document schema v1 remain
unchanged. See the [rollback requirement](../../cloud_project_rollback.md#replies-and-resolution-reader-requirement).
Remaining edit/delete, historical import, lifecycle cleanup and client acceptance
still gate activation according to the [implementation plan](../../project_comments_implementation_plan.md).
