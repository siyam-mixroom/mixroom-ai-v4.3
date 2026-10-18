# PRO-11 durable cloud thread creation — 2026-10-16

New cloud comment threads now use the existing authorized `create_thread` API.
The client commits the optimistic root, immutable operation UUID and pending
metadata atomically before HTTP, then folds a validated receipt and own entities
into the same journal while removing that pending operation. Unknown schema,
corrupt data, identity mismatch and disk failure preserve existing work.

One account/canonical journal is shared by Original/Frozen openings, outside all
replaceable music folders. Read snapshots remain separate derived member caches.
The opened member drains independently; another member's queued work waits safely
until that member opens. The journal also persists member-specific new-root drafts.
No background service, dependency, backend production change, resource or IAM
change was added. The existing client flag remains off by default.

Outgoing retry uses the same operation and payload after uncertain delivery.
Attempts and retry times survive restart, automatic retries are finite, and
permission/validation/conflict failures pause the operation. Manual retry, resume
and reopen retain Retry-After/backoff deadlines. Read and create timeouts abort
their individual request, not the cached editor session. Incoming snapshots still
fetch only on reopen. Queue/receipt updates never fetch unrelated discussion.

Own overlays merge thread/message versions and preserve fetched replies and newer
tombstones. An acknowledgement is pruned only after a complete snapshot catches
up to its receipt revision and actual returned entity versions. This matters when
an old receipt returns entities changed since its original commit. Concurrent
openings cannot remove their own already-visible changes. New over-capacity roots
are rejected before saving/sending; a full refreshed view preserves pending work
and reports the display limit instead of throwing from a listener.

Personal owners, read-authorized workspace members and verified shared Viewers or
Editors use the same path. Tokens remain in existing bearer/capability headers,
not files or URLs. Cached binding/create capability permits offline queueing;
every actual POST still requires current server authorization. A first-ever
offline cloud opening cannot invent a verified binding. Signed-out local comments
retain their existing behavior. Cloud replies, resolve/reopen, edits/deletions,
historical imports, portable materialization/copies/versions/Frozen projections,
AI and translation remain later increments.

| Check | Result | Evidence |
| --- | --- | --- |
| Focused posting/recovery cases | 22 passed | posting-tests.txt (local artifact) |
| Full scoped client regressions | 359 passed | client-tests.txt (local artifact) |
| Real SDK/DynamoDB comments transactions | 125 passed | backend-tests.txt (local artifact) |
| Native macOS/JUCE workflows | 3 passed: posting, read-only shared, signed-out local | native-acceptance.txt (local artifact) |
| Scoped implementation/test analysis | No issues | core-analysis.txt (local artifact) |
| Existing editor analysis | No errors/new diagnostics; 192 inherited warnings/info | editor-analysis.txt (local artifact), scope-checks.json (local artifact) |
| Ordinary debug app restored | Passed, comments flag off | restore-debug-build.txt (local artifact) |
| Python 3.12 syntax, whitespace, docs | Passed | python312-syntax.txt (local artifact), scope-checks.txt (local artifact), docs-freshness.txt (local artifact) |

The posting native test runs the real editor/JUCE and real HTTP against
`project_comments_native_bridge.py`, which uses existing synthetic accounts and
signed fixture sessions with the actual backend handlers and DynamoDB Local.
All other app HTTP is blocked. It posts a clip root, loses the successful response,
closes/reopens and recovers the same receipt; then posts a timeline root offline,
reopens offline and syncs through the app-resume boundary without another GET.
It verifies unchanged local music/downloaded-sidecar bytes and backend source/
sharing rows, disabled later cloud actions, and account-switch clearing.

Backend counters (local artifact) show four POST attempts using two
operation IDs, exactly two stored threads and two receipts, three reopen GETs,
and unchanged sources. This is isolated native-to-real-local-backend acceptance,
not deployed multi-account/cloud acceptance. The other two native tests retain
their existing read-only synthetic HTTP and signed-out offline coverage. Capacity
and malformed-journal boundaries are covered by the focused client tests.

The existing layout was visually inspected with the new status labels:
pending root (local artifact), synced list (local artifact),
offline pending list (local artifact). UI changes are confined to comment
status, create/reply gating and retry in the existing help popup. The editor adds
one outgoing app-resume callback; the timeline and backend sources are unchanged.

Reproduction (use the supported Flutter SDK and a separate real-SDK Python
interpreter; start a fresh in-memory DynamoDB Local at loopback port 49363):

```sh
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=backend/app_api/tests/integration CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:49363 python tool/test/project_comments_native_bridge.py
flutter test --no-pub test/project_comments_cloud_post_test.dart test/project_comments_cloud_read_test.dart test/project_comments_test.dart test/project_comments_store_test.dart test/project_comments_controller_test.dart test/project_comment_anchor_resolver_test.dart test/project_comments_portability_test.dart test/project_comments_ui_test.dart test/audio_timeline_interactions_test.dart test/shared_cloud_cache_test.dart test/verified_cloud_project_cache_test.dart test/projects_cloud_open_contract_test.dart test/cloud_open_resolver_test.dart test/cloud_project_service_test.dart
flutter test --no-pub -d macos integration_test/project_comments_cloud_post_macos_test.dart integration_test/project_comments_cloud_read_macos_test.dart integration_test/project_comments_macos_test.dart --dart-define=PRO11_CLOUD_POST_URL=http://127.0.0.1:49364 --dart-define=PRO11_CLOUD_READ_SNAPSHOT="$PWD/docs/engineering/evidence/pro11_cloud_read_20261016/actual-snapshot.json" --dart-define=PRO11_VISUAL_EVIDENCE="$PWD/docs/engineering/evidence/pro11_cloud_post_20261016" --dart-define=APP_API_BASE_URL=http://127.0.0.1:1 --dart-define=SUBSCRIPTION_API_BASE_URL=http://127.0.0.1:1 --dart-define=LLM_PROXY_API_BASE_URL=http://127.0.0.1:1 --dart-define=POSTHOG_API_KEY= --dart-define=SENTRY_DSN= --dart-define=APP_ENABLE_PROJECT_SNAPSHOT_TELEMETRY=false
flutter build macos --debug --no-pub
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=backend/app_api/tests/integration CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:49363 python -m unittest -v test_project_comments_dynamodb test_project_comment_threads_dynamodb test_project_comment_changes_dynamodb test_project_comment_imports_dynamodb test_project_comment_lifecycle_dynamodb
dart tool/check_docs_freshness.dart --changed-file-list docs/engineering/evidence/pro11_cloud_post_20261016/changed-files.txt
```

Run the bridge in its own terminal and stop it before stopping DynamoDB Local.
Both isolated processes were stopped after this run. Backend production/API/IAM
hashes match the preceding read acceptance; full backend discovery and live rollout
were not repeated. The earlier independently reproduced billing test failure is
unrelated and remains documented. Final source/artifact hashes and changed files
are in results.json (local artifact) and changed-files.txt (local artifact).
