# General MIDI production implementation

[Importer PR #17](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/17) is independently releasable at `a1408066079e6221a5991cf9a8b2a0daa6337a89`. [Pilot PR #18](https://github.com/siyam-mixroom/mixroom-ai-v4.3/pull/18) is the stack base at `9379823356bde9d64c549a8ddd8d4e6384f377bd`. GitHub reported successful existing CI for both drafts. The macOS pilot and full Flutter baseline are being reproduced locally.

| Priority | Branch | Depends on | Status and acceptance |
| --- | --- | --- | --- |
| 1. Real-time runtime | `siyam/midi-p1-realtime-runtime` | Pilot and performance contract | In development. Verify native playback, scheduling, export, clock discontinuities, voice lifetime and resource budgets. |
| 2. Editing and export | `siyam/midi-p2-performance-editing` | Runtime event contract | Pending. Verify stable clip bindings, source ownership, boundary state and independent export readback. |
| 3. Bank distribution | `siyam/midi-p3-bank-distribution` | Runtime bank lease | Pending. Verify installation and recovery. Distribution approval remains required for any bundled or hosted bank. |
| 4. Project safety | `siyam/midi-p4-project-safety` | Performance editing and logical bank identity | Pending. Verify save, restart, recovery, device-local copies and released-client compatibility. |
| 5. Verification and rollout | `siyam/midi-p5-verification-rollout` | Integrated reader, runtime and writer | Pending. Verify CI, target toolchains, default-off creation and preservation during rollback. |

## Shared contract

The archive owns the source arrangement ID and its ordered versioned event stream. Each source event keeps its track, port, channel and source tick. Its event identity is the ordinal within that immutable source revision. Editable notes retain their own IDs. Each clip binding identifies its arrangement, source track and channel, and supplies the note view sent to the native graph. Program and controller events on a source port and channel apply to each associated lane. A lane owns its note voices and Mixroom mix output independently.

The editor projects source ticks through the source tempo map or the project grid. It prepares a bounded immutable clip schedule from the current notes and source controls. The schedule uses an elapsed source clock. The native processor maps that clock to the graph transport and the clip's trim and tempo ratio. The native load request and engine generation bind schedule admission to the intended graph revision. Export checks the installed source before cloning an offline processor.

A verified bank is identified by its logical version and content digest. A native schedule keeps a lease on the decoded samples, with mutable voices and controllers owned by each processor. Graph publication and retirement use the existing JUCE routed-clip lifetime. The project revision owns the editable notes and archive together. Bank availability determines playback and leaves the saved revision readable.

## Release status

Development and verification begin with disposable local projects. The existing importer remains the compatible playback path. Approval requires the target-device matrix, a reviewed bank artifact, released-client writer compatibility and a measured stress run.
