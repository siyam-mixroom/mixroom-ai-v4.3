# General MIDI production implementation

## December 8 production acceptance

The reviewed starting point was draft #23 at `6fc65b81cf744362c521b1e7020e2f1ee525893c`. GitHub readback confirmed the unchanged stack from #17 through #23 before work began. The hardening stack stays in draft. Production approval requires closing the performance, platform, licensing and older-writer gates below.

| Area | Draft and implementation | Verification and release disposition |
| --- | --- | --- |
| A. macOS | [#24](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/24). `RealtimeCallbackProfile.h` captures the real device callback. `general_midi_foreground_soak.dart` drives the full app with repeated edits under playback. | The native foreground test imported six orchestral tracks, played them, duplicated and deleted a row, undid and redid the duplicate, and reopened 192 notes with one archived performance. The file panels exposed a disabled confirmation during automation. The soak recorded a CoreAudio xrun and a deadline miss, which blocks release. |
| B. Platforms | [#25](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/25). Windows JUCE initializes after DLL loading and posts completion to the host window. The pinned ONNX artifacts use verified upstream packages. GM schedules enter JUCE through the platform bridges. | The original Windows job failed before any Dart tests. A direct process run identified `0xc0000005`, and the host-window fix reached the native assertions. iOS CocoaPods installed both exact 1.22.0 packages. Physical Windows audio and Android hardware verification remain open. |
| C. Fidelity | [#26](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/26). The exporter reuses disjoint channels with neutral controller state. Scheduling checks layered voice needs and restores pedal-held notes. | Native synthesis and the Dart and Mido export fixtures passed. A single MIDI port still provides one conventional percussion channel and 15 melodic channels. Simultaneous ownership collisions get explicit diagnostics. |
| D. Safety and bank | [#27](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/27). A local kernel lock covers the MIDI revision comparison and commit. Release packaging validates exact bank and notice hashes. | Two separate Flutter test processes opened one project by its original and aliased paths. One committed revision 2 and one rejected its stale snapshot. The bank and project suite passed 33 tests. The release manifest is empty. Older writers do not participate in the new lock and advanced canonical cloud writes remain disabled. |
| E. Upstream | [MIDI-only integration sequence](UPSTREAM_INTEGRATION.md). Andrew main was fetched and inspected at `ee72fe45aa92752731a822190d9cdc3b95a5b7c0`. | A local dry run found 19 conflicting paths in the MIDI delta. The integration was planned against Andrew's actual code. |

### Fidelity boundaries

- Original SMF bytes are available for exact export when they fit the existing 64 KiB source archive. The bounded performance archive separately retains the ordered source channel events. Reconstructed edits retain controller order and place touching note-offs before note-ons. They cannot recover all original interleaving after an arbitrary note edit.
- Independent lanes sharing a source channel use separate synth instances with copied source controller state. An edited export with overlapping independent percussion streams needs separate files or the original SMF. Disjoint reuses must be separated by at least one exported tick to avoid ambiguous ordering across SMF tracks.
- The runtime admits FIFO same-pitch releases and rejects nested releases it cannot honor. A seek or loop rebuilds key and pedal state and retriggers held pitched notes. Sample position, envelope phase and old percussion tails are outside that recovery contract.
- A clip allows 64 held sample voices, 16 audition voices and 512 scheduled events per source second. SoundFont regions may consume multiple voices per note. Release tails can be reclaimed independently. The graph caps live GM clips at 32. One decoded bank can be resident at a time while verified bank versions can coexist on disk.
- Graph retirement keeps displaced processors and bank leases alive beyond the render-generation grace interval. Preparation, bank decoding and normal retirement occur off the callback. The existing exports and realtime fixtures exercise rebuilds and repeated edits. Production still needs tighter evidence for worst-case controller bursts across many simultaneous lanes.

### Reproduction

```sh
python3 tool/fixtures/write_midi_acceptance_sources.py /tmp/mixroom-midi-fixtures
tool/test/run_general_midi_runtime.sh
tool/test/run_midi_project_process_fixture.sh
dart run tool/check_midi_release_assets.dart
python3 tool/test/prepare_midi_ios_onnxruntime.py /tmp/mixroom-ort-pods \
  --downloads /tmp/mixroom-ort-downloads
MIXROOM_IOS_ONNXRUNTIME_PODS=/tmp/mixroom-ort-pods \
  tool/test/run_midi_native_codec_fixture.sh ios <simulator-id> graph
tool/test/run_midi_native_codec_fixture.sh android <emulator-id> graph
```

The Mac soak uses the opt-in macOS debug profiler, a marked disposable library and the original electronic fixture. The monitor polls the native meters every 20 ms for start and edit-restart latency. These are software observations of output signal. The device's xrun and callback timing are measured separately.

[Importer PR #17](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/17) is independently releasable at `a1408066079e6221a5991cf9a8b2a0daa6337a89`. [Pilot PR #18](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/18) is the stack base at `9379823356bde9d64c549a8ddd8d4e6384f377bd`. GitHub reported successful existing CI for both drafts. The verified pilot is the baseline for this stack.

| Priority | Branch | Depends on | Status and acceptance |
| --- | --- | --- | --- |
| 1. Real-time runtime | `siyam/midi-p1-realtime-runtime` | Pilot and performance contract | [Draft #19](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/19) at `ce95d10f`. Native candidate verified. Device and release gates remain open. |
| 2. Editing and export | `siyam/midi-p2-performance-editing` | Runtime event contract | [Draft #20](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/20) at `33ca2d27`. Core editing and export verified. The stacked Mac editor fixture passed the principal clip transformations. |
| 3. Bank distribution | `siyam/midi-p3-bank-distribution` | Runtime bank lease | [Draft #21](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/21) at `0c559bcf`. Provider tested. A reviewed bank artifact is required before production distribution. |
| 4. Project safety | `siyam/midi-p4-project-safety` | Performance editing and logical bank identity | [Draft #22](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/22) at `a6ddab1d`. Safety implementation at `aff09116`. Local data-path fixtures passed. Released-client compatibility remains open. |
| 5. Verification and rollout | `siyam/midi-p5-verification-rollout` | Integrated reader, runtime and writer | [Draft #23](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/23). Default-off flag, conditional writer, and verification workflow at `04a4f4cc`. Production acceptance remains open. |

## Shared contract

The archive owns the source arrangement ID and its ordered versioned event stream. Each source event keeps its track, port, channel and source tick. Its event identity is the ordinal within that immutable source revision. Editable notes retain their own IDs. Each clip binding identifies its arrangement, source track and channel, and supplies the note view sent to the native graph. Program and controller events on a source port and channel apply to each associated lane. A lane owns its note voices and Mixroom mix output independently.

The editor projects source ticks through the source tempo map or the project grid. It prepares a bounded immutable clip schedule from the current notes and source controls. The schedule uses an elapsed source clock. The native processor maps that clock to the graph transport and the clip's trim and tempo ratio. The native load request and engine generation bind schedule admission to the intended graph revision. Export checks the installed source before cloning an offline processor.

A verified bank is identified by its logical version and content digest. A native schedule keeps a lease on the decoded samples, with mutable voices and controllers owned by each processor. Graph publication and retirement use the existing JUCE routed-clip lifetime. The project revision owns the editable notes and archive together. Bank availability determines playback and leaves the saved revision readable.

## Release status

Development and verification begin with disposable local projects. The existing importer remains the compatible playback path. Approval requires the target-device matrix, a reviewed bank artifact, released-client writer compatibility and a measured stress run.

## Priority 1 runtime evidence

The native worker prepares an elapsed-time sequence and validates its event density before graph admission. The callback reads immutable events and restores channel state from the nearest checkpoint. Source program and control events can feed independently routed clips sharing a channel. Each graph instance has independent 64-voice timeline and 16-voice audition pools. The admission budget is 32 resident GM lanes, one decoded bank, 512 events per source second, at most 64 held notes and a 30-minute source window. These are development limits pending dense-session and device measurements.

Seek and loop restore held melodic notes by reattacking their stored presets with the effective controls. Sample phase and existing release tails are a fidelity limit at a discontinuity. The allocator and controller setup run on the preparation worker. Clock, gain, mute, pan and panic commands reuse the existing graph and routing. The native runtime preserves the compatible Mixroom instrument when admission fails.

The Mac arm64 host test rendered the 128 melodic programs and 47 standard drum keys and exercised a source over 200 seconds, overlapping notes, sustain on seek, sample-rate change and audition panic. With the 39.9 MB MuseScore SF3, cold preparation took 1,914 ms, warm schedule preparation 0.032 ms and peak RSS about 453 MiB. A 16-layer synthetic loop using 512-frame blocks measured p50 0.071 ms, p95 0.075 ms, p99 0.288 ms and a maximum of 9.60 ms against a 10.67 ms deadline. The concurrent focused run is a host-processing comparison. Whole-app callback overhead and a 30-minute audible stress session remain unmeasured.

The actual macOS debug app passed `integration_test/general_midi_runtime_macos_test.dart` at `df738452`. The row admitted a verified GM schedule, audition reached the master meter after 23 ms, a pitch revision changed the output hash, and a rejected bank replacement preserved the installed export hash. The timed native repro at the pilot SHA reached playback and an edit, then timed out waiting for the source-control export choice. Its later GUI run and the candidate GUI run were stopped after the test windows stalled. The recorded earlier pilot reopen was 4.614 seconds. The native candidate check supplies a separate regression result from that benchmark.

TinySoundFont keeps the existing small native dependency and provides shared presets and preallocated voices. The local reference comparison found better SF3 process memory in FluidSynth and broader documented controller support. FluidSynth is an independent reference pending a reviewed packaging and license decision. [TinySoundFont](https://github.com/schellingb/TinySoundFont) · [FluidSynth capabilities](https://www.fluidsynth.org/wiki/FluidFeatures/) · [FluidSynth licensing](https://www.fluidsynth.org/wiki/LicensingFAQ/)

Reproduce the app smoke test with Flutter 3.47.4 and an absolute path to the verified reference bank.

```sh
flutter test -d macos   --dart-define="MIXROOM_DEV_GM_BANK=$bank"   integration_test/general_midi_runtime_macos_test.dart
```

## Priority 2 editing and export evidence

Clip aliases are carried through the current non-destructive cut, paste, row duplication, delete restoration and undo payload paths. The runtime uses the visible clip geometry to seek within an immutable source lane. Source-clock MIDI export uses the original tempo and meter where a common clock can represent the selection. Multi-clock export uses elapsed time on the project tempo. The edited output assigns independent channels and preserves source setup, pitch bend, sustain and note edits. Captured originals are bounded to 64 KiB. Archive events that cannot be interpreted safely remain in the archive.

Thirty-eight focused tests passed. Independent Mido readback checked the edited pitch and velocity, left-trimmed channel setup, sustain and bend values, source meter and tempo changes, and two imports remapped to distinct output channels. The synth scope includes GM1 modulation via the current vibrato oscillator. Runtime and export preserve supported controls within the tested boundaries. Full same-tick source ordering after arbitrary edits, independent percussion ports and exact sustained sample phase remain release gates.


## Priority 3 bank installation evidence

The async provider verifies expected length, SHA-256 and the RIFF SoundFont container before atomically renaming a staged file into content-addressed storage. The native renderer verifies the melodic program list and standard percussion keys on decode. An installed bank is reusable offline. Concurrent requests for one digest within a provider share a future. New digests have independent paths, and a decoded bank stays alive through its native leases.

The native runtime passed the original sine-wave fixture for all 128 programs and standard percussion keys. This checks dispatch and sample coverage. The separate reference-bank run checks real samples. The 39.9 MB MuseScore SF3 improved storage cost relative to an uncompressed bank and measured about 453 MiB host peak RSS in the shared-runtime stress test. This memory measurement still requires target-device acceptance.

The exact MuseScore SF3 redistribution and attribution decision remains open. The release descriptor list is empty. A reviewed bundled asset can be loaded through the signed application bundle. On-demand delivery and asset eviction are deferred until measured package size or resource constraints require them. [MuseScore General notices](https://ftp.osuosl.org/pub/musescore/soundfont/MuseScore_General/MuseScore_General_License.md)


## Priority 4 project safety evidence

The project writer compares the loaded MIDI revision under the existing project-file lock before atomically committing notes, archive, and undo history. A revision remains after undoing the last import. A recognized source keeps its serialized metadata, and an unreadable archive opens for listening. MIDI import undo commands that exceed the ordinary 256 KiB limit can use a versioned compressed representation under the same stored limit with an 8 MiB decode bound.

The cloud bundle entry point rejects canonical advanced projects while released-client compatibility is unproven. In-place bundle replacement checks the local revision again under the write lock. An explicit independent compatible copy retains ordinary MIDI notes and its Mixroom instruments. A portable performance copy retains the archive. Forty-three focused tests covered the first-save permission assertion, concurrent revision conflicts, preservation of a future archive, permissions before rename, a stranded recovery file, 5,000-note undo payloads, compatible bundle import, and the ordinary bundle and recovery suites.

The project-file lock is process-local. An older installed binary can still discard unknown fields if it directly opens the same on-disk project. Older-client native round trips and same-library concurrent application instances require separate acceptance before production creation can be enabled.


## Priority 5 rollout and platform verification

The server updates only the supplied override keys. A conditional write compares the observed payload before committing, then retries from a consistent read when another writer wins. The CLI defaults to displaying a patch. In Flutter an expired, cached, missing or unsuccessful configuration cannot grant a new General MIDI import. An eligible customer must opt into General MIDI instruments in the import dialog. A verified shipping bank, macOS support and local project write access are also required. Existing archives continue to load when creation is disabled. Preparation telemetry has a fixed outcome category and duration, with no MIDI contents or project metadata.

The conditional update, expiry, offline and out-of-order response tests use simulated tables and HTTP clients. The macOS host and Android emulator tests use local synthetic fixtures. The Android app build reached AGP using Temurin 17 and SDK API 36. It stopped on the existing `better_player 0.0.84` plugin namespace. The disposable Android app with Mixroom's native JUCE plugin successfully installed on API 36 and returned ordinary and timed MIDI imports.

The full iOS app requires a trusted `onnxruntime-c` and `onnxruntime-objc` 1.22.0 source. With Xcode 27.2 and CocoaPods 1.17.0, the CocoaPods download failed TLS hostname validation. The vendor DNS destination returned HTTP 404 over verified TLS for both exact archives. The simulator and physical iOS runs remain blocked. Windows application verification requires the Windows runner with Visual Studio 2022 C++ desktop tools and Flutter 3.47.4. The hosted Windows application build failed while extracting `onnxruntime-win-x64-1.22.0` in the pinned `flutter_onnxruntime` package. A short-path JUCE codec fixture then compiled successfully under Visual Studio 2022. The hosted runner exited before the Flutter test debug service attached, so the Windows codec test remains unverified. Reproduce on an interactive Windows 2022 or newer development environment with the same SDK and short scratch root. [Windows CI evidence](https://github.com/siyam-mixroom/mixroom-ai-v4.3/actions/runs/47637534418/job/146044061264)

### Local engineering and staged rollout

1. Use the disposable macOS library and pinned local reference bank for listening and the native fixture. Record import and reopen times, first sound and edit-to-sound latency, memory, and callback p50, p95, p99 and maximum.
2. Confirm internal signed macOS playback with a reviewed exact bank and the app's normal import flow. Test soft fallback and restoration with a saved project. Record the comparison on the same input and settings as the pilot.
3. Repeat the native device matrix with playback, seek, loop, edit, export, restart, empty and large projects and a 30-minute stress run. Require p99 below 70% of each device's audio deadline, zero observed dropouts and stuck notes, and bounded memory growth. The host renderer timings are a separate measurement.
4. Test a limited cohort before the general release. Use a dedicated internal configuration or an approved cohort policy. The existing default flag payload is global. Require older-client/cloud writer compatibility evidence and approval of the exact bank and notices before opening a production cohort.
5. For rollback, patch `general_midi_creation_enabled` to false through the conditional writer and keep the archive reader, approved historical bank descriptors, and compatible copy capabilities available. Validate an existing saved project after the rollback and keep the original canonical files.

The release manifest has no approved distribution asset. Native real-time GM remains macOS-only. Other platform graph integrations, released older-client/cloud exchange, a whole-app 30-minute callback study, and the remaining manual editor checks are release gates.

### Isolated macOS launch

Use Flutter 3.47.4 and a worktree with an isolated macOS bundle identifier. Set `MIXROOM_DYLIB_FALLBACK_DIR` to the bundled FFmpeg frameworks from a working local Mixroom build. Set `bank` to the verified reference SF3, then run the test editor. Reuse the same scratch library for reopen or missing-bank checks.

```sh
library="$(mktemp -d "${TMPDIR:-/tmp}/mixroom-midi-test.XXXXXX")"
touch "$library/.mixroom-midi-test"
flutter run -d macos --debug -t integration_test/general_midi_test_app.dart \
  --dart-define="MIXROOM_MANUAL_MIDI_LIBRARY=$library" \
  --dart-define="MIXROOM_DEV_GM_BANK=$bank" \
  --dart-define=MIXROOM_TEST_GM_REALTIME=true \
  --dart-define=MIXROOM_TEST_MIDI_PERFORMANCE_SAVE=true
```

In the isolated editor, add a MIDI file, audition it, keep file note timing and import the parts onto new rows. Play and edit a note, then adjust BPM, clip placement and the row mixer. Use Project Settings to export a MIDI project with source controls. Save and reopen the scratch project. For fallback, relaunch with the same library and a missing reference path. Repeat with the original verified path to restore GM playback.

Run the dedicated native codec harness with Java 17, Android SDK 36, platform tools including ADB, and a running API 36 emulator. The harness uses the checkout's native plugin. The same script selects a booted Apple simulator after its ONNX prereqs are installed.

```sh
tool/test/run_midi_native_codec_fixture.sh android emulator-5520
tool/test/run_midi_native_codec_fixture.sh ios "$simulator"
tool/test/run_midi_native_codec_fixture.sh windows windows
tool/test/run_general_midi_runtime.sh
```


## Integrated results

The Mac debug editor fixture imported 7 tracks and 2,407 notes from the supplied MIDI in 4,725 ms, with seven admitted real-time schedules. The restored engine reported ready in 3,935 ms. Reopen plus rendering took 8,194 ms and reproduced the saved WAV byte for byte. The measured reference case uses the code at `d3ea99f0`. The input and exported media stayed in the disposable library.

At `1d7cee0247746eb090296dc0e6aa3a808dd7be8b`, the Mac editor fixture verified supported MIDI program playback, audition, note edits, source-clock BPM changes, move, fractional trim, split, clip duplicate, row gain and pan, mute and solo, seek, loop, undo and redo. The exported edited project read back with the expected notes. Its WAV and six isolated stem outputs contained signal. The fixture saved and reopened the same data, preserved the archive while the reference bank was absent, and reproduced the same WAV after restoring the bank. The six-track case imported in 4,012 ms and the first reopen plus WAV render took 4,012 ms. The original-file preview and bank reuse test also passed in the debug application. The separate manual target built and opened an empty isolated project with a stable 48 kHz, 512-frame playback route.

The fixture exercises production editor methods and the native graph. A complete foreground UI gesture run, native row duplication, clipboard and deletion acceptance, and full evaluation on physical devices remain open.

Local verification also passed 52 focused Flutter tests, nine native SMF/Mido cases, independent edited MIDI readback, eight mocked DynamoDB flag tests, and twelve admin billing tests. Contract-generation, AI boundary and documentation checks passed. The first combined desktop test stopped after the application launch could not foreground its window. A second run drove the same editor's import, graph, save and reopen paths without requiring foreground gestures.

### Full Flutter comparison

The pilot at `9379823356bde9d64c549a8ddd8d4e6384f377bd` passed 4,621 tests, skipped 28 and failed 26. The integrated run at `1d7cee0247746eb090296dc0e6aa3a808dd7be8b` passed 4,637, skipped 28 and failed the same 26 cases with matching causes. Both used Flutter 3.47.4 and the expanded reporter. The earlier run caught a first-save regression in the revision guard. The guard now admits an initial archive under the existing project lock. The original pre-replace permission assertion passed on the rerun. A separate intermediate run also saw an intermittent null result in the video editor persistence fixture at line 130. It passed three focused reruns at each revision and the final full run. Later stack changes cover the Windows fixture and documentation. The app source used by this full suite and the local Mac checks is identical.

| Test file under `test/` | Exact case | Matching diagnostic |
| --- | --- | --- |
| `android_bluetooth_v2_recording_contract_test.dart` | Android background closes capture and defers one reopen until foreground | Expected: contains 'final cleanup = _v2AudioSessionCleanupFuture ?? _v2AudioSessionRecoveryFuture' |
| `app_toast_consistency_test.dart` | all app toast constructors use the shared factory | Expected: false Actual: &lt;true&gt; lib/screens/audio_editor.dart test/src/widget_tester.dart 473:18 |
| `audio_editor_regression_policy_test.dart` | Viewer dismissal and export preferences do not require source mutation | RangeError (start): Invalid value: Not in inclusive range: -1 test/audio_editor_regression_policy_test.dart 22:27 |
| `audio_editor_regression_policy_test.dart` | large project loading safety entity load traces are debug-only and transport starts are guarded | Expected: contains '_restoreRowSnapshot(\n' '            resolvedSnapshot,\n' '            logger: _projectLoadTrace,' |
| `audio_editor_regression_policy_test.dart` | large project loading safety publication failure restores the pre-load graph or closes it | Expected: contains 'await _restoreRowSnapshot(' |
| `audio_editor_regression_policy_test.dart` | phone history stays within space above its lifted keyboard input | Expected: contains 'chatHistoryBaseBottom - keyboardLift - 8.0' |
| `audio_timeline_interactions_test.dart` | keyboard delete expands a folded two-row group | The following TestFailure was thrown running a test: Expected: [[1, 0]] Actual: [] Which: at location [0] is [] which shorter than expected test/audio_timeline_interactions_test.dart:9605:5 |
| `audio_timeline_interactions_test.dart` | mobile long-press ring stays on the finger after closing an effects row | The following assertion was thrown running a test: The finder "Found 0 widgets with key [&lt;'timeline_selection_arm_ring'&gt;]: []" (used in a call to "getCenter()") could not find any matching widgets. test/src/controller.dart:2095:7 |
| `audio_timeline_interactions_test.dart` | timeline navigation abandons an empty placement but keeps written drafts (variant: TargetPlatform.android) | The following assertion was thrown running a test: A Timer is still pending even after the widget tree was disposed. 'package:flutter_test/src/binding.dart': Failed assertion: line 2543 pos 12: '!timersPending' test/src/binding.dart:2543:12 |
| `audio_timeline_interactions_test.dart` | timeline navigation abandons an empty placement but keeps written drafts (variant: TargetPlatform.iOS) | The following assertion was thrown running a test: A Timer is still pending even after the widget tree was disposed. 'package:flutter_test/src/binding.dart': Failed assertion: line 2543 pos 12: '!timersPending' test/src/binding.dart:2543:12 |
| `audio_timeline_interactions_test.dart` | timeline navigation abandons an empty placement but keeps written drafts (variant: TargetPlatform.macOS) | The following assertion was thrown running a test: A Timer is still pending even after the widget tree was disposed. 'package:flutter_test/src/binding.dart': Failed assertion: line 2543 pos 12: '!timersPending' test/src/binding.dart:2543:12 |
| `auth_shared_motion_test.dart` | bottom dock announces tab names, selection and actions | The following StateError was thrown running a test: Bad state: Finder returned no matching elements. test/src/controller.dart:98:7 |
| `chat_wait_working_contract_test.dart` | every thinking label reads the same working flag | Expected: contains '_ChatThinkingBubble(working: _chatWaitWorking)' |
| `editor_add_menu_ui_test.dart` | editor keeps anchors, dismissal, tutorials and every action workflow | Expected: contains 'onTap: _closeAddActionsPanel,' |
| `editor_chat_keyboard_contract_test.dart` | scrolling or tapping chat history keeps the keyboard open | Expected: contains 'keyboardDismissBehavior:\n' '                                                            ScrollViewKeyboardDismissBehavior\n' '                                                                .manual,' |
| `editor_chat_keyboard_contract_test.dart` | touch tap-away waits for tap-up and ignores the history panel | Expected: contains 'onTapUp: PlatformCapabilities.current.isDesktop\n' '                          ? null' |
| `editor_chat_keyboard_contract_test.dart` | typing a custom clarification reply keeps chat above the keyboard | Expected: contains 'onFocusChanged:\n' '                                                                                _handleChatClarificationFocusChanged,' |
| `frozen_mix_editor_contract_test.dart` | manual save and back never write a listen-only mix | Expected: a value greater than or equal to &lt;0&gt; Actual: &lt;-1&gt; test/src/widget_tester.dart 473:18 |
| `ios_app_delegate_channels_contract_test.dart` | all custom channels share one guarded registration | Expected: an object with length of &lt;5&gt; Actual: _AllMatchesIterable:[ |
| `ios_bluetooth_v2_observer_contract_test.dart` | iOS transition pauses UI and keeps manual resume policy | Expected: contains '_transportTicker?.stop()' |
| `macos_bluetooth_v2_recording_contract_test.dart` | device removal closes owned streams before one coordinator recovery | Expected: contains 'cleanupBeforeRecovery: interruption // Platform.isAndroid' |
| `main_side_rail_test.dart` | side rail keeps its layout and restrained glass hierarchy | The following TestFailure was thrown running a test: Expected: ['About Mixroom', 'Home', 'Projects', 'Account', 'New Project'] Actual: ['About Mixroom', 'Home', 'Demos', 'Projects', 'Account', 'New Project'] Which: at location [2] is 'Demos' instead of 'Projects' test/main_side_rail_test.dart:86:5 |
| `midi_clip_arming_test.dart` | live MIDI lookups follow the selected instrument row | Expected: contains '_selectedRow = clipRow' |
| `project_missing_plugins_editor_test.dart` | Original save/open handles clean, available and unavailable plugins | The following assertion was thrown running a test: pumpAndSettle timed out test/src/widget_tester.dart:717:11 |
| `projects_family_group_contract_test.dart` | frozen mixes cannot be synced to Cloud as a separate project | Expected: contains '!projectIsFrozenMix(project)' |
| `projects_family_group_contract_test.dart` | rename and all delete confirmations share the glass dialog treatment | Expected: a value greater than or equal to &lt;0&gt; Actual: &lt;-1&gt; test/src/widget_tester.dart 473:18 |
