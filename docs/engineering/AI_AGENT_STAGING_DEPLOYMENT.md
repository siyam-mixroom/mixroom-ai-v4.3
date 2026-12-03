# Mixroom V4 EC2 staging

The stack uses one Ubuntu 24.04 x86-64 `t3.large` in Seoul. The encrypted 50 GB gp3 root volume holds the PostgreSQL, Redis and Caddy volumes. The intended endpoints are `https://ai-dev.mixroom.ai` and `wss://ai-dev.mixroom.ai/v1/ai/ws`. The hostname already resolves publicly. Confirm ownership and current use before changing the record.

## Authorization and prerequisites

AWS provisioning, DNS changes, a Lambda deployment, and paid model tests require separate authorization. Both local AWS CLI profiles returned an expired session during preparation. The AWS account, VPC, App API dev stage, tables, secret locations and DNS ownership still need read-only verification. The repository has a production App API SAM profile, which gives no evidence about a live dev stage.

After refreshing the authorized profile, inspect only metadata in Seoul:

```sh
export AWS_PROFILE=mixroom AWS_REGION=ap-northeast-2 AWS_PAGER=''
aws sts get-caller-identity
aws ec2 describe-vpcs --query 'Vpcs[].{Id:VpcId,CIDR:CidrBlock}'
aws ec2 describe-subnets --query 'Subnets[].{Id:SubnetId,VPC:VpcId,AZ:AvailabilityZone}'
aws ec2 describe-instances --query 'Reservations[].Instances[].{Id:InstanceId,State:State.Name,VPC:VpcId}'
aws apigateway get-rest-apis --query 'items[].{Id:id,Name:name}'
aws cloudformation describe-stacks --query 'Stacks[?contains(StackName, `app-api`)].StackName'
aws dynamodb list-tables --query 'TableNames[?contains(@, `auth-`) || contains(@, `entitlements-current`)]'
aws secretsmanager list-secrets --query 'SecretList[?contains(Name, `app-auth`) || contains(Name, `ai-staging`)].{Name:Name,ARN:ARN}'
aws ssm describe-parameters --parameter-filters Key=Name,Option=Contains,Values=app-auth --query 'Parameters[].{Name:Name,Type:Type}'
aws route53 list-hosted-zones-by-name --dns-name mixroom.ai. --max-items 2 --query 'HostedZones[].{Name:Name,Id:Id}'
```

Use `aws apigateway get-stages --rest-api-id ID` to identify the candidate API stage. Check its auth and entitlement integrations and project only relevant Lambda environment metadata:

```sh
aws lambda get-function-configuration --function-name "$DEV_AUTH_FUNCTION" \
  --query '{Name:FunctionName,Stage:Environment.Variables.ENVIRONMENT,Accounts:Environment.Variables.AUTH_ACCOUNTS_TABLE,Sessions:Environment.Variables.AUTH_SESSIONS_TABLE,Entitlements:Environment.Variables.ENTITLEMENTS_TABLE,SigningSecretArn:Environment.Variables.APP_AUTH_SECRET_ARN,SigningParameter:Environment.Variables.APP_AUTH_SECRET_PARAMETER_NAME,Issuer:Environment.Variables.APP_AUTH_ISSUER,Audience:Environment.Variables.APP_AUTH_AUDIENCE}'
```

Reuse a verified dev App API with independent account, session and entitlement tables. If only production exists, the optional [App API staging SAM template](../../backend/app_api/template.ai-staging.yaml) packages the existing email sign-up, email confirmation, password login, refresh, sign-out and entitlement handlers. It creates stage-specific tables and a regional REST API restricted to the tester network and EC2 Elastic IP. Social login, billing and cloud project routes are outside this fallback. Use a staging-only email service credential and verified sender for disposable signup. Initially set the gateway CIDR to an approved operator /32, then update it to the allocated EIP /32. Build and validate with `sam build --template-file backend/app_api/template.ai-staging.yaml` and `sam validate --lint --template-file backend/app_api/template.ai-staging.yaml`. Review a separate change set for the dev stack before execution.

