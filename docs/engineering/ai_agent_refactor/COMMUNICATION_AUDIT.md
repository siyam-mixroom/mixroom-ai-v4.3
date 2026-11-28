# Communication audit

| Finding at baseline | Source | Implemented correction |
|---|---|---|
| Socket loss failed the active turn and left its run detached. | `lib/ai_agent/ai_agent_session.dart`, `_failSocket` | Reconnect the active turn with jitter and reauthentication. Save accepted run ID and cursor locally. |
| The batch outbox was acknowledged in a `finally` block. A missed receipt appeared as a retryable failure. | `bridge/daw_bridge.py`, `batch` | Acknowledge after storing a correlated receipt. Record unknown outcome on timeout and stop mutation retries. |
| Replies, queries and final text depended on Pub/Sub. | `bridge/relay.py`, `publish_reply`, `publish_to_client`, `storage/delivery.py` | Store critical delivery in persistent Redis. Postgres records edits, approvals, first receipts and terminal frames. |
| Run lookup checked only user ownership. Reply routing used a batch or query ID globally. | `api/ws.py`, `_owned_run`, `_on_frame` | Pin runs to authenticated login, project and installation, and check the current socket and operation record. |
| A later worker could overwrite cancelled state. | `workers/runner.py`, `_complete`, `_fail` | Lock the run during transitions, check the worker lease, and commit terminal frame and quota together. |
| A retry allocated a new run and reservation. | `api/ws.py`, `_on_user_message` | Persist a unique request ID per user and project. Replay the existing run for the same payload. |
| Device IDs were platform strings. | `lib/ai_agent/ai_agent_protocol.dart`, `aiAgentManifest` | Use an installation UUID in the Flutter capability manifest. |
| Conversation takeover and release were non-atomic. Reclaimed jobs could restart a run. | `bridge/relay.py`, `workers/worker.py`, `recover_agent` | Use compare-and-set ownership and a renewable worker lease. Resume at a verified checkpoint when the ledger and live digest agree. Other interrupted mutations fail closed. |
| Any frame carrying a run ID could change Flutter's active run. | `ai_agent_session.dart`, `_handle` | Bind the run through a matching request ID or authenticated resume. Reject prior socket, run, project and cursor frames. |
| Approval was acknowledged before durable enqueue and production could be authorized by a model tool argument. | `api/ws.py`, `storage/delivery.py`, `graphs/agent/graph.py`, `decide` | Commit the first answer in Postgres. Rebuild a missing resume job from the ledger. Require approval bound to the current plan and recheck the DAW revision. |

Windowing at the client and Redis bounds replay memory. Quotes and tool outputs still enter model context as data. The gateway does not have authority over actual project permissions. Flutter applies current access policy and readback before reporting success.
