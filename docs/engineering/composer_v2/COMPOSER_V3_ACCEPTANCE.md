# Composer V3 acceptance

## Soft Focus

The local build produced four 15-bar sections and 15 MIDI clips in D major at 120 BPM. The baseline reconstructs the notes from eight committed MIDI creates and seven verified clip copies. Two later bass timing changes were reversed on the copy. The original project was preserved. The live run recorded 48,209 input tokens and 18,755 output tokens for $0.026859 across its OpenAI agent, planner and eight composer calls. The receipts contain actual MIDI and preset IDs. Raw provider responses and original candidate payloads were absent from the run record, so individual CompositionSpecs cannot be reconstructed reliably.

| Observation | Evidence |
|---|---|
| Harmonic disagreement | The bass had essentially 0% chord-tone duration in Main Theme and Gentle Lift. The pluck motif had at most 3.4% chord-tone duration against the approved progression. Keys and pad had about 100%. The pluck also sustained nonchord tones on accented beats. |
| Voicing and arrangement | Keys and pad shared at least one sounding pitch in every half-beat cell throughout all four sections. Exact note starts and lengths differed. The bass repeats G2, C2, A2 and F2 over the D, Bm, G and A progression. Repeated material and role entries account for most section changes. |
| Presets and key metadata | Soft Keys used the sampled Electric Guitar. Warm Pad and Round Bass both used Basic Synth. The planned tonic was D and the saved key field was empty. The captured macOS manifest lacked the key-setting command. |
| Master | Two verified batches moved all five faders by −1.6 dB and then −1.2 dB. The last four-window path reported −15.9 LUFS in its loudest window and −0.5 dBTP against −1.0. The record contains query sizes and the final summary, so earlier true-peak readings and the exact DSP contribution are unavailable. The saved project’s independent 120-second export measured −18.7 LUFS and −10.1 dBTP. It used reopened project state and the full export path. |
| MIDI refinements | The velocity request spent 156,681 tokens. Its only recorded native audition query discarded audition artifacts, then an ordinary replace batch ran following the later user reply. The bass timing request spent 291,435 tokens, wrote two verified replacements and reached its model budget. The committed adjustments were sub-millisecond. |

## Implementation and checks

| Requirement | Implementation and verification | Remaining acceptance |
|---|---|---|
| Blueprint, roles and palette | SongPlan and CompositionBrief carry intended use, constraints, phrase lengths, theme and transitions. Missing harmony becomes explicit before approval. Production uses the approved key and verified preset IDs, with key readback when writable. Palette selection uses advertised ranges and drum maps. | This macOS editor exposes no project key write or acoustic strings in its AI manifest. Rich per-preset envelope or acoustic measurements remain unavailable. |
| Ordered phrases | The renderer validates exact coverage, explicit repetition, rests, per-phrase dynamics, internal ties and written duration. Tests cover a held note across bars, repeat, rest, partial phrase and overflow. | Holds across separately authored phrase entries need a single longer phrase. |
| Harmonic and relational evidence | The section evaluator measures bounded time cells, sounding register, shared attacks, chord-tone duration, kick matches, phrase activity, motif contours and section boundaries. It identifies the harmonic disagreement in the original recording. Sustained, gross disagreement in a new background motif fails validation. Exact reuse can be projected before commit and independently checked for placement. | Symbolic findings guide listening. Existing clips and unrendered phrase variations can leave bounded coverage. |
| Candidate policy and refinement | Produce reserves alternatives for main chords, drums and melody, with deterministic comparison under the same constraints. A targeted bass pass can use staged kick attacks for a locked groove. Requested A/B refinement ends on no-change or unsupported outcomes with the original preserved. | Candidates preserve approved harmonic progression. Native refinement remains in the existing early-project single-clip scope. Produce uses in-memory comparison. |
| Role balance and mastering | One main-section solo-measurement pass can trim competing generated background roles relative to verified chord-bed loudness. Stale or estimated measurements cannot change these levels. Mastering reserves headroom, remeasures current PCM and reports partial completion for sampled or exceeding arrangements. | The gateway can verify up to four contiguous 30-second windows. The window measurements cannot establish continuous processor state across window boundaries. Whole-song integrated LUFS uses a separate full export. |
| Listening | The local harness renders the original and structured Soft Focus arrangements plus six controlled pairs in JUCE, with matched playback and a blind listening form. New arms use authored frozen notation with the actual renderer and validator. | Genuine producer ratings, live hosted comparison on this revision and a native acoustic-strings palette remain acceptance gates. |

The original run records, reconstructed project and render files are stored with the local evaluation. Keep original project and run evidence private. Only share blinded playback material with listeners.

## Reproduce the listening fixture

Place the disposable reconstructed project in `baseline-soft-focus/project.json` and the approved plan in `approved-soft-focus.json` under the artifact directory. Pass a current macOS V4 capability manifest containing the comparison presets.

```sh
cd backend/ai_agent
uv run --locked python -m ai_agent.evals.composer.song_benchmark prepare "$ARTIFACTS" "$CAPABILITY_MANIFEST"
cd ../..
flutter test --no-pub -d macos --timeout 18m \
  --dart-define=COMPOSER_SONG_ARTIFACTS="$ARTIFACTS" \
  integration_test/composer_song_listening_test.dart
cd backend/ai_agent
uv run --locked python -m ai_agent.evals.composer.song_benchmark finish "$ARTIFACTS"
```

Open `listening.html`. Listen to both versions at a fixed playback volume and record A, B or tie with notes about motif, space, transitions and instrument balance. The answer key is a separate file. Technical fixtures run without provider traffic or MIDI-LLM.
