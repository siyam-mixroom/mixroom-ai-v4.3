# PRO-167: audio recovery and retained-session AI resume

Ticket: [PRO-167](https://linear.app/mixroom/issue/PRO-167/prevent-audio-output-error-from-happening-lock-screen-edge-case)
Branch: `pro-167-audio-lock-screen-recovery`
Reproduction base: `04d19c36f521c3cc9bd17ae18b361fb9694074a7`
Date: 2026-10-16

Implementation is present; this ticket is **not physically accepted or resolved**.
The reported iPhone X failure persisted across editor reopening and reinstalling;
its trigger and device/output details are unknown. It cannot be attributed to
screen lock. Startup and editor re-entry are included in the review.
On 2026-10-16, the user confirmed the affected device cannot be tested now and
accepted assuming this incident is addressed by the code fixes for the time
being. That specific device check is deferred; it has not passed physical
verification. The remaining release checks below still apply.

## Confirmed causes in the base

- An unsuccessful recovery disposed the coordinator, shut down JUCE (clearing
  the live project graph), and permanently rejected later Play requests.
- A missing interruption-end notification left recovery awaiting an unbounded
  future. Foregrounding refused recovery while that logical flag stayed set.
- Recovery waited for intent transitions but could collide with a playback
  route apply, returning `route_unstable` without attempting native recovery.
- Failed results were cached at the current generation and reused after the
  device became available.
- iOS startup and playback restoration could reject an initially empty route
  before activating the playback session. Snapshot-only validation did not
  establish fresh audio callbacks after suspension.
- If session policy succeeded but JUCE device opening failed, iOS startup returned
  a failed result with diagnostic `ok`, preventing the existing bounded retry.
- Physical route invalidation rejected the startup-default buffer preference
  (`0`, meaning follow the device), preventing the first output reopen.
- Pending AI used a synchronous POST without response replay protection or
  foreground reconciliation. Blind resubmission could charge usage twice.

These are application lifecycle failures, independent of Bluetooth hardware.
The V2 session resolver is used for speaker, Bluetooth, and wired output.
Apple documents that interruption-end delivery is not guaranteed:
[Responding to interruptions](https://developer.apple.com/library/archive/documentation/Audio/Conceptual/AudioSessionProgrammingGuide/HandlingAudioInterruptions/HandlingAudioInterruptions.html).

## Audio implementation

The existing editor, coordinator, and native lifecycle queue retain ownership.
Recoverable failures close/reopen the device and keep the project graph, native
IDs, instruments, effects, automation, undo history, and unsaved editor state.
Full shutdown remains an editor-exit/terminal operation.

Recovery joins active recovery, waits for actual route/intent completion,
coalesces queued events, and rejects stale generations and lifecycle episodes.
An attempt and two retries (250 ms, 750 ms) include generation supersession in
that budget. Each native callback proof retains its two-second deadline. There
is no Dart timeout which abandons an unfinished native mutation.

Interruption begin pauses and cleans up capture without waiting indefinitely
for an end event. Foreground and Play can reconcile playback explicitly. Only
successful native activation and fresh callback proof clear a stuck logical
interruption; foreground does not synthesize an interruption-end event.
Media-services loss defers recovery until reset. The app observes those events
and reuses its queue alongside JUCE's existing system observers.

Background pauses playback, preserves the playhead, cancels queued retries, and
defers reopening. A native background fact also guards recovery queued before
backgrounding. Recording and monitoring require explicit re-enabling. Retained
MIDI notes and unpublished recording cleanup use the existing safety boundary.
No background-audio capability is added.

Play retains its command serial across recovery, uses the current playhead, and
rechecks cancellation before starting. Pause, interruption, background, and exit
cancel it. A failed native Play also enters the shared recovery path. Automatic
recovery is silent; unsuccessful user actions get a temporary-unavailability
notice. No recovery path instructs users to reopen the editor.

## Backend replay implementation

V3 context requests optionally send `Idempotency-Key`. The existing conversation
state table holds namespaced records scoped to authenticated user, project,
logical request ID, and canonical validated-payload hash. Claiming precedes
usage reservation/provider invocation. Completion is saved before returning.

Duplicates return the saved response. Concurrent executions return HTTP 202 and
`Retry-After: 2`. Payload mismatches, expired records, and expired ambiguous
executions fail explicitly; none is silently executed again. Storage failure
fails closed. Records expire after 24 hours using the table TTL. Legacy clients
without the header keep the existing behavior. CORS gains only the optional
header; released endpoint resources otherwise retain their compatibility checks.

## AI resume implementation

The retained flow keeps the original body, request ID, digest, and completed
response. Suspension alone does not cancel it. Foreground consumes an already
received response first; otherwise it reconciles the same logical request,
including pending responses and repeated suspension. Foreground network errors
are not blindly resubmitted. Replay stops before the retention window expires.

Foreground and verified audio readiness gate native action boundaries. The
existing transaction, action receipts, readback, undo capture, and rollback remain
in use. Completed actions are not replayed and the transaction is not restarted.
If audio recovery exhausts attempts, the flow waits at that safe boundary for a
later successful recovery; Stop/exit/access loss can still cancel it. Watchdogs
exclude suspended flows and audio-readiness waits from stalled diagnostics.

Process termination continues to use existing project restoration. This change
only resumes the retained app session.

## Automated validation

The same-source base/fix comparison reproduced six code failures and verified
that all six pass with the fix; four controls pass on both. See the
[comparison and rerun instructions](pro167_audio_recovery_comparison.md).
The iPhone X follow-up adds five native base/fix reproductions, all passing with
the fix, plus four native controls. It covers repeated fresh-instance startup,
empty/previous-call routes, native open failure, default preferences, and 200
actual route/clock combinations. These controlled hardware fixtures do not
establish the cause of the physical iPhone X report.

- Focused Dart suites: **377 passed** (coordinator/API, startup policy, platform
  recording/monitoring wiring, planner suspension/replay, AI transactions/readback).
- Backend: **425 passed**, including concurrent duplicate claims, replay,
  mismatched payloads, ambiguous execution, handler usage/provider accounting,
  and released-client compatibility without the replay header.
- Native iOS capture lifecycle and boolean method-channel reply: passed.
- Native graph liveness: passed audio/MIDI fan-out/fan-in, channels, latency,
  disconnected graphs, and feedback cases.
- Native macOS and Android monitoring/WAV signal tests: passed mono/stereo,
  repeated takes, cancellation, failed start, monitoring off, and actual samples.
- iOS Objective-C syntax check: passed with existing SDK deprecation warnings.
- iOS Debug/Release, macOS Debug, and Android Debug builds: passed.
- Static analysis: no errors; existing editor warnings/information remain.
- iPhone X follow-up: **327 focused Dart tests passed**, including startup,
  engine API/coordinator, capture wiring on all three platforms, and AI replay.
  Native startup/clock comparison, capture lifecycle, iOS syntax, and fresh iOS
  Debug/Release builds passed. A disk-space failure during Debug packaging was
  resolved by clearing generated worktree output and rerunning.
- Expanded automated journey coverage: **377 focused Dart tests passed**,
  including 40 repeated suspension cycles / 800 concurrent recovery requests,
  a simulated ten-minute AI wait, and suspension/cancellation at transaction
  receipt/readback boundaries. A populated production JUCE engine passed 20
  simulated device reopens and five injected open failures while preserving
  native project state and producing separate nonzero audio/MIDI output and a
  non-silent WAV export. See the [coverage and limits](pro167_audio_recovery_comparison.md#expanded-automated-journey-coverage).

The full Flutter run passed 3,295 tests and skipped 21. Two obsolete source
assertions were updated and now pass in the focused suite. Three cloud-download
failures reproduce against unchanged base sources. Producer gesture coalescing
and localized sharing-layout failures also appeared under the full parallel
load; producer passed in isolation and the unchanged-base sharing UI suite passed
all 138 tests. These unrelated failures are not changed by this ticket. The full suite is therefore not reported as green.

## Release gates still required

Final local review rebased the ticket onto main
`63f44d2de656bbc99618dee5a1aab1daf7a46343`. The combined recovery/AI suites and
current timeline interaction suite passed **603 tests**; all **425 backend tests**
passed again. Production Dart analysis, including the current timeline, found
no errors (existing warnings/information remain). Documentation freshness, the
static AI boundary scan, and diff whitespace checks passed. Recorded fixed-source
evidence hashes still match after rebase. The review introduced documentation
and whitespace corrections only; no additional production change was needed.

1. Review and merge the backend change, then deploy that exact reviewed artifact
   before releasing the client. Compare it with the currently deployed template,
   code and parameter values; inspect the change set and preserve existing routes
   and enabled legacy contract flags. Verify the table TTL update, optional
   header, identical concurrent requests, saved response, pending response, and
   single usage settlement in the target environment. Smoke-test a released
   client request without the replay header before and after deployment. No
   forced client update is required by the replay endpoint change. Do not release the new
   client against a backend which ignores replay keys.
2. On an available physical iPhone, verify cold startup and repeated editor entry,
   then test speaker/Bluetooth/wired output, short
   and ten-minute locks while playing and paused, route changes while locked,
   calls/Siri, media-services reset, and 20 lock/unlock cycles. Confirm actual
   audible output and callback progress after the first Play tap.
3. Test AI waiting and action execution during lock, including lock between a
   native mutation and its receipt, Stop while waiting, stale project state,
   and access loss. Require one user message, one response, one usage charge,
   and no duplicate edits.
4. On physical devices, verify audio/MIDI projects, instruments, row/master
   effects, automation, loops, unsaved edits, undo/redo, export, recording prep,
   explicit monitoring re-enable, shared Viewer playback, and access reduction.
   Exercise macOS/Android device selection and recording restoration too.

No physical listening/lock-screen acceptance or backend deployment was performed
by this implementation session. Keep PRO-167 open until these gates pass.

## Compatibility and rollback

The user explicitly requires continued support for users who have not updated.
Replay remains opt-in: released V1 and current V2 requests without the header
retain their contract, provider invocation and quota behavior. Explicit tests
verify these paths succeed even when replay storage is unavailable; repeated
requests without a key retain their existing independent usage accounting.
The backend suite now passes **425 tests** including those checks. Legacy routes
and their contract assets remain covered by the frozen compatibility suite.

After releasing clients that automatically replay, supported backend rollback
artifacts must retain replay handling and records. A rollback to a handler that
ignores the header could execute a retried logical request twice. Before any
new client ships, a tested previous backend remains a possible rollback target
for the existing clients. Native audio recovery improvements reach users with
the app update; the server deployment preserves existing-client usability.

## Integration with PRO-166 (2026-10-16)

Rebased onto main `843e546efff30f981804a9a7239b75465f19e75e` after PRO-166
merged. The planner-construction conflict retains PRO-166's evaluation-planner
override and PRO-167's lifecycle callbacks on the normal production planner.
The rest of the PRO-167 patch is unchanged.

All **726 combined client tests passed**, covering recovery, AI resume, timeline,
sample scanning, folder access, and library actions. Analysis found no errors;
documentation freshness and the static AI boundary scan passed. The additional
macOS library integration fixture built and reached the injected planner's
response, but did not complete after the runner reported failure to foreground
the app. That attempt was stopped and is not counted as a passing native test.
