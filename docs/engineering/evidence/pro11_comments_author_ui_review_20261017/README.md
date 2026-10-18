# Comment author headers and UI review — 2026-10-17

The comment author header now follows Figma's name-and-role arrangement using
real project-access presentation. Timestamps and delivery feedback remain readable
below the message. Figma / before / current comparison and render gallery (local artifact).

## Changes

- Use the existing fresh author/profile presentation for Owner, Editor, Viewer
  and team labels. Local, imported and unavailable access keep their explicit
  attribution. There is no producer job-title field, so Figma's example titles
  are not invented. Labels never become authorization input.
- Place light-card actions in the header row and let comment text use the full
  width below it. Keep 12 px author headers, 10 px comment/metadata text, native
  assets, avatar sizes, action hit areas and the existing card/composer styling.
  Long headers use ellipsis with full information in the tooltip/profile preview.
- Keep wide bubbles clear of the existing panel handle's 32 px intrusion. If an
  edge location falls outside the clamped bubble, retain its selected location
  pin rather than hiding it behind a clipped pointer. Compact geometry is kept.
- Let only the new training-preference description extend under its title on
  narrow screens. The lengthy consent wording previously became a very narrow
  column beside the switch. The title/switch now stay reachable together. The
  wording, off default, consent behavior and other privacy rows are unchanged.

Production delta (local artifact) compares against this increment's
starting sources, preserving the branch's earlier work. No backend, public API,
bundle/comment schema, cloud queue, permissions, music logic or normal-chat
submission changes are included. There is no deployment or feature activation.

## Coverage and design assessment

The three boss requests remain present: comment icon plus unresolved-discussion
count, distinct blue composer and authorized per-message trash. The wide list
and selected conversation remain available together. Review uses the existing
21 focused Figma screen inventory (including settings, tools, pins, keyboard,
thread, list and wide coexistence variants) and its high-fidelity child context.
The earlier full inventory records 142 frames; this review does not claim all
unrelated frames are comments screens.

| Added UI surface | Current checks and representative renders |
| --- | --- |
| Settings toggle and Comment tool | Native settings/tool selector; placement and disabled-tool regressions |
| Pins, selected location and anchored card | Native pins/replies; audio/MIDI/split/timeline regressions; viewport/keyboard edges and panel-handle clearance |
| Main/reply composers and count | Both private drafts, post/reply/count behavior, 1,000-discussion count and 2× text |
| Phone/wide lists and threads | Populated/empty/filter/scroll, simultaneous wide surfaces, close/resize, resolved/deleted roots and surviving replies |
| Author/avatar preview | Current access labels, imported/offline attribution, long multilingual names, read-only preview and existing fallbacks |
| Edit/delete/moderation/report/help | Direct trash and confirmation, menu permissions, whole-thread deletion, save failure, Report independent of delete |
| Translation | Language menu at 320/768/1387, translated/original toggling, automatic-translation confirmation and nonblocking cache failure |
| Private AI assistance | Loading/cancel, sign-in, quota/service/timeout, fresh/saved/stale/unreadable/save-failure states, Back and source binding |
| Use suggestion | Explicit preview/Apply/Cancel, applied/Undo result, Viewer alternatives and reachable Apply under long Japanese 2× text |
| Training preference | Actual privacy screen at narrow Korean / wide English, off default, title/switch reachability and unchanged consent checks |

`screen-inventory.json` catalogs 77 current renders: 15 native editor, 30 comments
and author, 21 private AI, 9 translation and 2 preference renders. The comparison
page includes every captured variant. Visual inspection covers representative
states of each surface, with automated layout/interaction checks for variants.
The actual editor screenshots are the reference for full-shell optics; widget
fixtures intentionally isolate components and may use simplified backgrounds or
headless elevation. Fixture music/authors differ from Figma. Existing responsive
editor panels are retained; this is not a claim of pixel-identical unrelated UI.

## Verification

| Suite | Result |
| --- | --- |
| Final comment and affected timeline layout/keyboard suite | 70 passed (`final-layout-checks.log`) |
| Private assistance and translation UI | 37 passed (`assistance-translation-final-checks.log`) |
| New training preference UI | 2 passed (`privacy-ui-checks.log`) |
| Controller, cloud author hydration/capacity, translation/cache, suggestion-session and consent regressions | 90 passed (`affected-regressions.log`) |
| Edge-location pin and decoded waveform follow-ups | 1 and 4 passed; repeats, not added to distinct total |
| Final native macOS journey | Passed in 30 seconds (`native-check.log`) |
| Scoped analysis | No issues (`analysis-final.log`) |

There are 199 distinct automated checks across those suites, plus the native
journey. Earlier rendering runs and repeated checks are not added to this total.

Native acceptance uses the actual editor controls and local persistence at
402×874, 1387×969 and 1728×1117. It verifies list switching, Locate, independent
composers, X/Escape/count behavior and 32 px clearance from the side panel, then
save, bundle export/import, reopen and advancing JUCE playback. The final playback
reaches 3.0707482993 seconds with 75 callbacks. The QA app instances left open after passing assertions are closed explicitly
by exact process path/launch time; other worktree apps are untouched. The ordinary
debug app is restored after the isolated QA build; `ordinary-build-restored.json` records its identity
and absence of QA defines.

This native journey is signed out with networking blocked, isolated project
roots/preferences and the existing temporary QA identity. Cloud UI tests use
authenticated deterministic reader fixtures. AI output/translation and V3 actions
in widget tests are controlled fixtures, not real provider/executor calls. The
translation fixture deliberately has no private cache and shows a nonblocking
save notice. This increment does not claim another live two-user, provider or
storage acceptance run; those earlier live results remain separately recorded.
Physical-device and signed-release-binary checks retain their release boundaries.
The user-requested retained QA accounts and cloud data are untouched.

## Fixture fidelity and recovery

Initial rendering hit a local disk-space limit. Only regenerable Flutter test
compiler outputs were removed; project/QA data and evidence were retained. The
initial failed log is separate and is not counted as passing acceptance.

Narrow card fixtures now obey viewport bounds and paint the phone list above
pins, as production does. Captures pump after scrolling to controls and await the
decoded waveform asset. Visual-only macOS fallback loads the host Japanese/emoji
fonts; no system font is copied into the repository or shipped. This avoids test
placeholder glyphs without changing production typography. `asset-review.json`
records the nine unchanged nonempty local assets and native dimensions.

The broad generic documentation watches are reviewed using this increment's
source plus actual already-modified branch documentation. Current app architecture,
implementation plan and testing notes are updated here; no unrelated document is
edited solely to satisfy a path watch.

The familiar private AI chat presentation remains the next feature increment.
This pass keeps the existing safe private assistance/V3 workflow and does not
claim that the future chat flow is implemented.
