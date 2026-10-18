# PRO-11 durable cloud replies — 2026-10-16

Cloud replies now use the existing thread composer, canonical device journal and
authorized `add_reply` API. This increment extends root posting; it adds no
backend production code, service, dependency, resource or IAM authority. The
feature remains off by default, with no deployment or activation.

## Behavior and boundaries

- Root and reply commands keep an immutable original request and operation UUID.
  Persistence succeeds before the composer clears or HTTP begins. Lost or
  malformed acknowledgements retry that same command without duplicate messages.
- Replies to a pending offline root wait for its acknowledgement. Multiple
  eligible replies preserve queue order. A paused parent holds its children;
  independent operations can still send. Existing finite retry budgets and
  Retry-After/backoff deadlines apply after reopen and explicit retry.
- Reply receipts contain parent metadata and the affected reply. Merging keeps
  fetched replies, pending children and newer tombstones. Own acknowledged
  entities remain until a complete incoming snapshot catches up to the receipt
  revision and actual entity versions.
- The journal retains own messages and the original root needed to display them,
  rather than copying other people's fetched reply history. The original opened
  request route is separate from the parent thread's member. This supports replies
  across authorized Original/Frozen views without pinning onto a different member
  or making broader family history available offline.
- Private journal v2 stores typed `pendingOperations`, frozen payloads and parent
  dependencies. Known root-only v1 journals upgrade before any send, preserving
  IDs, bodies, attempts and deadlines. Unknown/corrupt journals require existing
  explicit recovery. The portable comments schema remains v1.
- Personal owners, authorized team members and shared Viewers/Editors can reply
  without music-write permission. Offline queuing needs an established binding
  and explicit cached reply capability. An older cache without that capability
  waits for a successful read. Every actual POST rechecks current server access.
- Main and per-thread reply drafts survive restart. Invalid/IME input and disk
  failures retain the draft without sending. Denied, resolved or deleted parents
  pause queued delivery and retain text with attention status. Switching threads
  during persistence preserves the submitted reply and unrelated unsent drafts.
- Incoming snapshots still fetch only on reopen. No polling, closed-editor
  background service, music save or source mutation is introduced. Cloud
  resolve/reopen, edit/delete, historical import and portable materialization are
  later client steps. Local signed-out commenting retains its existing behavior.

The existing reply/card/list layout is reused. The only widget source change
allows the current metadata line to show status for each message, with its existing
ellipsis and styles. Cloud resolve/edit/delete actions remain gated.

## Verification

| Check | Result | Evidence |
| --- | --- | --- |
| Final broad client run, 50 suites | 1,118 passed; 11 opt-in journeys skipped in this command | command (local artifact), summary (local artifact), output (local artifact) |
| Root/reply posting and recovery within that run | All 42 passed, including 18 added reply cases | case names/results (local artifact) |
| Actual backend/SDK/DynamoDB comments transactions | All 125 passed | backend output (local artifact) |
| Native macOS/JUCE workflows | All three passed: cloud posting/replies, shared reading, signed-out local | native output (local artifact), backend counters (local artifact) |
| Changed comments implementation and test analysis | No issues | analysis (local artifact) |
| Scope, whitespace, docs freshness, Python 3.12 syntax | Passed | scope (local artifact), docs (local artifact), Python (local artifact) |
| Ordinary debug app restored with normal configuration | Passed | build (local artifact) |

The client cases cover other-author replies, personal/team/shared Viewer routes,
cross-member routing/privacy, offline parent dependencies, multiple queued replies,
legacy upgrade, sparse/lost/malformed receipts, newer deletions, account changes,
paused parents, independent operations, old cache capabilities, composing and
oversized text, disk failure and per-thread draft switching. Existing root, local,
timeline, sharing, cache, publication, bundle and download regressions also pass.

A new test reproduced a draft-loss edge before correction: completing a reply
marked unrelated unsaved main text as persisted. Reply posting now leaves global
draft-generation acknowledgement to the actual draft flush. The final broad run
includes the passing regression. See before (local artifact).

