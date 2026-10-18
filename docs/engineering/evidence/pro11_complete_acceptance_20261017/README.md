# PRO-11 complete acceptance recheck — 2026-10-17–18

**Manual-test follow-up:** the user subsequently found real pin distortion,
selection sizing and readability defects missed by this visual audit. See the
[2026-10-18 fixes and focused native/regression evidence](../pro11_comments_ui_fixes_20261018/README.md).
The passing functional checks below are historical evidence, not proof that the
earlier UI was visually ready.

The fresh macOS, automated client/backend, real two-user/team, OpenAI and storage
checks pass. One reproduced private-AI keyboard focus bug was fixed. Native iPhone
and iPad comments-widget checks pass, but **full iOS editor acceptance is blocked
by audio startup before project loading**. This report does not approve physical
mobile devices or actual signed older binaries.

Branch: `pro-11-project-comments`, base HEAD
`34d9fd3d409128054f1d87e4d2ab00d7e965a917`, with the existing uncommitted feature
work preserved. Flutter 3.47.4 / Dart 3.13.3; Xcode; iOS 18.6 simulators. Full raw
orchestration and diagnostics remain in
`/private/tmp/pro11-complete-acceptance-20261017/`; credentials and private account
configuration are excluded from this directory.

## Fresh verification

| Check | Result and boundary |
| --- | --- |
| Whole `test/` directory | **3,846 scenarios pass**, 25 opt-in/heavy scenarios skipped, concurrency 2, 369.408 seconds. Summary (local artifact). |
| Final affected UI/localization checks | **87 pass** after the focus fix; includes EN/KO/JA, long text, enlarged text, menus, composers, assistance, translation and privacy. Log (local artifact). |
| LLM regressions | **441 pass**, including existing routes, provider/auth/usage and protected compatibility checks. Results (local artifact). |
| App API regressions | **890 pass** with one expired billing-test date moved into the future in memory only. Repository billing code/tests unchanged. Exact exception (local artifact), results (local artifact). |
| Real DynamoDB Local comments integration | **129 pass**: authorization, concurrent/conditional writes, imports, history and lifecycle cleanup. Results (local artifact). |
| Infrastructure/rollout contracts | **23 pass**. Results (local artifact). |
| Actual macOS editor, signed out/offline | Post/reply/edit/resolve, tools/settings, cards/list, visual audit, bundle export/import/reopen and advancing JUCE playback pass. Log (local artifact). |
| macOS cloud lifecycle | Durable outbox, offline/lost acknowledgements, status/edit/delete, first publication/handoff, replacement/recovery, Restore Copy and same-family Frozen discussion pass. Uses production handlers against local DynamoDB plus synthetic auth/storage fixtures. Log (local artifact). |
| macOS AI/translation/profile/capture | Real local handlers, deterministic provider/photo fixtures; exact comment target, private saved answers restored offline with zero generation, stale regeneration, V3 preview/Apply/Undo/Redo, partial-failure rollback, opening settlement, manual/automatic translation and consent/outcome joins pass. Log (local artifact), fixture counts (local artifact). |
| macOS split inheritance | Real audio/MIDI split/move/repeat/duplicate/delete, save/reopen and persisted Undo/Redo pass; 4 threads, 6 clips, advancing playback. Log (local artifact). |
| Real online native macOS | Actual QA sign-in, deployed APIs, OpenAI/V3, cloud download, saved assistance/translation offline, post/retry/reopen and playback pass. This uses retained synthetic QA projects. Log (local artifact), HTTP trace (local artifact). |
| Direct macOS UI interaction | Independently launched normal-binding editor: clip pin at 2.5s, post/reply/edit, simple list, trash confirmation/Cancel, read-only profile, signed-out AI, native Escape, private draft cold reopening and playback at 7.639s; music sections unchanged. Findings and input limitations (local artifact). |
| iPhone 16 Pro / iOS 18.6 | **79 native widget scenarios pass**, plus the new focused-launcher Escape scenario passes on final source. Suite (local artifact), new regression (local artifact). |
| iPad Pro 11 M4 / iOS 18.6 | **80 native widget scenarios pass** on final source. Suite (local artifact). |
| Static analysis | No issues in the changed production view, regression and native harnesses. Log (local artifact). |

