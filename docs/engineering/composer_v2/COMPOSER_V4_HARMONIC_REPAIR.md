# Composer V4 harmonic review

After the approved arrangement is verified and the experimental whole-song master meets the technical ceiling, harmonic review can inspect up to eight generated clips. Each finding identifies the section, row, clip, revision, observed chord spans and bounded pitch-only edit. The review uses the existing duration-based harmonic evaluation. It accounts for note lengths, chord changes, humanized attacks and stepwise ornamentation. It leaves potential intentional color tones in high-agreement parts and avoids editing notes across chord boundaries. An ambiguous finding can have no eligible repair.

The original contour, attacks, lengths, velocities and other notes remain protected. Up to two alternatives can audition the closest eligible pitches for one note. The existing native MIDI comparison checks measurable gain and peak constraints and binds the audition and approval to the project's exact source. The existing fenced executor, receipt, native PCM readback and Undo remain the commit path. Whole-song audio measured before a pitch edit is labeled with that scope. Verification of a committed pitch edit covers its audible local window.

Enable the experiment with `COMPOSER_HARMONIC_REFINEMENT_ENABLED=true` alongside the existing whole-song loopback flags. Disable either experiment to return to the corresponding default. This increment only auditions the supported native target and effects profile. Harmony is drawn from the approved arrangement. The agent can diagnose the reconstructed Soft Focus patterns symbolically even where the isolated native phase cannot render the affected clip. Reconstructed source slices, generated fixtures and hosted judgments are separate evidence. Use existing editor Undo after an approved pitch edit.

```sh
cd backend/ai_agent
uv run --locked --extra dev pytest -q tests/test_harmonic_repair.py
AI_AGENT_NATIVE_E2E=1 AI_AGENT_WS_STORAGE_TESTS=1 uv run --locked --extra dev pytest -s -q \
  'tests/test_ws_storage_integration.py::test_real_native_editor_gateway_worker_and_storage[harmonic_production]'
```

The production command uses the same disposable macOS, waveform, PostgreSQL and Redis prerequisites as [the native refinement fixture](COMPOSER_V4_NATIVE_REFINEMENT.md).

## Hosted musical comparison

The [hosted pilot](COMPOSER_V4_RUNTIME_AND_PILOT.md) can evaluate the optional pitch path on this branch. With authorized spend, keep both arms on this exact commit and set `COMPOSER_HARMONIC_REFINEMENT_ENABLED=true` only for the `v4_whole_song` arm. Retain the same prompt, model registry, palette and token budget. The report includes any verified pitch refinement. Classify headroom-only runs separately before asking listeners to compare melodic or harmonic content. No hosted score is inferred from the composition fixture.
