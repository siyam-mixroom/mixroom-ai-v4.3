# Musical context specification

The DAW snapshot supplies the project revision, tempo, time signature and key. A missing or unrecognized key has `key_known=false`. C major is available as an internal rendering fallback, and explicit diatonic restrictions require a known key to be meaningful.

The builder reads at most three overlapping MIDI clips per part. It excludes the source clip because its full note evidence is obtained separately. It prefers complete inline notes and uses the existing `clip.notes` query when necessary. Larger windows and failed reads are marked bounded. It keeps compact summaries of each part's register, onsets, pitch-class distribution and first eight notes in the window. Source rewrites retain the complete source timing and velocity up to the command limit.

All positions use quarter-note beats. The target start is project-relative. A MIDI note start or harmonic span is clip-relative. A production section's explicit progression is validated, repeated when shorter than its target, and bounded at the end. Chord changes can occur inside a bar. For an existing project, coincident notes supporting an unambiguous complete triad can establish observed spans. Missing spans remain unmeasured. This recognition does not infer harmonic function for all music.

Independent sections generate in parallel. Within a section, stages prefer drums, bass, chords, melody, then independent pad, lead and arpeggio parts. The dependent writer receives compact staged parts in memory. The test with C followed by G/B inside one 4/4 bar verifies chord timing and dependent bass and melody context. [Implementation](../../../backend/ai_agent/ai_agent/composer/context.py) · [Production tests](../../../backend/ai_agent/tests/test_goal_graph.py)
