# Mixroom LLM Proxy (AWS)

This package is the minimal beta-safe backend for Mixroom chat. Its job is to:

- keep the provider API key off the client,
- require authenticated Mixroom users,
- own the production prompt/tool/model contract server-side.

## Current scope

- `POST /v1/llm/responses`
- `POST /v1/llm/v3/responses`
- Accepts either:
  - a Mixroom app payload (`conversation`, `user_text`, `project_snapshot`, etc.), or
  - a sanitized OpenAI-compatible payload during migration
- Validates the caller through API Gateway JWT auth backed by Cognito
- Builds a provider-neutral internal LLM request in Lambda
- Pins prompt/tool schema on the server path
- Forwards the request through a pluggable provider adapter using a server-side secret
- Returns an OpenAI Responses-compatible JSON body to the app

This is the beta target architecture. The app should send context only; Lambda owns the server prompt, tools, and default model.

The dedicated V3 route has three independently gated client contracts:

- `request_contract: "mixroom_v3_context_v1"` preserves the frozen server
  contract 3 prompt, tool schema, validation, and response envelope for already
  released applications.
- `request_contract: "mixroom_v3_context_v2"` selects the current server
  contract for updated applications, including the request-specific capability
  intersection.
- The legacy client-authored one-shot request remains temporarily available for
  released applications.

`AI_V3_ENABLED=false` disables the whole V3 route.
`AI_V3_SERVER_CONTRACT_ENABLED=false` disables both context-only versions.
When it is enabled, `AI_V3_SERVER_CONTRACT_V1_ENABLED` and
`AI_V3_SERVER_CONTRACT_V2_ENABLED` gate the two versions independently.
`AI_V3_LEGACY_CLIENT_CONTRACT_ENABLED=false` disables the transitional legacy
mode after released clients have migrated.

Safe rollout order:

1. Deploy the backend with the umbrella, V1, V2, and legacy flags enabled.
2. Verify a released V1 request and an updated V2 request against that backend.
3. Release the updated application that sends V2.
4. Keep V1 and legacy enabled until their installed client populations are
   intentionally retired.

The updated app does not fall back from V2 to V1. A fallback would hide rollout
mistakes and reintroduce the older contract behavior for new clients.

## AWS services

For beta, you do not need EC2.

Use:

- API Gateway HTTP API
- AWS Lambda
- Amazon Cognito User Pool
- AWS Systems Manager Parameter Store
- CloudWatch Logs

Optional later additions:

- AWS WAF for stricter abuse filtering
- Route 53 / CloudFront custom domain in front of the API

## Deploy (SAM)

```bash
cd backend/llm_proxy
sam build
sam deploy --guided
```

## Required parameters

- `CognitoUserPoolId`
- `CognitoAppClientId`
- `LlmProvider`
  Recommended values: `openai`, `gemini`, `claude`
- `OpenAiApiKeyParameterName`
- `AppAuthSecretParameterName`
- `EntitlementsTableName`

## Environment

- `LLM_PROVIDER`
- `LLM_API_KEY_PARAMETER_NAME`
- `LLM_API_KEY_SECRET_ARN`
- `LLM_MODEL`
- `LLM_TIMEOUT_SECONDS`
- `LLM_SECRET_CACHE_TTL_SECONDS`
- `ANTHROPIC_VERSION`
- `OPENAI_API_KEY_PARAMETER_NAME`
- `OPENAI_API_KEY_SECRET_ARN`
- `OPENAI_MODEL`
- `OPENAI_TIMEOUT_SECONDS`
- `OPENAI_SECRET_CACHE_TTL_SECONDS`
- `MAX_REQUEST_BYTES`
- `ALLOW_CLIENT_MODEL_OVERRIDE`
- `AI_USAGE_STATE_TABLE`
- `AI_USAGE_EVENTS_TABLE`
- `ENTITLEMENTS_TABLE`
- `LLM_MAX_OUTPUT_TOKENS`
- `LLM_UPSTREAM_NETWORK_RETRY_ATTEMPTS`
- `AI_V3_ENABLED`
- `AI_V3_SERVER_CONTRACT_ENABLED`
- `AI_V3_SERVER_CONTRACT_V1_ENABLED`
- `AI_V3_SERVER_CONTRACT_V2_ENABLED`
- `AI_V3_LEGACY_CLIENT_CONTRACT_ENABLED`
- `AI_V3_MODEL`
- `AI_V3_REASONING_EFFORT`

### V3 context-only request

The accepted top-level fields are deliberately closed: `request_contract`,
`original_request`, `conversation`, `core_context`, `plan_schema_version`,
`supported_command_types`, `resource_refs_enabled`, and optional `project_id`,
`prompt_trace_id`, and `analytics_context`. Unknown fields and client-provided
prompts, tools, provider input, model/reasoning controls, token limits, cache,
and storage controls are rejected before quota reservation.

The backend intersects `supported_command_types` with its canonical allowlist.
A client can reduce its executable surface but cannot add commands. Prompt and
tool snapshots for V2 live under `src/common/v3_contract_assets`; their approved
hashes are pinned in `tests/test_v3_server_contract.py`. Frozen V1 snapshots live
under `src/common/v3_contract_assets_v1` and are pinned separately by the
compatibility tests.

