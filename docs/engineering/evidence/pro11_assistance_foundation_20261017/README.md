# PRO-11 comment assistance foundation — 2026-10-17

Implemented the authenticated, private text-only suggestion path. This increment
does not wire the Figma waveform action or create an assistance conversation UI.
No deployment, migration or feature-flag activation was performed.

This is the original checkpoint. A subsequent [foundation review](../pro11_assistance_review_20261017/README.md)
adds an assistance-only Claude/Gemini completion check; its source snapshots and
accepted results supersede this checkpoint for the changed handler/tests.

## Source boundary

Branch: `pro-11-project-comments`; HEAD:
`34d9fd3d409128054f1d87e4d2ab00d7e965a917`. The branch already contained substantial
uncommitted PRO-11 work. `source-before.json` records the increment's baseline
and protected source hashes; `implementation.diff` records only this increment.

New production files:

- `backend/llm_proxy/src/common/comment_assistance.py`: strict bounded contract,
  allowlisted context and text-only response validation.
- `backend/llm_proxy/src/handlers/api_comment_assistance.py`: authenticated
  caller-based entitlement/usage, one bounded provider attempt and settlement.
- `lib/models/project_comment_assistance.dart`: immutable request/context and
  source fingerprint using the existing audio/MIDI/split resolver.
- `lib/helpers/project_comment_assistance_service.dart`: configured HTTPS proxy,
  bearer refresh, cancellation/lifetime guards and typed results/errors.

The existing SAM template gains one independent function/HTTP event and only the
existing required account, usage, entitlement and secret permissions. Its
`LLM_UPSTREAM_NETWORK_RETRY_ATTEMPTS=1` override disables the shared provider
adapter's default transport retry for assistance only. No new
table or conversation-store permission. Protected legacy chat/V3 resource blocks
and existing handlers remain unchanged. `protected-sources.json` confirms that
the editor, timeline, comment UI/controller, normal AI service and cloud-comments
configuration also remain unchanged. Cloud comments remain default-off.

## Recorded results

| Check | Result | Evidence |
| --- | --- | --- |
| Affected client regression | 1,504 passed; 13 opt-in skips; 69 suites; no failures | `client-command.json`, `client.jsonl`, `client-exit.json` |
| New request/service cases, included above | 40 passed | `test/project_comment_assistance_test.dart`, `test/project_comment_assistance_service_test.dart` |
| Affected backend AI/auth/usage/provider/routing | 318 passed | `backend-command.json`, `backend.log` |
| New backend cases, included above | 19 passed | `backend-focused.log` |
| Protected legacy/V3 resource compatibility, included above | 6 passed | `protected-routes.log` |
| Real Dart → handler → atomic DynamoDB accounting | 1 passed separately | `integration-command.json`, `integration.log`, `integration-exit.json`, `integration-state.json` |
| Scoped Dart analysis | Exit 0; no diagnostics | `analysis-command.json`, `analysis-machine.log`, `analysis-exit.json` |
| Documentation freshness | Passed for this increment's paths | `changed-files.txt`, `docs-freshness.log` |
| Source closure, scope and whitespace | Passed | `verification-summary.json`, `protected-sources.json` |

The 13 skips are fixture-dependent integration/native journeys; the new
assistance integration case was explicitly run separately with its fixture.
`client-source.json`, `backend-source.json` and `integration-source.json` match
the source at this checkpoint. The linked review records subsequent changes.

## Coverage

- Local/imported/version-zero messages, resolved threads, replies under deleted
  roots, rejected deleted selections, English/Korean/Japanese and locale fallback.
- Audio/MIDI/timeline/split anchors; unrelated selected clips, deleted/trimmed or
  ambiguous targets and inaccessible cloud-member locations. Historical context
  remains separate from current facts; no selected-clip fallback.
- Private-field exclusion, immutable capture, bounded MIDI context, malformed and
  oversized requests/responses, unsupported schema/task, unknown provider/tool
  settings, invalid numbers/Unicode and instruction-like comment text.
- Caller-based personal/team/Viewer/Editor allowance, education entitlement,
  prompt grants, quota denial, success settlement, failed/invalid output refund
  and conservative handling of uncertain settlement.
- Tool-call/refusal/incomplete/empty output, provider failures/deadlines and no
  automatic generation retry. A real-adapter transport-failure test verifies
  exactly one upstream HTTP attempt and no retry sleep. Returned text has no
  execution path.
- Bearer refresh, missing/insecure endpoint, redirects, bounded response reads,
  offline failure, timeout, cancellation, logout/account/session/opening/source
  changes and discarded late results. Controller/composer state and seeded
  project, comments and journal bytes remain unchanged.

## Actual integration and fixture limits

`tool/test/comment_assistance_bridge.py` runs the production handler and real
`AiUsageRepository` with temporary DynamoDB Local usage/event/collaboration
tables. The Dart service makes real loopback HTTP requests. The fixture supplies
synthetic native-authorizer claims and a deterministic provider adapter; existing
auth/provider regression suites cover those production boundaries separately.
No real AI provider, deployed endpoint, actual cloud project access grant or
production account was used. Project identities in this endpoint are supplied
reference data and never authorize or fetch a discussion.

The accepted journey verifies five successful callers (owner, shared Viewer,
shared Editor, team member and education student), free versus education limits,
an exhausted caller blocked before generation, tool-call rejection and timeout
refunds. Seven provider calls use no tools/conversation ID and `store: false`.
The owner retains exactly one successful prompt after two failed generations.
Usage diagnostics contain operational metadata without comment/context bodies.

Start DynamoDB Local on `127.0.0.1:49363`, then the bridge on `127.0.0.1:49366`
in a fresh real-boto3 interpreter. Run the exact integration command recorded in
`integration-command.json` with `PRO11_ASSISTANCE_URL` set. Stop the bridge before
DynamoDB for temporary-table cleanup. Both owned fixture processes were stopped
after the final accepted run; both ports are closed.

This increment changes no UI/native/audio implementation, bundle packaging,
project persistence or shared-discussion writes. Native Figma/temporary-view
acceptance, live-provider/deployed-account checks and physical-device acceptance
remain subsequent gates. The next increment is the waveform action and temporary
private assistance view; suggestion application, translation, profiles and
ingestion remain separate.
