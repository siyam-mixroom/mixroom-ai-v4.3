# Test report

PR #2's merge base is `c8584a968`. The GitHub base merge commit `6f441846` has the same file tree. The independently reviewed PR head was `282b4f35`. Local checks use Flutter 3.47.4, Dart 3.13.3 and the locked CI Python 3.12 environment.

| Check | Baseline | Final local result |
|---|---|---|
| `make test-local` | 265 passed, 4 skipped, 1 failed before local pgvector was started. The bridge latency test began before its fake gateway subscribed. | 297 passed, 2 skipped, and 9 subtests passed against disposable Postgres and Redis. The two explicit opt-ins are the live-provider smoke and the separately executed native fixture. |
| `make lint` | Passed. | Passed. |
| `make typecheck` | 50 errors and 3 warnings at the merge base. | Zero errors and warnings. The reviewed PR head reproduced 42 errors and 3 warnings before this increment. |
| `make contracts` and `make catalog` | Bare host Python lacked `jsonschema`. | The canonical V4 catalog preserves all 61 command definitions. CI checks generated Flutter capabilities and identifiers. Replay and steering samples pass schema validation. |
| `make docs-check`, `make knowledge-check`, `make patterns-check` | Passed. | Passed. |
| Pinned Dart analysis | 346 findings in AI sources and the editor. | Focused session, protocol and journal analysis passed. Broader analysis had 342 existing warning and info findings, with zero errors. |
| Flutter unit and widget checks | 66 focused tests passed. An isolated baseline rerun reproduced the two existing MIDI contract failures. | 428 passed and 4 skipped across the V4, V3 and chat composer contract tests. Progress states, revision ordering, cancellation and V4 follow-ups are covered. |
| `dart run tool/check_ai_ip_boundary.dart --static` | Passed. | Passed. |
| `dart run tool/check_docs_freshness.dart --changed-file-list …` | Baseline unchanged. | Passed against the refactor files, including new docs. The user's pre-existing Podfile lock diff was excluded. |
| Disposable PostgreSQL Alembic and Redis | Docker was stopped at baseline collection. | Fresh migration and a disposable downgrade/upgrade round trip passed. Redis AOF retained a synthetic event and receipt across a container restart. Compose configuration validation passed. |
| WebSocket, gateway, worker and fake DAW | Existing latency fixture timed out at startup. | Both wire modes passed over real WebSockets with the worker, Postgres and Redis. The final reply was recoverable from Postgres after the Redis event history was removed. |

## V3 compatibility and admin checks

All 506 LLM proxy tests and 547 subtests passed with fixture credentials and a loopback-only AWS endpoint. The six previously reported failures reproduced at the merge base. Five involved offline adapters missing the separate `forward_decision` call. The 512-note fixture also asserted that a private compatibility marker was present in provider context, where the contract intentionally omits it. The updated fixtures exercise reply-review timeouts and accounting, the 512-note acceptance boundary, and rejection at 513. V3 HTTP handlers and frozen assets were retained.

The admin site passed all 15 Node tests in a network-disabled Node 22 container. The app API passed 19 local tests for prompt limits, runtime settings and the producer capture whitelist with AWS calls stubbed and the endpoint confined to loopback.

A repository-wide Flutter run found 4,592 passes, 28 skips and 27 failures. Isolated reruns reproduced 26 of those cases at the merge base, including the missing-plugin widget timeout and existing editor contract checks. The remaining check asserted that the composer never accepted a second message during an active turn. Its updated assertions cover the V3 submission guard and the V4 steering, queued follow-up and Stop paths. The focused suite passed after the update.

## Native macOS

The first V3 native run stopped before launch because the FFmpeg dylib fallback was missing. With a fallback assembled from the installed libraries, an early transport run failed the metronome assertion and a later run stalled while loading. The fixture had been waiting for controller attachment and rows, which precede native readiness. It now waits for the actual `project_ready` state. The focused `V3 transport success is rollback-capable but not user Undo` case passed on macOS with that wait, including metronome, loop, restart and unchanged undo depth. The detached baseline debug log reader had exited before its case ran, so the original cause has limited baseline evidence.