## Secrets

Store the active provider API key in an SSM Parameter Store `SecureString`.
`OpenAiApiKeySecretArn`, `LLM_API_KEY_SECRET_ARN`, and
`OPENAI_API_KEY_SECRET_ARN` are legacy fallback paths during migration.

Accepted secret formats:

1. Plain string secret:
```text
sk-...
```

2. JSON secret:
```json
{
  "LLM_API_KEY": "..."
}
```

Provider-specific JSON keys such as `OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `GOOGLE_API_KEY`, or other `*_API_KEY` names are also accepted.

## Rotation

No special provider-side configuration is required for key rotation.

Recommended flow:

1. Create a new API key for the active provider.
2. Update the SSM `SecureString` parameter value.
3. Wait for the Lambda secret cache TTL to expire, or redeploy/invalidate warm containers.
4. Verify the proxy works with the new key.
5. Revoke the old key.

By default, the Lambda refreshes the secret every 5 minutes via `LLM_SECRET_CACHE_TTL_SECONDS=300`.

## App configuration

Run the app with:

```bash
flutter run \
  --dart-define=LLM_PROXY_API_BASE_URL=https://YOUR_API_ID.execute-api.YOUR_REGION.amazonaws.com/YOUR_STAGE
```

Updated clients default to authenticated one-shot V3. Build with
`--dart-define=AI_V3_PRIMARY_ENABLED=false` to retain V1 as the visible route.
Direct V3 provider access remains debug-only.

To verify deployed auth behavior with a real native-auth account, run:

```bash
APP_API_BASE_URL=https://YOUR_APP_API \
LLM_PROXY_API_BASE_URL=https://YOUR_LLM_PROXY \
MIXROOM_TEST_EMAIL=test-user@example.com \
MIXROOM_TEST_PASSWORD=... \
python3 ../app_api/scripts/live_auth_smoke.py
```

That live smoke checks that refreshed sessions invalidate stale tokens and that `GET /v1/llm/limits` rejects stale or signed-out tokens while accepting the refreshed token.

Backend provider examples:

- `LLM_PROVIDER=openai` with `LLM_MODEL=gpt-4.1-mini`
- `LLM_PROVIDER=gemini` with `LLM_MODEL=gemini-2.5-flash`
- `LLM_PROVIDER=claude` with `LLM_MODEL=claude-sonnet-4-5`

Optional transitional fallback for local debug only:

```bash
flutter run \
  --dart-define=OPENAI_API_KEY=sk-... \
  --dart-define=OPENAI_MODEL=gpt-4.1-mini
