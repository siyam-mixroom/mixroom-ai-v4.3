# PRO-11 posted comment sidebar correction — 2026-10-18

Posting opened the desktop comments panel and thread card, but an incorrect
`headerOnly: dark && !controller.isListOpen` rule hid the sidebar rows and status
notice. Selecting All changed the filter without removing that rule. The comment
was present in the controller/document while its sidebar row was absent.

Remove that presentation mode. A visible comments list always renders its
filtered discussion independently of the thread/draft surface. Keep the existing
phone overlay, filter selection, scroll, permissions and private composers.
The earlier interpretation of empty Figma sidebar examples was incorrect for
this workflow; the implementation plan now records the confirmed behavior.

## Verification

- Both new regressions fail on the previous implementation with missing
  `comment_list_thread_<id>` rows. Before (local artifact).
- **300 affected host tests pass**, including immediate posting visibility,
  retaining the list after closing the card/beginning another draft, All showing
  both resolved and unresolved discussions while a card stays open, phone/wide
  surface transitions, prior pin/typography fixes, EN/KO/JA, translation, AI,
  privacy, shared-role permissions and timeline interactions. Log (local artifact).
- **Actual native macOS journey passes.** The real editor Post action must render
  the sidebar row before using the count control. Selecting the checked All menu
  item must keep that row and its thread card visible. The remaining journey
  covers replies, menus/profile/edit, row/below-row markers, draft preservation,
  resize/Escape, reopen, bundle round-trip and advancing JUCE playback.
  Log (local artifact), immediate sidebar (local artifact),
  after selecting All (local artifact).
- Comments widget and both affected harnesses analyze cleanly.
  Scoped analysis (local artifact). Expanded analysis including the existing
  large editor reports 192 info/warning diagnostics and no errors; this is not
  claimed as a clean whole-editor analysis. Expanded output (local artifact).
  The editor change is one removed named argument and compiles in the native run.

Rendered checks: posted thread and sidebar (local artifact),
another draft retains the discussion (local artifact),
resolved/unresolved All filter (local artifact).

Production changes are restricted to the list widget and its editor caller.
No controller, persistence, cloud, provider, format or localization changes are
needed. The fixture is a signed-out/offline local project with isolated paths
and QA bundle identity; this pass does not claim fresh live-cloud acceptance.
The normal `lib/main.dart` Mac build is restored after QA. The user's existing
running app/project is left untouched and needs reopening to load the new build.
