# Private cloud-project downloads

Disabled-by-default delivery for one existing personal cloud Original published
by the internal owner upload protocol. This sibling does not change the public
`cloudflare/downloads-worker` or its installer bucket. The app has a separately
gated verified owner consumer. Delivery accepts verified Original/Frozen member kinds and current direct/link
authorization. The Worker manages no grants or membership; production routes and
entry switches remain disabled, and no deployment is included.

## Contract

| Worker interface | Required headers | Result |
| --- | --- | --- |
| POST `/v1/cloud-projects/groups/{group_id}/members/{project_id}/downloads` | `Authorization: Bearer …` | Current verified revision manifest and one-hour transfer token |
| GET/HEAD `/v1/cloud-projects/downloads/content` | App bearer plus `X-Mixroom-Download-Token` | Pinned bytes/metadata; optional one-byte range for GET |

Every request calls the Python backend's
`POST /v1/internal/cloud-project-downloads/authorize` over HTTPS with the app
bearer and a separate `X-Mixroom-Download-Gateway-Key`. Python validates the
current native session/account and transactional group/project/grant/receipt.
The transfer token identifies the retained publication; it never grants access.
Preparing groups allow only their owner; active direct Editor/Viewer fixtures
exercise reads without a recipient quota/paid-plan requirement.

The Worker contains no runtime dependencies, database, permission cache,
storage credentials or bucket binding. It fetches a backend-signed storage URL
valid for 60 seconds using only the signed If-Match/Range and identity encoding
headers. Backend/storage origins must be explicitly allowlisted. Redirects and
user-supplied upstream URLs are rejected; credentials never go to storage.
Authorization times out after ten seconds. Responses are private/no-store and
CDN/Worker authorization caching is bypassed.

