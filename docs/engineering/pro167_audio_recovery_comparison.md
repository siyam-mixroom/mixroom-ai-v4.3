# PRO-167: reproduced failures before and after the fix

Date: 2026-10-16 (Asia/Seoul)
Base: `04d19c36f521c3cc9bd17ae18b361fb9694074a7`
Fix: working tree on `pro-167-audio-lock-screen-recovery`

**Six behavioral regressions fail on the base and pass on the fix.** Four
controls pass on both. Both versions compile and execute the same test sources
using the same SDK. A compilation failure cannot count as reproduction.

| Reproduction | Base behavior | Fixed behavior |
| --- | --- | --- |
| Interruption begins; foreground invalidation arrives without an end event | Recovery stays pending throughout the 250 ms observation window; no native attempt | Returns recoverable `audio_interrupted` immediately rather than holding a future indefinitely |
| Native recovery fails once, then hardware becomes available at the same generation | Second request reuses `actual_state_unavailable`; only one native call | Second request makes another native call and returns `ok` |
| Foreground recovery arrives during an unfinished output-route apply | Returns `route_unstable` before that apply completes; no native recovery | Waits for that apply, then performs one successful recovery |
| Generation 1 route apply completes after generation 2 interruption begins | Publishes one stale transition and reports `stable` | Publishes no stale transition; remains `reconfiguring` |
| Successful recovery is cached, then shutdown begins | Returns cached `ok` after shutdown | Returns `coordinator_disposed`; no new native work |
| Output snapshot looks healthy, but fresh callbacks have stopped | iOS API incorrectly returns ready (`true`) | Returns not ready (`false`), then ready (`true`) when callbacks recover without changing the snapshot |

The missing-end comparison deliberately checks the bounded deferral behavior
using the API shared by both versions. The fixed coordinator regression suite
separately verifies that explicit foreground/Play reconciliation succeeds
without an interruption-end event and uses `reconcilePlayback`. Deferral itself
is not presented as restored playback.

The native adapter and method-channel replies are controlled test doubles. The
coordinator, route types, and iOS Dart readiness API are the production source
from each version. The comparison does not run AVAudioSession/JUCE on an iPhone,
recreate the screenshot, or prove audible output. The base editor's terminal
shutdown path is independently covered by the editor source-contract tests;
this harness does not substitute a mock editor and claim a full UI reproduction.

## Re-run

From the ticket worktree, using the installed Flutter SDK:

```sh
python3 tool/test_pro167_audio_recovery_comparison.py \
  --dart /path/to/flutter/bin/cache/dart-sdk/bin/dart \
  --flutter /path/to/flutter/bin/flutter \
  --output /tmp/pro167-audio-recovery-comparison.json
```

The runner exports the base sources with `git show`, reads the fixed sources
from the working tree, and runs them in temporary directories. It does not
checkout or modify either version. Flutter dependency resolution is offline.
Omit `--flutter` for the seven coordinator-only scenarios.

The [recorded JSON](evidence/pro167_audio_recovery_comparison.json) contains
actual outcomes, base commit, SDK version, matching test hashes, and production
source hashes for both runs. Base exits with failed behavioral assertions; fix
exits successfully. The comparison runner succeeds only when every expected
base failure reproduces and every fixed scenario passes.

## Fixed regression rerun

- **328 focused Dart tests passed**, including the three new readiness tests,
  missing/duplicate interruption events, serialization, stale completions,
  retries/cancellation, recording/monitoring wiring, AI suspension/replay, and
  transaction/readback coverage.
- **423 backend tests passed**, including replay concurrency and single usage
  reservation/provider invocation.
- No production code changed during this comparison; changes add tests, the
  comparison runner, and evidence.

Physical iPhone short/ten-minute locks, actual audibility, calls/Siri, real route
changes, and repeated lock/unlock acceptance remain required. Keep the ticket
open until that journey passes, and deploy backend replay before the new client.

## Persistent startup/device conditions (iPhone X follow-up)

The report says reopening the editor and reinstalling did not help; the trigger,
OS version, and output are unknown. This does **not** establish a lock-screen or
Bluetooth cause. Added native coverage therefore exercises startup independently
of interruptions and persisted application state.

The same Objective-C probe compiles the production startup method, recovery
preference guard, and clock/open helpers from the base and working tree.
Foundation runs on the Mac host; AVAudioSession and JuceBridge provide controlled
hardware facts. Five native scenarios fail on base and pass on the fix:

| Reproduction | Base behavior | Fixed behavior |
| --- | --- | --- |
| Inactive session initially exposes no output; activation would expose a healthy speaker | Returns `no_output` before calling native open, on each of 20 fresh editor instances | Activates first and verifies the resulting output |
| A previous call leaves an HFP profile; playback activation would expose a healthy speaker | Rejects `bluetooth_duplex_forbidden` before activation, on each fresh instance | Installs playback policy before validating the selected output |
| Startup has a healthy-looking snapshot but no fresh callback proof | Reports successful startup | Rejects readiness and allows the existing bounded startup retry |
| Session policy succeeds but JUCE device opening fails | Returns failure with diagnostic `ok`, so the retry policy stops | Returns `juce_open_failed`, which the existing startup policy retries |
| A physical route invalidation occurs with default rate/buffer preferences (`0`, `0`) | Rejects the default buffer before reopening | Allows the default and follows actual device values; explicit invalid preferences remain rejected |

