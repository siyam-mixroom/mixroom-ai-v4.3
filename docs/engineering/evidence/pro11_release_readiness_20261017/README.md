# PRO-11 release review and simplified panel — 2026-10-17

The user requested macOS acceptance, code checks for iOS/Android, retained QA
accounts/data, and a simple comments panel matching the updated Figma. This pass
adds no backend/application contract, storage format, permissions or unrelated
editor UI change. It simplifies presentation in the existing comments widgets.

## Panel correction

Side-by-side Figma / actual macOS panel (local artifact).
Actual native editor (local artifact).
[Updated Figma screen inventory and original renders](../pro11_updated_figma_review_20261017/README.md).

The resting list shows avatar, author/access, comment and compact Locate,
Mixroom, Resolve, permitted Trash and overflow actions. Translation and its
language/optional-automatic settings live in overflow with editing. There is no
per-message translation-control row, routine timestamp/location row or healthy
cloud status paragraph. Author hover retains time/location; opened threads retain
timestamps. Pending, unavailable and recovery feedback remains visible. Explicit
translation may show its result/status; it never edits the original comment.
The speech-bubble/count composer and distinct blue comments fill are retained.
Existing shell, right-panel sizing, permissions, caches and backend are unchanged.

Focused high-fidelity Figma contexts `1018:83476` and `1018:83507` were read after
the parent `1018:81510` returned sparse metadata. Original avatar and action
proportions/assets are reused; mock job titles are replaced with real access
labels. The boss's explicit trash/count adjustments refine the drawings.

## Fresh verification

| Check | Recorded result / boundary |
| --- | --- |
| Client regression matrix | 2,128 passed, 19 opt-in skips; `client-summary.json`. This precedes the final panel simplification. |
| Final panel, translation, controller | 50 passed; `simple-panel-final-tests.log`. Covers hidden controls, actual overflow translation, opt-in/viewport behavior, drafts, permissions, dialogs and responsive layouts. |
| Scoped changed-source analysis | Clean; `simple-panel-analysis.log`. Broader editor analysis has zero errors and 254 existing diagnostics confined to the two large editor files. |
| LLM backend | 441 passed; `llm-regressions.log`. |
| App backend | 890 passed with one temporary active-subscription test expiry correction; `app-regressions-final.log` and `billing-fixture-review.json`. The unrelated fixture expired in June 2026; its source is restored to the initial baseline. Production billing was unchanged and correctly rejected the expired subscription. |
| DynamoDB Local transactions | 129 passed; `comments-dynamodb.log`. |
| Infrastructure/routing contracts | 10 passed; `contracts-configured.log`. |
| Mobile code checks | 21 platform/navigation checks passed; Android ARM64 debug kernel compiled, `android-code-check.json`. Physical iPad/Android acceptance deferred by the user. |
| Real two-user access/CRUD | Passed; `two-user-comments-live.json`, `concurrent-comments-live.json`. Shared Viewer/Editor, owner moderation, foreign-write rejection, conflicts, revoke/restore and receipt idempotency. |
| Real workspace | Passed; `team-comments-live.json`: actual new team upload/complete/download, member commenting, admin moderation, owner-only history import and legacy music-write retention. |
| Real Dart Viewer | Passed; `live-viewer.log`: production downloader/cache and comments gateway, offline restart/retry and lost acknowledgement exactly once. |
| Real OpenAI | Five generations plus invalid/anonymous/override rejection; `real-provider-summary.json`. |
| Native live journey before panel correction | Passed; `live-native/result.json`: real password login, translation/offline cache, private reply, explicit V3 preview/Apply/Undo/Redo, offline comment restart/retry, save/reopen and advancing JUCE playback. |
| Real profile/capture storage | Passed; `current-native-capture-and-photo.json`: fresh signed photo read and this run's Apply/Undo/Redo event joins in S3. |
| Older sources | Both unchanged readers and live API/storage consumers passed: `34d9fd3d409128054f1d87e4d2ab00d7e965a917` (1.4.0+64), `6a22d97d71e1afdb01e77c15b1fc64afc97a3de7` (1.3.10+61). See `older-bundles/older-source-results.json` and `old-live-consumers.json`. These are source consumers, not signed released binaries. |

