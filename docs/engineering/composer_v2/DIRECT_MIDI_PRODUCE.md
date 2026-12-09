# Direct MIDI Produce on macOS

This work starts at the reviewed PR #34 commit `07ec7e4a3f951d92640b99efc32de12037462506`. It keeps the existing V4 approval, revision checks, transactional receipts and editable MIDI clips.

## Creative provider

Local V4 defaults to `direct_midi` for both Compose and Produce. Produce records the provider in the plan before approval and uses that provider for each creative part. A local approval from before provider pinning requires a fresh plan. The dedicated Direct MIDI validation and retry path returns an explicit failed part when a draft cannot be written safely.

Set `COMPOSER_PROVIDER=llm` and restart the local services for the frozen notation comparison. That opt-in baseline preserves its historical selection and rules repair. Exact existing clip operations still use the deterministic MIDI tools. The staging and production defaults and experimental MIDI-LLM selection are unchanged.

The first comparison holds the approved Warm Window Lo-Fi plan and instrument palette constant. The original run is preserved locally. Detailed live generation and native listening results are recorded separately from regression tests.

## Song planning and development

The local Direct MIDI approval pins a versioned workflow, intended use, section geometry, harmonic timelines, instruments, and any selected reference clips. Background intent survives the main agent's handoff to Produce. The planner chooses the palette, register, groove, recurring theme, density and ending within the existing limits of 16 authored parts and 24 sections.

The main section establishes the groove and harmony. The dependency order starts with drums for rhythm-led music and chords for melodic or atmospheric arrangements. Later parts receive note events with pitch, position, duration, velocity, instrument and project offset. Exact copies keep the source note timing. Phrase variation gives Direct MIDI the actual source phrase and preserves its original clip. A resumed part can read a completed dependency back through the verified clip IDs.

Each production job can inspect up to 2,048 note events, with up to 512 per reference. Required dependencies and explicit reference clips take priority. Unavailable or truncated required material blocks that part. The symbolic report records coverage and omissions.

The arrangement evaluator checks the combined MIDI before placement. One optional model critique can revise a supporting part outside the core or a reuse source. The candidate must resolve the observed finding without adding a new one. Accompaniment keeps source rows, project tempo and key, and the global mix intact. Background balancing can trim competing roles by up to 6 dB per pass, using fresh, revision-bound stem measurements. [Goal implementation](../../../backend/ai_agent/ai_agent/graphs/goal/graph.py)
