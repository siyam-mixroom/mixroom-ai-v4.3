# Standard MIDI File interchange

## Import and export

- In the editor, open **Add → Import MIDI file** and choose a `.mid` or `.midi` file. On macOS, a Finder drop over the arrangement previews the position and opens the same import dialog. Mixroom uses the timeline's snap setting for the drop position. Windows, iOS, and Android use the picker. The editor needs a supported JUCE backend and write access to the project.
- The import dialog shows the file name, count of source tracks with notes, duration, initial tempo and meter, and the parts that Mixroom can play. Select parts and enter the start in quarter-note beats, with zero at project start. One selected part can go onto an existing supported instrument lane if the clip would fit without overlapping anything. Multiple selected parts create separate lanes. The preview shows the requested MIDI sound and the selected Mixroom instrument. Users can choose a different sound for each new lane. An existing lane uses its own sound and mixer settings.
- Keeping project tempo is the default. The explicit file-tempo option is available for a single constant tempo within Mixroom's range. It changes the whole project through the existing tempo action and is part of the import's undo step. Mixroom keeps the project time signature and reports changing tempo or meter in the dialog.
- Open **Project Settings → Export MIDI file** to choose the selected MIDI clip, selected track, or project. The scope choices reflect the current selection. The file retains the chosen material's location relative to project start, including leading silence. Export uses visible clip material, including trim boundaries. The project's current tempo and meter go into a conductor track. Empty MIDI scopes give an error. Desktop replacements require confirmation, and mobile uses the system document picker.

## Musical data and limits

Type 0 and Type 1 PPQ files support running status, velocity-zero Note Off, pitch, velocity, chords, repeated pitches, and overlapping notes. Repeated overlapping notes of the same pitch and channel are paired in first-on, first-off order. Source track names are retained as labels. Parts split by source track, channel, and program at note onset. Channel 10 uses the closest available kit. Glockenspiel and pizzicato strings prefer their bundled samples when the notes fit their pitch ranges. Other programs map to available Mixroom instrument families, with a built-in synth fallback. Instrument sounds depend on installed assets and subscription availability. Hosted-plugin lanes are excluded from the import destination list.

MIDI channel, program at note onset, and source PPQ travel with imported notes in the existing project JSON and undo payloads. The fields are optional for existing projects. Playback follows the lane's instrument, and export retains note metadata independently of the playback sound. Notes created in Mixroom receive a deterministic melodic channel or the percussion channel for recognized drum-kit rows. An arbitrary Mixroom patch or plugin has no GM program assignment.

Export emits a Type 1 file with one musical track per exported lane. Export PPQ uses a common multiple of the imported divisions where possible within the 32,767 PPQ wire limit. When the common multiple would exceed that limit or the project has no source PPQ, export uses 9,600 PPQ. Each boundary rounds independently to the nearest tick. The maximum rounding error is half an export tick per boundary and one tick in a duration. Source ticks on a shared division remain exact at a beat-aligned position. Mixroom's clip positions and trims use its existing seconds and microseconds representation before export. An export fails if a note collapses to zero ticks or nested same-pitch notes cannot retain their durations under MIDI note-pairing conventions.

New lanes use static starting volume and pan when the file assigns one playable lane to the channel and the controller values precede the first note. The preview reports skipped performance events. Dynamic or ambiguous controllers, pitch bends, markers, SysEx, and incomplete or zero-length notes are skipped. Program events without a corresponding note, cross-track MIDI routing, tempo and meter maps, and original empty conductor tracks do not round-trip. Audio, effects, automation, gain, and plugin audio are outside the interchange format. Type 2, SMPTE timing, malformed data, and files with no complete notes give feedback without touching the project. Input is capped at 8 MiB, 128 tracks and parts, 200,000 events, 50,000 note-ons, and 16,384 notes per clip. Import also enforces the existing project row capacity and an eight-hour arrangement boundary.

## Implementation

Flutter's picker and macOS ingress supply a user-selected path. The editor reads a bounded byte stream and passes bytes to an off-thread JUCE worker. The shared codec validates the SMF framing before constructing JUCE MIDI messages. It serializes exports with JUCE's `MidiFile` writer. Local paths and file contents stay on the device.

The editor validates the plan against the current arrangement, pauses playback for application, and suspends autosave while the existing row and clip actions run in a graph batch. It reads back the native clip durations, checks the authoritative editor notes and placements, and commits one compound undo entry. The existing size limit for persisted undo commands still applies to large imports. A failed action or readback reverses captured actions before autosave resumes. Export takes a copy of the selected note data and leaves the arrangement untouched.

