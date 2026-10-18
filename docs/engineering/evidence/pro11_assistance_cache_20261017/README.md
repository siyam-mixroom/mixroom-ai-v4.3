# PRO-11 private saved suggestions — 2026-10-17

Implemented bounded, device-only retention of the latest successful comment AI
suggestion per message and output language on `pro-11-project-comments`.
Follow-up conversation, Use suggestion/V3 application, translation, profiles,
ingestion and final release acceptance remain subsequent work.

## Implementation and boundaries

The narrow cache helper reuses `ProjectCommentsStore` for bounded reads,
off-isolate JSON decode/encode and atomic primary/recovery replacement. Each
cache has an empty portable document and a private versioned envelope. It lives
outside project directories, human annotation files, canonical journals and
member read snapshots, with a separate file-lock namespace. Capacity is 32
entries / 256 KiB, evicting oldest generated answers deterministically.

Local scope uses account/project/discussion. Cloud scope derives from the
existing verified reader binding and uses account/canonical identity/member.
Replacement and re-download retain this storage; personal-to-shared conversion
keeps the same canonical/member identity. Independent copies/imports and first
publication into a different discussion start separate caches. No private-history
migration or text-based identity matching is introduced.

Entries contain generated text, original request ID, generation time, source
IDs, output language and a matching hash. They contain no request/context body,
profile, credential, quota record, draft or queued operation. Sign-out cancels
runtime access/commits; the same authenticated account can read saved results in
a later session. Cache data grants no discussion or music permissions.

The new canonical persistence fingerprint includes selected/root text and
versions, original context/anchor, resolved target/facts, tempo/meter, supplied
revision and output language. It excludes only the current opening JSON digest
and saved/unsaved flag. The existing strict request-lifetime fingerprint and
provider/backend contracts remain unchanged. A cache hit is rebound to the
current validated request fingerprint and does not restore stale quota metadata.

On waveform tap, a valid saved answer renders without HTTP, bearer refresh or
prompt reservation. Missing data continues the existing explicit generation.
Stale/unreadable data displays Ask again; no new prompt is spent automatically.
An accepted answer starts one finite save with its own account/session guard and
immutable namespace, allowing it to finish after the view closes. Write failure
leaves the answer readable with a localized nonblocking notice. Malformed,
unsupported and recovery bytes are preserved; lookup may use a validated matching
recovery snapshot without repairing any file. No cache operation repairs human
discussion, drains queues, changes capabilities or blocks music publication.

The existing Figma waveform and chat layout are unchanged. The view adds only
localized stale/read/save status handling and the existing-style Ask again
label. Comments visibility/surface, selection, timeline tool, AI draft and both
comment composers retain their existing behavior.

## Demonstrated timing correction

`immediate-reopen-before.log` reproduces a real helper race: a save had been
accepted but was still preparing its first directory, so an immediate lookup
reported missing. Cache operations now use the existing file-operation queue to
order preparation with reads and commits. The lock key creates no file or new
service. Fresh helpers, concurrent saves and immediate reopening are covered.

Earlier focused runs also exposed an immutable-map fixture mistake; the source
mutation test now makes a mutable JSON copy. A new bundle privacy test initially
treated the exporter’s returned path as a File; that fixture type was corrected.
Neither finding required a production behavior change. Historical logs remain
separate from accepted final-source results.

## Verification coverage

- Cache tests cover fresh instances/later sessions, UTF-8 capacity and entry
  eviction, idempotent/concurrent writes, immediate reopen, semantic matching,
  source/root edits, acknowledgement versions, language/revision/target changes,
  account/discussion/copy isolation and cancelled reads. Personal/workspace/shared
  Viewer/Editor and Original/Frozen cases use actual verified reader fixtures.
- Corrupt, unsupported cache/document versions, physical/logical size limits,
  identity mismatch, invalid records, symlinks, recovery, failed rename and
  session changes preserve existing bytes and cannot write human discussion.
- View tests cover actual disk restoration offline, stale/unreadable storage,
  explicit regeneration, write/factory failures and delayed lookups after close,
  account/opening/source changes. Existing role/layout/lifetime tests remain.
