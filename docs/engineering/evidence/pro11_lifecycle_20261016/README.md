# PRO-11 parent/account lifecycle cleanup — 2026-10-16

The remaining backend lifecycle increment is implemented and checked. The existing
hourly upload-maintenance entry point now also discovers permanently removed
comment parents and removes their discussion records in bounded transactions.
No new table, index, queue, dependency, public route or schedule was introduced.
Cloud comments remain default off; nothing was deployed or enabled.

Only five production files change in this increment: the new maintenance helper,
private source routing in comment access/HEAD mutation, the scheduled entry point,
and its narrow SAM binding/permissions. Portable schema v1 and public operation
responses are unchanged. All 129 frontend/source/assets/test files in the saved
working-state inventory remain byte-identical. This is backend acceptance; no new
Figma, native device or live IAM claim is made.

## Lifecycle behavior

- Personal projects and Original/Frozen families use the actual canonical parent
  and personal owner account. Removing one family member, including Original,
  preserves the family discussion while the family survives. A whole/last-member
  deletion or permanently removed owner makes that discussion eligible for cleanup.
- Workspace/team discussion follows its project, workspace and organization.
  Removing the uploading user or changing their membership does not delete it.
  Actual organization purge is tested with a stale discovery entry for an unrelated
  personal/shared project, which remains untouched.
- Grant/link changes, member access expiry, suspension, locks, archival and
  `purge_pending` do not authorize permanent deletion. Deletion is driven by an
  absent or permanently deleted/purged authoritative parent, not inability of an
  individual user to read it.
- Strong reads plus conditional parent/account/HEAD checks precede the terminal
  marker. The review includes absent routing fields: a workspace/family binding
  added during cleanup invalidates the former personal-parent snapshot.
  Failed reads, rebinding, unknown schema and invalid identity preserve data.
- Terminal HEAD is retained and rejects late writes, old receipt retries and
  same-ID source recreation. Messages, context, identities and operation receipts
  are removed only after that terminal transaction. Live-document receipts have
  no TTL and are not touched.
- Per invocation: scan at most 1,000 physical table items, visit at most ten
  discussions, remove at most four batches of 90 records per discussion. The
  existing-table checkpoint retains unfinished partitions and resumes before
  further scanning. Conditional cursor updates tolerate overlapping workers.
  Lost responses, interrupted batches and retries do not restore bodies.
- Cleanup is independent of the public comments flag and uses the existing
  maintenance schedule control. A comments failure preserves the existing upload
  maintenance result. Physical deletion is asynchronous across scheduled runs.

Older staged HEADs without source metadata are retained until an authorized
mutation adds it; reads stay write-free. Inventory those rows before activation.
No production data/migration is claimed. Existing pre-reserve and capable-reader
requirements remain applicable. App cloud sync, assistance/translation, capture
and full ticket release acceptance remain later milestones.

## Verification

| Check | Result | Evidence |
| --- | --- | --- |
| All comments DynamoDB suites | 122 passed: 101 existing + 21 lifecycle | comments-dynamodb-tests.txt (local artifact) |
| Existing sharing/direct/link/download/family suites, including protected readers | 63 passed | sharing-dynamodb-tests.txt (local artifact) |
| Comments contract, upload maintenance and scheduled entry units | 35 passed | unit-tests.txt (local artifact) |
| Comments IAM/API and existing rollout contracts | 21 passed | infrastructure-tests.txt (local artifact) |
| Full backend discovery | 875 total, 874 passed, one existing billing failure | full-backend-tests.txt (local artifact) |
| Fresh imported snapshots through unchanged Dart model | Passed | dart-contract.txt (local artifact) |
| SAM lint / Python 3.12 syntax / scoped docs / whitespace / frontend preservation | Passed | sam-lint.txt (local artifact), python312-syntax.txt (local artifact), docs-freshness.txt (local artifact), scope-checks.json (local artifact), scope-checks.txt (local artifact) |

The full backend failure is
`test_api_billing.ApiBillingTests.test_toss_same_plan_legacy_one_time_renewal_starts_billing_checkout`
(expected 200, actual 404). It was independently reproduced before comments in
foundation acceptance (local artifact)
and is unchanged. This run does not mark full discovery green or modify billing.

The first local test attempts needed loopback sandbox access and the required
protected-reader archive environment variables; final recorded runs above use
the complete harness configuration. No product defect was attributed to that
initial test setup.

## Reproduction

Run a separate, in-memory loopback DynamoDB Local (this run: port 49360) with
telemetry disabled. Do not mix unit stubs with real-SDK integration in the same
interpreter. Set `PYTHONDONTWRITEBYTECODE=1`, use dummy `localtest` AWS credentials,
`AWS_EC2_METADATA_DISABLED=true` and `us-east-1`. The integration harness rejects
non-loopback endpoints. No repository dependency was added.

```sh
PYTHONPATH=backend/app_api/tests python -m unittest -v test_project_comments test_cloud_project_maintenance test_project_comment_maintenance
PYTHONPATH=tool/test python -m unittest -v project_comments_backend_contract_test cloud_rollout_contract_test
PYTHONPATH=backend/app_api/tests/integration CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:49360 python -m unittest -v test_project_comments_dynamodb test_project_comment_threads_dynamodb test_project_comment_changes_dynamodb test_project_comment_imports_dynamodb test_project_comment_lifecycle_dynamodb
sam validate --lint --template-file backend/app_api/template.yaml
dart tool/check_docs_freshness.dart --changed-file-list docs/engineering/evidence/pro11_lifecycle_20261016/changed-files.txt
```

Set `PRO11_COMMENT_IMPORT_CONTRACT_OUTPUT` to an existing temporary directory for
fresh synthetic import snapshots. Use the validator from the prior import evidence
with open/resolved/placeholder/deleted JSON; all four saved JSON files here are
synthetic fixtures.

For the 63 sharing checks, run `test_cloud_editor_sharing_dynamodb`,
`test_cloud_direct_access_dynamodb`, `test_cloud_link_sharing_dynamodb`,
`test_cloud_download_dynamodb` and `test_cloud_family_dynamodb` in a fresh process.
Supply the exact Editor, direct, link, family and corrected Frozen recovery
rollback archives required by their environment variables. Their paths and
SHA-256 values, source/artifact hashes and the scope inventory are in
results.json (local artifact). The isolated server was stopped after acceptance.
