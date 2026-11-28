# Agent WebSocket delivery extension

The canonical schema is [ws_frames.schema.json](../../../backend/ai_agent/contracts/ws_frames.schema.json). The endpoint remains `/v1/ai/ws` with frame version `v: 1`.

| Operation | Wire behavior |
|---|---|
| Negotiate | A new client sends `hello.replay` with an installation ID in its manifest. The gateway echoes the accepted extension in `session.ready.replay`. |
| Start | `user.message.message_id` is an idempotency key for its user and project. A retry must use the same request payload. The queued or resumed status echoes it as `request_id`. |
| Resume | Send the run ID and last processed Redis stream ID as `cursor`. The gateway validates login, installation, project and manifest before reattaching. `session.ready` precedes replay. |
| Events | Replayable events carry `run_id`, `project_id` and a Redis stream `cursor`. Cursor order is numeric by millisecond and sequence. Pruned history and transient deltas can leave gaps. An unresolved operation can be replayed without a cursor so the client can resend its saved receipt. |
| Commands and queries | The operation ID is `batch_id` or `query_id`. Results echo run and project on replay-enabled connections. Replay batches include `delivery_ttl_ms` for the client to reject expired work before execution. A successful batch must include the issued command IDs in order and a nonempty verified state digest. |
| Approval | `user.choice` identifies the exact run, project and question. Postgres consumes the first valid decision for that question. If Redis loses the resume job, the durable decision can enqueue it again. A different answer for a consumed question is rejected. |
| Progress | `run.status.task_plan` carries the current revision and is replayed from Postgres on resume. The client ignores old revisions. Text deltas are best effort. |
| Steering | With steering negotiated, `user.steer` sends a stable `steering_id` for the same run and project. The server returns `steering.ack` after recording or rejecting it. The agent reads accepted instructions between operations. |
| Completion | `assistant.done`, terminal `run.status` and run errors use durable replay. The final frame is available from Postgres once committed. Flutter keeps the final reply in a local inbox until the project conversation saves it. |

Legacy clients omit the extension and continue receiving the v1 frame types. New Flutter builds require the extension. Roll out the gateway before enabling these builds. Existing command batches, staged-job semantics, and the V3 HTTP APIs keep their established formats.
