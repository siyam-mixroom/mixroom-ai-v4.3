#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

readonly root=/srv/mixroom-ai-staging
readonly config=/etc/mixroom-ai-staging
readonly state="$root/state"
export STAGING_CONFIG=/run/mixroom-ai-staging STAGING_CONTROL="$root/control"
export STAGING_POSTGRES_INIT="$config/postgres-init.sql"
export AWS_PAGER="" AWS_RETRY_MODE=standard AWS_MAX_ATTEMPTS=4
export AWS_CA_BUNDLE=/etc/ssl/certs/ca-certificates.crt

fail() { printf '%s\n' "$*" >&2; exit 1; }

load_host() {
    local key value
    [[ $EUID = 0 ]] || fail "Run staging operations as root on the designated instance"
    [[ -f "$config/host.env" && ! -L "$config/host.env" ]] || fail "Missing staging host.env"
    [[ $(stat -c '%u:%a' "$config/host.env") = 0:600 ]] || fail "host.env must be root:0600"
    while IFS='=' read -r key value || [[ -n "$key" ]]; do
        case $key in
            ''|'#'*) continue ;;
            AWS_REGION|STAGING_DOMAIN|TESTER_CIDRS|ACME_EMAIL|ECR_REPOSITORY|ARTIFACT_BUCKET|BACKUP_BUCKET|RUNTIME_SECRET_ARN|APP_AUTH_SECRET_ARN|SMOKE_SECRET_ARN|POSTGRES_IMAGE|REDIS_IMAGE|CADDY_IMAGE|APP_API_STAGE_APPROVED|AUTH_ACCOUNTS_TABLE|AUTH_SESSIONS_TABLE|APP_API_BASE_URL|APP_AUTH_ISSUER|APP_AUTH_AUDIENCE|AGENT_BUDGET_USD|AGENT_TOKEN_BUDGET)
                printf -v "$key" '%s' "$value"
                export "$key"
                ;;
            *) fail "Unexpected key in host.env" ;;
        esac
    done < "$config/host.env"

    [[ ${AWS_REGION:-} = ap-northeast-2 && ${STAGING_DOMAIN:-} = ai-dev.mixroom.ai ]] || fail "Invalid staging region or hostname"
    [[ ${APP_API_STAGE_APPROVED:-} = yes ]] || fail "Verify the isolated App API first"
    [[ ${ECR_REPOSITORY:-} =~ ^[0-9]{12}\.dkr\.ecr\.ap-northeast-2\.amazonaws\.com/mixroom-ai-agent-staging$ ]] || fail "Use the staging ECR repository"
    [[ ${ARTIFACT_BUCKET:-} =~ ^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$ && ${BACKUP_BUCKET:-} =~ ^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$ && $ARTIFACT_BUCKET != "$BACKUP_BUCKET" ]] || fail "Set the separate staging buckets"
    local secret
    for secret in "${RUNTIME_SECRET_ARN:-}" "${APP_AUTH_SECRET_ARN:-}" "${SMOKE_SECRET_ARN:-}"; do
        [[ $secret =~ ^arn:aws:secretsmanager:ap-northeast-2:[0-9]{12}:secret:mixroom/ai-staging/[A-Za-z0-9/_+=.@-]+$ ]] || fail "Use approved staging secret ARNs"
    done
    [[ $RUNTIME_SECRET_ARN != "$SMOKE_SECRET_ARN" && $RUNTIME_SECRET_ARN != "$APP_AUTH_SECRET_ARN" && $SMOKE_SECRET_ARN != "$APP_AUTH_SECRET_ARN" ]] || fail "Use a separate smoke credential"
    [[ $POSTGRES_IMAGE =~ ^(docker\.io/)?pgvector/pgvector@sha256:[a-f0-9]{64}$ &&
       $REDIS_IMAGE =~ ^(docker\.io/library/)?redis@sha256:[a-f0-9]{64}$ &&
       $CADDY_IMAGE =~ ^(docker\.io/library/)?caddy@sha256:[a-f0-9]{64}$ ]] || fail "Pin all infrastructure images by digest"
    python3 - <<'PY'
import ipaddress
import os
import re
from urllib.parse import urlsplit

try:
    values = os.environ
    cidrs = values["TESTER_CIDRS"].split()
    nets = [ipaddress.IPv4Network(cidr) for cidr in cidrs]
    if not nets or any(net.prefixlen < 24 for net in nets):
        raise ValueError
    url = urlsplit(values["APP_API_BASE_URL"])
    if (url.scheme != "https" or not url.hostname or url.netloc != url.hostname
            or url.query or url.fragment or url.hostname in {
                "api.mixroom.ai", "mixroom.ai", "www.mixroom.ai",
                "guepfr96ah.execute-api.ap-northeast-2.amazonaws.com",
            } or url.path.strip("/").lower() in {"prod", "production"}
            or not re.fullmatch(r"(?:/[A-Za-z0-9_-]+)?/?", url.path)):
        raise ValueError
    if not re.fullmatch(r"[^\s@{}]+@[^\s@{}]+\.[^\s@{}]+", values["ACME_EMAIL"]):
        raise ValueError
    for key in ("AUTH_ACCOUNTS_TABLE", "AUTH_SESSIONS_TABLE", "APP_AUTH_ISSUER", "APP_AUTH_AUDIENCE"):
        if not re.fullmatch(r"[A-Za-z0-9_.:/-]+", values[key]):
            raise ValueError
    if values["AUTH_ACCOUNTS_TABLE"] == values["AUTH_SESSIONS_TABLE"]:
        raise ValueError
