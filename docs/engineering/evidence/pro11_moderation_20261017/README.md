# PRO-11 moderation controls — 2026-10-17

This increment connects existing backend moderation to the comments client. It
preserves the inherited branch work and changes seven production Dart files.
There is no new backend endpoint, permission, bundle/public schema, service or
feature flag. Cloud comments remain default-off; nothing is deployed.

## Behavior

- Server capability plus advertised operation enables cloud owner/authorized
  workspace-admin deletion. Shared Viewer/Editor or ordinary team access alone
  does not. Normal commenters retain their own verified edits/deletions.
- Imported attribution never authorizes editing, even for the matching name or
  account. Local document owners and authorized cloud moderators can delete
  history without rewriting its author. Moderated replies retain their author.
- Header trash remains single-root deletion. Surviving replies, original anchor
  and context remain under a deleted-root placeholder. A separate root overflow
  item, **Delete thread**, explicitly confirms removal of the whole conversation,
  including when the root was already deleted. Report issue stays separate.
- Whole-thread deletion waits for prior outgoing work rather than cancelling it.
  Expected versions and immutable UUIDs use the existing account/canonical journal
  and sender. Uncertain acknowledgements replay unchanged. Version conflicts need
  a fresh opening and another explicit confirmation. Denial restores readable
  history while retaining recoverable work. Private composers stay device-only.
- Sparse acknowledgements merge tombstones without resurrecting newer/deleted
  state and redact retained reply bodies. Missing older capabilities default to
  false. No ordinary music operation or source-write permission changes.

## Verification

- `client-command.json`, `client.jsonl`, `client-summary.json`: **1,391 passing
  tests across 62 suites**, 12 existing opt-in skips, no errors. This adds 20
  cases: 17 cloud controller/service/outbox workflows, one local historical-owner
  workflow and two production-widget phone/landscape journeys. Sharing,
  publication, downloads/cache/recovery, bundles/copies, versions, split lineage,
  persistence/Undo and existing V3 resource/sample tests are included.
- `backend-command.json`, `backend-unit.log`, `backend-integration.log`: **24 unit
  and 128 real HTTP/DynamoDB tests pass**, covering workspace roles, Viewer/Editor
  authorship, transactional demotion/revocation, moderation, imports, tombstones,
  receipts and lifecycle. Unit SDK stubs and real-SDK modules must run in separate
  interpreters; the first mixed-process invocation failed from those stubs
  (`backend.log`), then both isolated runs passed without backend changes.
- `visuals/`: actual production widgets in phone/landscape layouts. The menu and
  dialog use existing editor glass surfaces. Reviewed against the retained Figma
  comment screens and previous native actions. Figma does not specify a complete
  moderation overflow/confirmation screen; these controls follow existing app
  surfaces and the explicit grand-plan behavior. No static assets or surrounding
  editor chrome were changed.
- `analysis-machine.log`, `analysis-summary.json`: scoped analysis has zero
  diagnostics. `docs-freshness.log` checks incremental documentation triggers.

## Native fixture boundaries

`PRO11_MODERATION_ONLY=true` selects the contained journey in the existing native
cloud-post harness; commands are in `native-command.json`. It uses production
macOS editor/UI, comment client, durable store/outbox, real publication sequence,
real Python HTTP handlers and real DynamoDB Local transactions. Transport is
loopback-only, accounts are synthetic, upload audio is generated, and object
storage uses the existing isolated fixture. App lifecycle disposal/reopening is
exercised; this is not a released-binary, physical-device, deployed multi-account
or OS process-kill test. Workspace and shared-member authorization are covered by
the separate real-backend and client suites.

The first native attempt reached the controls but its unscoped confirmation tap
matched both a closing menu and dialog (`attempt-1-native.log`). Only the harness
selector was corrected; the rerun uses fresh tables and publication data. Native
completion requires process exit 0, `All tests passed!` and the acceptance marker.
The next functional run passed (`attempt-2-native.log`); its images were captured
before route animations finished. The final run adds only a short frame advance
before capture and also passes. Settled images are in `native-visuals/`; the
side-by-side reference is `figma-native-comparison.png`. The Figma fixture shows
different music and retains Type/Usage in that frame; the agreed Comments/All
user override and deferred AI icon remain as documented in the grand plan.

## Scope and remaining work

`source-before.json`, `source-version.json` and `implementation.diff` isolate this
increment from the already dirty branch. The source baseline is an isolated
`/private/tmp` directory, not another git checkout. Backend code, music/clip source,
Figma assets and flags are unchanged in this increment. Portable layout did not
change; older-source reader checks from the split increment remain applicable
and were not rerun here. The 12 opt-in skipped client cases retain their recorded
external runner/device requirements. No broader historical rollback or released
binary claim is added.

AI/Mixroom assistance, translation, profile/photo hydration, ingestion and final
cross-device/release acceptance remain subsequent work under milestone 4/5.


## Final acceptance

`native-summary.json` records **exit 0, All tests passed and the acceptance
marker**. One real publication/upload imported two historical messages. The
root-delete lost receipt and offline whole-thread retry completed as **four
unique operation IDs / four receipts**, despite six POST attempts. Original
author/provenance, surviving reply, explicit confirmation, private composers,
reopen and advancing JUCE playback passed. Final native screenshots were visually
inspected; menus/dialogs are aligned and use the existing app surfaces.

`final-focused.jsonl` repeats the 20 moderation cases on final production source
following brace-only lint fixes; all pass. `client-source.json`,
`native-source.json` and `scope-checks.json` show no subsequent source change.
The full 62-suite run has no errors; 12 external opt-in cases remain skipped.
Eight existing API/infrastructure contract checks also pass using the isolated
PyYAML directory in `backend-command.json` (the system/tooling interpreter alone
has no PyYAML). No dependency was added to the repository.

The ordinary macOS debug build succeeds without test defines
(`normal-build-command.json`, `normal-build.log`). The owned native test app,
bridge and DynamoDB fixture are stopped; both fixture ports are closed. Existing
unrelated user processes were untouched. No deployment, flag activation, commit
or push was performed.
