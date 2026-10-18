# PRO-11 waveform action and private assistance — 2026-10-17

Implemented the first-suggestion UI on `pro-11-project-comments`, using the
accepted dedicated backend/client foundation. This increment does not complete
the full ticket or the remaining AI milestone.

## Behavior and scope

- The Figma waveform action appears on readable root comments and replies in
  thread cards and lists. It does not require music editing or comment ownership.
  Deleted selected messages are excluded; surviving replies under deleted roots
  remain eligible. Existing cloud read/capability checks stay authoritative.
- The temporary view uses existing Mixroom chat surfaces and header actions,
  quotes the chosen original message/location and displays a private text answer.
  It calls only `ProjectCommentAssistanceService`, with the caller's existing AI
  entitlement and limits. It never submits normal chat, V3 commands or a shared
  comment. Current production AI configuration remains OpenAI.
- Comments visibility/surface, selected thread, timeline tool, ordinary AI draft
  and both comment composers are preserved. Close, Back, system Back and Escape
  dismiss assistance. The view owns keyboard input while visible.
- Account/session/opening, mode-off and meaningful source/context changes cancel
  pending work and discard late responses. Retry creates a new request ID; mode
  re-enabling does not replay work. Authentication, quota, unavailable/invalid
  response, timeout and cancellation states remain recoverable.
- One matching answer is retained in memory for the account/session/opening.
  Reopening it does not generate again. Persistent device-only assistance history,
  follow-up conversation and explicit V3 application remain subsequent work.

No backend route/schema, project/bundle format, publication, permissions,
cloud-comments flag or unrelated UI was changed in this increment. No deployment.
`protected-checks.json` verifies nine retained backend/music/chat/config sources;
`implementation.diff` is scoped against the retained dirty-branch baseline, not
against HEAD (which predates the earlier PRO-11 work).

## Integration findings corrected

The first native attempt demonstrated a real request-builder failure: existing
annotations can record unknown `sourceTempoBpm` as zero. Nonpositive finite
source BPM is now omitted from outbound assistance facts without changing saved
annotations. `unknown-tempo-before.log` reproduces the old FormatException.

The second attempt exposed valid-answer invalidation when an ordinary opening
save changed only `musicHasUnsavedChanges`. Validity/cache matching now excludes
only that current persistence flag, while the immutable request still includes
its original value. Message/version, language, target and relevant musical facts
remain guarded. A model regression and the final native autosave check cover it.
Attempt 3 passed with a pre-request save wait; the final accepted run removes that
wait and proves an answer survives the ordinary save. Earlier attempt logs/source
hashes are retained and are not presented as final-source verification.

## Figma and visual review

Side-by-side comparison (local artifact) includes supplied Figma screenshots,
actual native thread/list/answer/error screenshots and responsive widget checks.
The source file is `D69q61kQxsnUPSLCkQu9rb`. Current context/screenshots were read
for phone thread `858:15474` (actions `858:16024`) and tablet list `858:20479`
(actions `858:22013`), alongside the prior retained 14-frame visual review.
The exact `short_black` waveform image from Figma is bundled as
`assets/app_shell/comment-assistance.png`: 25×15 slot, 95.47% inner width,
60% opacity, existing light/dark action tint. There is no runtime Figma URL.
The supplied frames do not define a private assistance result screen, so that
surface follows the existing app chat components.

The new action's ordering/alignment was checked in native cards and the dark
sidebar and in functional phone/list/cloud-role fixtures. English 402px, Korean
1100px and Japanese 320px/2× text fixtures verify scrolling and absence of layout
exceptions. The widget renderer has incomplete CJK fallback glyphs; those images
are layout evidence, not native font-coverage claims. Actual macOS screenshots
include Korean source text. Physical phone/tablet acceptance remains a release
gate.

## Native acceptance and boundaries

`native-command.json`, `native-source.json`, `native.log`, `native-exit.json` and
`native-fixture-state.json` record the accepted run. The actual macOS editor uses
an isolated temporary library, generated WAV/MIDI clips, real JUCE playback,
AuthService, the real Dart HTTP service, production handler and usage repository
with temporary DynamoDB Local tables. Authorizer claims and OpenAI text output
are deterministic fixture boundaries; external network access is blocked.

The actual waveform tap resolves the comment's audio clip while a different MIDI
clip is selected. Music state and annotation bytes remain unchanged. Root/reply
requests exclude all private drafts. The journey covers cached reopening, the
All Comments list, system Back, shortcut isolation, ordinary autosave, held late
response, mode-off cancellation, offline error and explicit retry, composer
preservation, editor reopen and advancing playback/native audio callbacks.

Four client attempts produce three provider calls; the offline attempt does not
reach the handler. Each provider request has no tools/conversation, `store: false`
and a 20-second deadline. A held response may already have consumed its prompt
before client cancellation; cancellation does not promise a provider refund.
The three accepted provider calls are recorded separately without source bodies.
Fixtures are stopped bridge-first, temporary tables removed, ports verified
closed, and the ordinary debug build restored after native testing.

No production account, deployed endpoint, live OpenAI call or physical device was
used. Live-provider/deployed-account and physical-device acceptance remain
release gates. Translation, profile completion, ingestion, persistent assistance
history and application remain outside this slice.

## Final verification

Final check results are recorded in `verification-summary.json`. Client commands
are in `client-command.json`, backend commands reuse the foundation's
`backend-command.json`, and the ordinary debug build command is retained locally.
`client-final-source.json` and `native-source.json` identify the final runtime
source; historical runs use their own source snapshots.

| Final-source check | Result | Evidence |
| --- | --- | --- |
| Client regressions (72 suites) | 1,534 passed; 13 opt-in fixture skips; no failures | `client-command.json`, `client-final.jsonl`, `client-final-exit.json` |
| Backend AI/auth/usage/provider/routing | 319 passed, including protected-resource checks | `backend.log`, `backend-exit.json` |
| Native macOS journey | Passed, including autosave, list/system Back, retry/reopen/playback | `native.log`, `native-exit.json` |
| Scoped analysis | 0 errors / 0 added diagnostics; 254 pre-existing warnings/infos unchanged | `analysis-command.json`, `analysis-final.log`, `analysis-comparison.json` |
| Documentation, protected source and whitespace | Passed | `docs-freshness.log`, `source-checks.json`, `git-diff-check.log` |
| Ordinary debug build and fixture cleanup | Passed | `debug-build-exit.json`, `fixture-cleanup-final.json` |

No runtime source was changed after these accepted runs.
