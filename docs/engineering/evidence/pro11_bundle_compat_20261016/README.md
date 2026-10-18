# PRO-11 backward-compatible comments packaging — 2026-10-16

New `.mixroom` exports embed the portable discussion under optional
`meta.json.projectComments`. Bundle version 2, portable comments schema v1 and
public Dart signatures are unchanged. The ZIP no longer adds a root
`comments.json`, which existing readers reject. Local working sidecars, canonical
cloud stores, queues, music JSON and permissions retain their existing behavior.

## Implementation and preservation

The shared ZIP writer embeds the already validated portable document in its
existing worker isolate. Library/editor exports and legacy cloud uploads use that
same writer; Owner/Editor publication continues using its existing snapshot path.
This increment does not introduce canonical cloud discussion materialization.
Existing legacy clip-ID normalization stays conditional on shipping discussion.

Fresh imports accept either representation. Earlier root sidecars take precedence,
including when damaged; metadata cannot silently replace them. Otherwise a bounded
metadata read (8 MiB comments plus 64 KiB overhead) is decoded off the UI isolate
and materialized in import staging for the existing annotation importer. Independent
imports allocate discussion identities and retain historical attribution. Device
state, private drafts, credentials and outgoing operations are not adopted/exported.

Missing metadata/key means no annotations. Malformed, unsupported or oversized
input is retained through the existing unreadable-comments path while music can
import. Filesystem errors propagate. Source corruption blocks export rather than
silently producing a file without discussion. Existing ZIP size/path/duplicate/
symlink validation remains intact. In-place music updates preserve destination
discussion and private state, including when incoming older files omit comments.

Only two production files changed in this increment: the shared project manager
and comments portability helper. No UI layout/assets, music editor/timeline,
backend production/API/IAM, feature configuration or dependency changes.
See incremental diff (local artifact) and scope checks (local artifact).

## Results

| Check | Result | Evidence |
| --- | --- | --- |
| Broad client regression, 51 suites | 1,134 passed; 12 opt-in cases skipped in this command | command (local artifact), summary (local artifact), output (local artifact) |
| Focused portability cases in that run | All 22 passed, including 16 added cases | summary (local artifact) |
| Two unchanged older-source readers | Both passed rejection/control, import, save and export for new and legacy fixtures | provenance (local artifact), pre-comments (local artifact), release-source (local artifact) |
| Current producer and return reader | Both phases passed; original source files retained, current discussion restored, older exports readable | producer (local artifact), return checks (local artifact) |
| Real SDK/DynamoDB comments tests | All 128 passed, including three new retention/restriction checks | backend (local artifact) |
| Native macOS/JUCE workflows | All three passed, including new bundle import/reopen/playback | native (local artifact), capture (local artifact) |
| Focused implementation/test analysis | No issues | analysis (local artifact) |
| Shared project manager analysis | One unchanged inherited brace-style info, outside changed lines | manager analysis (local artifact), scope (local artifact) |
| Normal debug app restored | Successful, default comments cloud flag off | build (local artifact) |
| Whitespace, Python syntax and docs freshness | Passed | scope (local artifact), Python (local artifact), docs (local artifact) |

The broad run covers comments, timeline, bundles, copies, persistence, cloud cache,
Owner/Editor publication and Auto scheduling, sharing and downloads. Eleven
existing live-fixture publication/download journeys are opt-in and were not
repeated here; the twelfth skipped case is the compatibility driver executed
separately by the host runner. Prior broader backend/Worker/opt-in results and
known unrelated limits remain in the [preceding checkpoint](../pro11_full_checkpoint_20261016/README.md).

Focused new cases cover new/existing first offline comments without music-file
changes; absent metadata; root precedence; damaged root input; malformed/null/
future/oversized metadata; private-state exclusion; replies, resolution, tombstones,
MIDI anchor/context and non-ASCII text; destination retention and export failure
without source mutation. The before check (local artifact) reproduces the old output
layout against the new packaging requirements.

## Older readers and native boundary

The isolated host runner extracts actual source trees at:

- `34d9fd3d409128054f1d87e4d2ab00d7e965a917`, pre-comments 1.4.0+64.
- `6a22d97d71e1afdb01e77c15b1fc64afc97a3de7`, reconstructed release source 1.3.10+61.

Neither reader implementation is patched. Both reject an explicit root-sidecar
control and accept the metadata-based output. Each imports audio and MIDI tracks
from new and legacy fixtures, checks WAV bytes, edits tempo through its own saved
project path and exports through its original writer. The current reader then
checks the music edit, tracks/audio and preservation of an existing destination
discussion. Current-to-current import restores comments with matching clip targets
and independent discussion IDs. Temporary source trees and fixtures are removed.
Manager hashes and exact versions are recorded in provenance (local artifact).

The three backend additions exercise real legacy personal/workspace upload
completion against DynamoDB and prove the entire canonical comments table and
snapshot remain intact. The object provider is the existing in-memory contract
fixture; its legacy PUT has no checksum condition. A separate check proves comments
do not weaken grouped legacy upload/document-write restrictions. No backend
production correction was needed.

Native acceptance uses real editor/JUCE and isolated synthetic HTTP/DynamoDB
fixtures. The local journey now exports, imports and reopens its discussion,
checks source/music/WAV preservation and imported identities/context, then plays
through the native engine: transport advances from 2.2 to 3.070748 seconds with
75 additional audio callbacks and one admitted clip. The actual capture (local artifact)
was inspected. Existing shared reading and durable root/reply/recovery journeys
also pass. Bridge counters (local artifact): five GETs, nine POST attempts,
three threads, five messages, five receipts and unchanged source/sharing rows.

These are source-contract and current native tests with installed dependencies.
They do not establish execution of signed released apps, their login/DAW UI,
physical iPhone/iPad runtime or deployed multi-account/two-device compatibility.
Those remain explicit release gates. An older app's detached standalone export
may omit comments it cannot understand; original files and canonical cloud
discussion remain preserved, as agreed in the plan.

## Reproduction and completion

Use the configured Flutter SDK and a real-SDK Python environment. The standalone
compatibility runner requires no cloud services:

```sh
python3 tool/run_project_comments_bundle_compatibility_verification.py --flutter /path/to/flutter --evidence /path/to/evidence
flutter test --no-pub test/project_comments_portability_test.dart
```

The broad command (local artifact) records the complete argument list.
For backend/native regression testing, start fresh in-memory DynamoDB Local on
loopback port 49363, then the existing bridge on 49364:

```sh
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=backend/app_api/tests/integration CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:49363 python -m unittest -v test_project_comments_dynamodb test_project_comment_threads_dynamodb test_project_comment_changes_dynamodb test_project_comment_imports_dynamodb test_project_comment_lifecycle_dynamodb
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=backend/app_api/tests/integration CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:49363 python tool/test/project_comments_native_bridge.py
```

Run the recorded native command (local artifact), stop the bridge first for
fixture cleanup, then stop DynamoDB Local. Both isolated services were stopped
after this run, and the ordinary debug app was restored without test defines.
No deployment, activation or minimum-version change occurred. Final source and
artifact hashes are in results (local artifact). The next contained feature step
remains cloud resolve/reopen through the existing queue.
