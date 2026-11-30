# Music Intelligence V2

This increment starts at the reviewed `71d09b4049d29f608d9724b178c0cd1d3202f044` on `siyam/composer-v2`. The existing primary agent remains responsible for the request, tool choices, approvals and final response.

## Bounded phrase refinement

The agent can call `evaluate_midi` for a clip, selected material, track, section or arrangement. The evaluator identifies exact adjacent-bar repetition by pitch, attack and duration. It reports likely places to inspect for narrow monophonic contour, octave jumps and close sustained low voicings. The new observations identify the clip, row, timeline beats, measured coverage and a possible edit. They are musical heuristics. The existing cross-track reports cover sampled harmony, register overlap and bass/kick relationships where source notes are available.

When the user requests variation, `refine_midi` can compare a single candidate for the final repeated phrase in a monophonic clip. It changes one note release and preserves pitches, onsets, velocities and clip length. It requires one complete audible built-in instrument clip of 6–128 notes at beat zero, up to 30 seconds, with the transport stopped. It refuses incompatible assets, third-party processors, incomplete render evidence and unsupported candidate notes. The negotiated capability is available with the existing macOS local debug waveform meter.

The editor renders the full mix over the target clip's duration with the same native instrument, routing, built-in processing and gain. The candidate changes the target's notes only in the isolated JUCE export snapshot. The backend requires matching revision, clip and PCM geometry, a distinct audible candidate, at most 1 LU of loudness difference and no worsening beyond the applicable peak ceiling. Reduced exact repetition demonstrates a change relevant to this request. Listening preference remains a separate measurement.

The existing durable Apply or Cancel prompt binds the selected candidate to the capture revision. The shared command executor rechecks editing access and revision and commits a single undoable edit. The worker verifies the note fields and rerenders the resulting revision. A committed edit with unavailable readback has a receipt and an explicit verification gap. Steering, cancellation, exhausted budget, changed revision and unavailable evidence prevent a new write under the stale request. The workflow allocates one candidate and one cycle per user turn.

Harmony and accompaniment generation remain available through the existing `compose` operation. `produce` retains the arrangement shortcut. An ordinary successful, waveform-verified build can finish deterministically. For a request with additional evaluation or refinement, the same agent retains control and receives the verified production outcome. A partially written logical part is ineligible for replay unless it is safe to place the provably absent work.

## Authorized hosted acceptance

The native harness includes a single-case OpenAI runner through the actual configured registry, worker, checkpointer, gateway and disposable Flutter/JUCE project. It validates OpenAI provider references and configured pricing for the relevant roles. Each invocation requires a separate opt-in, an explicit per-run estimated-cost cap from greater than zero to USD 1, and a fresh output filename. It uses an empty local document store to avoid paid embedding lookups. The cap uses the application's model cost estimates and token reservation.

Use the [native test prerequisites](TEST_REPORT.md), a loopback `_test` database, loopback Redis, and an authorized OpenAI key already set in the environment or local backend `.env`. Use a new fixture for each case and hold the model registry, source revision, audio tools and authorized per-run cap constant across the two budgets. The development comparison uses 300,000 tokens per run and the standard comparison uses 100,000.

```sh
cd backend/ai_agent
AI_AGENT_WS_STORAGE_TESTS=1 AI_AGENT_NATIVE_E2E=1 \
  AI_AGENT_NATIVE_HOSTED_OPENAI=1 \
  AI_AGENT_NATIVE_HOSTED_MAX_USD="${AUTHORIZED_CASE_CAP:?Set the separately authorized per-run cap}" \
  AI_AGENT_NATIVE_HOSTED_CASE=vlog AI_AGENT_TOKEN_BUDGET=100000 \
  AI_AGENT_NATIVE_HOSTED_REPORT="${REPORT_DIR:?Set the absolute report directory}/vlog-100000.json" \
  uv run --locked pytest -q tests/test_ws_storage_integration.py -k 'real_native and hosted_acceptance'
```

Use cases `vlog`, `cinematic`, `house` and `preserve`. The runner records durable run status, production placement duration, required and verified parts, measured audio coverage, model calls, input and output tokens, latency and estimated cost. Unavailable measurements remain empty. For `preserve` the fixture separately checks that the original melody attacks and unrelated track survive. The authorized runs and matched-budget analysis are pending.

## Semantic experiment

The [checkpoint review](LICENSE_AND_PROVENANCE.md) records the exact LAION-CLAP revision, checksum, declared licenses and provenance limitations. Keep the experimental dependency set in a separate arm64 environment. Once authorized, download only the pinned checkpoint, verify its checksum and confirm a weight-only loading path before inference. Measure CPU cold load and warm inference, peak RSS and macOS memory pressure on a single bounded excerpt with the MIDI-LLM process stopped. Repeat on MPS only if the versioned dependencies support the required operations. Record exact runtime versions and any fallback.

Use original controlled examples with paired labels for genre, mood, instrumentation and energy. Include positive descriptors, plausible alternatives and deliberately incompatible controls. Feed revision-bound evidence from `measure_wav` through the existing `SemanticEvaluator` interface and store the raw cosine similarities with their checkpoint and render binding. Technical audio and listener preference are separate outcomes. Memory, latency and descriptor separation remain unmeasured, so semantic inference stays disabled.

## Listening and further work

The native MIDI fixture can retain the baseline, isolated candidate and applied render in an empty disposable directory. The existing scoring page imports one additional blinded, level-matched multitrack pair into a local copy of the four existing pairs. Only the separate answer key discloses the sides. Reproduction and verified measures are in the [test report](TEST_REPORT.md).

Follow-up candidates include groove and accent adjustment, chord inversion and voice leading, register separation, bassline variation, drum fills, section variation and bounded density changes. Each needs a specific acceptance metric and isolated comparison before a DAW edit. Additional work includes contextual phrase boundaries and cross-track spacing diagnosis, more representative compositions in the listening corpus, human ratings before changing rankings, and mobile and release-build verification. The existing experimental MIDI-LLM benchmark remains 7/24.
