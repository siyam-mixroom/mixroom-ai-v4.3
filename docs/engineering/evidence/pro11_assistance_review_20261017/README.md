# PRO-11 assistance foundation review — 2026-10-17

Reviewed the approved backend/client foundation against the contract, source,
existing auth/provider/usage implementations and accepted foundation evidence.
The foundation remains sound within the recorded fixture boundaries. One
demonstrated response-validation issue was corrected; no further substantive
issue was identified. No UI wiring, deployment or feature activation.

## Finding and correction

The existing Claude/Gemini adapters normalize text but discard their raw
completion markers. Consequently, a partial response ending at the token limit
could look complete to assistance, return HTTP 200 and finalize a prompt.
`truncation-before.json` reproduces this through each actual adapter and handler.

The correction is confined to assistance: small adapter subclasses validate the
raw completion marker before reusing existing normalization. Claude must finish
with `end_turn`; Gemini must supply one `STOP` candidate. Truncated, blocked,
paused, tool-dependent and missing-marker responses fail with HTTP 502, return no
suggestion and release the reservation. No continuation/retry is introduced.

These meanings follow the official [Claude stop-reason documentation](https://platform.claude.com/docs/en/build-with-claude/handling-stop-reasons)
and [Gemini FinishReason reference](https://ai.google.dev/api/generate-content#FinishReason).
The new regression runs the actual adapters against deterministic raw HTTP
responses, verifies successful Korean/Japanese text, and checks one attempt and
correct finalize/refund behavior for every outcome. Existing shared adapters,
normal chat/V3, permissions and usage implementation remain unchanged.

## Fresh verification

| Check | Result | Evidence |
| --- | --- | --- |
| AI/auth/usage/provider/routing backend regressions | 319 passed, including 20 assistance cases and 6 protected-resource checks | `backend.log`, `backend-exit.json`; same command as foundation `backend-command.json` |
| Assistance/model/service, anchor/split, comments, existing AI/auth client regressions | 138 passed across 7 suites; no skips/failures | `client-command.json`, `client.jsonl`, `client-exit.json` |
| Real Dart → handler → DynamoDB Local accounting | Passed | `integration-command.json`, `integration.log`, `integration-exit.json`, `integration-state.json` |
| Scoped Dart analysis | Exit 0, no diagnostics | `analysis-machine.log`, `analysis-exit.json`; same command as foundation |
| Documentation freshness | Passed against the feature's retained baseline | `docs-freshness.log` |
| Source closure, scope and whitespace | Passed | `source-checks.json`, `source-after.json`, `verification-summary.json`, `implementation.diff` |
| Owned fixtures | Bridge exited cleanly, temporary tables removed, both ports closed | `fixture-cleanup.json`, `verification-summary.json` |

Production changes in this review affect only
`backend/llm_proxy/src/handlers/api_comment_assistance.py`. Its backend regression
and relevant documentation were updated. The existing request builder, Dart
service, template, protected chat/V3/provider/usage implementations, editor,
timeline, comment UI/controller and cloud-comments configuration match the
previously tested source. The prior 1,504-client regression remains historical
evidence; this review freshly reran the 138 affected client cases.

The review also checked immutable message/root context, version-zero/imported and
deleted-root scenarios, actual source/split resolution, inaccessible targets,
caller-based entitlement and grant accounting, bounded text/requests/responses,
no tools/provider conversations, function-only disabled transport retries,
bearer refresh, account/session/opening/source cancellation, late-result discard,
private diagnostics and absence of persistence/execution hooks.

## Fixture boundaries

The accepted integration uses the production handler and real usage repository
with temporary DynamoDB Local tables. HTTP requests come from the actual Dart
service; authorizer claims and the provider response are deterministic fixtures.
It verifies team/Viewer/Editor caller allowances, education entitlement, quota
denial, failed-output/timeout refunds and private text-only results. The alternate
provider regression uses actual adapters with deterministic upstream responses.
No real provider, production account or deployed endpoint was used. Native UI,
live-provider and physical-device acceptance remain subsequent gates. Cloud
comments remain default-off.
