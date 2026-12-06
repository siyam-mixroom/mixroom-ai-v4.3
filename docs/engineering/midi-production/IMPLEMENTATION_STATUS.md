# General MIDI production implementation

[Importer PR #17](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/17) is independently releasable at `a1408066079e6221a5991cf9a8b2a0daa6337a89`. [Pilot PR #18](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/18) is the stack base at `9379823356bde9d64c549a8ddd8d4e6384f377bd`. GitHub reported successful existing CI for both drafts. The macOS pilot and full Flutter baseline are being reproduced locally.

| Priority | Branch | Depends on | Status and acceptance |
| --- | --- | --- | --- |
| 1. Real-time runtime | `siyam/midi-p1-realtime-runtime` | Pilot and performance contract | [Draft #19](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/19) at `ce95d10f`. Native candidate verified. Device and release gates remain open. |
| 2. Editing and export | `siyam/midi-p2-performance-editing` | Runtime event contract | [Draft #20](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/20) at `33ca2d27`. Core editing and export verified. Live editor acceptance remains open. |
| 3. Bank distribution | `siyam/midi-p3-bank-distribution` | Runtime bank lease | [Draft #21](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/21) at `0c559bcf`. Provider tested. A reviewed bank artifact is required before production distribution. |
| 4. Project safety | `siyam/midi-p4-project-safety` | Performance editing and logical bank identity | Safety implementation at `aff09116`. Local data-path fixtures passed. Released-client compatibility remains open. |
| 5. Verification and rollout | `siyam/midi-p5-verification-rollout` | Integrated reader, runtime and writer | Pending. Verify CI, target toolchains, default-off creation and preservation during rollback. |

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

Thirty-eight focused tests passed. Independent Mido readback checked the edited pitch and velocity, left-trimmed channel setup, sustain and bend values, source meter and tempo changes, and two imports remapped to distinct output channels. The synth scope includes GM1 modulation via the current vibrato oscillator. Runtime and export preserve supported controls within the tested boundaries. Full same-tick source ordering after arbitrary edits, independent percussion ports, exact sustained sample phase and the native edit-through-reopen journey remain release gates.


## Priority 3 bank installation evidence

The async provider verifies expected length, SHA-256 and the RIFF SoundFont container before atomically renaming a staged file into content-addressed storage. The native renderer verifies the melodic program list and standard percussion keys on decode. An installed bank is reusable offline. Concurrent requests for one digest within a provider share a future. New digests have independent paths, and a decoded bank stays alive through its native leases.

The native runtime passed the original sine-wave fixture for all 128 programs and standard percussion keys. This checks dispatch and sample coverage. The separate reference-bank run checks real samples. The 39.9 MB MuseScore SF3 improved storage cost relative to an uncompressed bank and measured about 453 MiB host peak RSS in the shared-runtime stress test. This memory measurement still requires target-device acceptance.

The exact MuseScore SF3 redistribution and attribution decision remains open. The release descriptor list is empty. A reviewed bundled asset can be loaded through the signed application bundle. On-demand delivery and asset eviction are deferred until measured package size or resource constraints require them. [MuseScore General notices](https://ftp.osuosl.org/pub/musescore/soundfont/MuseScore_General/MuseScore_General_License.md)


## Priority 4 project safety evidence

The project writer compares the loaded MIDI revision under the existing project-file lock before atomically committing notes, archive, and undo history. A revision remains after undoing the last import. A recognized source keeps its serialized metadata, and an unreadable archive opens for listening. MIDI import undo commands that exceed the ordinary 256 KiB limit can use a versioned compressed representation under the same stored limit with an 8 MiB decode bound.

The cloud bundle entry point rejects canonical advanced projects while released-client compatibility is unproven. In-place bundle replacement checks the local revision again under the write lock. An explicit independent compatible copy retains ordinary MIDI notes and its Mixroom instruments. A portable performance copy retains the archive. Thirty-seven focused tests covered concurrent revision conflicts, preservation of a future archive, permissions before rename, a stranded recovery file, 5,000-note undo payloads, compatible bundle import, and the ordinary bundle and recovery suites.

The project-file lock is process-local. An older installed binary can still discard unknown fields if it directly opens the same on-disk project. Older-client native round trips and same-library concurrent application instances require separate acceptance before production creation can be enabled.