```

Direct OpenAI fallback is disabled in release unless explicitly enabled with:

```bash
--dart-define=LLM_ALLOW_DIRECT_OPENAI_IN_RELEASE=true
```

## Notes

- API Gateway stage throttling is configured in the SAM template via
  `ApiThrottleBurstLimit` and `ApiThrottleRateLimit`.
- Optionally attach a regional WAF WebACL by passing `WebAclArn` at deploy time.
- Request-body limits are enforced in the Lambda handler.
- The proxy owns the server-side prompt/tool contract for structured Mixroom requests.
- The proxy normalizes structured requests before handing them to a provider adapter.
- The proxy allowlists/sanitizes raw OpenAI-compatible request fields only for transitional fallback.
- The app-facing response stays OpenAI Responses-compatible so provider swaps do not require Flutter changes.
- CloudWatch logging should be kept metadata-only; do not log full prompts or snapshots in production.
- Keeping this serverless code in the same monorepo is fine; deployment target and secret boundary matter more than repository layout.

## AI credits and rate limits

The LLM proxy now enforces AI usage server-side before the upstream provider call.

Single source of truth:

- `src/config/ai_limits.ts`

The file defines:

- per-tier limits (`daily_credits`, `monthly_tokens`)
- per-feature base costs
- the token-to-credit ratio

For the current app shape, all chatbar LLM requests should be billed as `ai_chat`.
Specific outcomes such as `mix_model_request`, `daw_assistant_actions`, or
`informational_response` are logged separately as resolved tools for analytics/debugging,
not treated as different preflight billable features.

### How charging works

1. The proxy resolves the user tier from the subscriptions entitlement table.
2. It normalizes the feature name and loads the limits from `src/config/ai_limits.ts`.
3. It applies a server-side `max_output_tokens` cap.
4. It reserves quota in DynamoDB using a conditional update before calling the provider.
5. When the provider returns, it computes the final credit charge:

```text
base_feature_cost + ceil(total_tokens / tokens_per_credit)
```

6. It adjusts the reserved counters to the final token/credit totals.
7. If the provider call fails, the reservation is released and credits are not deducted.

### Usage state storage

Because the current backend stack is AWS Lambda + DynamoDB, there is no SQL `users` table or migration layer here.

Per-user usage state is stored in the `AI_USAGE_STATE_TABLE` item keyed by `user_id` with these fields:

- `ai_credits_used_today`
- `ai_tokens_used_month`
- `ai_last_reset`
- `ai_tokens_month_reset`
- `subscription_tier`

Daily and monthly resets are applied lazily by the proxy when a user makes a request.

### Historical usage ledger

Every request attempt is logged to `AI_USAGE_EVENTS_TABLE`.

Each event stores:

- `id`
- `user_id`
- `project_id` (optional)
- `feature`
- `resolved_tool` (optional)
- `model`
- `prompt_tokens`
- `completion_tokens`
- `total_tokens`
- `credits_charged`
- `status`
- `error_code` (optional)
- `created_at`

This table is for analytics, support debugging, and reconciliation. It is not used to enforce limits.

### Adding or changing feature costs

Update `src/config/ai_limits.ts`.

If the client sends a new `ai_feature` name, also add a canonical alias in `src/common/ai_limits.py` if you need backward-compatible naming (for example `assistant_chat` -> `ai_chat`).


## Comment assistance foundation — PRO-11 (2026-10-17)

Deployed additively on 2026-10-17 after explicit live-acceptance authorization:
`POST /v1/llm/comment-assistance`. See the [live rollout and compatibility evidence](../../docs/engineering/evidence/pro11_live_acceptance_20261017/README.md).
`CommentAssistanceFunction` adds a small independent handler on the existing HTTP
API. Existing chat/V3 resource blocks remain byte-identical and their six
compatibility checks pass. The new function reuses authentication, configured
provider/model/secrets and account/organization usage policy. It has no
conversation-store permission and adds no table.

Schema `1` currently accepts only `task: "suggest"`. Requests carry a UUID
`request_id`, `source` (document/thread/message identity/version, text/language,
optional root, original anchor and sanitized `creation_context`),
`current_context` and `output_language` (`en`, `ko`, `ja`). Suggestions infer their
language from the selected source text, ignoring locale-derived language fields.
Translation still uses `output_language`. Shared cross-language
examples live in `test/fixtures/comment_assistance_v1.json` at repository root.
The complete UTF-8 request is limited to 128 KiB, each factual context to 32 KiB,
and each message/suggestion to 4,000 Unicode scalars / 16 KiB. Unknown fields,
client prompts/model/tool settings and invalid numbers are rejected. Context
identities are reference data, never authorization or cloud-fetch instructions.

The server supplies text-only instructions and performs one provider attempt,
with no tools or conversation ID and response storage disabled. The provider
budget is at most 20 seconds and shortened by the Lambda's two-second response
margin; configured output caps apply, with an assistance maximum of 2,048 tokens.
The dedicated function sets `LLM_UPSTREAM_NETWORK_RETRY_ATTEMPTS=1`, disabling
the shared adapter's default transport retry only for this route.
Successful replies echo schema/task/request ID and return `text` plus optional
existing `prompt_rate_limit` data. Errors use `{error: {code, message}}` and
appropriate HTTP status. No provider payload or comment/context text is logged.

Every generation uses the caller's existing `ai_chat` prompt allowance, including
organization entitlements and prompt grants. Reserve one prompt atomically,
finalize successful use, and release failed/invalid provider requests. An uncertain
finalization is retained as a reservation rather than also refunded. Client
cancellation cannot promise cancellation/refund of server work already completed.
No endpoint-specific retry or idempotency ledger is added.

Dart uses `CommentAssistanceRequest.capture`, an immutable source/context builder,
and `ProjectCommentAssistanceService`. Pass explicit location eligibility from the
current opening (for cloud members, `controller.canLocateThread(thread)`). The
builder reuses the existing source-span resolver and sends only the resolved
clip's facts. No match/ambiguity/inaccessible member gives `target.kind:
"unavailable"` with no unrelated current facts. `CommentAssistanceOperation`
requires an opening/source guard; use `request.matchesCurrent` and cancel on
navigation/disposal. Results are private in memory, with no music/comment/chat
writes. The standard proxy URL is used, never the V3 long path or direct provider.

The waveform UI, private assistance conversation persistence, V3 application and
translation remain subsequent increments. A missing/undeployed route becomes a
typed unavailable result. Local commenting remains independent of AI.
[Acceptance evidence](../../docs/engineering/evidence/pro11_assistance_foundation_20261017/README.md).

The foundation review adds assistance-only completion checks before Claude/Gemini
normalization: accept a natural completed turn, reject truncated/blocked/missing
completion markers, and release the failed reservation. Shared provider adapters
and existing chat/V3 behavior remain unchanged.
[Review and regression evidence](../../docs/engineering/evidence/pro11_assistance_review_20261017/README.md).

### Comment translation

`POST /v1/llm/comment-assistance` now also accepts schema 1 `task: translate`. Its
allowlisted source contains document/thread/message IDs, message version, original
text and optional original language; `output_language` is en/ko/ja. Translation
accepts no music snapshot, root discussion, client prompt, model override or tools.
The caller's existing AI entitlement and atomic prompt accounting apply exactly as
for suggestions, with a bounded text-only result and the same provider deadline.
Original comments remain authoritative; client translation caches are private.
