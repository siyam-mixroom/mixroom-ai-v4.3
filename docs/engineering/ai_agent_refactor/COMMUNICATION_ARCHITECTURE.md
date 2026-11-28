# Communication architecture

- **Postgres** holds request identity and payload, project and device binding, run state, quota ledger, run-step audit, checkpoints, plan revisions, steering, terminal response, and the durable operation ledger. The ledger binds pending batches and approvals to the run and retains the first verified answer.
- **Persistent Redis** holds jobs, bounded ordered event history, and delivery copies of operation requests and first receipts. The conversation lock and worker lease are checked atomically. Pub/Sub carries live deltas and wakes the gateway for critical events.
- **Flutter session** owns one connection for the editor. An active turn reconnects with exponential backoff and jitter, asks App API auth for a fresh token on expiry, resumes the run and filters stale frames. The running command is serialized with the other ordered events.
- **Flutter journal** writes a batch-start marker before execution and a verified receipt afterward. A replay uses the receipt. Recovery after a process restart checks a saved success receipt against the current DAW digest. A restart with only the start marker reports unknown outcome and blocks execution under that batch ID. A separate terminal inbox keeps the original message ID and reply until the corresponding project save succeeds.
- **Recovery** reattaches a live run or replays its terminal frame and latest progress. A reclaimed worker continues at an agent checkpoint only when recorded verified receipts and the live DAW revision agree. Other interrupted edits report unknown outcome. A waiting approval is recoverable through its exact pending question.
- **Cancellation** stops new worker commands and refuses new client work for the cancelled turn. An in-flight transaction follows the editor's existing transaction lifecycle. Verified changes from earlier atomic batches remain in the project.

Redis queue recovery checks both the enqueue marker and its referenced stream entry. Redis key and stream loss are exercised locally. Replica promotion remains unverified. Configure Redis persistence, retention and no-eviction before enabling the extension.

Flutter writes the unacknowledged request before sending it. A saved request can recover its message ID before the server has assigned a run ID. Once assigned, the journal keeps the run and cursor. A first conversation on a project has a stable local seed so recovery can find the journal before the first chat autosave.

Postgres owns conversation admission and session metadata. Redis keeps routing and lease state. The worker sweep detects stale running turns even if their queued delivery no longer exists and fences ownership before attempting reconciliation.
