# PRO-11 cloud posting review — 2026-10-16

Reviewed the root-post path, durable queue/receipt handling, scope bindings,
account cancellation, team/shared access checks and offline/reopen behavior.
Found two concrete recovery bugs, both reproduced before the fix:

- Restoring a damaged derived read cache replaced the visible discussion without
  reapplying this device's acknowledged posts. The durable posts were retained,
  but disappeared from the current view until another queue change/reopen.
- Restoring the outgoing journal loaded pending operations without restarting
  delivery. They waited for a separate manual retry, resume or reopen.

The controller now finishes both recovery paths by preserving its own durable
overlay, flushing the current unsent draft and starting eligible pending sends.
The existing queue still honors backoff/Retry-After, skips paused operations and
drains only the opened member. No service, outbox, backend, permission, UI or music
source changes were needed.

Validation:

- Read-cache failure before fix (local artifact),
  journal failure before fix (local artifact).
- 64 focused tests passed (local artifact): posting, cloud reading, local
  controller and persistence. Includes two new recovery regressions and existing
  personal/workspace/shared Viewer, retained link, Original/Frozen isolation,
  offline drafts/reopen, disk failure, lost acknowledgement, account switch,
  permission rejection, bounded retry and capacity cases.
- Analyzer (local artifact): no issues in the two changed Dart files.

The preceding [posting acceptance](../pro11_cloud_post_20261016/README.md) records
the native/macOS and real DynamoDB tests. Those were not rerun for this contained
controller recovery fix; this review's HTTP tests use injected clients and real
atomic file persistence. Deployed cloud and real multi-account acceptance remain
outstanding. The default flag remains off.

Existing setup, architecture, auth, file-model, release, compatibility, rollback
and testing documentation still applies: this change repairs recovery completion
inside the existing controller and changes no contract, permission or storage
format. Scope checks and final hashes are in results.json (local artifact).
