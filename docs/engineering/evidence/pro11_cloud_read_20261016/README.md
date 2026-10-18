# PRO-11 project binding and comment reading — 2026-10-16

This is the first cloud client slice, behind default-off
`CLOUD_PROJECT_COMMENTS_ENABLED`. It adds authenticated reads and account-scoped
cached display for personal, shared Original/Frozen, and team workspace projects.
No deployment, activation, outgoing operations or new dependencies are included.

The server now returns `project_binding` on every successful snapshot page,
including empty discussions. The client checks the actual account, requested
project, canonical ID and source scope; shared recipients also require the
existing verified DAW opening context. Retained share links use the existing
capability header path. Project JSON and cached references confer no permission.

All pages must agree on binding, revision and capabilities before the snapshot is
installed. The reader bounds page/aggregate sizes and retries changing snapshots
at most twice. It fetches once per opening; panel/tool/visibility changes do not
fetch. Account/session changes cancel work and clear visible discussion. Failed,
partial, malformed or stale reads cannot replace a complete cache.

Read views live outside replaceable project directories, under one account and
canonical namespace with a separate derived view per opened member. Only that
member is retained offline; a fresh response can additionally show other currently
authorized members in the list. Those threads never pin onto this member's
coincidentally matching clip IDs. Restricted Frozen reads preserve the Original
view. There is no outbox in these views. One canonical writable base/outbox,
local-to-cloud imports, portable sidecar materialization, copy/version/Frozen
integration and cloud mutations remain later work in milestone 3.

Final review reproduced a personal-to-shared conversion bug: a stale cache locator
blocked the fresh authorized read. A mismatched old view is now skipped while its
file and canonical identity guard are retained. The regression fails before the
fix (before (local artifact)) and passes in the final suite.

| Check | Result | Evidence |
| --- | --- | --- |
| New read/binding/cache tests | 19 passed, included below | client-tests.txt (local artifact) |
| Scoped client regression suites | 337 passed | client-tests.txt (local artifact) |
| Real SDK/DynamoDB Local comments suites | 125 passed | backend-comments-tests.txt (local artifact) |
| Backend contract unit tests | 22 passed | backend-unit-tests.txt (local artifact) |
| API/IAM and existing rollout contracts | 21 passed | infrastructure-tests.txt (local artifact) |
| Native macOS/JUCE workflows | 2 passed: shared Viewer reading and signed-out local commenting | native-acceptance.txt (local artifact) |
| New client/controller/test analysis | No issues | core-analysis.txt (local artifact) |
| Existing editor/UI analysis | No errors; 254 existing warnings/info, none on changed lines | editor-analysis.txt (local artifact), scope-checks.json (local artifact) |
| Normal macOS debug build | Passed; reader flag remains off | restore-debug-build.txt (local artifact) |
| Python 3.12 syntax, whitespace, documentation | Passed | python312-syntax.txt (local artifact), docs-freshness.txt (local artifact), scope-checks.txt (local artifact) |

The native cloud test runs the real editor and JUCE engine with a local HTTP server
serving an actual synthetic backend snapshot (local artifact), exported
after `test_owner_viewer_editor_post_with_verified_authors_and_unchanged_sources`
using `case.request(actor="recipient")`. It opens a verified Viewer cache three
times: successful read; changed remote text visible only after reopen; then a 503
with the last complete view retained. It verifies real clip admission, the Comment
tool, disabled cloud mutations, unchanged music/downloaded-sidecar bytes and
account clearing. All other HTTP is blocked. This is native acceptance with an
isolated backend fixture, not deployed end-to-end cloud/multi-device acceptance.
The signed-out native test independently posts/replies, preserves the AI draft,
follows a moved clip, resolves/reopens and persists local comments. The final
personal-to-shared locator correction is covered
by the client regression suite after this native run.

Both cloud states were visually inspected in the existing comments layout:
successful read (local artifact), cached fallback (local artifact).
No unrelated UI layout or music editing behavior was changed.

Reproduce using the repository-supported Flutter SDK:

```sh
flutter test --no-pub test/project_comments_cloud_read_test.dart test/project_comments_test.dart test/project_comments_store_test.dart test/project_comments_controller_test.dart test/project_comment_anchor_resolver_test.dart test/project_comments_portability_test.dart test/project_comments_ui_test.dart test/audio_timeline_interactions_test.dart test/shared_cloud_cache_test.dart test/verified_cloud_project_cache_test.dart test/projects_cloud_open_contract_test.dart test/cloud_open_resolver_test.dart test/cloud_project_service_test.dart
flutter test --no-pub -d macos integration_test/project_comments_cloud_read_macos_test.dart integration_test/project_comments_macos_test.dart --dart-define=PRO11_CLOUD_READ_SNAPSHOT="$PWD/docs/engineering/evidence/pro11_cloud_read_20261016/actual-snapshot.json" --dart-define=PRO11_VISUAL_EVIDENCE="$PWD/docs/engineering/evidence/pro11_cloud_read_20261016" --dart-define=APP_API_BASE_URL=http://127.0.0.1:1 --dart-define=SUBSCRIPTION_API_BASE_URL=http://127.0.0.1:1 --dart-define=LLM_PROXY_API_BASE_URL=http://127.0.0.1:1 --dart-define=POSTHOG_API_KEY= --dart-define=SENTRY_DSN= --dart-define=APP_ENABLE_PROJECT_SNAPSHOT_TELEMETRY=false
flutter build macos --debug --no-pub
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=backend/app_api/tests/integration CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:49362 python -m unittest -v test_project_comments_dynamodb test_project_comment_threads_dynamodb test_project_comment_changes_dynamodb test_project_comment_imports_dynamodb test_project_comment_lifecycle_dynamodb
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=backend/app_api/tests python -m unittest -v test_project_comments
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=tool/test python -m unittest -v project_comments_backend_contract_test cloud_rollout_contract_test
dart tool/check_docs_freshness.dart --changed-file-list docs/engineering/evidence/pro11_cloud_read_20261016/changed-files.txt
```

Use a fresh in-memory DynamoDB Local and real-SDK interpreter, separately from the
stubbed unit-test interpreter, as documented in the prior lifecycle acceptance.
This run's loopback server was stopped. The full backend discovery was not rerun
for the additive read field; the previously reproduced unrelated billing failure
remains documented in the earlier acceptance. Source/artifact hashes and scope
inventory are in results.json (local artifact) and changed-files.txt (local artifact).
