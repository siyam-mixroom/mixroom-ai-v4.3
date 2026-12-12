# Audio Engine Architecture

Owner: Audio Engineering  
Status: Draft  
Last reviewed: 2026-10-16
Update trigger: Update this when playback, recording, plugin scanning,
rendering/export, MIDI, routing, bundled native libraries, or JUCE build inputs
change.

PRO-11 local comments resolve timeline positions from the editor’s existing clip
duration/trim/tempo mapping. Comment operations write a separate sidecar and do
not issue native music edits or invalidate prepared audio. The existing native
API and engine lifecycle contract remain applicable.

## Purpose

The audio engine gives the Flutter app a production-oriented audio layer without
putting real-time audio work in Dart. Flutter calls the plugin API, the plugin
bridges into native code, and the native side performs audio processing,
playback, recording, plugin handling, and export.

## Main Entry Points

Assistant delivery and journaling run in Flutter. The editor uses the existing JUCE channel and transaction boundary for rendering, analysis, transport, MIDI and verified project edits. A steering instruction takes effect between operations after the current atomic edit has returned its receipt. [Assistant architecture](adr/0004-unified-agent-runtime.md)

Mac debug assistant analysis requests an exact bounded PCM window through `exportMix`. The optional isolated fader request changes a copy of the row in the export snapshot. The offline graph has its own FX clock and uses captured built-in state. Hosted plugins, missing assets and active playback prevent an isolated fader trial. [Composer evaluation](composer_v2/EVALUATION_SPEC.md)

The native Composer listening fixture loads each accepted MIDI take into a disposable editor project and renders the exact clip snapshot through JUCE. The renderer uses the same presets, tempo and row gain within each pair. [Direct MIDI listening acceptance](composer_v2/DIRECT_MIDI_COMPOSER.md)

- Dart API: `juce_audio_engine/lib/juce_audio_engine.dart`
- Platform interface: `juce_audio_engine/lib/juce_audio_engine_platform_interface.dart`
- Method channel implementation: `juce_audio_engine/lib/juce_audio_engine_method_channel.dart`
- iOS podspec and library selection: `juce_audio_engine/ios/juce_audio_engine.podspec`
- Android native integration: `juce_audio_engine/android/`
- Editor callers: `lib/screens/audio_editor.dart`,
  `lib/screens/audio_timeline_pro.dart`, and helpers under `lib/helpers/`

Standard MIDI import can initialize mixer gain and pan on newly created instrument lanes from supported starting controls. The engine applies these through the ordinary row mixer. [Standard MIDI files](standard_midi_files.md) The native renderer retains a shared decoded bank for the life of the graph processors that use it. The renderer checks the full melodic program list and standard percussion coverage before admission. Bank eligibility for an existing local project is determined by its saved identity. Missing resources leave the compatible instrument available. General MIDI preparation metrics contain only an outcome category and elapsed milliseconds. Audio processing records no performance contents.

The GM1 voice adapter applies modulation-wheel MSB and LSB through the preset vibrato oscillator. Reset clears both channel modulation and its contribution to active voices.

The real-time General MIDI candidate schedules event edges within each callback at the current graph rate and clip tempo ratio. The MIDI loader shares immutable decoded bank samples and preallocates channels and voices. Seek and loop use a checkpoint every 64 events, bounded replay of controller state, and held-note reattack. Offline WAV rendering instantiates a fresh synth from the same schedule. See [the runtime evidence](midi-production/IMPLEMENTATION_STATUS.md).

Admission budgets account for the SoundFont regions sounded by each held note.
The graph retires processors after a render-generation grace interval, which
keeps their bank leases valid through a callback. The opt-in Mac device profile
records the maximum elapsed callback time, its render phase, the device
deadline and reported xruns. Audio acceptance uses those worst-case results
alongside percentile timings.

