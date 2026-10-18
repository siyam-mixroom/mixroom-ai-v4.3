# Comments UI alignment — 2026-10-17

Implements the three bounded adjustments from the updated Figma review and the
boss's written requirements. Desktop list/thread coexistence, author-header
alignment and the familiar private AI chat presentation remain subsequent steps.

## Result

- The main composer displays the existing Figma speech-bubble asset and a count
  instead of the word All. The count is unresolved discussion threads, matching
  the list's default scope. Replies do not increase it; drafts and deleted/resolved
  discussions are excluded. A deleted root with surviving replies still counts.
  All Comments remains the localized tooltip/accessibility label and panel title;
  the accessible button value includes the count. No incoming refresh is added.
- The composer uses the updated Figma blue fill. Its paint transform was read
  directly because the artwork is rotated; the upright gradient preserves its
  blue/opacity range. Size, keyboard positioning and separate composers are kept.
- Each root/reply exposes the existing trash asset when the current single-message
  permission check allows deletion. It opens the existing confirmation and targets
  that message only. Cancel preserves state; deleting a posted root preserves its
  replies. Edit/whole-thread moderation remain available in the existing menu;
  Resolve and Report issue keep their separate meanings.
- Korean and Japanese trash tooltips are localized. Narrow rows wrap text to make
  room for the new action while retaining the existing hit areas and scrollable
  thread layout.

Production edits are limited to `lib/widgets/project_comments_ui.dart` and two
translations in `lib/l10n/project_comment_translations.dart`. Existing public
widget/controller signatures, backend contracts, authorization, persistence,
music, AI/translation handling and cloud-comments defaults are unchanged.
There is no deployment or production account/provider request in this increment.

## Verification

| Check | Result | Evidence |
| --- | --- | --- |
| Shared comment UI, direct root/reply deletion, cancellation/drafts, authenticated Owner/Editor/Viewer permission fixtures, count lifecycle, EN/KO/JA labels, maximum 1,000 count at 2× text, phone/tablet/desktop edges and keyboard | 19 passed | `ui-checks.log`, `widgets/` |
| Comments controller/read/write/offline/moderation and adjacent assistance/translation UI regressions | 169 passed | `affected-regressions.log` |
| Isolated native editor: phone to landscape, real local comments/persistence, save/export/import/reopen, separate drafts and advancing JUCE playback | Passed, 25 s; playback 3.071 s / 75 callbacks | `native-check.log`, `native/` |
| Scoped analysis | No issues | `analysis.log` |
| Ordinary debug build restoration | Passed, normal bundle identity and no QA defines | `restored-debug-build.log`, `ordinary-build-restored.json` |

The native journey uses isolated temporary paths/preferences, blocks outbound
network requests and signs a temporary QA bundle identity locally. Checked-in
signing/entitlements are unchanged; another worktree's running app is untouched.
These native phone/tablet layouts are hosted on macOS and are not physical-device
acceptance. The permission UI cases use the real reader/controller with injected
authenticated response fixtures; they do not claim another live two-user run.

Initial failed runs are retained in `ui-checks-initial.log`,
`ui-checks-draft-fixture.log` and `ui-checks-layout-fixtures.log`. They exposed a
tooltip-versus-button semantics lookup, unawaited fake-time fixture writes, a
thread/root attribution mismatch in new fixtures, and the old one-line-only
assertion. Count accessibility now has an explicit button node/value; fixtures
settle writes and use matching attribution. The text assertion now checks readable
wrapping and separation from the reply input, as required by the additional action.
No failed run is counted as a passing acceptance journey.

## Design evidence

Comparison page (local artifact) links original-size Figma, previous UI and
current native/widget renders. [Updated Figma review](../pro11_updated_figma_review_20261017/README.md)
contains the 142-frame inventory and the 21 focused screens plus extra references.
The written request for a speech bubble/count and per-message trash takes priority
where those details have not yet been added to the drawings.

`figma-composer.png` is a reference render, never an implementation asset.
Existing local SVG root dimensions are preserved: speech bubble 24×24 and trash
17.1658×17.4872. `widget-change.diff` records the narrow widget delta against this
increment's starting source.
