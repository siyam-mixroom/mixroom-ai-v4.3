# Unified AI agent refactor report

The branch keeps the primary LangGraph agent and Flutter's verified DAW executor. It adds a checkpointed working plan, limits and progress, a production handoff that returns partial or complete results to the agent, and a recoverable WebSocket delivery path. The primary agent can inspect, refine and report after production. The editor's atomic preparation, apply, verification and undo flow is shared with V3.

| Area | Baseline | Implemented |
|---|---|---|
| Production | Internal workflow streamed the last reply and stopped the primary graph. | Production returns structured result and receipts. The primary graph chooses how to proceed. |
| Approvals | A model argument could advance a production plan. | A user response for the exact pending plan grants approval. Project revision is verified again before execution. |
| Execution | Fixed tool rounds and per-workflow limits. | Configurable rounds, action and utilization budgets, usage across pauses, repeated action and failure guards. |
| Recovery | Socket failure ended the Flutter turn. Server replay was limited to outstanding batches and questions. | Client reconnects and resumes. Redis delivers critical frames and first receipts, with a Postgres terminal fallback. |
| Mutations | A transport deadline could look like a failed edit. | Missing receipts give an unknown-outcome result and stop retries. Flutter's local journal refuses an interrupted edit with no known receipt. |
| Cleanup | Unreachable generic action executor remained in source. | Removed `ActionExecutorService` and the unregistered-job snapshot placeholder. |

The main source changes are in the primary and production graphs, gateway, relay, worker runner, quota service, Flutter session and journal, editor handoff, and migration `0005`. The V3 planner and proxy remain for supported deployments. Their context and tool assets still feed the generated V4 catalog. Composer patterns, production logic, mix resolution, project format and JUCE integration remain supported.

LangGraph and the existing storage services were retained. Project-scoped checkpoint keys start a new V4 server thread, preserving local chat display. Redis recovery and an interrupted worker fail closed if an earlier DAW mutation may have succeeded. Provider costs can exceed a threshold by calls already in flight. Model spending, mobile suspension, Redis failover and producer listening still need rollout evidence. The exhaustive source audit, mobile restart under a real project mutation, and failover testing remain open.

- [Audit and source checklist](CODEBASE_AUDIT.md)
- [Legacy compatibility and deletion proof](LEGACY_INVENTORY.md)
- [Architecture and diagrams](TARGET_ARCHITECTURE.md)
- [Test results](TEST_REPORT.md)
- [Migration and rollback](MIGRATION_AND_ROLLBACK.md)
- [Communications and security](COMMUNICATION_AUDIT.md)
- [Measured performance](PERFORMANCE_BASELINE.md)

## Continuation

Flutter now journals the full request before sending it and uses a stable seed for the first chat on a project. Reopen can reissue an unacknowledged request with its original message ID. Journal instances in the same process serialize access to the same batch and reuse the completed receipt.

Postgres admission protects active conversations when a Redis turn lock has disappeared. Replacing a waiting approval records a replayable cancellation. Workers recover an abandoned running turn when its Redis delivery disappeared and the lease has expired. Session and capability reads use the durable database records.

The CI gateway test uses real Redis, Postgres, and WebSockets with a scripted model and a fake DAW. It verifies reconnect after an applied edit loses its receipt in both supported wire modes. The macOS editor test passed a separate loopback replay with native tempo execution and one undo entry. Two V3 MIDI tests now assert the intentional supplied-velocity behavior introduced in the baseline.

A failed master render leaves an estimate for inspection. The production workflow requires an actual export before making mastering adjustments or reporting a verified preview, preserves the receipts for completed work, and returns the partial result to the primary agent. Mastering requests a local render with upload disabled.