## Infrastructure and secrets

1. Review a change set for [the CloudFormation template](../../ops/ai-agent-staging/infrastructure.yaml) in Seoul. Supply an approved public subnet, VPC, tester VPN egress CIDR, existing GitHub OIDC provider, dev table names, staging secret ARNs and alert email. The template creates an EC2 instance and security group, EIP, immutable ECR repository, two private versioned S3 buckets, scoped roles, SSM document, alarms and a tag-filtered budget. Use Session Manager. Only Caddy publishes ports. TCP/80 is public for ACME HTTP-01 and redirects. TCP/443 is restricted to the tester network. IMDSv2 requires token authentication and uses a hop limit of 2. [AWS IMDS behavior](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/instancedata-data-retrieval.html)
2. Use three Secrets Manager entries under `mixroom/ai-staging/`. The dev signing entry is the exact secret the App API Lambda uses. The gateway accepts the raw secret or the supported App API JSON aliases. If the existing dev signer uses SSM, have its owner synchronize the value securely or move that dev signer to the same Secrets Manager entry. The runtime entry is a JSON object with `POSTGRES_PASSWORD`, `APP_POSTGRES_PASSWORD`, and `OPENAI_API_KEY`. Generate separate URL-safe database passwords. The smoke entry contains `email` and `password` for a dedicated verified dev account. Use a non-free staging entitlement when testing the tier, so the free fallback cannot mask an outage. If a customer-managed key encrypts the secrets, scope decryption to that key and Secrets Manager and verify the key policy.
3. Open an SSM session on the designated instance. Verify SSM Agent is at least 3.3.2746.0. Transfer a trusted, checksummed copy of this commit through the artifact bucket's `bootstrap/` prefix using an authorized operator. Run `sudo bash ops/ai-agent-staging/bootstrap.sh` from the verified checkout. Populate `/etc/mixroom-ai-staging/host.env` as root with mode 0600 using [the example](../../backend/ai_agent/.env.staging.example). Pin Linux AMD64 images for Caddy 2, PostgreSQL 16 with pgvector, and Redis 7. The local fixture records reproducible digest selections. Set `APP_API_STAGE_APPROVED=yes` after verifying the isolated dev URL and its tables. The bootstrap loads runtime secrets into root-only tmpfs paths. Treat Docker socket access as root access. [AWS SSM document parameters](https://docs.aws.amazon.com/systems-manager/latest/userguide/documents-syntax-data-elements-parameters.html)
4. After DNS authorization, point the staging hostname directly to the EIP and audit preexisting IPv4, IPv6 and CNAME records. Caddy obtains a public certificate via HTTP-01, enforces tester IP restrictions independently and keeps HTTP access logs disabled. Its Docker bridge is blocked from IMDS. The gateway, workers and host share the instance profile. Its business-data scope is two read-only dev auth tables, the three staging secrets, release and backup prefixes, and the staging ECR repository. Separating host and application IAM credentials requires a different credential broker or hosting shape.
5. Create the GitHub Environment named `staging`. Limit it to `main` and require designated deployment approval with self-review disabled where supported by the repository plan. Enforce branch review of workflow and host code. Set `STAGING_ROLE_ARN`, `STAGING_ECR_REPOSITORY`, `STAGING_ARTIFACT_BUCKET` and `STAGING_INSTANCE_ID` from stack outputs. Where private-repository environments lack required reviewers, keep dispatch operator-controlled and resolve the approval gate before giving the OIDC role access. The role trust accepts only the repository's verified immutable owner and repository IDs, the staging environment, and the STS audience. [GitHub OIDC subject format](https://docs.github.com/en/actions/reference/security/oidc)