The V4 native delivery fixture passed on macOS with the same FFmpeg fallback directory and a loopback `AI_AGENT_BASE_URL`. `integration_test/ai_agent_native_delivery_test.dart` runs the real editor and JUCE on a disposable project. A scripted WebSocket gateway requests a tempo edit, drops the connection before sending the final reply, and replays the batch on reconnect. Both receipts carried the same project digest. The editor recorded one undo entry and undo restored the original tempo.

The opt-in `test_real_native_editor_gateway_worker_and_storage` launches `integration_test/ai_agent_full_stack_test.dart` against the real FastAPI gateway, worker, Postgres and Redis. Extending the test to MIDI found that the native executor replaced explicitly supplied note velocities with its default and rolled back when exact readback failed. Exact prepared MIDI now retains the supplied velocities. The expanded fixture passed on macOS in 72.38 seconds including the build. It verified a conversational answer without mutation, two atomic batches for tempo and MIDI, the note pitches and velocities, a lost receipt and replay with the same batch ID and digest, two Undo operations, and the transcript on disk.

Run the fixture with `AI_AGENT_WS_STORAGE_TESTS=1 AI_AGENT_NATIVE_E2E=1 uv run pytest -q tests/test_ws_storage_integration.py -k real_native` using disposable migrated services and a native Flutter target. Set `AI_AGENT_NATIVE_DEVICE` to select a simulator or emulator. For Android, set `AI_AGENT_NATIVE_PORT` to an unused host port and forward the same port with `adb -s <device> reverse tcp:<port> tcp:<port>`. The mobile fixture sends app lifecycle events during the active edit.

| Native or storage scenario | Evidence |
|---|---|
| Structured progress, steering, cancellation and approval | Covered by focused Flutter tests and backend graph/socket tests. Native coverage of all four together is open. |
| Conversation reopening and app process restart | A Flutter session recovery test opens the same journal after receipt. End-to-end native process restart is open. |
| Read-only access | Backend manifest gating and editor mutation checks are exercised outside the combined native fixture. |
| Redis restart and failover | Redis AOF survived one container restart. Real socket tests cover missing queue entries and streams. Replica promotion is unverified. |
| iOS lifecycle | The iPhone 17 simulator booted, but Flutter stopped before launch because `Runner.xcworkspace` was missing. In an isolated checkout, CocoaPods could not finish downloading `onnxruntime-c` because `download.onnxruntime.ai` presented a certificate with a hostname mismatch. |
| Android lifecycle | No Android SDK, ADB or emulator target was available on the host. |

Deterministic production coverage includes an agent that plans and builds a song, inspects the result, transposes the selected bass clip, and compares a second verified preview. A separate regression case supplies the fallback estimate after a render failure. The workflow keeps earlier receipts, skips mastering edits, and reports the unavailable preview. Flutter tests the estimate payload for the absence of a preview path or upload ID. Live models and producer listening were not used.

Additional [fault scenarios](RELIABILITY_TEST_REPORT.md) and [timing measurements](PERFORMANCE_BASELINE.md) are recorded separately.

## Final acceptance fixture

The regression run at `795d53cc` passed 301 backend tests and 9 subtests with 5 opt-ins skipped, 506 V3 proxy tests and 547 subtests, and 428 focused Flutter tests with 4 skipped. Python type checking reported 0 errors and warnings. Contract generation, AI IP boundary, documentation, knowledge and pattern checks passed. A fresh database migrated to `0009`, downgraded to `0008`, and upgraded again. All six GitHub jobs passed on that commit.