The whole-client run precedes only the final private-AI focus correction. The 87
affected tests, current full native Mac AI journey, iPad 80-test suite and iPhone
focus regression verify that correction. Two earlier overloaded full-suite runs
hit short asynchronous fixture deadlines in different tests; focused reruns and
the bounded complete run pass. Test-only wait budgets now accommodate the durable
retry and disk work. Assertions were retained. Native handoff/translation helpers
also now wait for actual writable/rendered state before assertions or `.first`.

The 25 skipped cases are not counted as passes. Relevant opt-in older-bundle,
handler-bridge and live-Viewer checks were run separately. The live first-personal
publication opt-in remains account-cap limited; current native publication uses
the isolated production request sequence, alongside retained earlier live
publication evidence. Slow unrelated V3/FFmpeg and PRO-117 opt-ins were not all
rerun as live device journeys.

## Real accounts, services and compatibility

- Two authenticated users (local artifact): Viewer post/reply,
  reopen-only reads, exactly-once lost acknowledgements, own edits, foreign
  edit/delete/moderation denial, stale versions, resolve/reopen, deleted-root
  replies, Editor-to-Viewer downgrade and revocation.
- Concurrent writes (local artifact): four new roots and four
  same-thread replies survive; competing edits yield one success and one 409.
- Team access and R2 (local artifact): retained synthetic workspace,
  refreshed test memberships, actual initialize/PUT/complete/download, legacy
  music overwrite preserving canonical discussion, administrator moderation
  without historical-import authority, revocation and photo/access labels.
- Real OpenAI (local artifact): five fresh suggestions/translations
  across English, Korean and Japanese; rejected malformed/override/anonymous
  requests preserve quota. Native AI/V3 is separately exercised above.
- Real S3 and photo read (local artifact): exact consented context,
  byte-idempotent acknowledgement retry, event collision 409, PII/foreign-context
  rejection and consent revocation; fresh signed read of an existing QA photo.
  Fresh native Apply/Undo/Redo outcome joins (local artifact)
  verify six new stored events for one fresh apply transaction.
- Unmodified older cloud clients (local artifact) execute against real
  APIs/storage. Actual source versions are `34d9fd3d…` / 1.4.0+64 and
  `6a22d97d…` / 1.3.10+61. Unmodified bundle readers (local artifact) reproduce
  root-sidecar rejection, accept metadata packaging and pass mixed-version music
  edit/export/import round trips. These are source checks, not signed binaries.
- The temporary production comments flag window changed no backend code. Reviewed
  change sets touched only the existing comments environment parameter and its
  API ARN reference, with no resource replacements. The flag is restored to
  **false**, stack **UPDATE_COMPLETE**. Restored state (local artifact),
  post-window music/profile/entitlement and disabled-comments smoke (local artifact).
  Synthetic QA accounts, team, projects, objects and test data remain retained.

## UI and Figma

Re-inspected all **21 comment-focused renders** from the three updated boards
(9 phone, 8 tablet, 4 desktop). The [existing exhaustive inventory](../pro11_updated_figma_review_20261017/README.md)
covers all 142 frames and extra candidates. Current contact sheets:
phone (local artifact), tablet (local artifact),
desktop (local artifact).

Four current macOS / Figma side-by-side pairs (local artifact) retain the
original images and their aspect ratios for settings, the tool menu, sidebar
and anchored conversation.

The main control is a comment icon/count, Comments has the blue composer, and
delete has a per-message trash action. Translation remains in overflow; normal
rows do not display healthy-sync status or extra translation buttons. Author,
message and actions retain the simple Figma hierarchy. Access labels reflect
actual permissions rather than inventing job titles.

- Settings (local artifact), last Comment tool (local artifact),
  simple sidebar (local artifact), anchored reply popup (local artifact),
  wide list/thread (local artifact),
  cold-reopened private draft (local artifact).
- Private AI (local artifact),
  offline restored answer (local artifact),
  stale answer (local artifact),
  Apply preview (local artifact),
  applied (local artifact),
  rolled back (local artifact).
- Translation options (local artifact),
  Korean result (local artifact),
  offline restored translation (local artifact),
  unavailable translation (local artifact),
  hydrated author profile (local artifact),
  report composer (local artifact).

Actual AppKit resizing and localized phone/tablet render inventories are also
retained in the [preceding macOS audit](../pro11_final_macos_20261017/README.md)
and [localization audit](../pro11_comments_l10n_20261017/README.md). This pass adds
no layout redesign or new strings.

## Scenario matrix