The provisioner needs staging-scoped CloudFormation, EC2, IAM, ECR, S3, SSM, SNS, CloudWatch and Budgets access. Restrict `iam:PassRole` to the staging role and intended service. Optional SAM provisioning also needs staging artifact upload, Lambda, API Gateway and DynamoDB permissions. The workflow role can publish to the staging repository and artifact prefix and invoke a fixed SSM document on the designated instance. Scope human Session Manager access to the instance. Use an authorized recovery operator for snapshots and point-in-time restore.

## Deploy and roll back

Dispatch **Mixroom V4 staging deploy** from merged `main` after the approved setup. The workflow runs backend tests, lint, type and contract checks. A job without AWS access builds and scans the AMD64 image, blocking on fixable High or Critical vulnerabilities. The protected deploy job verifies the scanned archive checksum, obtains OIDC credentials, publishes to ECR, records the digest, uploads a checksummed bundle and polls the scoped SSM command.

The host verifies the release and architecture, fences new WebSocket turns, and allows existing runs, approvals and receipts to finish, including through reconnect. It waits on PostgreSQL run and operation state and rechecks it after the gateway stops. Still-active work aborts the rollout. The deployment backs up PostgreSQL, migrates with Alembic, and seeds approved docs, profiles and patterns with lexical embeddings. Model roles resolve without inference. The gateway and two workers use one digest. Health and authenticated WSS through Caddy verify App API login, user identity, entitlements, malformed credentials and a revoked session. A successful deployment atomically records the current and previous verified commit, digest and schema revision in `/srv/mixroom-ai-staging/state/releases.json`.

```sh
sudo /opt/mixroom-ai-staging/rollback.sh
sudo cat /srv/mixroom-ai-staging/state/releases.json
sudo journalctl -u mixroom-ai-staging-status.service -n 30
```

Rollback uses the previous verified release and runs the same health and authentication checks. Automatic rollback requires its recorded database revision to match the live revision. If a migration changed the schema or recovery fails verification, turn admission stays fenced for an operator. Use a compatible forward fix to preserve post-backup edits, or restore into a fresh target and verify it before a separately approved cutover. Keep the original volumes and backups during recovery.

## Backups, monitoring and cost

The 03:30 Asia/Seoul backup timer writes a checksummed PostgreSQL archive to the encrypted, versioned S3 backup bucket. Current backups expire after 30 days. The restore command verifies S3's checksum and restores to a disposable scratch database.

```sh
sudo /opt/mixroom-ai-staging/backup.sh
sudo /opt/mixroom-ai-staging/backup.sh --verify-restore 'postgres/TIMESTAMP-COMMIT-DIGEST.dump'
sudo journalctl -u mixroom-ai-staging-backup.service -n 30
```

Redis keeps an EBS-backed AOF with `appendfsync always` and `noeviction`. The scheduled archives contain PostgreSQL. Whole-instance recovery including Redis and Caddy needs an approved encrypted EBS snapshot policy and restore exercise. Stop data writers after draining before taking a coordinated snapshot. Without a Redis snapshot, restore the PostgreSQL ledger and exercise replay and unsettled-receipt behavior before admitting users. The single EC2 instance is a single point of failure.

The status timer publishes disk and stack health every five minutes. Confirm the SNS subscription and activate the `MixroomEnvironment` AWS cost-allocation tag. Budget notifications require proper tagging and do not stop the instance. The T3 instance uses standard credits. Langfuse is optional and tracing is disabled in the supplied setup. Keep the provider key scoped to a separate staging project and approve a test budget before live inference.

