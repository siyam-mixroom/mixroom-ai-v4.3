# General MIDI implementation status

December 6, 2026. Implementation started from `main` at `392549252c70ff682a75ca72bfeaaf36de916048`.

## Importer increment

[Draft PR #17](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/17) contains the instrument and mixer change. Its head is `a1408066079e6221a5991cf9a8b2a0daa6337a89`. The new lane still uses ordinary MIDI notes and mixer fields. Its creation command retains the starting gain and pan for undo and redo. The preview shows the requested program alongside the playback sound. Static controls apply where one source channel maps to one new lane, the controller values precede playback and the file gives an unambiguous starting value. [Import implementation](../../../lib/screens/audio_editor_midi_files.dart) · [Codec and synthetic checks](../../../tool/test/standard_midi_file_test.py)

## Experimental performance increment

The versioned reader captures time-stamped channel, port, program, bank, pitch, control and note messages plus tempo, meter and markers. The app reads this in the opt-in macOS debug import workflow. The original timing option projects editable note positions through the source tempo map. The audition uses TinySoundFont with the pinned MuseScore General reference bank. The renderer writes a disposable WAV on a preparation queue. [Performance model](../../../lib/helpers/midi_performance.dart) · [Native audition](../../../juce_audio_engine/native/GeneralMidiPreview.cpp) · [Setup](../standard_midi_files.md#general-midi-development-audition)

## Verification scope

| Check | Evidence |
| --- | --- |
| Focused import PR | 14 Flutter tests and eight independent JUCE codec tests passed against the draft head. |
| Focused development increment | 18 Flutter tests passed, including the source-clock projection and instrument override selection. |
| Independent JUCE codec | Nine cases passed, including channel setup on a separate source track, timed controls, and tempo changes, compared with Mido. |
| Native renderer smoke | The Jingle Bells reference output rendered 93.333 seconds plus its release tail with zero skipped events and zero unmatched notes. Synthetic tests produced nonzero audio for all 128 melodic programs at key 60, velocity 100, and for all 47 GM1 percussion keys. |
| macOS native audition | The app integration test passed on build source `3a2b5850` with the pinned reference bank. It checked both source and project tempo, the rendered WAV, and source-file preservation. |
| Scoped analysis and release checks | The MIDI targets reproduce the same inherited protected-member warning as the merge base. Docs freshness and the Flutter AI IP boundary scan passed. |
| iOS simulator build | CocoaPods could not install the pinned ONNX Runtime 1.22.0 archive because the HTTPS certificate presented by the download host failed hostname verification. A trusted vendor distribution of this XCFramework and a generated `ios/Runner.xcworkspace` are required before running the fixture. |
| Android and Windows | Target execution remains pending. Android needs SDK 36, NDK 28.2.13676358, Java 17 and an ADB-connected target. Windows needs a Windows x64 build and native runtime target. |
| Production promotion | Keep the importer PR in draft until the target and released-client compatibility gates pass. The development renderer is gated to macOS debug builds with an explicit reference-bank path. |

## Outstanding implementation

- Integrate the editable performance and controllers into the shared realtime JUCE transport, including seek, loops, mute and solo, channel-shared state, and live/offline export parity. The audition currently renders the source file. The imported clip uses the ordinary instrument lane.
- Finish full controller and profile coverage. The reference audition counts unsupported controls and device messages. Approve the shipping bank and engine with platform performance and distribution evidence.
- Persist the complete edited performance and bank identity, then exercise save, undo, reopen and bundle exchange with actual earlier app versions. Prove safe mixed-version publication and recovery before enabling faithful cloud sharing.
- Add production rollout controls, canary telemetry, and rollback verification after the saved-project and device gates pass.
