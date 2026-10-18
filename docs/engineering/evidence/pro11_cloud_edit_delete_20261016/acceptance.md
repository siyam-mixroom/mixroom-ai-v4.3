# Cloud own-message editing/deletion acceptance

- Own roots/replies in personal, workspace, shared Viewer/Editor and link routes; imported or other-author text is not editable. Existing server authorization remains final.
- Edit/delete online and offline; durable commit precedes HTTP; no music write or incoming GET.
- Deleting a posted root preserves surviving replies; deleting the final message hides the thread with a tombstone.
- Never-dispatched edits coalesce; deleting a never-dispatched root cancels dependent local replies; dispatched commands retain immutable payload/UUID and recover receipts before subsequent changes.
- Same-message changes wait for creation; delete waits behind earlier thread writes; pending delete gates later replies/status. Independent threads continue.
- Lost/malformed acknowledgements, retries/restart, competing edits, remote resolution/deletion and account/access changes retain work and never resurrect newer tombstones.
- Conflicted edit text stays durable and recoverable; newer reviewed versions require a new explicit operation, not a rewritten uncertain request. Local persistence failure retains the dialog input.
- Older caches require explicit edit/delete capabilities; existing journals/bundles and default-off rollout remain compatible.
- Phone header: existing report glyph opens current feedback composer; trash deletes selected root; status filter uses its own labeled affordance. Preserve sidebar/card geometry and unrelated UI.
- Focused + affected regressions, real DynamoDB contracts and native shared-Viewer edit/delete/report/reopen; inspect captures; restore normal debug app and stop fixtures.
