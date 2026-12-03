# Mixroom V4 API Gateway staging

The staging URL will be an AWS `wss://…execute-api.ap-northeast-2.amazonaws.com/staging` address. Internal Mixroom builds select it at build time. A valid, active token from the existing dev App API is required. Any such dev session can connect. The staging URL has no VPN/IP allowlist.

API Gateway authenticates connection requests with a Lambda authorizer. A VPC Lambda forwards signed connection events and message fragments to FastAPI on a private EC2 address. FastAPI binds the ordinary V4 hello to the authorized account and session, then uses the existing V4 gateway and run ledger. Frames travel back through the API Gateway connection management API. PostgreSQL with pgvector and Redis AOF stay private on the instance's encrypted 50 GB gp3 disk. Both workers and the gateway use the same immutable AMD64 image.

The template creates a dedicated IPv4/IPv6 VPC in Seoul. The host has private IPv4 for the bridge, outbound-only IPv6 for AWS and provider endpoints, and no Elastic IP. Session Manager provides host access. Service access uses a scoped instance role with read-only dev account/session lookups and access to the exact dev signing parameter. Data in transit uses TLS from the client to API Gateway and for AWS service and model calls. The Lambda-to-EC2 hop uses a private security group and authenticated, timestamped requests.

## Deployment status

The first deployment attempt stopped during CloudFormation creation under `siyam-dev`. AWS granted the EC2 dry run and denied `iam:CreateRole` for the staging host. Both S3 bucket policies failed on an explicit `s3:DeleteBucketPolicy` deny from their CloudFormation resource handler. The existing `MixroomCloudFormationDeployRole` has that same deny and lacks EC2 and instance-profile permissions.

The staging CloudFormation stack reached `ROLLBACK_FAILED`. No staging EC2 instance, EBS volume, or API Gateway endpoint was created. An empty staging ECR repository, two empty S3 buckets and a generated bridge secret remain from the attempt. A staging-scoped CloudFormation execution role or an authorized administrator session is required to recover the stack and deploy it. Grant access only to this staging stack and its resources. Verify the bucket policies and retained resources before retrying.

## Local verification

- The backend suite passed 511 tests and 13 subtests with disposable PostgreSQL and Redis. The 24 skips cover the provider smoke and native Flutter fixtures. The CI-scoped Pyright check passed with zero errors and warnings.
- Eight focused Flutter tests passed, covering the V4 session and the staging transport. The transport tests cover frame reassembly and elapsed time before command delivery.
- The AMD64 Compose fixture verified both workers, local TLS/WSS, maintenance fencing, migrations, offline seeding, backup and restore, and database and cache restart persistence. The API Gateway and VPC path needs a live staging smoke after the stack is recovered.

## Deployment sequence

1. Review `ops/ai-agent-staging/infrastructure.yaml` and create the staging stack or recover its retained resources in Seoul. Supply `mixroom-auth-accounts-dev` and `mixroom-auth-sessions-dev`, and an availability zone offering `t3.large`. Leave `LambdaCodeKey` empty until the bridge package is available in the private artifacts bucket.
2. Verify the dev App API policy and enable dual-stack on that dev API before egress testing. Its existing signing parameter is `/mixroom/dev/app-auth`. Verify from the instance and gateway container that Session Manager, ECR, S3, DynamoDB, the dev API, the staging WebSocket management API and OpenAI are reachable. The test needs only connection checks until there is a separate model budget.
3. Package the bridge Lambda as a zip containing `ai_agent/__init__.py`, `ai_agent/auth.py`, `ai_agent/bridge/__init__.py`, `ai_agent/bridge/apigw_wire.py`, and `ai_agent/bridge/apigw_lambda.py` at their normal package paths. Upload it to `bootstrap/<zip-sha256>.zip` in the private artifacts bucket. Set `LambdaCodeKey` to that key. Pin and publish the app, PostgreSQL 16/pgvector and Redis 7 AMD64 image digests in the staging ECR repository.
4. Supply separate staging Secrets Manager entries. The runtime JSON requires `POSTGRES_PASSWORD`, `APP_POSTGRES_PASSWORD`, and `OPENAI_API_KEY`. The smoke JSON requires `email` and `password` for a disposable, verified dev account. The stack generates a separate bridge signing secret. Provide the two secret ARNs as template parameters and use the corresponding stack output for the bridge ARN. Give the authorizer access only to the existing dev signing parameter and the two dev auth tables.
5. Transfer a checksummed source bundle to the private artifacts bucket. In an SSM session, run `sudo bash ops/ai-agent-staging/bootstrap.sh` from that bundle. Populate the root-owned `/etc/mixroom-ai-staging/host.env` using `backend/ai_agent/.env.staging.example`. Use ECR's dual-stack registry hostname `<account>.dkr-ecr.ap-northeast-2.on.aws` for host pulls.
6. Publish the verified application digest and its checksummed release bundle, then invoke the scoped staging SSM document. A protected GitHub `staging` environment and the immutable repository-specific OIDC trust enable the supplied workflow from `main`. The host fences new turns, drains live commands and approvals, backs up the database, runs migration and offline seeding, and starts the selected digest. It verifies database and Redis readiness and performs an authenticated WSS smoke before reopening admission.

First-pass developer build:

```sh
flutter run -d macos \
  --dart-define=APP_API_BASE_URL=https://txfafhhpq5.execute-api.ap-northeast-2.amazonaws.com/dev \
  --dart-define=AI_AGENT_BASE_URL="$STAGING_SOCKET_URL" \
  --dart-define=AI_AGENT_API_GATEWAY=true
```

## Acceptance and recovery

- Flutter and FastAPI keep the existing logical V4 protocol. The staging transport splits frames into bounded parts, verifies order and identity, and reconnects on a transport gap. Verify with large MIDI edits, lost fragments and a dropped connection after an edit. Receipt replay must never apply the edit twice.
- Test malformed, expired, revoked, and production tokens. Verify a developer can sign in, inspect a project and exercise authorization through reconnect. Model-backed music, approval and Undo require the approved test budget.
- Test backup and restore with `sudo /opt/mixroom-ai-staging/backup.sh` and `sudo /opt/mixroom-ai-staging/backup.sh --verify-restore 'postgres/TIMESTAMP-RELEASE.dump'`. Roll back with `sudo /opt/mixroom-ai-staging/rollback.sh` when the previous verified image is compatible with the live database revision. The scripts retain the data volumes.
- A single host is a staging failure domain. At 730 hours the EC2 instance and disk are approximately $80.48/month. API Gateway connection minutes, messages, Lambda, logging and backups are additional. Paid provider inference has its own approval.
