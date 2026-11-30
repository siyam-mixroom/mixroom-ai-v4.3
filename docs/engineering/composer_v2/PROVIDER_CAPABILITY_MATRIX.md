# Provider capabilities

| Capability | Existing LLM with rules renderer | Deterministic rules | Local MIDI-LLM |
|---|---|---|---|
| New parts | Drums, bass, chords, pad, melody, lead, arpeggio | Same roles with deterministic generation | Short new bass, chord, drum, lead, melody and pad parts when a generated program maps to the advertised instrument |
| Shared harmony | Section timeline for chord and arp rendering. Line writers receive the timeline and evidence. | Explicit chord spans drive generation. Observed triads and drum/bass summaries provide bounded context. | Explicit harmony requests are ineligible. A generated candidate can receive symbolic findings. |
| Source rewriting | Reads a complete clip before writing a full replacement. Keeps section position, instrument and clip identity. | Pitch-preserving humanization and last-phrase variation on a complete source | Ineligible |
| Velocity | Renderer supplies velocity and explicit expression | Seeded expression or quantized output | Preserves MIDI-file velocity. The installed checkpoint pipeline produced a fixed source velocity in the measured smoke. |
| Concurrency | Existing model usage controls and production concurrency | In-process deterministic generation | One inference slot, loopback only, finite token and client time limits |
| Default | Enabled | Explicit provider or deterministic source operation | Experimental local flag and explicit program mapping |

`hybrid` can rank an existing LLM result, a local candidate and a deterministic candidate within the requested limit. A configured local default can fall back to the LLM when the experimental provider rejects a brief. Explicitly requesting `midi_llm` surfaces the local failure. Hosted LLM calls remain subject to the existing worker's budget.

Provider output carries a stable candidate ID, generation seed when available, project digest, context reference, track and note data, and provenance. The symbolic report accompanies the selected candidate's verified command result. An unselected candidate never has a DAW receipt.
