# macOS General MIDI foreground verification

Run the isolated test application with its own library. Run tests with
synthetic and private inputs locally. The prepared sample generator creates
acoustic, orchestral, electronic, pop, dense, 64-voice and long MIDI files.

```sh
python3 tool/fixtures/write_midi_acceptance_sources.py /tmp/mixroom-midi-fixtures
```

The isolated app opens an editable test project on launch. Undo a test import
before comparing playback modes, or open a fresh local library in a separate
instance of the same test bundle.

```sh
library="$(mktemp -d "${TMPDIR:-/tmp}/mixroom-midi-manual.XXXXXX")"
touch "$library/.mixroom-midi-test"
open -n -a "/path/to/isolated-Mixroom.app" --env "MIXROOM_MANUAL_MIDI_LIBRARY=$library"
```

1. In an empty project choose **Add → Import MIDI file**. Open `acoustic.mid`.
   In another empty test project drag the same file from Finder to beat zero.
   Both paths should show four parts. **Audition original MIDI** plays the source
   before project mutation. Select **Use General MIDI instruments** and
   **Keep file note timing**, then import. Check the reported number of General
   MIDI and fallback parts. In a separate import, leave **Use General MIDI
   instruments** clear or use **Change sound** to verify the ordinary
   instrument path.
2. Play, seek to the middle of a held note and loop a range with sustained
   notes. Pause and listen for a hanging note. Open a MIDI clip in the piano
   roll. Check the header for the source program or named Mixroom fallback.
   Audition a key and edit a note's pitch, velocity, position and end. Play
   after each edit and undo it individually.
3. Move a clip off beat zero, shorten both ends, split it, duplicate a clip and
   duplicate its track. Select a clip and use **⌘C** and **⌘V**. Delete a note,
   a clip and a track in turn. Undo and redo each operation. Original and
   duplicate notes should edit independently. Source controls should keep
   their relative timing.
4. Change BPM with a file-timed clip and an ordinary MIDI clip in the same
   project. Check the timeline and audible placement. Change row volume and
   pan, then mute and solo different rows. Leave solo off and unmute all
   tracks you want to hear in the stem outputs.
5. Return to the test project list and reopen. Playback, edits, and the
   General MIDI or fallback instrument selection should match before close.
   Keep the private reference and any renders inside a disposable local library.
6. In **Project Settings → Export MIDI file** verify **Selected clip**, the
   selected **Track**, **Project**, and **Project with source controls**.
   Reimport into a fresh test project. Compare notes, velocities and timing.
   A source with channel collisions may require a smaller selection or
   **Original MIDI** when captured.
7. Use **Export → WAV → Start export** and save to a writable local folder.
   Play the saved file. Use **Project Settings → Export WAV stems**, then choose
   a folder. Check that each populated track has its own WAV, with the same
   duration, and that the mixer mute and solo states did not change.

The native editor and renderer fixtures exercise method-level operations.
Foreground results in the [implementation record](IMPLEMENTATION_STATUS.md)
list the controls that were actually operated through the window.
