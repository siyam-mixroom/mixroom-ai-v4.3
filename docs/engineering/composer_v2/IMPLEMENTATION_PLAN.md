# Composer V2 implementation plan

Base `05af383f` is the unified agent merge. Work is isolated on `siyam/composer-v2`. The existing app, model checkout, and original workspace edits are outside this worktree.

| Milestone | Work and gate |
|---|---|
| A · Foundation | Preserve clip identity and require complete source notes. Validate brief, generated notation, MIDI and the final command shape. Exercise malformed input and advertised limits with deterministic fixtures. |
| B · Shared context | Preserve explicit section harmony and bound actual overlapping MIDI reads. Pass groove, harmony and part relationships to dependent parts, then verify the generated pitches and timings in cross-track fixtures. |
| C · Local inference | Reuse the installed MIDI-LLM runtime. Parse actual output channels, programs, notes and metadata. Gate application on instrument mapping and hard checks. Verify an isolated native insertion and Undo. |
| D · Performance | Add strict notation, voice leading, seeded expression and controlled phrase variation with explicit bounds. Verify with deterministic fixtures and MIDI readback. |
| E · Evaluation | Distinguish hard validation from contextual findings. Compare up to three candidates without inserting alternatives. Benchmark repeatable briefs and prepare blinded listening assets. |
| F · Integration | Use the existing compose/produce entry points and revision-checked bridge. Verify a direct turn, dependent production parts and stopped or stale generation. |
| G · Audio and refinement | Use verified JUCE renders. Refine inside controlled bounds in memory or on isolated project copies. Record unavailable measurements and human listening separately. |

Every milestone records observed evidence in the [test report](TEST_REPORT.md) and [final implementation report](FINAL_IMPLEMENTATION_REPORT.md). The existing LLM Composer remains the default until replacement behavior has been verified. The work uses local inference and scripted tests.
