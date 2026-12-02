# Composer V4 whole-song audio evidence

This increment adds a local evaluation path for disposable native projects. The existing production Goal graph still uses its bounded realtime audio queries and isolated MIDI trials. The whole-song test invokes the existing JUCE offline export with a captured editor roster. It leaves the project and Undo history untouched.

## Reproduce on macOS

Create a fresh fixture directory with the `native-render-projects.json` manifest and disposable project folders described in the [quality benchmark](COMPOSER_V4_QUALITY_BENCHMARK.md). Set `groups` on each manifest entry to the expected count of groups with rendered tracks. The fixture checks the master and stem roster, rejection on cancellation, revision stability and refusal to reuse a published destination. Use the usual macOS debug runtime prerequisites. If the build script cannot find its FFmpeg runtimes, set `MIXROOM_DYLIB_FALLBACK_DIR` to the Frameworks directory of a valid local Mixroom build with the bundled macOS libraries.

```sh
flutter test --no-pub -d macos --timeout 10m \
  --dart-define="COMPOSER_SONG_ARTIFACTS=$FIXTURES" \
  --dart-define=COMPOSER_SONG_STEMS=true integration_test/composer_song_listening_test.dart
cd backend/ai_agent
uv run --locked --extra mix python -m ai_agent.evals.composer.song_audio \
  "$FIXTURES/$TAKE-evidence" --expected-revision "$EDITOR_REVISION" \
  --tempo "$PROJECT_BPM" --sections "$SECTIONS_JSON" --output "$RESULTS/song-audio.json"
```

Pass `--baseline BASELINE_DIR --baseline-revision BASELINE_EDITOR_REVISION` to add a measured comparison. The comparison requires the same format, timeline and time ranges. It reports routing identity and unmatched scopes and leaves candidate selection to separate musical and transaction checks.

The optional section file is an ordered JSON array of objects with `name`, `start_seconds` and `end_seconds`. It may contain up to twelve nonoverlapping intervals inside the recorded timeline. Pass the revision expected by the caller. Use FFmpeg for EBU R128 fields and NumPy for spectrum, stereo and internal silence details. The report explicitly records unavailable measurement coverage. Semantic matching remains experimental and unavailable in this fixture. The existing [LAION-CLAP provenance and setup record](LICENSE_AND_PROVENANCE.md) still applies.

## Evidence and boundaries

- The capture contains a single stereo master, pre-master group stems and pre-group, pre-master track stems. Their origin is zero. The existing exporter retains each processing graph's bounded effect tail. Track stems are diagnostic signals and their sum can differ from the mastered signal.
- The capture binds editor revision, routing fingerprint and source fingerprint. Saved solo state is reported explicitly so an isolated take stays distinguishable from full-arrangement evidence. Source capture resolves local audio paths, checks their content and checks bundled sampled instruments. External instrument plugins and effects beyond deterministic Gain and EQ 3-Band are rejected in this increment. The analyzer validates the file digests, PCM format, duration and expected revision before interpreting the audio.
- The fixture supports a 120-second arrangement, eight clip-bearing rows, four active groups and a three-minute cooperative capture deadline. Deadline or cancellation prevents publication and cleans up after the current asynchronous native render settles. A process killed inside JUCE can leave an unpublished `.composer-pending-*` directory under the disposable fixture root. The evaluator requires a published manifest. Remove abandoned folders after confirming the renderer stopped.
- Findings identify the revision, timing, available track and section identifiers, supporting measurements, uncertainty and validation steps. Low-band overlap requires simultaneous activity at comparable levels on both stems. Treat it as a listening target. Existing symbolic and arrangement findings remain available from the Goal section evaluator.
- This path creates no trial edits. Closed-loop candidate generation, a verified production commit with Undo, effect-state coverage beyond the restricted profile, and mobile verification remain outstanding. Revert this stacked PR to remove the evaluator and its opt-in fixture. No migrations or project format changes are needed.

## Release verification still open

The iPhone 17e simulator booted on iOS 27.2. The native fixture could not start the app. Installing the CocoaPods workspace reached the `onnxruntime-c` 1.22.0 dependency and failed TLS hostname validation at `download.onnxruntime.ai`. Certificate verification remains enabled. A successful iOS rerun needs a trusted distribution of the pinned XCFramework and a generated `ios/Runner.xcworkspace`. An Android rerun needs an ADB-connected emulator or device on API 29 or above, Android SDK 36, NDK `28.2.13676358` and Java 17. No ADB installation or Android target was available on this host. The loopback fixture needs `adb reverse` on the fixed `AI_AGENT_NATIVE_PORT` when running on Android. Either platform needs a migrated disposable PostgreSQL database and local Redis. Run `test_real_native_editor_gateway_worker_and_storage[standard]` with `AI_AGENT_WS_STORAGE_TESTS=1`, `AI_AGENT_NATIVE_E2E=1`, and the Flutter target ID in `AI_AGENT_NATIVE_DEVICE`. Desktop results do not establish either mobile result.

## macOS fixture shutdown verification

The fixture now waits for the editor's actual native shutdown future after unmounting. The previous extra frame pump could stall after export on a background macOS runner. Two fresh processes each rendered an entire 120-second project with all stems and exited successfully. The shutdown wait also runs after failures before disposable project files are removed.
