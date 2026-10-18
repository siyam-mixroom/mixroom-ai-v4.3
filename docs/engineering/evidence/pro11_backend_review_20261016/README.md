# Comments create/read review — 2026-10-16

The review found three concrete portable-contract defects and fixed them within
the existing create/read implementation. It does not add endpoints, tables,
permissions, client wiring or UI changes. The backend remains default off.

1. The server accepted an anchor whose immutable creation context named another
   clip or disagreed with the timeline time/lane. The existing Dart model rejects
   the resulting thread. Creation now rejects that disagreement before storage.
2. Optional language tags accepted blank text, surrounding whitespace and control
   characters, which the Dart model rejects. They now use the existing identifier
   validator while retaining the 64-character limit; callers can omit the field.
3. A deleted parent blanked its messages but did not project a message deletion
   timestamp. The Dart model therefore rejected the empty text. The response now
   carries the parent timestamp for a message not already marked deleted. This
   applies to both reads and receipt replay; it does not add a deletion mutation.

New regressions fail against the pre-fix source: unit (local artifact) and
real DynamoDB (local artifact). The unchanged Dart model also rejects each
corresponding malformed snapshot. Existing synthetic timeline/MIDI test fixtures
were corrected to describe matching creation contexts rather than assert that
invalid thread combinations were acceptable.

## Verification

| Check | Result | Evidence |
| --- | --- | --- |
| Comments unit suite | 15 passed, two new cases | unit-tests.txt (local artifact) |
| Real DynamoDB comments suite | 28 passed, three new cases plus stronger tombstone coverage | dynamodb-tests.txt (local artifact) |
| Existing sharing/download DynamoDB suites | 37 passed, including protected rollback replays | sharing-dynamodb-regressions.txt (local artifact) |
| Existing/new infrastructure contracts | 19 passed | infrastructure-tests.txt (local artifact) |
| Actual timeline/MIDI and tombstone snapshots through unchanged Dart model | Passed; malformed pre-fix shapes rejected | dart-contract.txt (local artifact) |
| Full backend unit discovery | 865 passed, same existing billing failure | backend-regressions.txt (local artifact) |
| Python 3.12 syntax | Passed | python312-syntax.txt (local artifact) |
| Documentation and scoped whitespace | Passed | docs-freshness.txt (local artifact), scope-review.txt (local artifact) |

The full run has 866 cases; its 15 comment unit cases overlap the focused run.
The unchanged failure is
`test_toss_same_plan_legacy_one_time_renewal_starts_billing_checkout`, also
reproduced before the comments source existed (local artifact).
No billing change is included.

The additional large-discussion case posts 40 threads with bounded Korean
context, then requests 100 entries. The database returns a byte-limited page
before that entry count, and the read follows its cursor to recover all 80
thread/message entries at revision 40. This exercises the actual
[DynamoDB pagination limit](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/Query.Pagination.html),
without changing the pagination implementation.

The review also traced current access snapshots and transactional conditions for
personal owners, direct/link Viewers, Editors and workspace members; account,
session, membership, scope/privacy, expiry and link-reset races; HEAD contention;
lost acknowledgements and duplicate delivery; cursor access/revision binding;
member filtering; capacity and source-write isolation. No further concrete
regression was found in this bounded create/read scope. Real DynamoDB Local
tests do not establish deployed IAM behavior or production availability.

## Reproduction

Use the [foundation environment and commands](../pro11_backend_create_read_20261016/README.md#reproduction).
This review uses a separate in-memory loopback DynamoDB Local on port 49353.
Set `PRO11_COMMENT_EDGE_CONTRACT_OUTPUT` to an existing temporary directory to
export the two additional synthetic HTTP snapshots. Run unit and real-SDK
integration suites in separate interpreters as described there.

```sh
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=backend/app_api/tests python -m unittest -v test_project_comments
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=backend/app_api/tests/integration python -m unittest -v test_project_comments_dynamodb
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=tool/test python -m unittest -v project_comments_backend_contract_test cloud_rollout_contract_test
PYTHONDONTWRITEBYTECODE=1 python -m unittest discover -s backend/app_api/tests -p 'test_*.py'
dart --packages=.dart_tool/package_config.json docs/engineering/evidence/pro11_backend_review_20261016/validate_review_contract.dart docs/engineering/evidence/pro11_backend_review_20261016/actual-anchors.json docs/engineering/evidence/pro11_backend_review_20261016/actual-tombstone.json
dart tool/check_docs_freshness.dart --changed-file-list docs/engineering/evidence/pro11_backend_review_20261016/changed-files.txt
```

The saved snapshots contain synthetic fixture data. Source and artifact hashes
are recorded in results.json (local artifact). Replies, remaining mutations,
historical imports, physical cleanup and client synchronization remain separate
increments; the review does not claim those workflows are implemented.
