# Composer V4 native closed-loop refinement

The unified V4 agent can audition a small master fader trim on a disposable JUCE graph. The production Goal graph can use the same comparison after arrangement verification, and the assistant can run it on an existing song. Enable the backend with `COMPOSER_WHOLE_SONG_PEAK_ENABLED=true` and the debug macOS client with `--dart-define=AI_AGENT_WHOLE_SONG_PEAK=true`. Both default off. The client also requires a loopback gateway and the explicitly supplied local Python and FFmpeg metering tools.

## Scope and transaction

- Original and candidate use the same cloned JUCE graph, sources, sample rate, stereo layout and render bounds. The experimental profile is 48 kHz stereo PCM16 with dithering disabled and a maximum song timeline of 120 seconds. FFmpeg measures the rendered signals. JUCE renders every candidate.
- The candidate changes only the scalar master fader. The source revision and protected fingerprint cover the other settings, routing, clips, MIDI and resolved local assets. The editor declines active playback, solos, unsupported effect or instrument state, and master gain automation. It deletes disposable render files on success and failure.
- The server requires a true peak at or below −1 dBTP, an integrated loudness change within one LU and an audible PCM change. It evaluates one or two trims within 0.9 dB. The candidate count, per-render limit and selection limit are configured by `COMPOSER_WHOLE_SONG_PEAK_CANDIDATES`, `COMPOSER_WHOLE_SONG_RENDER_SECONDS` and `COMPOSER_WHOLE_SONG_REFINEMENT_SECONDS`. There is one refinement pass per request. Existing turn, production, token and cost limits still apply.
- Approval uses the existing operation ledger. The editor rechecks the exact candidate, access, revision and input fingerprints inside the shared transaction before writing. A successful transaction supplies a fader readback and one Undo entry. The server requires a post-commit JUCE render matching the approved candidate PCM, protected fingerprint and fader value before reporting verification.
- An absent or inferior candidate leaves the arrangement in place. Scoped errors for unsupported effects and stopped renders return to the worker as query refusals. The production graph retains the arrangement and reports unavailable master verification. An edit with a durable receipt and an unavailable final render is reported as saved with verification unavailable. The user can Undo the transaction after review.

## Native evidence

The first complete macOS Flutter/JUCE/FastAPI/worker/PostgreSQL/Redis run used a disposable 120-second full-mix copy of Soft Focus with 15 MIDI clips. The same host, sources and render settings applied to all three takes. The test compared original and candidate before approval, then read the committed project and checked the final native render and Undo. This exercise used a scripted agent and had zero hosted usage.

| Take | Frames | Integrated loudness | True peak |
| --- | ---: | ---: | ---: |
| Original | 5,760,000 | −17.5 LUFS | −0.5 dBTP |
| Native candidate | 5,760,000 | −18.1 LUFS | −1.1 dBTP |
| Committed and rendered | 5,760,000 | −18.1 LUFS | −1.1 dBTP |

Candidate and committed PCM hashes matched. The protected fingerprint matched the original, candidate and committed render. Undo restored the original state digest, clips, rows, groups and Undo depth. The reconnect run stored durable receipt `ce83e31f-169c-52b0-8fa3-2717b4cf1948` with a −0.60 dB fader readback. It dropped the first receipt at the socket, replayed the same transaction without another edit, and rejected a later approval after the editor revision changed. The original PCM SHA-256 was `18ba9ba7fc24ffc82cf0ade4c58f88cea2c08b4b038fad88e2e4088ea3db8500`. The candidate and committed PCM SHA-256 was `4ddd791fa6fbf266e975008c939851b54d7c2a806bfbf901d30f77ea6931ed5f`.

