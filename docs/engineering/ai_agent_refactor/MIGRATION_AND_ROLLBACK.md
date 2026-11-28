# Migration and rollback

1. Apply Alembic revision `0005` to a disposable database during validation. It adds nullable request, ownership and terminal fields plus an active-time counter and a unique request index. Existing rows remain readable.
2. Set App API session verification and a configured signing secret outside local development. Verify Redis AOF durability or an equivalent acknowledged-write guarantee. Validate no-eviction settings and monitor stream depth, retention and recovery. Use separate Redis keys or drain existing V4 traffic before changing worker versions because the old bridge expects Pub/Sub replies.
3. Roll gateway and workers together with the V4 feature flag off or the active runs drained. New Flutter builds require the delivery extension. Old Flutter V3 remains on the LLM proxy endpoints.
4. Verify device and login resume, cancellation, a failed receipt, and undo on disposable projects. Check that the supported client capabilities are in the catalog.

Rollback can return clients to the existing V3 path by removing the V4 build define on a compatible build. Drain V4 jobs before rolling gateway and worker back together. Leave the additive database columns and index in place during rollback. Retry an interrupted edit only after inspecting the DAW and reconciling its result.

The project-scoped checkpoint key intentionally starts a new V4 server thread for historical conversations. The local chat remains readable. Existing checkpoints without project ownership cannot be safely mapped to a project when the same conversation ID occurred in more than one project.
