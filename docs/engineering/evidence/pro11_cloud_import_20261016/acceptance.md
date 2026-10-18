# Owner historical cloud client import acceptance

- Select local history only after a fresh verified server import capability; ordinary Viewer/Editor/team/moderator access alone cannot authorize it.
- Accept independently created local discussions and existing local draft envelopes. Never inherit eligibility from downloaded device data; exclude managed caches and explicit legacy cloud downloads.
- Keep the original discussion and music bytes intact. Prepare bulk history off the UI isolate, preserve valid IDs and map legacy thread/message IDs deterministically with origins.
- Import one root/reply per durable operation, with one historical command queued at a time. Advance the member/source cursor atomically with acknowledgement; retry the same payload/ID after uncertain results and recover across restart/offline and another device.
- Keep full eligible history readable/exportable while waiting; hold replies/status actions until that thread finishes importing. Import authors/resolvers remain historical, separate from server importer/time.
- Preserve resolved state, redacted deleted messages and parent tombstones, non-ASCII text, audio/MIDI/timeline anchors and original context. Canonical newer state and deletions take precedence over stale history.
- Retain changed, malformed, unsupported, oversized, recovery-limited or unmappable source data for review; allow music/cloud history to open. Do not infer deletions from missing source input.
- Exclude drafts, queue/receipt metadata, credentials and historical photo URLs from requests/portable exports. Verify current and older-source bundles and independent copies.
- Run client regressions, existing real-DynamoDB contracts and an actual macOS owner local-to-cloud/offline/reopen journey alongside the existing shared-Viewer journey. Finish scoped analysis/docs/whitespace checks, ordinary debug build restoration and fixture cleanup. No deployment or flag enablement.