The backend command catalog includes `midi.import_file`, and the fake DAW implements it with fixture notes. The generated production Flutter command adapter has no executor for that command. The local file workflow has no dependency on that catalog entry. Existing AI approval, asset resolution, and command negotiation continue to govern AI actions.

## Verification and rollback

### General MIDI development audition

macOS debug builds can show **Audition original MIDI** and **Audition at project tempo** in the import dialog. The audition renders the selected file through a pinned General MIDI reference bank in a native preparation worker. It plays a disposable WAV and leaves the project edit path on ordinary instrument lanes. A single source port and up to two minutes of content are supported. Program changes, standard percussion, starting and changing volume and pan, sustain, expression and pitch bend are audible in this path. The dialog counts unsupported device messages and controls, including modulation and extended banks.

The same debug workflow offers **Keep file note timing**. It projects the file's tempo map into editable note positions at the current project BPM and time-locks the new clips. The ordinary MIDI export writes the projected timing in the project grid. The audition uses the original timed controllers and notes from the selected file.

Set up the reference bank from the upstream distribution and verify the digest before passing its path to the debug build. The exact input is selected on the Mac and also checked before the editor worker loads it. [Sound bank provenance](../../juce_audio_engine/native/third_party/GENERAL_MIDI_PROVENANCE.md)

```bash
bank_dir=$(mktemp -d)
curl --fail --location --output "$bank_dir/MuseScore_General.sf3" \
  https://ftp.osuosl.org/pub/musescore/soundfont/MuseScore_General/MuseScore_General.sf3
shasum -a 256 "$bank_dir/MuseScore_General.sf3"
# Expected 5b85b6c2c61d10b2b91cddd41efcce7b25cd31c8271d511c73afafbef20b6fa3
flutter test -d macos \
  --dart-define="MIXROOM_DEV_GM_BANK=$bank_dir/MuseScore_General.sf3" \
  integration_test/general_midi_preview_macos_test.dart
```

Use the same Dart define with `flutter run -d macos` to audition from the MIDI import dialog. Production creation requires an approved bank and the live General MIDI flag. The current release bank list is empty.

### Isolated performance save fixture

Run the native interchange fixture with the same reference-bank define and the additional test switch.

```sh
flutter test -d macos \
  --dart-define="MIXROOM_DEV_GM_BANK=$bank_dir/MuseScore_General.sf3" \
  --dart-define=MIXROOM_TEST_MIDI_PERFORMANCE_SAVE=true \
  integration_test/midi_file_interchange_macos_test.dart
```

The editor accepts new archives only in a debug project immediately inside the disposable library installed by the fixture, with no cloud project or workspace metadata. The full-file import shares one source archive across its new clips and links it to stable clip IDs and the original projected note IDs. The undo command also carries the archive for redo across reopen when it fits the existing 256 KiB persisted command limit. Multiple clips can refer to the same source channel. The archive carries the source tempo map, selected timing mode and reference-bank digest. The fixture exercises both timing choices. A changing-tempo file includes sustain and a bend placed in a separate source track from the notes.

### Prepared timeline playback

Add `--dart-define=MIXROOM_TEST_GM_TIMELINE=true` to the isolated integration build to exercise prepared General MIDI audio. Select the source-clock case with `--plain-name performance_source_clock`. The optional `MIXROOM_TEST_GM_PRIVATE_MIDI` define points the `private_general_midi` case at the original seven-part Jingle Bells file. The fixture copies the file into a disposable project library and removes the copy after the run. To exercise the compatible instrument path, point the bank define at a missing file and add `--dart-define=MIXROOM_TEST_GM_EXPECT_FALLBACK=true`.

The pilot renders the current notes and supported source controller events to a temporary stereo WAV with the same worker used for the audition. JUCE decodes the WAV off the audio callback, then uses the same in-memory audio in its timeline and export graphs. The editor keeps ordinary MIDI notes as the editable source. Static volume and pan transferred to the row mixer are neutralized in the synth, so the controls apply once. The export snapshot checks the identity of the installed notes and source tempo before reusing the prepared audio.

Import, redo and project reopen verify and stage one private SoundFont copy for the clips prepared together. The serial native worker keeps one decoded sample bank for that batch and starts each clip with independent voices and channel state. The editor releases the bank at the end of the batch. The worker also releases it after 30 seconds of inactivity if a batch ends without cleanup. A single note edit or preview can prepare audio independently. The native worker fixture compares hashes of the cold and reused WAVs and verifies that closing the batch forces a fresh load.

This development build supports a single archived arrangement with up to eight separately owned channels and files up to two minutes. Unsupported events, overlapping notes of the same pitch, shared playable channels and missing banks use the compatible Mixroom instruments. Source timing remains anchored to its imported clock for note edits and project reopen, including when the bank is unavailable. Live keyboard audition for prepared clips and full event remapping for split and duplicate remain separate work. Keep release and shared-project acceptance on the ordinary contract until those gates pass.


