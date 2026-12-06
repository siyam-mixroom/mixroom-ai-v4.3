# General MIDI implementation status

December 6, 2026. Implementation started from `main` at `392549252c70ff682a75ca72bfeaaf36de916048`.

## Importer increment

[Draft PR #17](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/17) contains the instrument and mixer change. Its head is `a1408066079e6221a5991cf9a8b2a0daa6337a89`. The new lane still uses ordinary MIDI notes and mixer fields. Its creation command retains the starting gain and pan for undo and redo. The preview shows the requested program alongside the playback sound. Static controls apply where one source channel maps to one new lane, the controller values precede playback and the file gives an unambiguous starting value. [Import implementation](../../../lib/screens/audio_editor_midi_files.dart) · [Codec and synthetic checks](../../../tool/test/standard_midi_file_test.py)

## Experimental performance increment

The versioned reader captures time-stamped channel, port, program, bank, pitch, control and note messages plus tempo, meter and markers. The app reads this in the opt-in macOS debug import workflow. The original timing option projects editable note positions through the source tempo map. The audition uses TinySoundFont with the pinned MuseScore General reference bank. The renderer writes a disposable WAV on a preparation queue. [Performance model](../../../lib/helpers/midi_performance.dart) · [Native audition](../../../juce_audio_engine/native/GeneralMidiPreview.cpp) · [Setup](../standard_midi_files.md#general-midi-development-audition)

## Verification scope

| Check | Evidence |
| --- | --- |
| Focused import PR | 14 Flutter tests, eight independent JUCE codec tests, and both native macOS interchange scenarios passed against the draft head. Native coverage includes ordinary lane gain and pan, note and program identity, undo and redo, save, reopen and MIDI export. |
| Focused development increment | 18 Flutter tests passed, including the source-clock projection and instrument override selection. |
| Independent JUCE codec | Nine cases passed, including channel setup on a separate source track, timed controls, and tempo changes, compared with Mido. |
| Native renderer smoke | The Jingle Bells reference output rendered 93.333 seconds plus its release tail with zero skipped events and zero unmatched notes. Synthetic tests produced nonzero audio for all 128 melodic programs at key 60, velocity 100, and for all 47 GM1 percussion keys. |
| macOS native audition | The app integration test passed on build source `3a2b5850` with the pinned reference bank. It checked both source and project tempo, the rendered WAV, and source-file preservation. |
| Portable native bridge | The macOS run passed on `c5d498a8`. The fixture checks ordinary and performance-aware MIDI decoding through the Flutter to JUCE channel. |
| Scoped analysis and release checks | The MIDI targets reproduce the same inherited protected-member warning as the merge base. Docs freshness and the Flutter AI IP boundary scan passed. |
| Repository-wide Flutter comparison | Runtime source `3a2b5850` had 4,616 passing checks and 28 skipped. The merge base had 4,612 passing checks and 28 skipped. Both produced the same 26 failing test cases. The subsequent focused widget test also passed. |
| iOS simulator build | The stock CocoaPods download for ONNX Runtime 1.22.0 failed HTTPS hostname verification. Microsoft's verified NuGet package supplied the C XCFramework in an isolated retry. The Objective-C 1.22.0 pod still failed hostname verification and pinned upstream source requests returned HTTP 404. A trusted distribution of the Objective-C pod and a generated `ios/Runner.xcworkspace` are required to run the portable fixture. |
| Android and Windows | Target execution remains pending. Android needs SDK 36, NDK 28.2.13676358, Java 17 and an ADB-connected target. Windows needs a Windows x64 build and native runtime target. [Portable bridge smoke fixture](../../../integration_test/midi_codec_native_test.dart) |
| Production promotion | Keep the importer PR in draft until the target and released-client compatibility gates pass. The development renderer is gated to macOS debug builds with an explicit reference-bank path. |

## Isolated project save

Runtime source `f2edeb80` uses the existing project snapshot and compound import transaction to round-trip one source archive per eligible import. The archive holds the decoded events, clock and bank digest. Clip bindings use the initial editable clip and note IDs. Whole-file imports to new lanes qualify in the opted-in fixture library. The existing editor continues to own playable note edits and exports. This step establishes persisted source and identity before the renderer consumes an edited performance. [Source archive model](../../../lib/helpers/midi_performance_import.dart) · [Editor integration](../../../lib/screens/audio_editor_midi_files.dart) · [Fixture](../../../integration_test/midi_file_interchange_macos_test.dart)

All three native macOS interchange scenarios passed at `e34ade9d`. They covered an empty project and a mixed project at project tempo, then a source-clock file with a tempo change, sustain and pitch bend from a different source track. The fixture compared stored events to the input, checked the saved clip and note IDs, and undid and redid the import after reopening. The final export was the ordinary editable projection.

A project-save test revoked write permission after writing the temporary snapshot and before replacement. The previous revision remained readable. After retry, corrupting the primary recovered the complete new revision with its notes and source events. [Failure injection](../../../test/midi_performance_test.dart)

The repository-wide Flutter run recorded 4,619 passing, 28 skipped and 26 failing. The merge base `39254925` recorded 4,612 passing, 28 skipped and the same 26 failing test cases. The runtime code was identical to `f2edeb80`. The updated focused suite passed all 20 tests. The independent JUCE codec passed all nine tests. The new Dart model and fixtures reported no analysis issues. The editor and project manager reproduced the base's one warning and two informational diagnostics. Documentation freshness and the static AI IP boundary scan passed.

## Reference bank and renderer comparison

The macOS arm64 offline run rendered the four [synthetic fixtures](../../../tool/generate_gm_reference_corpus.py) and the private Jingle Bells case with both banks in both engines. TinySoundFont used the existing developer renderer. FluidSynth 2.6.2 used the offline file driver. Both rendered 48 kHz stereo with a 256-voice cap and no global reverb or chorus. Peak resident memory is whole process RSS from `/usr/bin/time -l`. Other local tests ran concurrently, so wall time is observational.

| Runtime | Bank | Peak RSS across the five renders | Wall time across the five renders |
| --- | --- | ---: | ---: |
| TinySoundFont | MuseScore General SF3 | 347.2–537.8 MiB | 1.96–8.74 s |
| TinySoundFont | FluidR3 GM SF2 | 435.6–437.5 MiB | 0.30–2.27 s |
| FluidSynth | MuseScore General SF3 | 245.3–245.7 MiB | 3.19–7.50 s |
| FluidSynth | FluidR3 GM SF2 | 171.2–171.5 MiB | 0.47–4.86 s |

All 20 renders succeeded. TinySoundFont reported zero skipped events across these fixtures. Across both engines and banks the first 20 seconds ranged from −35.09 to −24.09 LUFS with true peaks from −20.82 to −10.13 dBTP. The two FluidSynth Jingle Bells excerpts were level-matched to −27.10 LUFS with constant gain for private listening. Whole-process memory reinforces the need to measure bank sharing, peak app memory and audio callback performance on the target devices before selecting a shipping runtime. The measurements leave timbre preference, full controller fidelity, licensing clearance and interactive playback as separate acceptance checks.

The MuseScore General SHA-256 was `5b85b6c2c61d10b2b91cddd41efcce7b25cd31c8271d511c73afafbef20b6fa3`. FluidR3 GM SHA-256 was `74594e8f4250680adf590507a306655a299935343583256f3b722c48a1bc1cb0`. Both banks are supplied separately from the code. Reproduce the FluidSynth comparison with the catalogued bank at `$bank`.

```sh
backend/ai_agent/.venv/bin/python tool/generate_gm_reference_corpus.py /tmp/mixroom-gm-fixtures
/usr/bin/time -l fluidsynth -ni -q -r 48000 -R 0 -C 0 -g 0.25118864 \
  -o synth.polyphony=256 -O float -F /tmp/mixroom-gm-check.wav \
  "$bank" /tmp/mixroom-gm-fixtures/orchestral.mid
ffmpeg -hide_banner -nostats -i /tmp/mixroom-gm-check.wav -t 20 \
  -af loudnorm=print_format=json -f null -
```

## Prepared macOS timeline

The isolated timeline build uses the archived source controller stream and current note edits to prepare PCM at 48 kHz. The ordinary JUCE timeline processor reads the resulting audio and the offline graph takes the same immutable buffer. An edited export request with a stale prepared source fails its snapshot check. The existing note projection is available for unsupported input. [Timeline sequence](../../../lib/helpers/midi_performance_timeline.dart) · [Native graph](../../../juce_audio_engine/ios/Classes/JuceEngine.cpp) · [Fixture](../../../integration_test/midi_file_interchange_macos_test.dart)

The native source-clock fixture passed at `a5b17412`. It checked that audio stays audible through a seek and loop, a pitch edit changes the exported waveform, and undo, redo and reopening reproduce the expected waveform. Reopening and preparing the six short source-clock clips took 24.6 seconds in this debug run. Bank preparation latency and memory remain release gates.

The private Jingle Bells source passed its separate native fixture at `ec5397c6`. The import prepared audio for all seven tracks, retained all 2,407 editable notes, and exported the full arrangement as a 48 kHz, 24-bit WAV through the isolated JUCE mix graph. The test completed in 45 seconds. The fixture kept the source and output in disposable local storage. The source project JSON contained the complete archive and editable notes. Its whole-import undo command exceeded the existing persisted undo limit.

The missing-bank fixture passed at `6a5d3e3d`. With a deliberately absent SoundFont, the project reopened with identical editable clips, retained its archived timing choice, and produced non-silent audio using the compatible Mixroom instruments. The fixture caught and corrected an older restore rule that always made MIDI clips follow project tempo.

The focused Flutter suite passed all 21 checks, and all nine independent JUCE codec tests passed. The broader Flutter run recorded 4,618 passing, 28 skipped and 28 failing. It included all 26 failures from the earlier merge-base run and two additional authentication restore cases. Both cases wait 10 ms for asynchronous restore. The unchanged authentication suite passed all 15 tests when run on its own on the candidate and on the merge base.

## Batched SoundFont preparation

Commit `5251d667` stages and verifies the reference bank once for the clips in an import, redo or reopen. The debug Mac worker shares decoded samples while giving each clip fresh synth state. Successful batches release the one retained bank and delete the staged copy. An idle timeout also releases the decoded bank if the caller disappears. [Editor preparation](../../../lib/screens/audio_editor_midi_files.dart) · [Native renderer](../../../juce_audio_engine/native/GeneralMidiPreview.cpp) · [Native worker fixture](../../../integration_test/general_midi_preview_macos_test.dart)

The native worker fixture passed its release and cache identity checks. It matched the full WAV hash between the standalone preview, the first render in a batch, the reused render after a different tempo render and the fresh render after releasing the bank. Releasing a different bank path preserved the active batch.

The six-clip native source-clock fixture reopened in 4.117 seconds at `c1a853e7`, compared with 24.641 seconds in the earlier debug run. Clip admission took 3.995 seconds, compared with 24.493 seconds in the baseline. It verified audio during seek and loop, a changed export waveform after a note edit, and the expected waveform after undo, redo and reopen. The fixture samples the live meter across callbacks to cover asynchronous audio recovery and checks that the export contains nonzero PCM. [Native editor fixture](../../../integration_test/midi_file_interchange_macos_test.dart)

The Jingle Bells fixture at `c1a853e7` prepared all seven clips, retained the 2,407 editable notes and exported the complete 48 kHz, 24-bit WAV. The case took about 18 seconds when run after the source-clock case in the same app process. In the separate missing-bank run, all six editable clips reopened with their original clock and the fallback instruments exported audible audio.

A standalone debug build of the same native renderer produced byte-identical WAVs for five synthetic coverage files with and without bank reuse. Each mode ran in a separate process on an Apple M5 Mac while Xcode was building the integration runner. Wall time was 32.58 seconds for independent loads and 5.19 seconds for one shared load. Peak resident memory was about 996 MiB and 536 MiB respectively. These observations measure the standalone renderer during concurrent build activity. Supported-device limits still require whole-app peak memory and audio callback measurements on supported targets.

All 21 focused Flutter tests, 14 MIDI boundary checks and nine independent Mido/JUCE codec tests passed. Scoped Dart analysis matched the previous commit with zero errors, 51 existing warnings and 272 existing informational diagnostics. Documentation freshness and the static AI IP boundary check both passed.

## Stacked pilot review

The General MIDI pilot targets the importer branch at `a1408066079e6221a5991cf9a8b2a0daa6337a89`. An archived source-clock clip keeps its audible duration when the project BPM changes. Its placement continues to follow the project beat grid. The ordinary SMF export converts its source beat positions to project beats. The separate **Source controls** export uses the edited notes with the original supported channel controls and clamps events to the right edge of the clip. [Clock and export behavior](../standard_midi_files.md#edited-clip-export-with-source-controls)

The native macOS source-clock fixture passed at `11108462`. It exercised the loop on the initial playback route, changed the project to 90 BPM, and confirmed that the native and editor clip durations were preserved. The **Source controls** save flow wrote the edited pitch, original volume, sustain and an independently timed pitch bend from the conductor track. Audio checks passed after undo, redo and reopen. Reopen with six prepared clips took 4.614 seconds in that run. The Jingle Bells fixture passed against the same runtime code at `e5ae0cbc` with all seven clips, all 2,407 editable notes and a complete native WAV export.

The full Flutter comparison ran 4,613 passing, 28 skipped and 26 failing cases at the PR base. The candidate ran 4,620 passing, 28 skipped and 27 failing cases. It reproduced all 26 base failures. Its additional startup contract test still looked for the previous restoration method signature. Commit `e0edfab5` updated the test to check both the scoped entry point and the restoration ordering. The focused rerun passed all 35 checks, including the startup assertions and the new export case. All nine independent Mido/JUCE codec cases passed.

Native iOS, Android and Windows release validation remains open. The Mac has an Android SDK 36 install, the required NDK and an emulator definition. The configured Java 17 runtime is missing, and no ADB target was connected for this review. The iOS simulator still requires a trusted ONNX Runtime CocoaPods distribution as described above. Validation on the weakest supported devices remains a release requirement.

## Outstanding implementation

- Develop the shipping realtime synthesizer and validate audio callback budgets, voice recovery, mute and solo, and routing for channels shared by multiple playable clips. The prepared macOS pilot renders off the callback and shares PCM for timeline playback and audio export.
- Finish full controller and profile coverage. The reference audition counts unsupported controls and device messages. Approve the shipping bank and engine with platform performance and distribution evidence.
- Complete event ownership across left trim, split, duplicate and delete. Extend controller-preserving export beyond the isolated single-clip case to shared channels and track and project scope. Exercise bundle exchange with actual earlier app versions and prove safe mixed-version publication before enabling faithful sharing.
- Add production rollout controls, canary telemetry, and rollback verification after the saved-project and device gates pass.
