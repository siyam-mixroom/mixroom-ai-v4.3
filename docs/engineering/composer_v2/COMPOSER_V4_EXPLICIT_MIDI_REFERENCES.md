# Composer V4 explicit MIDI references

Import as AI reference stages an unsent draft with up to four MIDI parts. Each binding stores a project ID, clip ID, local fingerprint, range and read-only intent. Unspecified musical roles use the editor catalog facts. Timeline selection can change while the draft is open. Removing the clip, Undo, a source edit, a project switch or draft expiry requires removing or reattaching the reference before submitting.

The request carries the exact editor revision. The worker resolves the typed clip and range against that revision. It limits bound requests to one additive composition on a new track and supplies the composer with the specified reference notes. The common editor executor still checks the revision at application and records the existing transaction and receipt. Paths from MIDI import remain on the client. Existing project files keep their MIDI interchange format. Old requests without a binding use ordinary selection.

```sh
cd backend/ai_agent
uv run --locked --extra dev pytest -q tests/test_agent_graph.py -k typed_midi_reference
AI_AGENT_NATIVE_E2E=1 AI_AGENT_WS_STORAGE_TESTS=1 uv run --locked --extra dev pytest -s -q \
  'tests/test_ws_storage_integration.py::test_real_native_editor_gateway_worker_and_storage[midi_reference_compose]'
```

The macOS fixture uses a local disposable gateway and controlled Composer writer. It imports a real Standard MIDI File, submits through chat, verifies source protection and checks Undo. New UI and server support should ship together. Revert the branch to return to the original draft-and-selection behavior. Use Undo to reverse the generated clip and separately undo the original import.
