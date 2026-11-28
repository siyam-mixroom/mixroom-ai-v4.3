# Reliability test report

The fault suites use synthetic projects, a scripted model, disposable storage and loopback sockets. No provider or customer project is involved.

| Fault | Evidence |
|---|---|
| Socket lost before delivery | Gateway reconstruction reads the saved command by cursor. The fake DAW sees the original operation ID. |
| Socket lost after apply and before receipt | A second gateway rejects the old socket, replays the original ID, and accepts the journaled receipt. The fake DAW keeps one undo entry. Flutter's loopback test also executes the handler once. |
| Socket lost after receipt and before completion | The real macOS editor and JUCE apply one tempo edit through a scripted gateway. Replaying the batch returns the original digest. One undo entry restores the original tempo. |
| Duplicate command or user message | First-result storage and client journal are exercised. The duplicate user request returns one run, one job and one quota reservation. |
| Wrong project, install or login | Resume is denied. Frames from a different project, run or earlier socket do not advance the Flutter turn. |
| Worker crash and redispatch | Reclaiming a run left running produces an explicit unknown outcome. An expired lease fences an issued but undelivered batch. The recovery sweep closes runs whose original Redis job delivery is gone, while live leases stay protected. |
| Gateway restart and dropped final response | A fresh gateway rebuilds the socket and recovers the terminal frame from Postgres after the Redis event entry is removed. |
| Access token expiry | Flutter's socket fixture expires the token after mutation. The reconnect obtains a fresh token and resumes the same run. |
| Duplicate or stale user approval | Only one answer enqueues work. Unknown question IDs, model-fabricated approval and an approved plan with a changed DAW revision are refused. |
| Parallel client or queue overload | Losing the Redis turn lock still leaves one active run in Postgres. The configured queue boundary returns busy before reserving another unit, and the Dart client retries a busy socket using a valid close code. |
| Cancellation and delayed worker completion | A cancelled Postgres run stays cancelled after late completion. New commands are refused. The existing Flutter suspension tests cover rollback while waiting for verification. |
| Incomplete transaction rollback | The scripted DAW leaves an edit applied and returns a failed receipt with incomplete rollback. The agent reports an unknown outcome and issues no follow-up edit. |
| Process restart before run acknowledgement | A new Flutter session reads the saved request and resends its original ID, text and selection. Unscoped operations and acknowledgements from another project are ignored. |
| Local restart during a mutation | Reopening the filesystem journal after an interrupted action retains the start marker. The handler cannot run the same ID again. |
| Redis queue entry or consumer group lost | Real Postgres/Redis tests delete the queued entry or stream while the marker survives. A replacement is enqueued once and performs one verified edit. |
| Terminal arrives before the editor saves | Flutter reopens the completion inbox, finds the original message ID and releases it after the project save. Recovery uses the same ID for chat deduplication. |
| Approval record or resume job lost in Redis | SQLite/fake Redis faults rebuild the current question and lost resume job from SQL. The old socket and a conflicting second choice are refused. |
| Worker dies after a verified edit | A restarted graph continues from the same run's agent checkpoint only when every recorded command receipt and the live DAW digest match. A changed project reports an unknown outcome and produces no second edit. |
| Steering during an edit | The real gateway stores one instruction across a socket loss. The original edit finishes with its verified receipt, then the same primary agent applies an adjustment as its own atomic batch. |

The verification scope includes SQLite and fake Redis fault injection, real PostgreSQL and Redis, and a combined macOS editor, JUCE, gateway and worker fixture. The acceptance cases below extend that scope. Mobile suspension under a staged DAW operation and real network reordering remain open. [TEST_REPORT.md](TEST_REPORT.md)

The final acceptance increment adds a real Redis role-change test and a SQL fence for worker ownership. The test saves a LangGraph approval checkpoint before interrupting the worker, reconstructs the approval, persists the first choice, and promotes a synced replica without the resume job. It then reconnects on the new endpoint, consumes one approval, rejects the old worker and socket and verifies one receipt. The old Redis primary stays online during the test. The gateway's durable-window regression also exercises both an expired edit and a fenced edit whose Redis records still appear valid. [TEST_REPORT.md](TEST_REPORT.md)

The persistent-checkpoint worker regression cancels the active worker task after the client’s first verified receipt, then reclaims the run through the worker sweep. The restored LangGraph state and current DAW revision allow completion without applying the tempo command a second time. The backend also rejects a conflicting or invalid approval choice before consuming the current question.
