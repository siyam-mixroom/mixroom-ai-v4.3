# Migration and rollback

1. Apply Alembic through `0009` to a disposable database during validation. `0005` adds request identity, ownership, terminal replies and an active-time counter. `0006` and `0007` add recoverable plan revisions and steering. `0008` adds the operation ledger and a pointer to the current approval. `0009` adds the durable worker fence. Existing rows remain readable.
2. Set App API session verification and a configured signing secret outside local development. Verify Redis AOF durability or an equivalent acknowledged-write guarantee. Validate no-eviction settings and monitor stream depth, retention and recovery. Use separate Redis keys or drain existing V4 traffic before changing worker versions because the old bridge expects Pub/Sub replies.
3. Roll gateway and workers together with the V4 feature flag off or the active runs drained. Drain before changing the approval routing so each active run uses one queue and ledger contract. New Flutter builds require the delivery extension and negotiate steering. Old Flutter V3 remains on the LLM proxy endpoints.
4. Verify device and login resume, cancellation, a failed receipt, and undo on disposable projects. Check that the supported client capabilities are in the catalog.

Rollback can return clients to the existing V3 path by removing the V4 build define on a compatible build. Drain V4 jobs before rolling gateway and worker back together. Leave the additive database columns, index and operation records in place during rollback. Reclaimed workers require agreeing checkpoint, receipts and DAW digest before resuming. Inspect the project before retrying an unknown outcome.

The disposable promotion test starts a new gateway and worker on the promoted endpoint. Before production rollout, verify that the service endpoint follows the approved Redis failover configuration and that old clients lose routing to the former primary. The durable worker fence remains authoritative while endpoints converge.

The project-scoped checkpoint key intentionally starts a new V4 server thread for historical conversations. The local chat remains readable. Existing checkpoints without project ownership cannot be safely mapped to a project when the same conversation ID occurred in more than one project.
