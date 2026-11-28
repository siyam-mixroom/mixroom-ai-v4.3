# Composer V2 architecture

The existing V4 agent calls Compose for one part and Produce for a bounded song plan. Composer builds a validated brief, reads a bounded window of related MIDI, selects an eligible provider, and ranks validated candidates in memory. The selected result becomes existing `midi.create_clip` or `midi.replace_notes` commands. Flutter and JUCE execute them through the revision-checked transaction, then the primary agent reads the receipt. The existing V4 conversation, LangGraph checkpointer, approval ledger, worker lease, journal, and Undo path cover these commands.

```mermaid
flowchart LR
    Agent[Primary agent] --> Brief[Brief and project context]
    Brief --> Provider[LLM, rules, or loopback MIDI-LLM]
    Provider --> Candidate[Typed candidate]
    Candidate --> Check[Hard checks and symbolic findings]
    Check --> Select[Select one candidate]
    Select --> DAW[Verified native DAW transaction]
    DAW --> Agent
```

No working project file is edited by Composer. Generation and up to two targeted symbolic refinements happen before the transaction. A source edit requires the complete clip and a playable replacement within advertised limits. Insertion on an existing row can split at a beat boundary that preserves held notes. With an embedded new-row destination, each long phrase receives a numbered row because V4 does not expose a same-batch row reference. A phrase with no safe break is refused.

Produce keeps the approved section harmony and writes independent sections in parallel. Inside each section the groove precedes bass, chords, melody and remaining parts. Dependent writers get summaries of earlier candidates before any of those parts are inserted. The subsequent DAW waves verify their latest digest and respect steering.

The paid LLM remains the default provider. The experimental MIDI-LLM adapter keeps one warm local model in its existing Python environment. The gateway and normal workers carry only typed requests and small MIDI results. [Provider capabilities](PROVIDER_CAPABILITY_MATRIX.md) · [Context semantics](MUSICAL_CONTEXT_SPEC.md) · [Verification](TEST_REPORT.md)
