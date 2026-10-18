# Wide comments list and selected conversation — 2026-10-17

The populated All Comments side panel now remains alongside its selected anchored
conversation on wide layouts, matching updated desktop Figma `1018:81510`.
Side-by-side comparison (local artifact).

## Scope

- A single transient combined surface reuses the current controller, selected
  thread, main composer and per-thread reply drafts. Nothing new is persisted.
- Selecting a row or pin while the list is open preserves the list. Locate uses
  the same draft-capturing selection path and reveals the existing anchor.
- X and reply/timeline Escape close the wide conversation first, leaving its
  list, filter and scroll position available. The count control closes both
  surfaces and restores the previous right-panel tab. Independent pin opening
  does not invent a populated list behind the bubble.
- Compact layouts render one surface at a time; closing the conversation keeps
  the existing compact behavior. Resizing preserves the selected discussion and
  reply draft without stacking the phone list over the conversation.
- Publication handoff retains combined surface state and deterministic mapped
  selection for personal and workspace discussions. Permissions remain those
  of the existing reader/controller/outbox.

The new switching check reproduced a real local reply-completion issue: finishing
its save reselected the original conversation and could clear another thread's
identical draft. Local replies now leave the current selection/surface alone and
clear only their own still-selected composer. A deterministic regression also
closes the bubble before save completion and checks restart preservation.
Reproduction (local artifact) fails before the fix; the affected
suite passes afterward. Production delta (local artifact) is against
this increment's starting source, rather than the branch's much older HEAD.

## Verification

| Check | Result |
| --- | --- |
| Affected comments/controller/UI, historical import/publication handoff, cloud read/post, private assistance and translation | 250 passed (`affected-checks.log`) |
| Final UI suite, including extra filter/scroll regression | 22 passed (`ui-final-checks.log`); 21 overlap the affected suite |
| Timeline comments and Escape regressions, including read-only music access and compact/wide shells | 6 passed (`timeline-checks.log`) |
| Isolated native macOS journey | Passed in 31 seconds (`native-check.log`) |
| Scoped comments components, test files and native harness analysis | No issues (`scoped-analysis.log`) |
| Broader edited screen/test-file analysis | Zero errors; all 258 diagnostics match the isolated starting source (`analysis-comparison.json`) |
| Documentation | Passed with scoped source plus actual branch doc changes; broad-watch applicability recorded in `docs-review.json` |
| Ordinary debug build restored | Passed; normal bundle identifier and no QA defines (`ordinary-build-restored.json`) |

There are 257 distinct automated checks across those passing suites, plus the
native journey. Repeated earlier focused runs are not added to that total.

Native acceptance uses actual editor controls for row switching, Locate, Close,
reply Escape and the count toggle at 1387×969 and 1728×1117, preserves separate
main/reply drafts, and asserts no discussion changes during navigation. It then
runs the existing enable/disable, edit/resolve, music-save, export/import/reopen
and JUCE playback path. Playback advances to 3.0707482993 seconds with 75 callbacks.
The existing compact 402×874 portion and widget resize checks remain covered.

This native journey is signed out, blocks networking, and uses isolated project
roots/preferences and the existing temporary QA bundle identity. Cloud suites
use authenticated deterministic response fixtures; no production requests,
provider calls, feature activation or deployment occurred in this UI increment.
It does not claim another live two-user/provider run or physical-device/released
binary acceptance. Original live evidence remains in the earlier acceptance
folder. The restored debug build uses no temporary signing configuration.

Initial sandbox/test-fixture attempts are retained separately and are not counted
as passing checks. They include the loopback restriction, missing harness callback,
platform override cleanup and schema-invalid scroll fixtures. Final fixtures use
matching anchor/context and complete resolution metadata. The broader initial
analysis includes the corrected test-harness error; final current/baseline machine
analysis has no errors or new diagnostics. Unrelated existing lints are untouched.

## Design review

The target image and child design context were inspected for the actual desktop
list-plus-conversation state. Current native screenshots were visually compared
with that reference and the previous native header-only state. Existing comment
assets, card geometry, blue composer/count, trash actions, localization and shell
layout remain intact. Fixture music differs from the design; this increment
aligns the interaction, without redesigning unrelated editor panels.

Author-header alignment and familiar private AI chat presentation remain separate
next steps. No backend, bundle/comment schema, permission, synchronization or
feature-default change is part of this increment.

The documentation checker uses this increment's source files plus the branch's
actual already-modified documentation. The narrower source-only attempt flags
broad watch paths; `docs-review.json` records why those existing architecture,
auth, compatibility and build sections still apply. No unrelated document was
edited solely to satisfy a generic path watch.
