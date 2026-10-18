# Private comment-to-chat opening exchange — 2026-10-17

The comment waveform now opens a familiar private chat exchange: the chosen
comment is attached as labeled source context on the right and Mixroom replies
on the left. The existing automatic suggestion/cache path supplies the reply.
Before/current, Figma entry and complete render gallery (local artifact).

## Scope

Production changes are limited to `project_comment_assistance_view.dart` and the
English-keyed Korean/Japanese labels in `project_comment_translations.dart`.
The view reuses `EditorChatSurface`, header controls and scrolling. Message
colors, 18 px corners, 14/10 px padding and 15 px typography match the existing
project-chat messages. Comments' Figma entry action, composer/count, trash,
author headers, lists and timeline stay unchanged.

A long forwarded comment automatically reveals the opening reply without
focusing or modifying any composer. Source context remains scrollable. Displayed
clip/lane/time comes from the same immutable request sent to AI; after an explicit
regeneration it reflects the current resolved target. An unavailable target shows
the original creation location with an explicit unavailable label.

The existing text-only suggestion service, usage accounting, saved-answer cache,
authentication, source/opening guards and V3 preview/Apply/Undo are reused. Matching
saved answers still need zero HTTP requests. No normal-chat submission, history,
pending-plan mutation, public API/schema, shared comment post, synchronization,
feature activation or deployment is introduced. Prepared plans remain transient.
This increment delivers the opening exchange; follow-up messages remain separate.

`implementation.diff` compares against this increment's captured starting sources,
including earlier dirty-branch work. `native-source.json` and `source-hashes.json`
verify that the accepted native run matches the final runtime and test sources.

## Verification

| Check | Result |
| --- | --- |
| Private assistance/chat UI | 36 passed (`view-checks.log`) |
| Request/context, service/cache, V3 session, comment UI/controller | 121 passed (`affected-regressions.log`) |
| Ordinary chat controls, keyboard motion, history and drafts | 25 passed (`ordinary-chat-regressions.log`) |
| Native macOS editor journey | Passed in 33 seconds (`native-check.log`) |
| Scoped analysis | No issues (`analysis.log`) |
| Documentation / added whitespace | Passed (`docs-check.log`, `diff-check.log`) |

There are 182 distinct automated tests, plus the native journey. Interim runs
are not added to the total. Coverage includes exact source/root identity,
local/team/shared Viewer/Editor eligibility, long context, moved and unavailable
clip locations, Korean/English/Japanese and 320 px / 2× text, Back/Escape,
cancelled/late work, changed accounts/openings/source, saved offline restoration,
stale/unreadable/cache-write failures and explicit preview/Apply/Cancel/Undo.

The native journey uses the actual editor and JUCE, actual loopback assistance/V3
handlers and temporary DynamoDB Local usage accounting. Auth and OpenAI output
are deterministic fixtures. It selects a different MIDI clip while asking about
the commented audio clip, verifies no music mutation during preview and unchanged
project chat/comments/composers, applies once, checks compound Undo/Redo, forces
a partial-execution failure and rollback, and verifies settlement before another
opening. Save/reopen and offline root/reply restoration pass with no new request.
Playback advances to 3.0939682539682383 seconds with realtime callbacks advancing.

`handler-metadata.json` records bounded operational fixture data without comment,
suggestion or full context bodies. Counts include the first native harness attempt;
the accepted journey's client counters and outcomes are in `native-check.log`.
The initial native attempt stopped at an obsolete literal All test locator after
successfully opening the private response. The harness now uses the current All
Comments tooltip. An interim new location fixture also required the valid clip
anchor/wire field; it was corrected without changing production anchor semantics.
Those intermediate logs are separate and are not counted as passing acceptance.

## Visual and fixture boundaries

`screen-inventory.json` catalogs 26 widget and 9 native captures. Representative
fresh/restored/failure/long-source and native preview/applied states were visually
inspected; responsive interaction/layout tests cover the remaining variants.
Figma supplies the waveform/comment entry screens, not a private chat exchange
frame. The private exchange follows existing app chat styling. Actual native
captures validate editor optics; isolated widget hosts may use simplified
backgrounds or wider-than-production component bounds. The production overlay
keeps its existing responsive positioning and 640 px maximum width. Visual-only
macOS fallback fonts are host fonts, never copied or shipped.

No real provider or production backend call is made in this presentation increment.
Earlier live two-user/provider/storage and older-source compatibility evidence
remains separate. Physical-device and signed-release-binary checks retain their
release gates. User-requested retained synthetic QA accounts/cloud data are
untouched. Temporary loopback tables are removed, owned fixtures/apps are stopped,
and the ordinary debug build is restored without QA identities or Dart defines;
cleanup/build evidence is recorded alongside this document.