| Plan cases | Fresh evidence |
| --- | --- |
| C01–C03: local/offline, toggle/tools, both anchors and drafts | Complete client suite; native Mac core, split journey and standalone editor. |
| C04: Figma/layout/input | All 21 reference renders reviewed; current Mac visuals, 87 UI/l10n checks and native iPhone/iPad widgets; physical keyboard/IME gates below. |
| C05–C08: posting, reopen-only reads, concurrency and retry | Real two-user/concurrent API checks, real Viewer client; native cloud lost-ack/restart/recovery. |
| C09–C12: ownership, teams, sharing and access changes | Real team and shared Viewer/Editor/Owner checks; complete client and actual DynamoDB authorization regressions. |
| C13–C15: clip operations, legacy identities and unavailable anchors | Complete anchor/action/lifecycle suites, actual Mac audio/MIDI split and persisted Undo/Redo. |
| C16–C17: replacement/version/Frozen family | Complete cross-layer suites and native cloud production download/recovery/publication journeys. |
| C18–C19: portable history, corrupt files and failure states | Actual older-source readers/round trips; native export/import; complete store/controller/copy and backend failure regressions. |
| C20: private AI and music application | Real OpenAI/native V3; deterministic full failure/rollback native journey; final focused Escape regression. |
| C21–C23: translation, profiles and consent ingestion | Real provider/photo/S3 checks, native completion journey, privacy/localization/cache regressions and fresh stored outcome joins. |
| C24: older apps/backend off | Both unchanged source consumers/readers, real legacy personal/team writes and restored-flag smoke. Signed older binaries remain open. |
| C25: new/existing projects | Local first use/reopen, publication/replacement/Frozen and new/existing cloud fixtures; retained live team/shared projects. Fresh live first-personal publication is not claimed this run. |

## Changes made during this check

One production correction: the private assistance surface takes keyboard focus
once after opening, with account/session/opening/visibility guards, and disposes
its FocusNode. A cached answer opened from a focused launcher previously left
Escape outside its shortcut scope. The new regression fails before the fix and
passes afterward; native Escape was also observed. Verification (local artifact),
acceptance-only diff (local artifact).

Other changes are bounded fixture waits, native helper readiness/diagnostics,
the reusable native widget entry point and documentation. No music, bundle,
comments schema, authorization, backend/provider contract or unrelated UI was
changed. Source hashes: delta (local artifact).

## iOS limitation and remaining release gates

Both full-editor simulator attempts fail at `engine_initialization` with
`diagnosticCode=input_open`, `projectLoadBegan=false`:
iPhone log (local artifact), iPad log (local artifact),
actual iPad recovery screen (local artifact). The native probe reports
AVAudioSession input count 1 while the route has no input and JUCE has zero active
input channels. The strict startup validator rejects that inconsistent route.
The affected native plugin, engine and Podfile are byte-identical to the pre-comments HEAD (local artifact).
Audio safety checks were not relaxed to make comments tests pass.

The iOS widget suites use real iOS rendering, production widgets/controllers and
isolated files, but synthetic services, injected Flutter test text and controlled
viewport/keyboard metrics. They **do not prove full DAW startup, native software
keyboard/IME, audio, or live mobile services**. iPhone native widget framebuffer (local artifact)
is a widget-fixture view. Nonfatal text-finder hit-test warnings in menu tests
still reach the menu item; resulting filters/content are asserted. The existing
SwiftPM/plugin and Rosetta/x86 simulator warnings remain build limitations;
iOS 26 arm64 simulator support is not established.

Remaining gates: working full iOS audio route and phone/tablet end-to-end journeys;
physical iPad/Android; hardware Command-key/non-ASCII IME and audible/device-route
checks; actual signed supported older apps. The user's manual macOS review also
remains separate. Optional live account deletion was not run: the instruction is
to retain the QA data. These limits prevent a blanket all-platform release claim.

## Final state

The ordinary macOS (local artifact) and
ordinary iOS simulator (local artifact) debug builds succeed with
`lib/main.dart` and bundle ID `com.mixroom.mixroomapp`, without QA, loopback or
comments-activation defines. The original iOS public cloud settings are retained.
Pubspec and iOS Pod lockfiles are unchanged from the start of this audit.
Task-owned handlers and DynamoDB Local are stopped (temporary tables empty);
both simulators booted for this audit are shut down. Physical devices and the
other running worktree app were left alone. Final checks (local artifact),
fixture cleanup (local artifact), documentation check (local artifact).