Single closed, open-ended and suffix byte ranges are normalized by Python.
Malformed, unsatisfiable and multipart ranges return 416. If-Match mismatch
returns 412; If-Range mismatch returns the full pinned object. Upstream status,
ETag, length and range must match before delivery starts. A
[FixedLengthStream](https://developers.cloudflare.com/workers/runtime-apis/response/#set-the-content-length-header)
preserves length and fails incomplete/oversized streams without buffering or
restarting. Identity encoding preserves byte-range and integrity semantics.
After streaming begins, a failure terminates the transfer; it cannot become a
new JSON error or switch to another revision.

The consumer must validate the **full downloaded size and base64 MD5** before
associating a local bundle with its manifest revision. New publications leave
existing transfers pinned; new manifests select the latest revision. A stream
authorized before token expiry/revocation may finish, but every subsequent
GET/HEAD/resume reauthorizes. Published receipts/objects remain retained.

Errors use `{code, error}` for authentication, denied access, missing/deleted
content, publication not ready, expired/invalid transfer, failed precondition,
invalid range and retryable dependency failures. Logs contain only bounded
request IDs, status and outcome codes, never tokens, secrets, URLs or bodies.
See [OpenAPI](../../backend/app_api/openapi.yaml) for all three interfaces.

## Local verification

Use Node 24 LTS and the exact development versions in `package-lock.json`.
Wrangler/Miniflare are development-only; the Worker is plain JavaScript.

```bash
npm ci --ignore-scripts
npm test
npm run validate
```

`validate` is `wrangler deploy --dry-run`; it does not publish. Tests include
controlled backend/storage fixtures, credential isolation, range/precondition
behavior, redirect/timeouts, failed streams and the original installer contract.
Miniflare/workerd streams 256 MiB with bounded 64 KiB fixture chunks. Unit tests
use an explicit test-only FixedLengthStream shim under Node; runtime tests use
the real platform primitive. The combined journey skips unless DynamoDB Local
is configured; do not report that skip as a successful journey.

Start DynamoDB Local on loopback, install `backend/app_api/requirements.txt` in
a temporary Python environment, then from this directory run:

```bash
CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:8917 \
DOWNLOAD_TEST_PYTHON=/absolute/path/to/venv/bin/python npm test
```

The journey creates/deletes temporary DynamoDB tables and controlled storage
objects; it exercises internal upload, actual atomic publication, manifest,
Worker GET/HEAD, size/MD5 verification, a newer publication, pinned resume and
revocation. Synthetic credentials/HTTPS routing exist only in the harness.
These tests make no AWS/R2/Cloudflare deployment writes and do not validate
live provider/IAM behavior.

From the repository root, run the real Dart owner consumer against this runtime:

```bash
CLOUD_UPLOAD_DYNAMODB_ENDPOINT=http://127.0.0.1:8917 \
DOWNLOAD_TEST_PYTHON=/absolute/path/to/venv/bin/python \
DOWNLOAD_TEST_NODE=/absolute/path/to/node-24 \
flutter test test/owner_cloud_download_journey_test.dart
```

The test-only `app-fixture.js`/Python harness accepts valid .mixroom fixtures,
publishes through the actual internal transaction, maps controlled HTTPS origins
to loopback, and exercises the real Dart downloader/importer/open resolver.
Publication during transfer stays pinned; newer import reuses the cache;
disable/backend restore/re-enable retains records; revoked sessions deny another
request. Production code has no fixture controls or loopback bypass.

## Deployment order (separate work)

1. Deploy all accounting/publication-aware writers before preparing ledgers or
   using internal sessions. Existing receipts need a fresh internal publication
   to gain verified metadata. Keep the accounting rollback/reconciliation rules
   in [Build And Release](../../docs/engineering/build_release_process.md).
2. Deploy the backend handler with `CloudProjectAuthenticatedDownloadsEnabled`
   false. Its role permits only current project/auth/secret/published-object
   reads. Set `CloudProjectDownloadGatewayKeyParameterName` to a leading-slash
   SSM SecureString path. Auth SSM parameter paths must also begin with `/`, or
   use the configured Secrets Manager ARN. For R2 set
   `CloudProjectDownloadR2SecretArn` or `CloudProjectDownloadR2SecretParameterName`
   to a **dedicated read-only** bucket-scoped access key pair in JSON
   (`access_key_id`, `secret_access_key`). This overrides only the download
   function's existing adapter credential variables; its IAM cannot read the
   upload writer credential. S3 uses the handler's read-only role. Verify the
   R2 key's read-only scope live.
3. Store the same gateway secret using Cloudflare Secrets as
   `GATEWAY_SERVICE_KEY`; do not commit it. Use environment-specific settings for
   `AUTHORIZATION_URL` (including API stage if applicable), `BACKEND_ORIGIN` and
   JSON `STORAGE_ORIGINS`. Storage origins are exact resolved S3/R2 endpoint
   origins, not public installer URLs. Ensure captured routing agrees with the
   credential's actual provider/account/endpoint, then verify against both
   live providers before public activation. Keep the bucket private.
4. Deploy the private Worker separately. The checked-in configuration keeps
   `DOWNLOADS_ENABLED=false`, `workers_dev=false`, `preview_urls=false` and
   `routes=[]`. Public routes/DNS and preview URLs are not configured here.
5. Independently enable backend and Worker in a controlled environment, verify
   live conditional/range/version reads, secret/IAM configuration, large
   streaming, revocation and integrity. Disable either switch to stop new
   requests. Existing authorized streams may finish.
6. Public protocol exposure, shared-role app integration, released-app compatibility
   and sharing activation remain separate gates. Legacy downloads stay intact.

No `.dev.vars` file or service secret is checked in. Do not enable CDN cache
rules or compression transformations for this private path. Do not log the
authorization response, storage request or its signed URL.

Every later increment must retain the tested compatibility-aware foundation and
committed data during rollback. Follow the [cloud rollback runbook](../../docs/engineering/cloud_project_rollback.md).

Family manifests forward only the verified `member_kind` addition; unknown kinds
fail closed. Every content request still reauthorizes and pins its winning receipt.
The installer Worker and its public bucket configuration are unchanged.


PRO-214 workspace manifests forward only the verified workspace/organization ID
pair, boolean `workspace_can_write` ceiling and independent `can_manage_access`
capability. Malformed scoped authority or workspace link provenance fails closed.
Update the manifest whitelist on the existing Share gateway at
`https://cloud-project-downloads.mxr-downloads-prod.workers.dev` alongside the scoped
authorization backend before updated clients; an older whitelist strips those
required fields. This reuses the current Worker, configuration and download paths.
The existing Personal manifest and revision-pinned GET/HEAD/range protocol remain unchanged.