| Gate | Result and scope |
| --- | --- |
| Fresh native stem capture | Two complete 120-second runs exited cleanly after waiting for JUCE shutdown. A further macOS run cancelled after native PCM writes began, removed staged files, and then captured the same project successfully. See [the stem fixture](../../../integration_test/composer_song_listening_test.dart) and [whole-song audio](COMPOSER_V4_WHOLE_SONG_AUDIO.md). |
| Two-minute YouTube background production | The scripted production agent placed all 20 planned parts, rendered 5,760,000 frames at 48 kHz, and verified a safe fader at −10.5 dBTP and −23.8 LUFS. It performed no master edit. The fixture uses a conservative starting fader to cover this branch. |
| Production trim approval | A complete 30-second cinematic cue used separate approvals for the arrangement and the isolated master correction. The 0.60 dB trim moved the master from −0.5 to −1.1 dBTP and from −12.7 to −13.3 LUFS. Committed PCM matched the approved candidate. The stored receipt verified +5.0 dB and the first Undo restored the pre-trim arrangement. Receipt `40ee0631-b07f-539b-b19d-83691af8b7a3`. A separate dense 120-second production attempt hit its default native render deadline and preserved the arrangement without applying a fader trim. |
| Existing melody and bass against kick | The native MIDI fixtures verified a localized accent edit without changing pitches or attacks and a bounded bass timing change that preserved the kick. Both verified Undo and original MIDI outside the target clip. |
| Piano and pad separation | The isolated Soft Pad reference stayed unchanged. The piano candidate shifted one note from MIDI 47 to 59. Simultaneous register overlap fell from six to zero semitone-beats for the affected chord. The user approved it, committed PCM matched the isolated candidate, and Undo restored the original. The octave move preserves pitch class, attack, duration and velocity. Receipt `ded4ffd6-d113-53a4-89e5-7ca1da9c2a0a`. |
| Cinematic production | The scripted 30-second cue placed 10 of 10 required parts across four sections. The full JUCE master measured −12.1 dBTP and −24.3 LUFS. Undo restored the original empty arrangement. |
| House production | The scripted 30-second loop placed 12 of 12 required parts. The full JUCE master measured −5.5 dBTP and −20.8 LUFS with the supported native EQ/Gain profile. All four bass scopes and all four drum scopes were audible. |
| Failed candidate cleanup | The 120-second fixture gave the candidate a two-second native budget. It returned a scoped refusal, preserved the original revision and Undo depth, emitted no approval or command receipt, and removed every temporary artifact owned by that run. |
| Meter subprocess shutdown | A controlled FFmpeg stand-in started inside the real meter process. Cancelling the meter returned exit 143 and reaped the in-flight child. |
| Cloud-save test reliability | All 72 tests in the cloud-save suite passed on the separate [draft #9](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/9). |
| Deterministic quality corpus | All 50 scripted cases passed. This uses frozen planner responses and no hosted tokens. |
| Backend and Flutter | Backend 504 passed, 25 skipped and 13 subtests. Focused Flutter 390 passed and four skipped. Repository-wide Flutter 4,611 passed and 28 skipped, with the same 26 named failures on the exact merge base `4fc8e4cf`. The repository-wide Flutter run used `3f8deb7a`. The subsequent changes to the Flutter runtime add an evaluation-controller override for the fixture’s temporary directory. |
| Local tooling | The applicable Python type check reported zero errors and warnings. Ruff, V4 generated contracts, the Flutter AI IP boundary check and disposable PostgreSQL migration head `0009` passed. V3 proxy passed 506 tests and 547 subtests. |

The production, master approval and MIDI scenarios start a real loopback FastAPI gateway, PostgreSQL and Redis worker with scripted providers. The named Flutter failure comparison remains the repository regression check. [Native full-stack fixture](../../../backend/ai_agent/tests/test_ws_storage_integration.py).

## Reproduce

Run the test suite against a disposable, migrated loopback PostgreSQL database whose name ends in `_test` and local Redis. Use a macOS debug build with bundled JUCE instruments. Set the local Python and FFmpeg executable paths. The Python executable must import this checkout's `ai_agent` package in isolated mode. Set `MIXROOM_DYLIB_FALLBACK_DIR` if the macOS FFmpeg runtime bundle needs to be sourced from an existing local build.

```sh
cd backend/ai_agent
export AI_AGENT_NATIVE_E2E=1 AI_AGENT_WS_STORAGE_TESTS=1
export AI_AGENT_WAVEFORM_PYTHON="$WAVEFORM_PYTHON" AI_AGENT_WAVEFORM_FFMPEG="$FFMPEG"
export AI_AGENT_WHOLE_SONG_FIXTURE="$DISPOSABLE_FULL_MIX_PROJECT"
export AI_AGENT_WHOLE_SONG_REPLAY=1
uv run --locked --extra dev pytest -s -q \
  'tests/test_ws_storage_integration.py::test_real_native_editor_gateway_worker_and_storage[whole_song_peak]' \
  'tests/test_ws_storage_integration.py::test_real_native_editor_gateway_worker_and_storage[whole_song_production]' \
  'tests/test_ws_storage_integration.py::test_real_native_editor_gateway_worker_and_storage[whole_song_production_trim]' \
  'tests/test_ws_storage_integration.py::test_real_native_editor_gateway_worker_and_storage[whole_song_fault]'
```

Use a full-mix project with a measured excess between −1.0 and −0.2 dBTP and a restorable editor state for the first fixture. The test creates its own copy. The second fixture creates a 120-second arrangement with a conservative initial master fader to exercise the no-change decision. The production trim fixture calibrates a 30-second cue for an approved small correction. The last fixture forces the candidate deadline and checks its temporary directory.

## Hosted comparison harness

With separately authorized provider spend, the existing `hosted_acceptance` fixture accepts `AI_AGENT_NATIVE_HOSTED_ARM=v3` or `v4_whole_song` for the same vlog, cinematic or house request. Use one fresh report path for each run, the existing explicit `AI_AGENT_NATIVE_HOSTED_MAX_USD` cap, the same provider registry and the same token limit. The V3 arm runs the existing production configuration with the experimental native master analysis disabled. The V4 arm enables it. These arms isolate this increment on one checkout.

The report records successful structured planner and Composer responses, each draft's hash and repair status, production candidate provenance, provider usage and duration, durable approvals and receipts, and native audio. The editor saves additional full-mix evidence for both arms. Keep these working files private. For completed arms with equivalent native timelines, create the blind listening packet locally.

```sh
uv run --locked --extra mix python -m ai_agent.evals.composer.quality_listening prepare-hosted   "$V3_REPORT" "$V4_REPORT" "$PRIVATE_PACKET"
```

The packet verifies the captured master fingerprints, matches playback levels and keeps the A/B mapping separate from the audience folder. It begins with zero listener ratings. The local test uses synthetic audio to verify matching and hash rejection. The actual hosted comparison remains pending budget authorization.

## Remaining acceptance

Production enablement remains gated on a controlled hosted V3/V4 comparison and independent listening of the level-matched mixes. The native results cover the restricted macOS profile. The current MIDI workflow supports bounded accent, bass timing and voicing edits. Density reduction, harmonic repair, transitions, per-track gain balancing and EQ need their own isolated candidate criteria and protected-content regressions. Audio, MIDI and hosted model artifacts stay local. The first MIDI import and reference-composition workflow is tracked in [draft #11](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/11).

Disable either flag to remove the experimental path. The branch adds no database migration and leaves the default V3 and V4 behavior in place. Use the normal editor Undo command to reverse a committed trim, or revert this stacked branch to remove the native experimental profile.

## Production integration follow-up

The next increment records phase-specific render budgets, current draft dependencies and the five-case hosted pilot in [Composer V4 runtime and hosted pilot](COMPOSER_V4_RUNTIME_AND_PILOT.md). See the draft runtime, pitch repair, later-section register and explicit reference changes on GitHub. The historical verification above describes its original commits.