At 730 hours per month, Seoul compute is USD 75.92 at USD 0.104/hour, 50 GB of gp3 is USD 4.56 at USD 0.0912/GB-month, and public IPv4 is USD 3.65 at USD 0.005/hour. The core is **about USD 84/month**. Add ECR storage, S3 backups and requests, monitoring, data transfer, optional App API usage, taxes and model usage. [AWS Seoul EC2 price list](https://pricing.us-east-1.amazonaws.com/offers/v1.0/aws/AmazonEC2/current/ap-northeast-2/index.csv) · [AWS public IPv4 pricing](https://aws.amazon.com/vpc/pricing/)

## Verification and tester acceptance

Run the Compose fixture from the repository root with Docker Compose 2.33 or later and AMD64 emulation where needed:

```sh
bash ops/ai-agent-staging/verify-local.sh
```

It uses disposable volumes, a fixture-only CA and local fixture credentials. It verifies Caddy WSS and hostname validation, invalid and expired JWT rejection, the drain fence on an existing socket, two healthy workers, migration and lexical indexing, PostgreSQL backup/restore and PostgreSQL/Redis restarts. In staging, the gateway accepts App API access tokens only. Both authentication lookups are strongly consistent and read-only. The active staging connection rechecks the session every 30 seconds under normal operation. App API entitlement failures fall back to the free tier after any valid five-minute cached result ages out.

### Local results on 2026-12-03

- Python 3.12 backend suite with PostgreSQL and two Redis containers. 507 passed, 24 skipped and 13 subtests passed. The existing replica promotion test exercised durable approval recovery and rejected stale run ownership. The skips require native Flutter or live provider credentials.
- Existing App API auth, native login, and entitlement tests. 49 passed and five subtests passed.
- Ruff, Pyright with zero errors or warnings, both infrastructure templates under `cfn-lint`, Actionlint and ShellCheck, the V4 contracts and client generator, and documentation, genre and pattern validation passed. Alembic upgraded disposable PostgreSQL to revision `0009`.
- The AMD64 production image ran as UID 10001. The disposable Compose fixture passed. Grype found no fixable High or Critical vulnerabilities under the release gate and reported lower-severity findings. The local WSS probe used a fixture CA and local credentials.
- The workflow, public certificate, DynamoDB calls, encrypted S3 upload, AWS SSM dispatch, actual dev login and digest rollback still require a live authorized staging environment. No AWS resources were changed and no provider inference was used.

After deployment, use a fresh test app profile on the approved network and a disposable local project. Explicit Flutter build arguments keep the test login and assistant pointed at staging.

```sh
flutter run -d macos \
  --dart-define=APP_API_BASE_URL="$DEV_APP_API_BASE_URL" \
  --dart-define=SUBSCRIPTION_API_BASE_URL="$DEV_APP_API_BASE_URL" \
  --dart-define=AI_AGENT_BASE_URL=wss://ai-dev.mixroom.ai/v1/ai/ws \
  --dart-define=LLM_PROXY_API_BASE_URL=http://127.0.0.1:1 \
  --dart-define=POSTHOG_API_KEY= --dart-define=SENTRY_DSN= \
  --dart-define=APP_ENABLE_PROJECT_SNAPSHOT_TELEMETRY=false
```

| Gate | Verification |
| --- | --- |
| Public TLS/WSS, allowlist, ECR/SSM, native dev login, DynamoDB and entitlement endpoint | Run the first authorized staging deployment. Verify access from the approved VPN and denial from another network. Exercise invalid, expired and revoked access tokens and compare quota with a known dev entitlement. Pending live setup. |
| Conversation, project inspection, BPM and MIDI | Use a disposable project. Ask for inspection, change the tempo and create a MIDI clip. Compare the operation receipt with the resulting edit. Requires approved model usage. |
| Song approval, Undo and MIDI reference | Request two minutes of background music, approve once, audition the result and undo. Import a MIDI reference and verify the produced material. The normal LLM Composer is enabled with experimental MIDI-LLM and whole-song refinement disabled. Requires approved model usage. |
| Recovery, backup and previous-image rollback | Use a disposable run to interrupt a worker, reconnect and confirm receipt deduplication. Exercise the encrypted bucket restore and compatible-schema rollback. Check that the previous verified digest and all volumes are present. Pending live setup. |
