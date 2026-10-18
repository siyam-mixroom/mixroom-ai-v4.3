# PRO-11 lifecycle follow-up review — 2026-10-16

The review found and corrected three cleanup-progress issues. The only production
change is in `project_comment_maintenance.py`; source authorization, operation
handling, terminal transaction guards, public contracts, IAM and UI are unchanged.
No deployment or activation occurred.

1. **Byte-limited cleanup pages.** The helper inferred completion from an item
   count even though DynamoDB can stop at its byte limit first. It could drop the
   pending checkpoint with bodies still present. Cleanup now follows the actual
   page continuation signal and checks two projected keys after a purge visit to
   determine whether anything besides terminal HEAD remains. Existing four-batch,
   90-record, ten-document bounds remain. The regression posts 100 valid comments
   with large factual context and exercises real byte-limited pages; unfinished
   deletion resumes without another table scan and finishes with HEAD only.
2. **Abandoned sharing preparation.** An unbound, unpublished `preparing` group
   placeholder was treated as a surviving family after its private project was
   permanently deleted. Cleanup now distinguishes that placeholder from a bound
   or published family. The test uses actual private-project deletion after
   `ensure_cloud_project_group`. An earlier test incorrectly called that unbound
   placeholder a surviving family; it is corrected. The actual published
   Original/Frozen deletion test is retained and passes.
3. **A pending document requiring review.** A document queued after a read failure
   could later have an unknown/rebound state and remain pending forever, blocking
   further discovery. Such permanent per-document errors now preserve/log the
   document and release its priority checkpoint; transient storage/runtime errors
   continue to retry. The regression confirms another deleted project is cleaned
   while the rebound workspace discussion remains unchanged.

All three regressions fail against the accepted pre-review helper:
before-regressions.txt (local artifact). They pass after the focused
correction. No data format, index, resource, dependency or service was added.

| Check | Result | Evidence |
| --- | --- | --- |
| Lifecycle suite | 23 passed | lifecycle-tests.txt (local artifact) |
| All comments transaction suites | 124 passed: 101 operation + 23 lifecycle | comments-dynamodb-tests.txt (local artifact) |
| Existing sharing/direct/link/download/family suites, with protected readers | 63 passed | sharing-dynamodb-tests.txt (local artifact) |
| Comments contract and both maintenance unit suites | 35 passed | unit-tests.txt (local artifact) |
| Comments API/IAM and existing rollout contracts | 21 passed | infrastructure-tests.txt (local artifact) |
| Python 3.12 syntax, scope, whitespace and docs | Passed | python312-syntax.txt (local artifact), scope-checks.json (local artifact), scope-checks.txt (local artifact), docs-freshness.txt (local artifact) |

Full backend discovery, SAM lint and the Dart portable contract were not repeated:
this change is limited to physical maintenance progress, with the other four
lifecycle production files, public contract/model and SAM hashes unchanged.
The [prior acceptance](../pro11_lifecycle_20261016/README.md) remains the broader
record: full backend 874/875 passes with one independently reproduced existing
billing failure; SAM lint and portable contracts passed. This review does not
claim a new fully green backend discovery or native/live-service acceptance.
All 129 frontend files in the saved scope inventory are unchanged.

The review uses a fresh in-memory DynamoDB Local at loopback port 49361, the same
SDK/runtime setup and dummy credentials as the original increment. It verifies
the five existing rollback archive hashes before protected replay. Keep real-SDK
integration and stubbed unit tests in separate interpreters; no repository
dependency was added. The isolated server was stopped after acceptance.

```sh
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=backend/app_api/tests python -m unittest -v test_project_comments test_cloud_project_maintenance test_project_comment_maintenance
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=tool/test python -m unittest -v project_comments_backend_contract_test cloud_rollout_contract_test
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=backend/app_api/tests/integration CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:49361 python -m unittest -v test_project_comments_dynamodb test_project_comment_threads_dynamodb test_project_comment_changes_dynamodb test_project_comment_imports_dynamodb test_project_comment_lifecycle_dynamodb
dart tool/check_docs_freshness.dart --changed-file-list docs/engineering/evidence/pro11_lifecycle_review_20261016/changed-files.txt
```

Protected sharing replay uses the same modules and archive environment variables
listed in [original reproduction](../pro11_lifecycle_20261016/README.md#reproduction).
Source and artifact hashes are in results.json (local artifact). Existing staged
HEAD inventory, capable-reader, pre-reserve and release gates remain unchanged.
Cloud client integration remains the next feature milestone.