The 125 backend cases use real SDK transactions and cover access, creation,
replies, resolve/reopen, edit/delete, import and lifecycle behavior. Backend
production/API/IAM hashes are unchanged. Full backend discovery, Worker tests and
the 11 opt-in publication/download journeys were run at the preceding
[full checkpoint](../pro11_full_checkpoint_20261016/README.md); they were not
repeated for this client-only increment. That checkpoint documents an unrelated
billing failure and two unavailable historical rollback fixtures.

## Native and visual acceptance

The native posting journey uses the real editor/JUCE and actual HTTP/backend
handlers with synthetic signed fixture sessions and isolated DynamoDB Local.
It verifies a clip root and reply with separately lost successful responses,
close/reopen receipt recovery, an offline timeline root with a dependent reply,
offline unsent-reply restoration, resume without an incoming read, both existing
read-cache/journal recovery dialogs, final complete reopening and account clearing.
Local music/downloaded-sidecar bytes and backend source/sharing rows stay unchanged.

Counters (local artifact) show five reopen GETs and nine POST attempts
using five stable operation IDs: exactly three stored threads, five messages and
five receipts. The two other native journeys retain their existing shared-reading
and signed-out local coverage. The normal debug app was rebuilt after testing;
both isolated test servers were stopped after fixture cleanup.

The first native attempt checked clip count after comments readiness but before
music restoration finished. Its assertion failed at that startup boundary, while
the other two native journeys passed. The posting harness now waits for the
existing loading overlay to disappear before checking native clips. No music/editor
implementation or assertion was removed. The fresh final run passes all three.
The initial attempt (local artifact) remains recorded.

Reviewed actual pending/synced reply captures for row alignment, composer placement
and status fit. Fresh local phone/tablet widget and native screenshots were also
compared with the retained Figma exports, using direct screenshot crops:

- Pending cloud reply (local artifact), synced cloud reply (local artifact)
- Phone thread, composer and list comparison (local artifact)
- Landscape panel comparison (local artifact)
- Full native list comparison (local artifact), tool comparison (local artifact)
- Native local replies (local artifact), large-text phone (local artifact)

Existing editor chrome, panel widths, card geometry and assets are preserved.
Location/time/reply metadata follows the accepted plan. AI/Mixroom actions,
translation, final report/delete workflows, avatars and final complete-ticket
design acceptance remain later work. These images establish this increment's
layout; they do not claim the whole Figma feature is finished. Phone screenshots
are production widget renders; native captures use a one-clip audio-ready fixture.

## Reproduction and scope

Use the supported Flutter SDK with `CI=true`, `FLUTTER_SUPPRESS_ANALYTICS=true` and
`DART_SUPPRESS_ANALYTICS=true`. Client command (local artifact) contains the
exact 50-suite argument list. Native command (local artifact) records the
native argument list and fixture flags. Start a fresh in-memory DynamoDB Local on
port 49363, then run the bridge in a separate terminal:

```sh
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=backend/app_api/tests/integration CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:49363 python tool/test/project_comments_native_bridge.py
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=backend/app_api/tests/integration CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:49363 python -m unittest -v test_project_comments_dynamodb test_project_comment_threads_dynamodb test_project_comment_changes_dynamodb test_project_comment_imports_dynamodb test_project_comment_lifecycle_dynamodb
flutter build macos --debug --no-pub
dart tool/check_docs_freshness.dart --changed-file-list docs/engineering/evidence/pro11_cloud_replies_20261016/branch-changed-files.txt
```

Use the repository's real-SDK Python environment for the bridge/backend tests.
Stop the bridge first so it can clean its tables, then stop DynamoDB Local.
Other native app HTTP/telemetry is disabled by the recorded fixture flags.

The incremental diff (local artifact) isolates this step from the
already dirty branch. Scope checks (local artifact) compare 150 baseline
source/doc hashes: six comments production files, three test/harness files and
four docs changed. Music editor/timeline/project manager, feature configuration,
dependencies and all backend sources are byte-identical to the preceding state.
Results (local artifact) record final source and artifact hashes.

This is native-to-local-backend acceptance, with simulated failures and synthetic
accounts. Deployed two-account/two-device and physical iPhone/iPad acceptance remain
rollout work. Next contained client step: cloud resolve/reopen through the same
typed queue; remaining ticket milestones stay open.
