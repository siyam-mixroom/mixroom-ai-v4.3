# Test report

Baseline `c8584a968`, using Flutter 3.47.4 and Dart 3.13.3. Backend comparison uses the locked CI Python 3.12 environment.

| Check | Baseline | Final local result |
|---|---|---|
| `make test-local` | 265 passed, 4 skipped, 1 failed before local pgvector was started. The bridge latency test began before its fake gateway subscribed. | 288 passed, 1 live-provider smoke skipped, 9 subtests passed. This includes pgvector and the opt-in recovery tests against disposable Postgres and Redis. |
| `make lint` | Passed. | Passed. |
| `make typecheck` | 50 errors and 3 warnings. | 42 errors and 3 warnings remain. The same isolated Python environment reported 50 errors and 3 warnings on the baseline. |
| `make contracts` and `make catalog` | Bare host Python lacked `jsonschema`. | Make now uses the locked environment. The regenerated catalog matches all 61 commands byte-for-byte. Replay frames pass schema validation. |
| `make docs-check`, `make knowledge-check`, `make patterns-check` | Passed. | Passed. |
| Pinned Dart analysis | 346 findings in AI sources and the editor. | Focused session, protocol and journal analysis passed. Broader analysis had 342 existing warning and info findings, with zero errors. |
| Flutter unit and widget checks | 66 focused tests passed. An isolated baseline rerun reproduced the two existing MIDI contract failures. | `flutter test --no-pub -r expanded test/ai_agent_*_test.dart test/ai_v3_*_test.dart` passed 424 tests and skipped 4. The two MIDI assertions now cover the explicit note-velocity preservation introduced in the baseline. |
| `dart run tool/check_ai_ip_boundary.dart --static` | Passed. | Passed. |
| `dart run tool/check_docs_freshness.dart --changed-file-list …` | Baseline unchanged. | Passed against the refactor files, including new docs. The user's pre-existing Podfile lock diff was excluded. |
| Disposable PostgreSQL Alembic and Redis | Docker was stopped at baseline collection. | Fresh migration and a disposable downgrade/upgrade round trip passed. Redis AOF retained a synthetic event and receipt across a container restart. Compose configuration validation passed. |
| WebSocket, gateway, worker and fake DAW | Existing latency fixture timed out at startup. | Both wire modes passed over real WebSockets with the worker, Postgres and Redis. The final reply was recoverable from Postgres after the Redis event history was removed. |

## V3 compatibility and admin checks

The LLM proxy unit suite ran 506 tests with fixture credentials and a loopback-only AWS endpoint. Six assertions failed and all six also failed on the untouched baseline. The detached baseline had one additional loopback timeout. The V3 HTTP source and frozen assets were retained.

The admin site passed all 15 Node tests in a network-disabled Node 22 container. The app API passed 19 local tests for prompt limits, runtime settings and the producer capture whitelist with AWS calls stubbed and the endpoint confined to loopback.

## Native macOS

The first run of `flutter test --no-pub integration_test/ai_v3_atomic_transaction_test.dart -d macos` stopped in the build with a missing FFmpeg dylib fallback directory. With a temporary fallback assembled from installed Homebrew libraries, the transport success case launched and failed the metronome state assertion at line 45. A later branch retry loaded the editor and stalled before completing, so the isolated fixture process was stopped after two minutes. The detached baseline built with the same fallback and its debug log reader exited before the test ran. The native failure remains unclassified.

The V4 native delivery fixture passed on macOS with the same FFmpeg fallback directory and a loopback `AI_AGENT_BASE_URL`. `integration_test/ai_agent_native_delivery_test.dart` runs the real editor and JUCE on a disposable project. A scripted WebSocket gateway requests a tempo edit, drops the connection before sending the final reply, and replays the batch on reconnect. Both receipts carried the same project digest. The editor recorded one undo entry and undo restored the original tempo.

The native fixture and the Postgres/Redis integration test cover the two sides of the protocol independently. A single run that combines the native editor with the real gateway, worker and storage is still open. Provider smoke and producer listening were not run.

Deterministic production coverage includes an agent that builds a loop, inspects the result and applies a verified refinement in the same turn. A separate regression case supplies the fallback estimate after a render failure. The workflow keeps earlier receipts, skips mastering edits, and reports the unavailable preview. Flutter tests the estimate payload for the absence of a preview path or upload ID.

Additional [fault scenarios](RELIABILITY_TEST_REPORT.md) and [timing measurements](PERFORMANCE_BASELINE.md) are recorded separately.
