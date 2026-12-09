# Direct MIDI Produce on macOS

This work starts at the reviewed PR #34 commit `07ec7e4a3f951d92640b99efc32de12037462506`. It keeps the existing V4 approval, revision checks, transactional receipts and editable MIDI clips.

## Creative provider

Local V4 defaults to `direct_midi` for both Compose and Produce. Produce records the provider in the plan before approval and uses that provider for each creative part. A local approval from before provider pinning requires a fresh plan. The dedicated Direct MIDI validation and retry path returns an explicit failed part when a draft cannot be written safely.

Set `COMPOSER_PROVIDER=llm` and restart the local services for the frozen notation comparison. That opt-in baseline preserves its historical selection and rules repair. Exact existing clip operations still use the deterministic MIDI tools. The staging and production defaults and experimental MIDI-LLM selection are unchanged.

The first comparison holds the approved Warm Window Lo-Fi plan and instrument palette constant. The original run is preserved locally. Detailed live generation and native listening results are recorded separately from regression tests.