### Edited MIDI export with source controls

In the opted-in MIDI library, **Source controls**, **Track with source controls** and **Project with source controls** export current notes and supported channel events. Clip scope starts at beat zero. Track and project scopes use the arrangement position. A common source clock reconstructs the tempo and meter map through the exported window. Independent clocks use the project tempo and preserve elapsed timing.

On macOS, the piano roll header for an archived clip shows General MIDI playback and the source program when the bank is active. If the clip plays its assigned Mixroom fallback, the header identifies that instrument. The instrument picker continues to manage the Mixroom assignment.

Left trim restores the applicable source channel setup. Right trim ends the selected channel's voices. Splits and copies use a reference to the original immutable source lane and keep their own note identities. The exporter allocates independent output channels to prevent controls in one clip from cutting voices in another. The MIDI 1.0 channel budget, independent drum-channel collisions and ambiguous repeated-pitch release order can require a smaller selection. The original-file choice is available for captured inputs up to 64 KiB.

Prepared playback and edited export share a frame-ordered lane projection.
At the same frame, existing key releases precede source controls and new
attacks. All Sound Off ends existing notes. All Notes Off releases the keys
and keeps sounding pedal-held notes until the damper lifts. Subsequent notes
of the same pitch retain their own releases. A trimmed export restores the
program in use at each held note's original attack, then restores the current
program. Percussion attacks before the trim are left out, as they are on a
playback seek. The original-file choice preserves the original byte ordering
when it is available. [Shared lane projection](../../lib/helpers/midi_performance_channel.dart)

The host-side codec test compiles the shipping codec against the vendored JUCE modules and validates the result independently with the repository's Mido dependency. Run it on Linux with a C++17 compiler.

On macOS, **Project Settings → Export WAV stems** creates one 48 kHz, 24-bit WAV
per populated track in a new folder. All files share the project start and
full arrangement length. Stems follow the source track's mix state and
bypass master processing. The renderer masks other tracks in the offline
snapshot and keeps the live mixer state and undo history. The normal **Export**
action saves the mix through the native format-specific panel.

```sh
cd backend/ai_agent
uv sync --extra dev
cd ../..
backend/ai_agent/.venv/bin/python -m unittest discover -s tool/test -p standard_midi_file_test.py -v
flutter test test/standard_midi_file_test.dart test/midi_file_import_dialog_test.dart test/midi_file_undo_test.dart
flutter test integration_test/midi_file_interchange_macos_test.dart -d macos
```

For manual QA on a supported native build:

1. Generate the four-part fixture in a temporary folder.
   ```sh
   backend/ai_agent/.venv/bin/python -c "from tool.test.standard_midi_file_test import four_track_fixture; four_track_fixture().save('/tmp/mixroom-quartet.mid')"
   ```
2. Import it at beat zero into an empty project. Check the four named lanes and note velocities, play through the leading silence, edit a note, and undo and redo both the edit and the import.
3. Save and reopen. Check playback and the saved channels. Export a clip, a track, and the project. Inspect them in a DAW or Mido. Repeat project export with an existing destination and confirm both cancellation and replacement.
4. In a project with audio and MIDI, drop the fixture over the arrangement on macOS. Check the insertion position and existing material. Select one part and test both an empty spot and an occupied spot on a compatible track.
5. Test picker cancellation, malformed input, an inaccessible export destination, a file with changing tempo or meter, and selecting the source tempo in a project with audio. Run the picker and export workflow on Windows, iOS, and Android and confirm the mobile save flow.

Roll back by reverting the MIDI interchange commits in reverse order. Projects keep their imported MIDI clips as ordinary Mixroom tracks and notes. Builds predating this feature ignore the added note metadata and may discard it if they rewrite the project.


### Real-time General MIDI rollout candidate

Add `MIXROOM_TEST_GM_REALTIME=true` to the isolated test app to render MIDI in the native timeline and offline graphs. The native preparation worker verifies the bank, shares decoded samples and schedules the current notes and source controls. Playback instances keep independent voices and row mixing. Read the implementation status for platform evidence, acceptance gates, and the isolated launch command. [General MIDI implementation status](midi-production/IMPLEMENTATION_STATUS.md)

Edited performance export can allocate up to 127 clips with one conductor
track. A melodic or percussion channel can be reused after an idle MIDI tick.
Concurrent use of the same percussion channel and more than 15 independent
melodic channels get separate diagnostics. Keep the original-file export for
source order or routing that an edited one-port file cannot express.
