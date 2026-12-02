# Import a MIDI part as a V4 composition reference

With the V4 assistant configured, open **Import MIDI file**, select one part and choose **Import as AI reference**. Mixroom uses the existing local MIDI import, verifies the imported notes and selects the new clip. It opens the assistant with an editable prompt for one complementary instrument clip on a new track. Send the prompt when ready. The reference is the selected project clip at the time the request is sent.

The reference action appears when the assistant is idle and the chat draft is empty. The file import uses the same destination, tempo and source validation as the ordinary Import action and adds one Undo entry. The assistant gets the existing selected-clip context when you submit the prompt. The original file path and bytes stay local. Cancel leaves the editor unchanged.

## Verification

- The focused MIDI and import-dialog suites passed 11 tests, including explicit selection, single-part validation and the ordinary import options.
- `test_compose_selected_groove_and_unknown_reference` exercises V4 selected-reference composition and checks the source notes.
- The native macOS interchange fixture passed with a real JUCE piano clip. It verified the imported note, exact selected clip, editable unsent draft, one Undo entry and restoration of the original arrangement. It uses an unused loopback V4 endpoint.

```sh
flutter test --no-pub -d macos \
  --dart-define=AI_AGENT_MIDI_REFERENCE_QA=true \
  --dart-define=AI_AGENT_BASE_URL=ws://127.0.0.1:1/v1/ai/ws \
  --name 'import as AI reference stages the selected MIDI and sends nothing' \
  integration_test/midi_file_interchange_macos_test.dart
```
