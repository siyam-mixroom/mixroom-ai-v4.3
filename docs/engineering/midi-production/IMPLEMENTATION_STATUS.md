# General MIDI production implementation

## December 8 production acceptance

The reviewed starting point was draft #23 at `6fc65b81cf744362c521b1e7020e2f1ee525893c`. GitHub readback confirmed the unchanged stack from #17 through #23 before work began. The hardening stack stays in draft. Production approval requires closing the performance, platform, licensing and older-writer gates below.

| Draft | Branch head |
| --- | --- |
| [#24 Mac runtime and acceptance fixture](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/24) | `2aa07c3ac3bef18f2dec3579c84f0a660223a508` |
| [#25 Platform builds and native graph](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/25) | `03783a2142181e0430b5cc9c46ee192fcfd9f3a3` |
| [#26 MIDI fidelity](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/26) | `1609af6c619e47fd33b74873d05d8fa3be36b03c` |
| [#27 Project writers and packaging](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/27) | `00d18d81967eced136dd037ee520bcb37adb79b8` |
| [#28 Acceptance record and integration plan](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/28) | Documentation on top of `00d18d81967eced136dd037ee520bcb37adb79b8` |

| Area | Draft and implementation | Verification and release disposition |
| --- | --- | --- |
| A. macOS | [#24](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/24). [Device callback profiler](../../../juce_audio_engine/native/RealtimeCallbackProfile.h) and [full app soak](../../../integration_test/general_midi_foreground_soak.dart). | The final 30-minute run passed with a 5.087 ms maximum at a 10.667 ms deadline. The foreground app passed import, playback, row operations, save/reopen and MIDI export. The editor and native graph fixture covered note editing, audition, trim, split and file rendering. Remaining gestures, device routes and worst-case controller density are release gates. |
| B. Platforms | [#25](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/25). Windows initializes JUCE after DLL loading and completes work on the host window. ONNX uses pinned upstream binaries. [Native graph fixture](../../../integration_test/general_midi_graph_native_test.dart). | The full Android app passed on API 36 and a signed iPhone 15 Pro fixture passed on the physical phone. Windows hosted CI passed its codec and full-app process assertions. Hardware Windows playback, physical Android and the full iOS app remain release gates. |
| C. Fidelity | [#26](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/26). [Edited export](../../../lib/helpers/midi_performance_export.dart) shares disjoint channels. [Runtime](../../../juce_audio_engine/native/GeneralMidiPreview.cpp) checks layered voice capacity and restores pedal-held notes. | Native synthesis, Flutter and the Mido oracle passed. Overlapping channel ownership that cannot fit one SMF port reports a specific error. Original-file export remains available when the input fits the existing archive. |
| D. Safety and bank | [#27](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/27). [Project write lock](../../../lib/helpers/project_file_operations.dart) serializes revision comparisons. [Release asset verifier](../../../tool/check_midi_release_assets.dart) checks the exact bank and notice. | Two separate Flutter test processes raced through real and aliased project paths. One committed revision 2 and one rejected its stale snapshot. Within one process, both paths serialize before opening the OS lock. The focused bank and project suite passed 34 tests. The empty release manifest and advanced cloud publication guard stay in effect. |
| E. Upstream | [MIDI-only integration sequence](UPSTREAM_INTEGRATION.md). Andrew’s main was inspected at `ee72fe45aa92752731a822190d9cdc3b95a5b7c0`. | The local three-way integration audit identifies the native bridges, editor and fixtures that require reconciliation. The fork can prepare the integration against Andrew’s actual main. |

### Foreground and native editor coverage

- The native macOS window imported six orchestral GM lanes and played them. The row menu duplicated and deleted a row. Undo and redo reported the row duplication. Reopening restored 192 notes and the archived performance. A separate acoustic run exercised the import dialog, played four GM lanes and reopened 80 notes. The private run played seven lanes and saved 2,407 notes with its archive. The private MIDI and rendered media stayed on the Mac.
- The [macOS editor integration fixture](../../../integration_test/midi_file_interchange_macos_test.dart) at `2b02f10d27e27f2d4fb7e42d58d6965fdcd7bec1` passed for synthetic and private material. It exercised piano-roll commit, the JUCE audition route, fractional trim, split, clip duplication, gain, pan, mute, solo, undo/redo, native MIDI output, a mix WAV and stems. It verified byte-identical WAV after save and reopen. The electronic fixture supplies the full-application stress workload.
- The final foreground app at `00d18d81967eced136dd037ee520bcb37adb79b8` exported **Project with source controls** through the native MIDI save panel. Mido 1.3.3 read the exported format-1 file and confirmed one conductor, four musical tracks, all 80 notes with matching channels, pitches and velocities, and the source control/program channel coverage. The app then saved one performance archive with 80 notes and reopened all four lanes.
- Coordinate input on the custom-painted timeline returned `noWindowsAvailable` after raising the editor. The foreground WAV panel reached a disabled **Save** control in both the scratch folder and Downloads. The direct native fixture produced WAV and stems. Foreground keyboard audition, direct note edits, trim, split, clipboard, WAV and stems remain open.

### Final 30-minute Mac device run

The final app at `00d18d81967eced136dd037ee520bcb37adb79b8` ran for 1,800.558 seconds on an Apple M5 MacBook Pro with 24 GiB RAM and macOS 27.2.1. The built-in speakers ran at 48 kHz with 512 frames. The isolated debug editor looped nine GM lanes and an ordinary synth with row EQ, row compression and master limiting. It completed 179 seek/edit/undo cycles and 30 auditions.

| Measurement | Final result |
| --- | --- |
| Callback count and deadline | 168,806 callbacks at 10.667 ms |
| Callback p50 / p95 / p99 / maximum | 3.90 / 4.25 / 4.50 / 5.0865 ms. Percentiles are upper ends of 0.05 ms buckets. |
| Longest block | 5.0764 ms graph wall time and 0.0101 ms outside the graph. First observed between 150.039 and 180.061 seconds. |
| Over-budget blocks, xruns, late starts, invalid shapes | 0 / 0 / 0 / 0 |
| Unexpected stops and held output after pause | 0 stops, 0 failed quiet checks and 0.0 peak in the sampled post-pause stereo output |
| First play-to-output | 99.333 ms |
| Edited restart to GM output | All 60 probes produced sound. Min / median / p95 / max was 11.560 / 37.177 / 64.683 / 108.268 ms. |
| Whole-app CPU | Median 39.1% and peak 236.5% of one core across 183 process samples |
| Whole-app RSS | Median 432.5 MiB and peak 718.8 MiB across 183 process samples |

The first-play and edited-restart readings use signal from the engine with a 20 ms poll interval. The edited restart includes the repitch and editor Play call. The post-pause probe samples fresh stereo output between 250 and 500 ms. Xruns are CoreAudio-reported. This run covers one speaker route and one sustained mix. Denser controller bursts, other buffer sizes and stressed device routes still require acceptance.

### Earlier timing failure and transport diagnosis

The measured binary used `5f65bbf1` and the debug callback profiler. MacBook Pro Speakers ran at 48 kHz and 512 frames. The 1,800.261-second run included nine GM clips, a Basic Synth row, EQ and compressor row inserts, a master limiter, 179 seek and edit cycles with undo, and 30 software auditions. A separate foreground app and platform builds ran during the soak.

| Measurement | Observed |
| --- | --- |
| Callback count and deadline | 168,772 callbacks at a 10.667 ms nominal deadline |
| Callback p50 / p95 / p99 | 0.50 / 1.25 / 3.25 ms, upper ends of 0.05 ms histogram buckets |
| Maximum callback and graph phase | 26.319 ms overall, 17.472 ms elapsed inside graph rendering and 8.848 ms outside it |
| Device failures | One over-budget block, one CoreAudio xrun, one late callback start, zero invalid callback shapes |
| Whole application CPU | Median 0.8% and peak 105.7% of one core across 178 process samples |
| Whole application RSS | Median 198.4 MiB and peak 613.3 MiB across the process samples |
| First play-to-output | 75.44 ms from the editor play call to signal at the master meter |
| Edited restart meter | All 60 restart probes reached their meter deadline. The fixture reported a failed acceptance condition at the end. The run observed nonzero GM and ordinary row output during playback and zero flagged post-pause GM silence checks. |

The maximum first appeared between the 1,290-second and 1,320-second checkpoints. The same window contains a device xrun and a late start. Graph wall time includes thread scheduling, so the measurements leave the precise DSP or host cause open. The previous standalone benchmark peaked at 9.60 ms. The original test supplied its loop and seek directly to JUCE. Editor resume reapplied the editor's loop and playhead, and the legacy evaluation pause path left the editor's play state stale. The revised fixture uses the editor's play/pause toggle and restarts from the editor’s loop start. A 48.561-second reproduction recorded first output at 136.95 ms and two edited restarts at 105.311 and 23.546 ms. It observed zero xruns and zero over-budget callbacks with a 5.0695 ms maximum.

The reproduction also found a smoothed row meter retaining a value after the actual stereo output had fallen silent. The final probe reads the callback waveform and confirms fresh callbacks during each pause. It checks post-pause signal from 250 to 500 ms and preserves the row readings separately. This measures software output signal and the CoreAudio xrun counter. It does not directly sense the speakers.

The first continuous-loop rerun used `c61194ca69b5dfb3249deffc590e63da379026c1`. First sound arrived at 93.993 ms. The last periodic report at 540 seconds showed 50,636 callbacks, no over-budget blocks or xruns, p99 at 4.15 ms and a 5.312 ms maximum. At 560.028 seconds the editor was paused inside its active loop at 4.843 seconds with silent output. A later debug run at `ed62c7d4d96dfa4c7cdd95d6b4cadc9b0090efba` missed first sound and recovered an unexpected stop. The Apple bridge had acknowledged pause and seek before applying them. It now completes both on the JUCE message thread before replying. The new fixture records native route notifications and unexpected pauses through the full workload. A recovered pause still fails acceptance. [Apple transport bridge](../../../juce_audio_engine/ios/Classes/JuceBridge.mm)

### Platform and dependency evidence

- The original [Windows codec run](https://github.com/siyam-mixroom/mixroom-ai-v4.3/actions/runs/47638007178/job/146045576396) compiled and lost its debugger connection before Dart ran. A standalone repro showed an access violation while JUCE initialized during DLL loading. Moving initialization to plugin registration and posting job completion to the host HWND repaired the runtime path. The process harness requires both zero exit and a proof written after the ordinary and timed MIDI assertions. [Codec proof](https://github.com/siyam-mixroom/mixroom-ai-v4.3/actions/runs/47980175683/job/147187293692)
- The full Windows x64 app built and passed the codec process assertions again at `00d18d81967eced136dd037ee520bcb37adb79b8`. Microsoft’s ONNX Runtime 1.22.0 ZIP is pinned to SHA-256 `174c616efc0271194488642a72f1a514e01487da4dfe84c49296d66e40ebe0da`. Packaging installs the runtime, provider DLL and notices. The Windows bridge forwards preview notes and the native Play result. The hosted device run found zero output channels with both Windows audio services running. Actual playback and audition require an active Windows output device. [Final full app proof](https://github.com/siyam-mixroom/mixroom-ai-v4.3/actions/runs/47986454348/job/147207979650) and [device result](https://github.com/siyam-mixroom/mixroom-ai-v4.3/actions/runs/47985529211/job/147204926600)
- The full Android build assigned the namespace from `better_player 0.0.84` before AGP finalized its library DSL. The unused `image_gallery_saver` package depended on the removed v1 embedding and was removed after checking runtime references. The full app passed the native graph test on API 36 with playback peak 0.037741 and audition peak 0.038124, using the platform code integrated at `00d18d81967eced136dd037ee520bcb37adb79b8`. The fixture rejects invalid schedules, leaves ordinary fallback notes empty and checks note release and audible WAV samples with dithering disabled. A physical Android device was unavailable.
- The signed iPhone 15 Pro fixture on iOS 27.3 wrote `native-midi-graph:ios` after the same native assertions passed. It used a profile build installed through CoreDevice and returned its proof from the isolated app container. The debug test runner’s wireless pairing limitation was isolated to its debugger startup. The simulator V2 route continued to return `input_open` on iOS 27.2. Its explicit legacy run ended before the assertions completed.
- iOS CocoaPods installed both pinned ONNX 1.22.0 pods from checked Microsoft artifacts. The local JUCE framework matched the source pin and its audio-policy slices were rebuilt with the repository script. The unused `easy_video_editor` package caused a Swift compile failure and was removed after checking for callers. The whole iOS app then hit duplicate Facebook SDK framework embedding. The installed iOS simulator runtimes are arm64-only and the full app still needs a compatible FFmpeg simulator build. The signed iPhone run covers the JUCE graph and test app. [ONNX preparation](../../../tool/test/prepare_midi_ios_onnxruntime.py) and [iOS setup](../local_setup.md)

### Concurrent writers and release packaging

- The editor holds the kernel lock across revision comparison, atomic replacement and recovery snapshot creation. The current metadata and in-place bundle paths use the same writer lock. The separate [process fixture](../../../tool/test/run_midi_project_process_fixture.sh) synchronizes both writers after they read revision 1, then checks both exits and the committed revision. The [project safety tests](../../../test/midi_project_safety_test.dart) also cover aliased paths in one process, permission loss before replacement, future archive preservation and the portable compatible copy.
- A detached compatible copy retains editable notes and ordinary instruments under its own project ID. An older writer built from development main `392549252c70ff682a75ca72bfeaaf36de916048` imported the actual synthetic project, changed a note and reopened 1,152 notes. The canonical JSON checksum stayed identical. The portable performance copy separately retained its archive. The current app rejected canonical advanced Cloud publication during offline auto-sync. Production approval still requires server-side protection against older writers and an installed released-client round trip. An older binary can overwrite advanced data when it opens the same writable local directory.
- The release verifier confirmed exact bank and notice hashes with a repository-generated fixture and rejected changed notices and undeclared assets. When redistribution is approved, register the exact bank version and notice in `GeneralMidiBankDescriptor.approvedForRelease`, declare both Flutter assets and verify the checkout and signed candidate bundle. Local acceptance used a MuseScore SF3 with SHA-256 `5b85b6c2c61d10b2b91cddd41efcce7b25cd31c8271d511c73afafbef20b6fa3`. The release manifest is empty.

### Fidelity boundaries

- Original SMF bytes are available for exact export when they fit the existing 64 KiB source archive. The bounded performance archive separately retains the ordered source channel events. Reconstructed edits retain controller order and place touching note-offs before note-ons. They cannot recover all original interleaving after an arbitrary note edit.
- Independent lanes sharing a source channel use separate synth instances with copied source controller state. An edited export with overlapping independent percussion streams needs separate files or the original SMF. Disjoint reuses must be separated by at least one exported tick to avoid ambiguous ordering across SMF tracks.
- The runtime admits FIFO same-pitch releases and rejects nested releases it cannot honor. A seek or loop rebuilds key and pedal state and retriggers held pitched notes. Sample position, envelope phase and old percussion tails are outside that recovery contract.
- A clip allows 64 held sample voices, 16 audition voices and 512 scheduled events per source second. SoundFont regions may consume multiple voices per note. Release tails can be reclaimed independently. The graph caps live GM clips at 32. One decoded bank can be resident at a time while verified bank versions can coexist on disk.
- Schedule admission checks the layer cost of each note and the number of held voices under sustain. Real-time synthesis uses fixed native pools. The host fixture covers weighted voice exhaustion, repeated pitches, pedal release, seek recovery and audition panic. SoundFont preparation and the controller checkpoints are built off the callback. [Native regression fixture](../../../juce_audio_engine/native/tests/general_midi_runtime_test.cpp)
- Graph retirement holds routed schedule and item snapshots for 16 render generations. The shared Apple and Windows engine releases displaced processors and their bank leases after an eight-generation grace interval and after other references drain. The cleanup timer runs on the JUCE message thread. The exports and real-time editor fixtures exercise rebuilds and repeated edits. Per-lane density limits still allow events across many lanes to coincide in one block. A worst-case controller-burst workload and deadline margin on target devices remain release gates. [JUCE retirement code](../../../juce_audio_engine/ios/Classes/JuceEngine.cpp)

### Reproduction

```sh
python3 tool/fixtures/write_midi_acceptance_sources.py /tmp/mixroom-midi-fixtures
tool/test/run_general_midi_runtime.sh
tool/test/run_midi_project_process_fixture.sh
dart run tool/check_midi_release_assets.dart
dart run tool/check_midi_release_assets.dart /path/to/flutter_assets
python3 tool/test/prepare_midi_ios_onnxruntime.py /tmp/mixroom-ort-pods \
  --downloads /tmp/mixroom-ort-downloads
MIXROOM_IOS_ONNXRUNTIME_PODS=/tmp/mixroom-ort-pods \
  tool/test/run_midi_native_codec_fixture.sh ios <simulator-id> graph
MIXROOM_IOS_ONNXRUNTIME_PODS=/tmp/mixroom-ort-pods \
MIXROOM_TEST_GM_IOS_DEVICE_PROOF=true \
  tool/test/run_midi_native_codec_fixture.sh ios <paired-device-id> graph
tool/test/run_midi_native_codec_fixture.sh android <emulator-id> graph
tool/test/run_midi_native_codec_fixture.sh windows windows graph
```

Android requires Java 17, Android SDK 36 and a running device with an audio route. The Windows graph needs Git Bash, Python 3, Visual Studio 2022 C++ tools and a usable Windows output device. iOS requires the two verified pods, CocoaPods 1.17.0, Xcode 27.2 and the approved framework under `juce_audio_engine/ios/JuceModules.xcframework`. The minimum simulator fixture uses `ios-arm64_x86_64-simulator/libJuceModules_sim.a` and its headers. The device pod also needs `ios-arm64/libJuceModules_debug3.a` and `libJuceModules.a`. The full app's FFmpeg simulator dependency currently uses Rosetta.

The full application soak runs the actual Flutter editor and JUCE graph in an isolated debug shell with a four-bar electronic fixture. It polls callback samples or row meters every 20 ms for playback and edited-restart timing. Launch a new process from the built application to profile the editor with a second marked library.

```sh
library="$(mktemp -d "${TMPDIR:-/tmp}/mixroom-midi-soak.XXXXXX")"
touch "$library/.mixroom-midi-test"
MIXROOM_MANUAL_MIDI_LIBRARY="$library" \
MIXROOM_MIDI_SOAK_INPUT=/tmp/mixroom-midi-fixtures/electronic.mid \
MIXROOM_MIDI_SOAK_SECONDS=1800 MIXROOM_MIDI_CALLBACK_PROFILE=1 \
  "/path/to/Mixroom.app/Contents/MacOS/Mixroom"
```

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

The Mac arm64 host test rendered the 128 melodic programs and 47 standard drum keys and exercised a source over 200 seconds, overlapping notes, sustain on seek, sample-rate change and audition panic. With the 39.9 MB MuseScore SF3, cold preparation took 1,914 ms, warm schedule preparation 0.032 ms and peak RSS about 453 MiB. A 16-layer synthetic loop using 512-frame blocks measured p50 0.071 ms, p95 0.075 ms, p99 0.288 ms and a maximum of 9.60 ms against a 10.67 ms deadline. The foreground device results above include application and callback overhead.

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

The current write paths use the process and kernel locks described above. Older-client round trips remain a production gate because older binaries can still discard fields when writing directly to the same on-disk project.


## Priority 5 rollout and platform verification

The server updates only the supplied override keys. A conditional write compares the observed payload before committing, then retries from a consistent read when another writer wins. The CLI defaults to displaying a patch. In Flutter an expired, cached, missing or unsuccessful configuration cannot grant a new General MIDI import. An eligible customer must opt into General MIDI instruments in the import dialog. A verified shipping bank, macOS support and local project write access are also required. Existing archives continue to load when creation is disabled. Preparation telemetry has a fixed outcome category and duration, with no MIDI contents or project metadata.

The conditional update, expiry, offline and out-of-order response tests use simulated tables and HTTP clients. The original Android namespace, iOS ONNX downloads and Windows extraction and debug failures were reproduced during the rollout work. The platform evidence above records their current disposition.

### Local engineering and staged rollout

1. Use the disposable macOS library and pinned local reference bank for listening and the native fixture. Record import and reopen times, first sound and edit-to-sound latency, memory, and callback p50, p95, p99 and maximum.
2. Confirm internal signed macOS playback with a reviewed exact bank and the app's normal import flow. Test soft fallback and restoration with a saved project. Record the comparison on the same input and settings as the pilot.
3. Repeat the native device matrix with playback, seek, loop, edit, export, restart, empty and large projects and a 30-minute stress run. Require p99 below 70% of each device's audio deadline, zero observed dropouts and stuck notes, and bounded memory growth. The host renderer timings are a separate measurement.
4. Test a limited cohort before the general release. Use a dedicated internal configuration or an approved cohort policy. The existing default flag payload is global. Require older-client/cloud writer compatibility evidence and approval of the exact bank and notices before opening a production cohort.
5. For rollback, patch `general_midi_creation_enabled` to false through the conditional writer and keep the archive reader, approved historical bank descriptors, and compatible copy capabilities available. Validate an existing saved project after the rollback and keep the original canonical files.

The release manifest has no approved distribution asset. Internal native coverage includes macOS, the full Android app on the emulator, and the signed iPhone graph fixture. Production rollout depends on the remaining device, foreground, performance and older-client cloud checks in the December 8 acceptance record.

### Isolated macOS launch

The ad-hoc-signed acceptance app built from `00d18d81967eced136dd037ee520bcb37adb79b8` is on the Mac used for this run.

```sh
/usr/bin/open -a "/tmp/mixroom-midi-acceptance.xdQdRC/Mixroom-MIDI-Isolated.app"
```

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

The earlier fixture exercises production editor methods and the native graph. The December 8 foreground run now covers row duplication and deletion. The remaining UI gestures and physical device gaps are recorded above.

Local verification also passed 52 focused Flutter tests, nine native SMF/Mido cases, independent edited MIDI readback, eight mocked DynamoDB flag tests, and twelve admin billing tests. Contract-generation, AI boundary and documentation checks passed. The first combined desktop test stopped after the application launch could not foreground its window. A second run drove the same editor's import, graph, save and reopen paths without requiring foreground gestures.

### Full Flutter comparison

The merge base of #23 and the finished code is the reviewed #23 head, `6fc65b81cf744362c521b1e7020e2f1ee525893c`. Its full Flutter suite passed 4,637 tests, skipped 28 and failed 26. The exact final code at `00d18d81967eced136dd037ee520bcb37adb79b8` passed 4,641, skipped 29 and failed the same 26 with matching causes. Both used Flutter 3.47.4 and the expanded reporter. The additional opt-in process test ran separately under the MIDI workflow. The previous pilot at `9379823356bde9d64c549a8ddd8d4e6384f377bd` passed 4,621, skipped 28 and had the same 26 failures.

All four required MIDI jobs passed at the integrated head. Linux and macOS ran native host assertions. Windows launched its actual codec process with executable proof and exit-code checks. The Dart job ran MIDI and independent readback tests, the two-process writer fixture, and release-asset verification. The Dart documentation freshness check passed for the complete stack against development main. Strict local signature verification and the release-asset verifier passed against the isolated app bundle. [Required MIDI workflow](https://github.com/siyam-mixroom/mixroom-ai-v4.3/actions/runs/47986253276)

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