The repository-wide Flutter suite ran with the pinned toolchain and concurrency 6 on both `c8584a968` and `795d53cc`. The merge base had 4,583 passes, 28 skips, and 29 failures. The acceptance commit had 4,593 passes, 28 skips, and 26 failures. Every failing test on the acceptance commit was also a failing test on the merge base. An earlier concurrent run produced six additional failures that passed on both sides in isolated reruns of the three affected files.

Run the acceptance suites from the exact PR head. Use distinct PostgreSQL databases and Redis namespaces when running separate real-storage pytest processes concurrently. The worker intentionally scans all outstanding runs in its database.

```sh
cd backend/ai_agent
uv sync --extra dev
uv run alembic upgrade head
AI_AGENT_WS_STORAGE_TESTS=1 uv run pytest -q
AI_AGENT_WS_STORAGE_TESTS=1 AI_AGENT_NATIVE_E2E=1 \
  uv run pytest -q tests/test_ws_storage_integration.py -k real_native
AI_AGENT_WS_STORAGE_TESTS=1 AI_AGENT_TEST_REDIS_REPLICA_URL=redis://127.0.0.1:6380/0 \
  uv run pytest -q tests/test_ws_storage_integration.py -k promoted_replica
```

Use a disposable loopback `*_test` PostgreSQL 16 database with pgvector and the matching `DATABASE_URL` and `DATABASE_URL_SYNC` settings. The promotion test requires a dedicated Redis 7 primary matching `REDIS_URL`, an online replica on the second loopback port, and access to the Redis replication commands. Expect the test to leave the replica promoted. It keeps the old primary online, forces loss of the resume job, and verifies a single accepted choice and verified edit on the new endpoint. The Postgres-backed approval checkpoint recovery and real role change passed in the fixture.

The native fixture uses a scripted model and calls the actual production graph, Flutter editor, JUCE, WebSocket gateway and worker. Its `standard` variant passed on macOS at `795d53cc`. It verifies approval, stale and conflicting choices, steering before the setup receipt is accepted without a task plan on screen, verified continuation after worker-task interruption, cancellation and rollback before the in-progress batch commits, and a write-permission freeze at dispatch. An attempted follow-up write against the frozen project generates no server run. The `uncertain` run passed separately after withholding the first verified local receipt and interrupting the worker. It produced one local edit and a server `unknown_outcome` with no replay.

The native `restart` variant also passed at `795d53cc`. It terminated the app after the terminal reply was written to the local inbox and checked that the same reply was absent from the project file at that point. A second process reopened the project with its previously saved tempo and MIDI changes and autosaved exactly one recovered reply. The editor restores the inbox before preparing project context or waiting for startup dialogs.

An aged-file retention probe confirmed that pruning preserves the active run, a terminal completion, and the marker for an interrupted batch. It removed an expired batch's verified receipt. The server retention test also preserves nonterminal runs.

For macOS use Flutter 3.47.4, Xcode and the checkout's configured FFmpeg library fallback via `MIXROOM_DYLIB_FALLBACK_DIR`. Set `AI_AGENT_NATIVE_DEVICE` for the mobile lifecycle path. On iOS the host uses Xcode 27.2, the iOS 27.2 simulator runtime and CocoaPods 1.17.0. Run `flutter pub get` and `pod install --project-directory=ios` to create `Runner.xcworkspace`. The current Podfile excludes arm64 on the simulator for the pinned FFmpeg binary, so the simulator build must support x86_64 on Apple Silicon. CocoaPods remains blocked before workspace creation by TLS hostname validation on the pinned `onnxruntime-c` 1.22.0 archive.

For Android install the Android SDK platforms 35 and 36, platform-tools, and NDK `28.2.13676358` used by the app and JUCE plugin. Boot a supported ABI emulator at API 29 or later, select it in `AI_AGENT_NATIVE_DEVICE`, and use the fixed-port `adb reverse` setup above. The Android host tooling and emulator are absent here. Both mobile targets remain unverified. Real desktop process termination tests are separate from the fixture's in-app mobile pause and resume events.