The macOS debug timeline fixture shares prepared General MIDI PCM between a live timeline processor and the isolated offline graph. The editor sends current notes and archived controller timing to the preparation worker. The serial preparation worker shares one verified decoded SoundFont across a batch while each rendered clip has its own voices and channel state. It releases the bank when preparation finishes. Clip identity stays MIDI and scheduling, mixer routing and export keep using the existing JUCE graph. [Prepared timeline playback](standard_midi_files.md#prepared-timeline-playback)

## Responsibilities

The engine owns:

- playback transport and real-time routing
- loop-region wrap on the audio thread
- audio recording lifecycle
- clip and track rendering
- mix and track export
- plugin scanning and plugin-host behavior where supported
- MIDI playback support where available
- native device and route behavior
- native logs and event delivery back to Flutter

Flutter owns:

- editor UI and controls
- project state and persistence orchestration
- import/export UX
- user-facing error handling
- deciding when to call engine methods
- saving restored project state after native operations
- telling the engine the current loop region via `setLoopRegion`

V3 action-first chat changes do not bypass this boundary. Prepared AI actions
still use the same Flutter-owned transaction, native synchronization, exact
readback, and rollback paths. Slow local rendering or analysis may show
progress, but chat cannot report success until native verification completes.
The PRO-62 server-owned planner cutover changes only how semantic plans arrive;
it does not change audio-engine APIs, execution ordering, or native build inputs.

## Retained-session audio recovery (PRO-167)

The editor's existing route coordinator serializes recovery with active route
applies and intent transitions. It closes/reopens the device while retaining the
native graph, project IDs, effects, automation, and paused transport position.
Full engine shutdown remains an editor-exit or terminal-startup operation.

Foreground, relevant native events, failed validation, and explicit Play share
one recovery operation. The editor allows an initial attempt and two retries
after 250 ms and 750 ms; each native attempt retains its two-second fresh-callback
deadline. Background, exit, stale generation, and unavailable media services
prevent readiness publication. Exhaustion leaves a paused, recoverable session;
a later trigger starts a fresh operation. A pending Play survives recovery but
a newer Pause, interruption, background transition, or exit cancels it.

iOS reconciliation activates the output-only playback session before judging an
initially empty route. It verifies the selected output, channels, clock, generation,
and fresh callbacks. A missing interruption-end notification does not block this
explicit reconciliation; foreground alone does not invent an interruption end.
Capture cleanup and retained MIDI-note cleanup remain in the existing owner.
Recording and monitoring require explicit re-enabling. No background-audio
capability is added.

## Loop Playback

The engine owns wrapping when looping is enabled. Flutter sends
`setLoopRegion(enabled, startSeconds, endSeconds)` and must not pause or
restart transport to wrap. On each audio callback the engine clamps transport
to `[start, end)` and splits the render buffer at the wrap point so short
regions (about 100-500 ms) do not overshoot.

The Flutter playhead follows the same wrap for display only. Recording still
stops at the loop end; Flutter disables native wrap while a take is armed or
in progress.

V3 action-first chat changes do not bypass this boundary. Prepared AI actions
still use the same Flutter-owned transaction, native synchronization, exact
readback, and rollback paths. Slow local rendering or analysis may show
progress, but chat cannot report success until native verification completes.
The PRO-62 server-owned planner cutover changes only how semantic plans arrive;
it does not change audio-engine APIs, execution ordering, or native build inputs.

## Export Path

The public Dart API exposes `exportMix`, `exportTrack`, and export progress
helpers. Export behavior crosses three boundaries:

1. Editor or export UI gathers format and destination choices.
2. Dart calls the engine through `juce_audio_engine.dart`.
3. Native code renders the requested output and reports progress.

Update this page and [Project and file model](project_file_model.md) when export
changes file locations, supported formats, naming, progress semantics, or
failure recovery behavior.

## Platform-Specific Notes

### iOS

iOS selects the prebuilt JUCE archive in
`juce_audio_engine/ios/juce_audio_engine.podspec` through sdk/config-specific
linker flags. Debug device builds use the debug archive, Profile/Release device
builds use the release archive, and simulator builds use the simulator archive.

### Android

Android native code lives under `juce_audio_engine/android`. Keep Android NDK,
ABI, CMake, asset pack, and FFmpeg variant changes coordinated with app-level
build docs.

### Desktop

Desktop behavior can differ for plugin hosting, export, file access, and audio
device routing. See [Known platform issues](known_platform_issues.md) before
changing desktop audio behavior.

## Real-Time Audio Rule

Do not perform blocking file I/O, network calls, allocation-heavy work, or UI
callbacks from a real-time audio path. Route slow work through background
threads and report state back to Flutter through explicit events or polling.

## Owner cloud compatibility review (2026-10-09)

The verified owner cloud consumer preserves canonical plugin state and checks rendered WAV compatibility before rebasing. AudioEditor retains cloud cache identity during local saves and pauses legacy publication for grouped caches. Playback, recording, DSP and native bridge contracts remain as described here. See [Project And File Model](project_file_model.md).

PRO-117 recipient opening now supplies verified Viewer access before existing
DAW/native initialization. The JUCE APIs, hydration, playback/listening overlay and
rendered-plugin compatibility architecture remain unchanged. Real recipient
Projects opening is covered by the isolated native runner in the testing playbook;
software output measurements do not establish audible or installed-plugin proof.

## Device shutdown ordering (PRO-117 native verification)

The repeated Viewer playback/return journey reproduced a CoreAudio shutdown
deadlock. The main thread held `AudioDeviceManager`'s callback lock while closing
the device; an in-flight CoreAudio callback held the device lock while waiting
for that callback lock. `shutdownEngine` now detaches the processor under the
existing graph/callback guards, releases them before `closeAudioDevice`, then
reacquires them to clear graph state. Lifecycle serialization and plugin-window
closure remain unchanged. No device, sample-rate, channel, or bridge API changes
are involved. Native verification waits for shutdown after each real UI return
and records completion latency alongside playback evidence. Other-platform
runtime validation remains separate.

Owner cloud publication captures saved canonical files/assets under the existing
project boundary and finishes durable packaging before save-on-exit tears down
JUCE. It adds no native graph API or rendering architecture. Playback/recording
deferral and missing-plugin/current-render checks remain in force. Independent
copies strip inherited shared recovery identity and discard stale optional
renders in the destination; source plugin state and audio remain unchanged.
Native verification uses actual transport, callbacks and nonzero output with
the existing audio configuration.

The 2026-10-11 correction permits trusted retained Viewer startup when delivery
entry is compiled off. It changes no JUCE API, graph hydration, routing, MIDI,
recording or rendering rules. The disabled-build native regression proves
playback, export and independent-copy editing while source mutation/recording
remain denied and recursive source files/mtimes remain unchanged.

## Shared access-loss quiescence

Permission refresh reuses the existing DAW policy and recording/MIDI boundaries.
On Editor reduction, source mutation freezes before asynchronous work. The
coalesced capture shutdown stops unfinished recording, releases held notes,
disarms native live input, closes interactive hosted editors and disables keyboard
MIDI forwarding before registry waiting. An unfinished detached take is retained
through failure/Retry and copied into private recovery; it is never a late source
edit. Native hosted instrument and row/group/master effect state is read into that
private snapshot only. Compatibility renders use guarded operation-owned staging.

`closeHostedPluginEditors` reuses JUCE's existing hosted-window close path; it
changes no playback graph, device, hardware rate or system volume. Actual macOS
verification arms Basic Synth, downgrades access with the registry lock held and
requires native input rejection before lock release. JUCE playback continues after
settled reduction. Installed third-party plugin and other-platform runtime checks
remain separate; local output measurements do not prove audible listening.

## Direct-access management scope (2026-10-12)

The direct-access increment adds a Viewer Request Edit Access dialog to the DAW action menu. It calls the existing cloud service and independent-copy helper; it changes no JUCE graph, transport, recording, MIDI, plugin hydration or audio-device behavior. Existing read-only policy and private draft preservation remain the responsible boundaries. The combined native journey verifies playback before and after role reduction.

The Owner Share | Export DAW entry opens UI without altering the audio graph or
saving. Explicit Prepare/Upload latest checkpoints hosted state under the existing
persistence boundary, then packages an immutable snapshot. Existing playback,
recording deferral, compatibility restrictions and Viewer listening overlays apply;
link sharing adds no JUCE permission or playback implementation.

## Device-only sharing boundary review (2026-10-13)

The first-publication/Recent increment changes app packaging, association and library
navigation. Native graph restoration, JUCE playback/recording callbacks, MIDI
routing and hardware configuration are unchanged. Packaging reuses canonical
plugin state and verified compatibility assets; a Viewer still cannot prepare or
write source assets. The isolated native journey measures output/transport/callbacks
using the current audio device and reruns Owner Auto timing. These measurements
prove processing, not audible listening or installed third-party plugins.

## Shared-family increment (2026-10-13)

Shared Frozen creation reuses compatible rendering/projection/promotion and the existing JUCE playback graph. Editor creation writes only to a private destination and later verified cache. Current compatible assets are required; unavailable/stale renders retain existing preparation behavior. Rename changes the managed title without a native reload. Hardware configuration is unchanged; native family verification measures real callbacks, transport and output.

PRO-166 boundary review: sample-folder enumeration failures are contained in the
Flutter context builder. Native playback, rendering, source validation and atomic
execution/rollback retain their existing ownership and behavior.

### PRO-11 cloud comment reads — 2026-10-16

The editor can attach a read-only cloud discussion independently of the music
load. No JUCE/channel/audio schema changes are required. Only comments belonging
to the current member produce timeline pins; a Viewer defaults to Comment when
comments are enabled. Fetch failures preserve music opening and the last cached
discussion. Native acceptance checks real JUCE clip loading and unchanged project
bytes; see [evidence](evidence/pro11_cloud_read_20261016/README.md).

PRO-11 outgoing root increment (2026-10-16): comment creation performs no music
Save/Auto or native mutation and uses the existing anchor/context placement path.
The native Viewer test posts clip/timeline roots through real local handlers and
DynamoDB, recovers uncertain delivery and offline reopening, and checks source
project/sharing bytes remain unchanged. Existing read-only and signed-out local
native workflows are also retained. No native bridge or audio schema changed.

PRO-11 split anchors (2026-10-17): source-span/comment identity metadata belongs to
the Flutter music model and existing save/Undo payloads. It introduces no engine
field, native command, processing, render or plugin state. Cut admits the right
child using the existing audio/MIDI insertion helpers before trimming the source;
failed admission leaves the original unchanged, and late failure removes the
partial child. Comment posts still never mutate native/music state. The real
macOS journey exercises audio/MIDI cuts, moves, duplicate/delete, reopen and
persisted Undo/Redo with advancing transport and callbacks.
[Results and fixture boundary](evidence/pro11_split_anchors_20261017/README.md).


PRO-11 moderation client review (2026-10-17): message/thread deletion uses
only the comments controller and outbox. It changes no engine, clip identity,
source music, rendering or audio publication contract. Native acceptance checks
JUCE playback after real publication, tombstone delivery and reopen.
[Evidence](evidence/pro11_moderation_20261017/README.md).

## Comment assistance UI boundary (2026-10-17)

The comment waveform action reads the chosen comment’s existing audio/MIDI/split
anchor and a bounded snapshot of the resolved target. It does not invoke normal
AI chat, V3 execution, rendering or native audio mutations. The private assistance
surface owns keyboard input while visible; Back returns to comments. Native
acceptance verifies unchanged music/discussion, reopening and advancing playback.
Unknown nonpositive source BPM is omitted from assistance requests; saved
annotations and audio handling remain unchanged. Autosave alone retains a valid
result while relevant target/context changes invalidate it.
[Verification and fixture limits](evidence/pro11_assistance_ui_20261017/README.md).


PRO-11 private saved suggestions (2026-10-17): Saving/restoring private assistance has no native audio or music-save path. Generated answers live outside replaceable project directories and discussion journals. The native journey verifies unchanged music/composers, explicit stale regeneration, editor and separate-process offline restoration, and advancing JUCE playback. The editor’s original source/anchor resolver and strict in-flight checks remain in use.
[Verification and fixture boundaries](evidence/pro11_assistance_cache_20261017/README.md).

PRO-11 Use suggestion (2026-10-17): Comment Use suggestion shares normal V3 action capture, native readback, rollback and compound Undo. Its scoped presentation/cancellation guard does not change engine commands or project formats; active transactions settle before comment-origin exit, autosave and access-recovery capture.
[Evidence](evidence/pro11_suggestion_v3_20261017/README.md).

Forced route teardown during private comment application awaits that transaction
inside `_shutdownAudioEngineV2Aware`. The existing process shutdown future already
fences the next editor startup, so the outgoing graph cannot be replaced while an
old action is still settling. The held-action native acceptance case covers this.

## PRO-128 system speech boundary

The [desktop companion](pro128_daw_pet.md) reads replies using the macOS system
voice/output. The existing JUCE playback, routing, rendering and capture model
still applies. Starting recording stops speech; replies delivered during
recording are retained without queued playback.

## Composer V2 render evidence

V4 analyzes bounded 16-bit PCM from the local JUCE preview and reports sample peak, full-scale fraction and internal silence alongside the native loudness and spectral estimates. [Measurement coverage](composer_v2/EVALUATION_SPEC.md)

V4 mixing can use bounded JUCE row renders for playable MIDI. When the local debug meter is advertised, production checks multiple revision-bound master windows and uses true peak in dBTP. See the [production reliability report](composer_v2/PRODUCTION_RELIABILITY.md).

The development MIDI comparison reuses JUCE's isolated offline snapshot and supplies candidate notes for one existing clip. The baseline and candidate include the same mix routing, instrument and supported effects. The editor preserves the active project and sends the approved variation through the normal transactional executor. [MIDI comparison and verification scope](composer_v2/MUSIC_INTELLIGENCE_V2.md)

For a V2.1 MIDI trial the isolated engine processes the source timeline from beat zero and discards the prefix in the WAV writer. This keeps preceding effect and automation state on the original project clock. The render, including startup and the project prefix, is bounded to 30 seconds. The editor and worker bind the approval to the same configuration and window and require identical decoded PCM after Apply. [Refinement contract](composer_v2/MUSIC_INTELLIGENCE_V2.md)

V2.1.1 admits the default Upright Piano target and the default Mixroom Acoustic Drum Kit for reference or context. Native Gain and EQ 3-Band are the supported processor family. Ordinary row analysis keys cached measurements to a bounded solo window, its native snapshot, resolved automation and content hashes of audible sources. Each query validates asset bytes independently of path, size and modification time. [Render limits and evidence](composer_v2/MUSIC_INTELLIGENCE_V2.md)

V4 measures a 48 kHz stereo PCM16 export with the bundled FFmpeg EBU R128 meter. Quiet generated arrangements can use the existing JUCE Limiter on their own rows. Playback and export share those persisted effect settings. The backend checks integrated loudness and true peak on a subsequent whole-song render.