- Production download/replacement/re-download/recovery scenarios now seed an
  actual saved answer before exercising their existing helpers and byte-level
  preservation assertions. New privacy coverage exports a real bundle and
  creates independent/restore copies, proving private output stays outside them.

## Native and separate-process acceptance

`native-command.json`, `native-source.json`, `native.log` and `native-exit.json`
record the final macOS journey. It uses an isolated temporary library, generated
WAV/MIDI, real JUCE playback, actual editor/waveform taps, Dart HTTP service,
production local handler and real usage repository with DynamoDB Local tables.
Authentication claims and OpenAI text output are deterministic fixtures;
external network access is blocked.

The journey verifies exact comment targeting despite another selected clip,
privacy, unchanged music/drafts, autosave, list/system Back, mode-off cancellation,
offline retry, then editor reopening and offline restoration of both root/reply
answers with zero additional requests. A source edit hides stale output until
explicit Ask again. Playback and native audio callbacks advance normally.

`cold-command.json`, `cold.log` and `cold-exit.json` record a second native app
launch using the first run’s retained synthetic files. The fresh process has new
controllers/services, networking forced offline and no memory result cache. The
actual waveform restores the saved edited-root answer with **zero AI requests**
and both comment drafts intact. The reuse define accepts only the named temporary
fixture root. This establishes a real process boundary, not just a new helper.

The final normal journey makes five client attempts and four provider calls; one
explicit offline attempt never reaches the handler. The cold launch adds none.
`native-accepted-provider-calls.json` excludes the earlier pre-ordering run and
records only bounded operational metadata: no tools/conversation, store false,
20-second provider deadline. A client cancellation does not promise a refund for
provider work already completed. No live OpenAI/production account/deployed
endpoint or physical device was used.

Native and component screenshots (local artifact) show restored/stale/error
states. Test-renderer CJK fallback limitations remain as recorded in the previous
UI increment; native screenshots include Korean source text. The supplied Figma
frames do not define a private result screen; existing app chat styling remains.

## Scope, compatibility and completion evidence

`source-before.json` retains the dirty-branch baseline; `implementation.diff`
is this increment, rather than a diff against the pre-comments HEAD. Protected
source hashes cover existing comment/journal/cloud readers, music publication,
normal AI service, backend handler/template, configuration and dependency files.
No public schema, bundle version, backend endpoint, migration, sync/background
service, deployment or cloud-comments activation was added. Existing older
project/bundle-reader compatibility remains unchanged; affected regressions cover
packaging/copy paths, while real released binaries/devices remain release gates.

Final results are in `verification-summary.json`, with exact client/native/build
commands, source hashes, analysis comparison and documentation/scope checks beside
this file. Owned fixtures are stopped bridge-first, temporary tables removed,
ports verified closed, and the ordinary debug build restored. Live OpenAI/
deployed-account and physical-device acceptance remain release gates.

| Final check | Result | Evidence |
| --- | --- | --- |
| Affected client regressions (73 suites) | 1,571 passed; 13 opt-in fixture skips; no failures | `client-command.json`, `client.jsonl`, `client-exit.json` |
| AI/auth/usage/provider/backend compatibility | 319 passed | `backend.log`, `backend-exit.json`; command matches the foundation record |
| Native editor journey | Passed, 4 provider calls / 5 client attempts | `native.log`, `native-exit.json`, `native-accepted-provider-calls.json` |
| Separate native app process, offline restoration | Passed, 0 AI requests | `cold-command.json`, `cold.log`, `cold-exit.json` |
| Scoped analysis | 0 errors / 0 added diagnostics; 192 existing editor diagnostics unchanged | `analysis-final.log`, `analysis-comparison.json` |
| Docs, protected scope and whitespace | Passed | `docs-freshness.log`, `source-checks.json` |
| Ordinary debug build / owned fixture cleanup | Passed | `debug-build-exit.json`, `fixture-cleanup.json` |

Final runtime source matches both the accepted client and native source snapshots.