## Fixture and release boundaries

Retained synthetic accounts, existing personal/shared projects and the retained
workspace were used. A fresh personal upload was correctly rejected at the
existing free project cap. A short-lived synthetic-account override did not
change that deployed limit and was removed. Positive fresh personal publication
is prior accepted live evidence plus current regression coverage, not a new
successful publication in this rerun; see `project-fixture-boundaries.json`.

Native runs use a separate QA bundle identifier, isolated projects/preferences,
real JUCE and actual application widgets. Headless renders use the shipped
Pretendard plus host CJK/emoji fallbacks. The full visual audit's incomplete runs
are retained, not counted as passes. Old row-center test taps landed on actual
icons after rows became shorter; navigation fixtures now tap message text.
Composer readiness uses an explicit condition rather than a fixed animation
sleep. Native recheck results and final cleanup are recorded separately below.

The backend was temporarily enabled through a reviewed flag-only CloudFormation
window for synthetic live tests and restored to **off** (`UPDATE_COMPLETE`).
No production code was deployed by this pass. `final-disabled-smoke.log` verifies
existing profiles, limits and personal/team/shared music reads with comments off,
anonymous rejection and no provider generations. All synthetic accounts and
project data are retained as requested. Actual signed older binaries, physical
mobile devices and broader release rollout remain explicit gates.

## Final native recheck

The corrected core macOS offline journey passed (`native-simple.log`): new solo
project, comments toggle/tool, root/reply, original-context retention after moving
a clip, resolve/reopen, private drafts, ordinary close/reopen, real portable bundle
export/import with independent discussion identity and byte-identical audio, then
advancing playback (3.0707 seconds, 75 new callbacks). This is the current simplified
UI build. The failed fixed-delay composer run and interrupted extended-audit logs
remain diagnostic evidence, not passing acceptance. Phone/wide surface switching,
filter/scroll retention and Escape are covered by the final widget suite; the
extended native resize/key audit is not claimed complete.

The current native moderation/publication journey also passed
(`native-moderation.log`): real local-handler publication/import, preserved
historical attribution, single-message deletion retaining replies, separate
whole-thread confirmation, lost acknowledgement, offline restart, drafts,
exactly four receipts and playback. `native-moderation/` contains the dialogs.
This fixture uses the real Python handlers/DynamoDB Local transactions with
synthetic authentication/object storage; it is separate from the real AWS/R2
checks above. No live account/project deletion was performed.

Local handler shutdown removed all temporary DynamoDB tables and its in-memory
process was stopped (`local-fixture-cleanup.json`). Documentation freshness
passed against the actual dirty feature baseline plus untracked sources.

Final ordinary macOS debug rebuild passed. `final-state.json` verifies the
`com.mixroom.mixroomapp` identifier, `lib/main.dart` entrypoint and absence of QA,
loopback or cloud-comments-enable defines. Final scoped analysis is clean and
all 50 affected UI/controller/translation tests pass, including the final removal
of routine Synced labels from resting rows. Pending/error labels and opened-thread
timestamps remain. Only three comments production files changed relative to this
pass's source snapshot (`source-changes.json`); backend/native/assets are unchanged.

## Subsequent extended macOS audit

The [final macOS pass](../pro11_final_macos_20261017/README.md) supersedes the
extended-audit gap recorded above. It includes clean extended native, full cloud
lifecycle and AI/completion journeys, actual AppKit edge resizing down to
1180×720, cold reopening, drafts and playback. It fixes one reproduced avatar
accessibility action without changing layout or permissions. The report keeps
physical Command-key/IME input, the user's manual check and deferred physical
mobile/signed-older-binary gates explicit.
