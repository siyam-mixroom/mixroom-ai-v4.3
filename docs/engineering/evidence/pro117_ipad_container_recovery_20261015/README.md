# iPad retained-container correction — 2026-10-15

Physical iPad testing reproduced unavailable Recent history, a shared-device recovery warning and blocked shared opening after installing the latest build. Read-only debug inspection confirmed that the current iOS data-container UUID differed from the UUID retained in Recent and the cache registry. The files remained in the updated app container; absolute-path validation rejected their old prefix.

The correction resolves only recognized iOS Documents/mixroom_projects paths against the current library, retaining their exact relative suffix. It rejects noncanonical/traversing paths, leaves desktop/Android paths unchanged, and preserves account, Owner, local/cloud identity, role reductions, revision, receipts and operation IDs. Existing validation still runs. The same decoder covers cache current/pending records, publication/family/Frozen intents and private-recovery markers. No cache clearing, reimport, cloud publication, permission change or data migration is used.

The Recent regression failed before wiring the correction and passed afterward. Seven focused suites passed 194 checks, including 11 new path/metadata regressions. Affected analysis reports no findings; whitespace checks pass. An initial command also named a nonexistent Frozen test file; its 194 executed cases passed but that command failed loading the extra filename. The corrected command omitted that filename and passed; Frozen behavior is covered in the family suite.

Private diagnostics and source checkpoint: /private/tmp/pro117-ipad-recovery-20261015. Raw registry/history copies and debug-service addresses are excluded from repository evidence. Physical-device reinstallation and read-only retained-metadata verification are recorded separately in checks.json. No deployment, live email send or remote Git change is involved.

## Physical iPad confirmation

The user confirmed: “Recent and opening work now.” This establishes user-observed recovery of Recent and shared opening on the corrected device build. It is separate from automated checks and does not establish prolonged stability or explain the earlier unexpected closure/debugger disconnect.
