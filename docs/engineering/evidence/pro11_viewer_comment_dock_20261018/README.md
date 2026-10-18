# Viewer controls above comments — 2026-10-18

The comments branch returned before the existing Viewer dock was built. It now
keeps the existing View Only/owner/actions panel centered above the comment
composer with an 8 px gap. Adjacent controls align with the composer. Comments
off retains the ordinary Viewer-only presentation; other roles keep their
existing composer layout. All labels and actions reuse existing localization.

Comment overlays anchor above the complete stack. The variable-height Viewer
stack uses its existing keyboard translation rather than a fixed-height floating
input placeholder. Tablet keyboard/physical-device acceptance remains separate.

Verification:

- **184 affected widget tests passed**: comments, access-banner and sharing UI
  (log (local artifact)).
- Native macOS Viewer journey **passed**: three window sizes, panel/composer
  geometry and reachable actions, Request Edit Access/Save a copy menu, comments
  off/on, reopen-only refresh, cached discussion after a failed read, protected
  project bytes and account-switch clearing (log (local artifact)).
- Native harness analysis has no issues. Analysis including the large editor
  file has zero errors and retains existing diagnostics. Whitespace/docs checks
  pass; ordinary macOS debug build is restored with `lib/main.dart`, normal
  bundle ID and no QA/loopback defines (verification (local artifact)).

1100 px (local artifact),
1728 px (local artifact),
Viewer actions (local artifact).

The isolated native fixture uses an exported handler/DynamoDB snapshot and a local
HTTP reader. Its comment writes are intentionally disabled, hence the Read only
composer in these captures. Normal Viewer comment permissions are unchanged.
No backend, music, authorization, schema, deployment or real user data changes.
Completed QA app processes were stopped; ordinary user app sessions were retained.

Initial extended-harness runs are not counted as passes. They needed normal
sharing entrypoints for the access-request menu, actual menu/account-change
render-frame settlement and the existing benchmarkLive native frame policy.
The final run waits for restored music and the real Viewer dock before testing.
