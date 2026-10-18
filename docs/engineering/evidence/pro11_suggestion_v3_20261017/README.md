# PRO-11 — Use comment suggestions through V3

Implemented on `pro-11-project-comments`, based on the existing dirty working tree
at `34d9fd3d409128054f1d87e4d2ab00d7e965a917`. No deployment, migration,
cloud-comments activation, public contract/schema change or dependency change.

## Behavior and boundaries

A fresh or restored suggestion has an explicit **Use suggestion** action. Each
attempt creates an immutable intent and an isolated V3 preparation fork, preserving
normal chat conversation and pending plans. Bounded source/root identities,
versions, original context and current resolved location enter the existing V3
core context. The accepted suggestion is planning input, never executable text.
Original request text stays inside the existing 8,000-scalar limit; comment context
is bounded at 128 KiB and the existing complete V3 context limits remain enforced.

Effective target selection uses the actual music clip ID after audio/MIDI/split
resolution, independently of UI selection. Timeline points retain exact time and
an optional existing lane; a missing required lane, ambiguous clip or inaccessible
member remains unavailable. Actual playhead/transport facts are unchanged.
Readable imported/version-zero, pending posts, resolved threads and surviving
replies under deleted roots keep existing eligibility. Deleted sources cannot apply.

Every executable result requires a private preview and Apply/Cancel, including
normal V3 auto-apply plans. Apply consumes that prepared bundle once without a
second provider call. The existing executor performs action validation, native
readback, rollback/artifact cleanup and compound Undo. No-op and transport-only
Undo semantics remain unchanged. A rejected preflight permits explicit replanning;
Undo failures stay private and cannot become unhandled asynchronous view errors.

Account/session/opening/source/write access and the fresh V3 state digest guard
preparation and confirmation. The original opening remains owned until active
application settles. Autosave/publication preparation and access-recovery capture
respect that settlement; ordinary music persistence/publication resumes afterward.
Viewers use existing access-request/copy actions; compatibility projects keep
existing Frozen/independent-copy rules. No executable plan transfers into a copy.

Private notices/results do not enter ordinary chat or producer prompt/inference
capture. Operation-scoped notice ownership also drops late output after settlement.
Prepared bundles, conversations and outcomes are memory-only. Human comments,
resolution, journals, composers and saved-text cache matching remain unchanged.
Suggestion lookup stays free of HTTP/prompt accounting; explicit V3 preparation
uses the caller's existing allowance and backend/provider policy.

## Verification

Final counts and exit codes are recorded in `verification-summary.json` and the
individual command/log/exit artifacts.

| Check | Result |
| --- | --- |
| Affected client matrix | 2,010 passed; 17 opt-in skips; 99 suites |
| Final focused checks | 217 passed; 9 suites |
| Backend AI/auth/usage/provider/routing | 319 passed |
| Native private V3 journey | Apply, Undo/Redo, rollback, restart and forced teardown passed |
| Existing native V3 regressions | 2 passed |
| Separate-process offline restoration | Passed; zero new suggestion/V3 requests |
| Scoped analysis | Zero errors / added diagnostics; 196 unchanged baseline diagnostics |
| Documentation and whitespace | Passed |
| Ordinary debug build and fixture cleanup | Restored; temporary tables removed and ports closed |

Coverage includes:

- Mandatory confirmation, once-only Apply, cancellation, stale digest/source,
  account/session/opening/permission changes, rejected-preflight retry and private
  Undo-error handling. V3 forks preserve normal history/pending plans and cannot
  fall back to legacy chat.
- Bearer-resolution/refresh fencing before network dispatch, bounded response
  reads, disabled redirects for the owned request and no provider-failure retry.
- Existing local/cloud/team/shared read/write, anchor/split, lifecycle, publication,
  replacement, copy/export, saved-cache, auth, V3 preparation/execution and Undo
  regressions, plus protected backend routing/contract/usage checks.
- Scoped analysis compared with the previous 192 editor diagnostics and four
  unchanged planner-constructor infos. The initial pipeline source was copied
  into an isolated analysis tree to establish that expanded baseline. No new
  diagnostics or errors remain.

## Native acceptance and fixture limits

The production macOS editor uses a temporary project/library, actual JUCE audio,
real local comment-assistance and V3 handlers/REST adapter, and real atomic usage
accounting in temporary DynamoDB Local tables. Authentication and OpenAI output
are deterministic fixtures. This does not represent live-provider, deployed-team
or physical-device acceptance.

The journey generates/restores advice, selects a different MIDI clip, requests a
V3 plan for the commented audio track, verifies that preview changes nothing, then
applies once. It checks the actual affected track, unchanged other track, compound
Undo/Redo, persisted music after reopening, unchanged discussion/chat/composers,
and advancing playback. A second real plan changes gain and then fails stem
separation through the existing test override: rollback restores music and leaves
Undo history unchanged. Apply never sends another V3 request.

A third held native action forces the editor route to be disposed. The replacement
opening stays unready until the outgoing transaction settles through the existing
process-wide shutdown future, then loads the correct saved music with no late
private output. This demonstrated that forced teardown also needs the narrow
settlement await in that existing shutdown boundary; no new engine service or
navigation system was added.

A separate app process restores matching advice offline with zero AI requests.
Two existing native V3 cases additionally exercise the ordinary chat executor's
compound Undo and rollback paths. The normal debug build is restored afterward.

Initial native attempts exposed a fixture-token mismatch: the synthetic access
bearer identified `owner`, while its ID bearer was `id`. V3 correctly rejected
that unknown actor before provider generation. The fixture now supplies matching
synthetic ID/access identities. Production authentication was unchanged. Historical
attempt logs are retained separately from accepted final-source runs.

The first broad run also exercised two new controller regressions while its
incremental compiler retained the earlier helper: rejected preflight retry and
Undo failure. Both paths were corrected and are included in the fresh-process,
frozen-source final run. Earlier fixture errors (missing music digest and a
mismatched original timeline lane) were corrected before accepted focused runs.

## Visual and scope review

Native and responsive captures (local artifact) cover preview, applied,
rollback, offline restoration and phone/tablet localized layouts. The Figma
waveform action (`858:16024`, file `D69q61kQxsnUPSLCkQu9rb`) was inspected again;
its exact existing asset/slot and surrounding comment layouts are unchanged.
The supplied frames do not specify a private Apply screen; new controls reuse
existing chat surfaces, typography and actions. Test-renderer CJK font fallback
limits remain distinct from actual native screenshots.

`implementation.diff` compares runtime/integration sources with the captured
starting tree and includes the new intent/session/test files. `protected-checks.json`
records unchanged discussion/store/outbox/publication/configuration/backend sources.
Source hashes and exact command arguments accompany the final results. The final
native and focused checks match all current runtime sources. A test-only cleanup
of redundant non-null assertions/bracing after the accepted native run is retained
in `native-harness-lint-only.diff`; the separate-process run compiled that cleaned
harness. The final focused/native runs cover the shutdown settlement guard added
after the broad client matrix. Live
OpenAI/deployed-account and physical-device acceptance remain release gates.

Follow-up conversation, translation, profile completion and consent-aware ingestion
remain separate increments. The ticket is not declared fully complete here.