except (KeyError, ValueError):
    raise SystemExit("Invalid staging tester, App API or ACME configuration") from None
PY
}

ops_lock() {
    exec 9>"$state/operations.lock"
    flock -w 30 9 || fail "Another staging operation is running"
}

set_maintenance() (
    flock -w 45 -x 8 || fail "Could not fence gateway admission"
    if [[ $1 = on ]]; then
        touch "$STAGING_CONTROL/draining"
        chmod 0644 "$STAGING_CONTROL/draining"
    else
        rm -f "$STAGING_CONTROL/draining"
    fi
) 8<"$STAGING_CONTROL/admission.lock"

secret_string() {
    aws secretsmanager get-secret-value --secret-id "$1" --query SecretString --output text
}

release_dir() {
    local id=$1
    [[ $id =~ ^[a-f0-9]{40}-[a-f0-9]{64}$ ]] || fail "Invalid release identifier"
    printf '%s/releases/%s\n' "$root" "$id"
}

select_release() {
    local id=$1
    RELEASE_DIR=$(release_dir "$id")
    local digest=${id#*-}
    export APP_IMAGE="$ECR_REPOSITORY@sha256:$digest"
    [[ -f "$RELEASE_DIR/backend/ai_agent/docker-compose.staging.yml" ]] || fail "Missing release bundle"
}

compose() {
    docker compose --env-file /dev/null -f "$RELEASE_DIR/backend/ai_agent/docker-compose.staging.yml" "$@"
}

pg() {
    compose exec -T postgres psql -X --set ON_ERROR_STOP=1 -U staging_admin -d ai_agent "$@"
}

schema_revision() {
    pg -Atc "SELECT COALESCE(string_agg(version_num, ',' ORDER BY version_num), '') FROM alembic_version"
}

assert_idle() {
    local count
    count=$(pg -Atc "
        SELECT
          (SELECT count(*) FROM runs r WHERE r.status IN ('queued','running')
           OR (r.status = 'waiting_user' AND NOT EXISTS (
               SELECT 1 FROM run_operations o WHERE o.run_id = r.run_id
               AND o.operation_id = r.pending_question_id AND o.expires_at <= now()
           )))
          + (SELECT count(*) FROM run_operations WHERE kind = 'command.exec_batch'
             AND expires_at > now() AND (receipt IS NULL OR receipt::text = 'null'))") || return 2
    [[ $count =~ ^[0-9]+$ ]] || return 2
    [[ $count = 0 ]]
}

drain() {
    local deadline=$((SECONDS + 720))
    while ! assert_idle; do
        # A DB read must succeed before anything is stopped.
        pg -Atc 'SELECT 1' >/dev/null || return 1
        (( SECONDS < deadline )) || { printf '%s\n' 'Active runs or receipts prevented deployment' >&2; return 1; }
        sleep 5
    done
    compose stop gateway || return 1
    # Once the sockets close, a just-admitted approval must finish with the
    # workers still running. Avoid stopping them if this verification fails.
    assert_idle || return 1
    compose stop worker || return 1
    assert_idle
}

state_get() {
    if [[ -s "$state/releases.json" ]]; then
        jq -r "$1 // empty" "$state/releases.json"
    fi
}

write_state() {
    local temporary
    temporary=$(mktemp "$state/releases.XXXXXX")
    jq -n --arg current "$1" --arg revision "$2" --arg previous "$3" --arg previous_revision "$4" \
        --arg verified_at "$(date -u +%FT%TZ)" \
        '{current:$current,revision:$revision,previous:$previous,previous_revision:$previous_revision,verified_at:$verified_at}' \
        > "$temporary"
    mv -f "$temporary" "$state/releases.json"
}

verify_release() {
    local attempt
    compose up -d --wait --wait-timeout 160 --scale worker=2 postgres redis gateway worker caddy || return 1
    [[ $(compose ps -q worker | wc -l) -eq 2 ]] || return 1
    for attempt in {1..12}; do
        if compose --profile ops run --rm --no-deps -T smoke \
            curl -fsS --max-time 8 --resolve "$STAGING_DOMAIN:443:127.0.0.1" "https://$STAGING_DOMAIN/readyz" >/dev/null; then
            break
        fi
        (( attempt < 12 )) || return 1
        sleep 5
    done
    secret_string "$SMOKE_SECRET_ARN" | compose --profile ops run --rm --no-deps -T smoke python /app/staging-smoke.py
}

resume_verified() {
    select_release "$1" || return 1
    [[ $(schema_revision) = "$2" && -n $2 ]] || return 1
    verify_release || return 1
    set_maintenance off
}
