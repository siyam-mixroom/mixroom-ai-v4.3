# Composer V4 cross-track register refinement

The existing register comparison uses simultaneous pitches and, when measured fader positions differ, their relative gain. It can octave-shift a voice in eligible nonoverlapping three- or four-note chord groups. Read-only references, pitch classes, note timing, durations, velocities and locked voices stay protected. Register overlap remains a symbolic proxy. Native isolated audio checks disallow silence and unsafe changes in level or true peak. The existing approval, receipt, exact PCM check and Undo are shared with other MIDI refinement.

The register path supports an audition whose tail ends in the first 56.9 seconds, with up to 25.9 seconds of written audio. JUCE processes the actual timeline history, discards the preroll and has an independent native time cap and cancellation marker. Existing shorter limits still apply to other MIDI refinement objectives. The experimental local-meter availability and supported instrument and processor constraints remain in effect. Density, redundant parts, overall arrangement changes and masking judgments remain separate work.

```sh
cd backend/ai_agent
uv run --locked --extra dev pytest -q tests/test_refinement_operators.py tests/test_midi_refinement.py
AI_AGENT_NATIVE_E2E=1 AI_AGENT_WS_STORAGE_TESTS=1 uv run --locked --extra dev pytest -s -q \
  'tests/test_ws_storage_integration.py::test_real_native_editor_gateway_worker_and_storage[midi_register_late_v4]'
```

Use the [disposable macOS fixture prerequisites](COMPOSER_V4_NATIVE_REFINEMENT.md). Use Undo to reverse a committed voicing edit. Revert the branch to remove the extended native history.
