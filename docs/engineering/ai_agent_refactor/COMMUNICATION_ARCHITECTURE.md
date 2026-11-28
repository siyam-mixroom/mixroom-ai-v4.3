# Communication architecture

- **Postgres** holds request identity and payload, project and device binding, run state, quota ledger, run-step audit, checkpoints, and terminal response. The worker can recover a queued run whose handoff did not reach Redis.
- **Persistent Redis** holds jobs, bounded ordered event history, operation requests and immutable first receipts. The conversation lock and worker lease are checked atomically. Pub/Sub carries live deltas and progress and wakes the gateway for critical events. Critical delivery uses the Redis record.
- **Flutter session** owns one connection for the editor. An active turn reconnects with exponential backoff and jitter, asks App API auth for a fresh token on expiry, resumes the run and filters stale frames. The running command is serialized with the other ordered events.
- **Flutter journal** writes a batch-start marker before execution and a verified receipt afterward. A replay uses the receipt. Recovery after a process restart checks a saved success receipt against the current DAW digest. A restart with only the start marker reports unknown outcome and blocks execution under that batch ID.
- **Recovery** reattaches a live run or replays its terminal frame. A dead worker's in-progress run ends with an unknown-outcome report. A waiting approval remains checkpointed and can be resumed by the exact pending question.
- **Cancellation** stops new worker commands and refuses new client work for the cancelled turn. An in-flight transaction follows the editor's existing transaction lifecycle. Verified changes from earlier atomic batches remain in the project.

A Redis recovery point with operation data missing can prevent receipt recovery, even though Postgres can restore a terminal answer. Configure Redis persistence, retention and no-eviction before enabling the extension. Full recovery after Redis data loss and continuing a crashed mutating graph are follow-up work.

Flutter writes the unacknowledged request before sending it. A saved request can recover its message ID before the server has assigned a run ID. Once assigned, the journal keeps the run and cursor. A first conversation on a project has a stable local seed so recovery can find the journal before the first chat autosave.

Postgres owns conversation admission and session metadata. Redis keeps routing and lease state. A worker sweep detects stale running turns even if their queued delivery no longer exists. It checks the worker lease and closes the interrupted run with an unknown outcome.