The last two cases were first run against the branch before the follow-up fixes;
both failed, then passed after the small native changes. The first three already
pass with the earlier PRO-167 changes. Four native controls pass on both versions,
including **200** valid combinations of output kind, rate (44.1–96 kHz), and actual
buffer sizes (including non-power-of-two, 2,048, and 4,096 frame buffers), plus
**1,800** checks rejecting missing callbacks, wrong outputs, and graph/clock faults.
The repeated startup cases recreate plugin instances under the same OS fixtures;
they do not perform or claim a real app reinstall.

```sh
python3 tool/test_pro167_ios_playback.py \
  --compare-base 04d19c36f521c3cc9bd17ae18b361fb9694074a7 \
  --output /tmp/pro167-ios-playback-comparison.json
```

The [native comparison evidence](evidence/pro167_ios_playback_comparison.json)
records source/probe hashes and actual results. These are reproducible code
defects which can affect startup without screen lock. They do not identify the
unknown iPhone X incident's exact cause or prove audible playback on that device.
On 2026-10-16, the user accepted deferring the unavailable affected-device check
and assuming the incident is addressed for now. Its status remains unverified;
the other physical acceptance checks and backend deployment are still required.

Follow-up validation: **327 focused Dart tests passed**, including the entire
engine package, startup policy/UI/contracts, recovery, recording/monitoring
contracts on iOS/macOS/Android, and planner replay. Native capture lifecycle and
iOS syntax checks also passed, as did iOS Debug and Release builds after these
follow-up changes. The first Debug packaging attempt exhausted disk space; after
clearing this worktree's generated output, the rerun passed. Startup and recovery diagnostics now include
numeric session/device/graph/callback clock facts, without device names, project
content, paths, or credentials.

## Expanded automated journey coverage

Added on 2026-10-16 after the request to automate the remaining journey. These
changes add tests and evidence; production recovery behavior is unchanged.

- **377 focused Dart tests passed.** The two added coordinator stress tests run
  20 cycles each, covering delivered and missing interruption-end events,
  duplicate/reordered events, simulated speaker/Bluetooth/wired changes while
  backgrounded, and transient callback failures. Twenty concurrent foreground
  requests join recovery on every cycle: 800 requests across 40 cycles, with
  exactly two serialized native attempts per cycle (one injected failure and
  one successful retry). Background requests do no native work; the coordinator
  stays alive and returns to verified playback-only readiness each cycle.
- A new native test runs the **linked production macOS JuceEngine** with a fake
  AudioIODevice. A populated project retains two rows, an audio clip, a MIDI
  clip with 32 notes and a synthesizer, row/master effects, gain automation,
  looping, playhead, processor addresses, and native graph IDs through **20
  close/reopen cycles and five injected open failures**. Reopens alternate
  44.1/48 kHz and 256/1,024-frame buffers. It requires a fresh callback, paused
  state until explicit Play, and successful first Play after every reopen.
  Audio and MIDI are rendered separately so one cannot mask the other's silence.
  Both produce finite, nonzero samples in every cycle; the final WAV export is
  readable and non-silent. The [measured native results](evidence/pro167_project_recovery.json)
  record sample energy, export frames/peak, and source/library hashes.
- The planner test advances timers through a **simulated ten-minute suspension**
  with an unresolved original HTTP reply. It verifies no background failure or
  retry, then retrieves the response using the same body and idempotency key.
  A late original reply does not create a second POST or completion.
- Three new tests execute the production transaction coordinator and editor undo
  manager with controlled mutation replies and readiness waits. A lock between
  mutation and receipt retains that action, resumes once, commits one undo entry,
  and supports undo/redo. Cancellation at the next boundary or during readback
  rolls completed actions back exactly once and never commits or replays them.
- Native iOS startup/clock comparison, capture lifecycle, and graph-liveness
  suites were rerun and passed. Earlier iOS Debug/Release builds remain applicable
  because this coverage expansion changes no production code.
- **423 backend tests passed** again, including replay, concurrent duplicate
  claims, saved/pending responses, and single usage/provider accounting.

Re-run the populated native engine test after a macOS Debug build:

```sh
python3 tool/test_audio_recovery_project.py \
  --output /tmp/pro167-project-recovery.json
```

The native test supplies initial graph/device setup using the compiler's test-only
`-fno-access-control`; it adds no production test hook. Device creation and callback
ticks are simulated; route reopening, graph processing, project mutation, callback
proof, Play, and WAV export execute production code. It does not execute iOS
AVAudioSession, physical Bluetooth switching, real lock notifications, calls/Siri,
or a phone speaker. The coordinator tests exercise the interruption events those
OS journeys are expected to deliver. Automated evidence therefore establishes
the tested code behavior and rendered signal, with actual iOS delivery/audibility
still unverified. Existing full-suite limitations and deployment gates still apply.

The subsequent existing-client compatibility check passed **425 backend tests**.
Added explicit cases for the released V1 HTTP route and V2 HTTP/REST routes
without `Idempotency-Key`, with replay storage made unavailable. They still
return their existing contract response and reserve/settle usage once per normal
request without accessing replay storage. Repeated identical requests without a
key remain independent, as before. No production behavior changed for these tests.
