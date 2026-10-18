# Comments backend create/read foundation — 2026-10-16

This increment adds two gated endpoints: read a complete discussion snapshot and
create a thread with its first message. Existing local comments and UI remain as
they were. No deployment or client activation occurred. Replies, edits,
resolution/deletion, historical imports, cleanup and client synchronization are
remaining work; this is not the whole backend milestone.

Personal owners, shared Viewers/Editors and eligible workspace members use the
existing project access rules. Comments have separate capabilities from music
editing. A personal Original keeps its deterministic discussion identity when
shared, and its Frozen members use that same discussion. Independent copies use
their own identity. Member-specific visibility still applies inside a discussion.

The first thread, root message, message-ID guard, document HEAD and durable
operation receipt commit together with current account/session/access conditions.
Retries recover the original acknowledgement after a lost response. Independent
posts contend on HEAD and retry without replacing one another. Pagination binds
the document revision, member, actor, session and access snapshot; a changed
snapshot returns 409 so a future client can restart before installing it.

Original text, clip/timeline anchors and musical facts remain portable JSON.
Finite facts outside DynamoDB's numeric range are preserved in bounded JSON
bodies, while keys/counters remain native table attributes. Author identity is
server verified; display snapshots are immutable, and unavailable profiles use
the safe fallback. Photos remain part of the later avatar integration. Source
music, sharing grants, quota and object storage are not writable by this function.

## Results

| Check | Result | Evidence |
| --- | --- | --- |
| New contract and handler unit tests | 13 passed | unit-tests.txt (local artifact) |
| New real DynamoDB cases | 25 passed | dynamodb-tests.txt (local artifact) |
| Existing Editor/link/direct-access/download DynamoDB suites | 37 passed, including protected replays | sharing-dynamodb-regressions.txt (local artifact) |
| New and existing infrastructure contracts | 19 passed (6 new + 13 existing) | infrastructure-all-contracts.txt (local artifact) |
| SAM validation and lint | Passed | sam-validation.txt (local artifact) |
| Actual HTTP snapshot through unchanged Dart model | Passed, three threads | dart-contract.txt (local artifact) |
| Python 3.12 production syntax | Four new modules passed | python312-syntax.txt (local artifact) |
| Full backend unit discovery | 863 passed, one existing billing failure | backend-regressions.txt (local artifact) |
| Same billing case in source without comments changes | Same 404-versus-200 failure | baseline-billing-test.txt (local artifact) |
| Existing SAM/OpenAPI/config scope comparison | Additions only, apart from one additive CORS header | scope-review.txt (local artifact) |
| Documentation freshness | Passed for this increment | docs-freshness.txt (local artifact) |

The 13 new unit cases are included in the 864-case backend run; do not add those
counts together. The failing billing case is
`test_toss_same_plan_legacy_one_time_renewal_starts_billing_checkout`. It also
fails in the saved pre-comments source copy with all four new modules absent
and the original config restored. Billing was not changed to mask that result.
An initial broader historical-sharing glob included an older replay without its
required archive. That unavailable artifact case is not claimed as verified; the
37-case result above is the complete four named affected suites with their
required archives supplied.

The DynamoDB cases use real SDK reads/transactions against a dedicated in-memory
loopback server, with unique fixture tables and synthetic identities. They cover
concurrent first posts, a duplicate committing between receipt/entity reads,
lost acknowledgements, session/account/membership/link revocation at commit,
expiry, locked/read-only workspace posting, Education privacy, filtered page
boundaries, stale cursors, tombstone privacy, capacity and immutable context.
They do not establish deployed IAM behavior or production service availability.

## Reproduction

From the repository root, use a Python environment with boto3/botocore and PyYAML.
The run used Python 3.14, boto3 1.43.112, PyYAML 6.0.3, DynamoDB Local 3.3.1 and
Dart 3.13.3. Production source was also compiled for syntax by Python 3.12.
Keep unit and DynamoDB runs in separate interpreters: unit support installs SDK
stubs, while the integration harness imports the real SDK first.

```sh
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=backend/app_api/tests python -m unittest -v test_project_comments
PYTHONDONTWRITEBYTECODE=1 python -m unittest discover -s backend/app_api/tests -p 'test_*.py'
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=tool/test python -m unittest project_comments_backend_contract_test cloud_rollout_contract_test
```

Start an isolated DynamoDB Local with `-inMemory -sharedDb -disableTelemetry`,
then set these test-only variables (the harness rejects non-loopback endpoints):

```sh
export AWS_EC2_METADATA_DISABLED=true
export AWS_ACCESS_KEY_ID=localtest
export AWS_SECRET_ACCESS_KEY=localtest
export AWS_DEFAULT_REGION=us-east-1
export CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:49352
export PYTHONDONTWRITEBYTECODE=1
export PYTHONPATH=backend/app_api/tests/integration
export PRO11_COMMENT_CONTRACT_OUTPUT=/tmp/pro11-actual-snapshot.json
python -m unittest -v test_project_comments_dynamodb
```

For the existing sharing replay suites, provide the exact existing
`CLOUD_EDITOR_SHARING_ROLLBACK_ARCHIVE`, `CLOUD_DIRECT_ACCESS_ROLLBACK_ARCHIVE`,
`CLOUD_LINK_SHARING_ROLLBACK_ARCHIVE` and `CLOUD_LINK_SHARING_ROLLBACK_SHA256`
artifacts required by their harnesses, then run:

```sh
python -m unittest -v test_cloud_editor_sharing_dynamodb test_cloud_link_sharing_dynamodb test_cloud_direct_access_dynamodb test_cloud_download_dynamodb
SAM_CLI_TELEMETRY=0 sam validate --template-file backend/app_api/template.yaml --lint --region us-east-1
dart --packages=.dart_tool/package_config.json docs/engineering/evidence/pro11_backend_create_read_20261016/validate_local_contract.dart docs/engineering/evidence/pro11_backend_create_read_20261016/actual-snapshot.json
dart tool/check_docs_freshness.dart --changed-file-list docs/engineering/evidence/pro11_backend_create_read_20261016/changed-files.txt
```

The saved actual snapshot (local artifact) contains synthetic fixture data.
Its validator assembles the returned entries and parses them through the existing
portable Dart model, checking Unicode, verified provenance, original context and
UUID identity. It is contract evidence, not newly wired app behavior.

Source/artifact hashes are in results.json (local artifact). The backend flag stays
false by default. Parent deletion/revocation already blocks access; physical
retention cleanup and remaining mutations must be integrated before enabling
cloud comments or connecting the app client.
