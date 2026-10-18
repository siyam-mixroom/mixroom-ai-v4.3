# PRO-11 — preserve comments through cloud cache replacement

Date: 2026-10-16. Branch/source: `source-version.json`.

This increment adds integrated tests and documentation only. Existing music/cache
and comments production code passed unchanged. No endpoint, wire/file format,
public API, schema, migration, feature activation, deployment or UI change.

## Results

| Check | Result | Evidence |
| --- | --- | --- |
| New cross-layer replacement suite | **21 passed** | `focused.log`, included in complete client run |
| Complete affected client run | **1,293 passed**, 12 existing opt-in skips, no failures, 55 suites | `client-command.json`, `client-summary.json`, `client.jsonl` |
| Real DynamoDB Local comments/import/lifecycle and Owner/Editor/sharing | **160 passed** | `backend-command.json`, `backend-exit.json`, `backend.log` |
| Complete native macOS journey | **Passed**, completion marker and zero exit; 3 actual publications/PUTs, 18 durable comment receipts | `native-command.json`, `native-exit.json`, `native.log`, `native-fixture-final.json` |
| Changed test/native analysis | Clean | `analysis-tests.log` |
| Affected helpers and tests analysis | No errors/warnings; one unchanged existing style info at `project_manager.dart:571` | `analysis.log` |
| Branch documentation freshness | Passed; scoped broad-watch applicability assessed below | `docs-freshness.log`, `docs-freshness-scope.log`, `documentation-applicability.json` |
| Ordinary debug app | Rebuilt without acceptance defines | `restore-debug-build.log` |
| Scope, source, whitespace and fixture cleanup | Recorded | `source-before.json`, `source-after.json`, `source-verification.json`, `final-verification.json` |

The 12 opt-in client journeys remain skipped by their existing gates, including
the standalone older-source compatibility entrypoint. This increment does not
claim those ran. The prior unchanged older-source reader evidence remains at
[publication bundles](../pro11_publication_bundles_20261016/README.md); packaging
and all production import/export sources are unchanged in this increment.

## Covered behavior

`test/project_comments_cloud_replacement_test.dart` uses the real service,
checksum-validating downloader, verified cache/import/update and recovery helpers.
Only HTTP/authentication and platform paths are controlled fixtures. Verified
Owner/Viewer/Editor downloads and the existing legacy personal/workspace helper
sequence are separate routes. The legacy route deliberately does not use grouped
sharing; its library metadata association is represented at the helper boundary,
not claimed as an exercised library-button UI journey.

The fixture reads server-shaped discussion containing replies, resolution,
tombstones, Korean text and audio/MIDI/timeline anchors. It queues real create,
reply, edit, delete and reopen requests through the existing outbox and saves both
private composers. Delivery is then stopped without modifying durable retry data.
Byte comparisons include canonical view/journal/recovery files and working
`comments.json`, `.recovery` and `.tmp` files. Actual newer music, fresh-directory
re-download and concurrent opens preserve account/canonical/member identity,
immutable operation IDs/payloads, attempts, deadlines, drafts and original context.
They issue no incoming comment read or queued write. A separately held HTTP
acknowledgement is neither cancelled nor reset by replacement and folds once.

Incoming metadata, legacy root sidecars, missing, damaged and unsupported input
cannot replace canonical history, revive tombstones or make downloaded history
eligible for import. Existing fresh standalone import and historical fingerprint
rules remain covered by the affected portability/import/bundle regressions.

Recovery includes precommit failure, pre/postcommit asset-swap interruption,
interrupted final JSON rename, committed update awaiting registry recovery,
restart/open, changed account/session/project association and dirty Editor music
conflicts. Existing private music-draft recovery stays separate from canonical
comments. Editor-to-Viewer downgrade retains commenting when read access remains;
revoked verified opening and fresh authenticated reads grant no new capabilities.
Cached capabilities remain offline UI hints; backend authorization governs writes.

## Native acceptance and boundaries

The existing complete native journey still covers shared Viewer CRUD/status,
lost receipts, private drafts, portable copies/exports, historical import and real
first/canonical publication with lost completion recovery and offline bootstrap.
Its new tail posts offline on an actually published Owner project, flushes both
composers, closes the editor and runs a newer checksum-valid cloud music bundle
through `CloudProjectService` → `AuthenticatedCloudDownloader` →
`VerifiedCloudProjectCache` → in-place bundle update. The journal remains identical
and music revision/audio advance without comment GET/POST calls during replacement.
Offline reopening retains the complete readable discussion, pending text/context
and both drafts. Explicit retry and a second retry leave exactly one new receipt;
a second reopen retains three threads and native transport advances during playback.

The added music gateway is a disposable loopback `HttpServer` serving a synthetic
manifest and valid bundle bytes. Required bearer/transfer, size, ETag, revision,
`X-Mixroom-Content-MD5` and checksum validation remain in the production downloader.
The transport maps only synthetic HTTPS test hosts to loopback. The gateway does
not simulate a deployed backend music publication; the earlier publication requests
and all comment requests use real local handlers/DynamoDB/object-store fixtures.
No real accounts, user library, deployed services or feature flags are changed.
Screenshots `native-cloud-replacement-offline.png` and
`native-cloud-replacement-reopened.png` were visually inspected; no layout change.

The initial native attempt supplied `Content-MD5` instead of the downloader's
required `X-Mixroom-Content-MD5`. Production correctly rejected the fixture with
`INTEGRITY_FAILED`. Only the test header was corrected, then the complete native
journey passed on fresh fixture data. The initial log/counters are retained in
`native-attempt-1*`; no production workaround was added.

## Documentation and completion boundary

The grand plan's stale incoming-sidecar merge wording is corrected: downloaded
annotations never merge into the canonical cache. Architecture, file-model and
testing notes now describe the verified existing boundaries. The scoped manifest
also watches every native test for six setup/audio/auth/release/rollback/compatibility
docs; their actual triggers did not change. `documentation-applicability.json`
records why those existing documents still apply, avoiding unrelated edits.

Version restoration, new same-family Frozen integration, moderation, AI,
translation, profiles and ingestion remain later increments. Actual released-binary,
physical-device and deployed multi-account acceptance remain release gates. Cloud
comments remain default-off. Owned fixture ports are stopped and the ordinary
macOS debug build is restored.
