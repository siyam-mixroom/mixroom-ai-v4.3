#!/usr/bin/env bash
set -Eeuo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
load_host

refresh_runtime() (
    install -d -m 0700 "$STAGING_CONFIG"
    local inputs
    inputs=$(mktemp -d "$STAGING_CONFIG/input.XXXXXX")
    trap 'rm -rf -- "$inputs"' EXIT
    secret_string "$RUNTIME_SECRET_ARN" >"$inputs/runtime"
    secret_string "$APP_AUTH_SECRET_ARN" >"$inputs/signing"
    python3 "$(dirname "${BASH_SOURCE[0]}")/runtime-env.py" "$inputs/runtime" "$inputs/signing"
)

if [[ ${1:-} = --runtime-env && $# = 1 ]]; then
    refresh_runtime
    exit
fi

[[ $# = 3 ]] || fail "Usage: deploy.sh COMMIT IMAGE_DIGEST BUNDLE_SHA256"
commit=$1 digest=${2#sha256:} bundle_hash=$3
[[ $commit =~ ^[a-f0-9]{40}$ && $2 = sha256:"$digest" &&
   $digest =~ ^[a-f0-9]{64}$ && $bundle_hash =~ ^[a-f0-9]{64}$ ]] || fail "Invalid release metadata"
ops_lock
current=$(state_get .current)
current_revision=$(state_get .revision)
next="$commit-$digest"
target=$(release_dir "$next")
temporary=$(mktemp -d "$root/deploy.XXXXXX")
export DOCKER_CONFIG="$temporary/docker"
install -d -m 0700 "$DOCKER_CONFIG"
maintenance=0
finish() {
    local result=$?
    trap - EXIT
    if (( result != 0 && maintenance )); then
        if [[ -n "$current" ]] && resume_verified "$current" "$current_revision"; then
            printf '%s\n' "Deployment failed. Previous verified release restored." >&2
        else
            printf '%s\n' "Deployment failed. Maintenance remains enabled pending operator recovery." >&2
        fi
    fi
    rm -rf -- "$temporary"
    exit "$result"
}
trap finish EXIT

refresh_runtime
aws s3 cp --no-progress --only-show-errors "s3://$ARTIFACT_BUCKET/releases/$commit/$bundle_hash.tar.gz" "$temporary/release.tgz"
printf '%s  %s\n' "$bundle_hash" "$temporary/release.tgz" | sha256sum --check --status
install -d "$temporary/unpacked"
python3 - "$temporary/release.tgz" "$temporary/unpacked" <<'PY'
import sys
import tarfile

allowed = {
    "backend/ai_agent/Caddyfile.staging",
    "backend/ai_agent/docker-compose.staging.yml",
    "backend/ai_agent/staging-smoke.py",
}
with tarfile.open(sys.argv[1], "r:gz") as bundle:
    members = [member for member in bundle.getmembers() if member.name in allowed]
    if len(members) != len(allowed) or {m.name for m in members} != allowed or not all(
        member.isfile() and member.size <= 65536 for member in members
    ):
        raise SystemExit("Unexpected staging release bundle")
    bundle.extractall(sys.argv[2], members=members, filter="data")
PY
if [[ -d $target ]]; then
    diff -qr "$temporary/unpacked" "$target" >/dev/null || fail "Release bundle differs from installed release"
else
    mv "$temporary/unpacked" "$target"
fi
# Bind-mounted smoke and Caddy files are readable by their non-root processes.
chmod 0644 "$target/backend/ai_agent/"*
select_release "$next"
aws ecr get-login-password | docker login --username AWS --password-stdin "${ECR_REPOSITORY%%/*}" >/dev/null
compose --profile ops pull
for image in "$APP_IMAGE" "$POSTGRES_IMAGE" "$REDIS_IMAGE" "$CADDY_IMAGE"; do
    [[ $(docker image inspect --format '{{.Os}}/{{.Architecture}}' "$image") = linux/amd64 ]] ||
        fail "Staging images must be linux/amd64"
done
compose run --rm --no-deps -T caddy caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
compose --profile ops run --rm --no-deps -T maintenance python -c '
from ai_agent.llm.registry import ModelRegistry
registry = ModelRegistry.from_settings()
for role in ("agent", "summarizer", "goal_planner", "composer"):
    for tier in ("standard", "advanced"):
        model = registry.model(role, tier=tier)
        for candidate in (model.primary, *model.fallbacks):
            price = registry.pricing.get(candidate)
            if not price or len(price) != 3 or price[0] <= 0 or price[1] <= 0:
                raise RuntimeError(f"No model budget accounting for {candidate}")
print("Configured model roles resolve without provider calls")
'

set_maintenance on
maintenance=1
if [[ -n "$current" ]]; then
    select_release "$current"
    drain
    "$(dirname "${BASH_SOURCE[0]}")/backup.sh" --locked
else
    # First deploy and retry after a failed first deploy share this same project.
    compose stop gateway worker
    if [[ -n $(compose ps -q postgres) && $(pg -Atc "SELECT to_regclass('public.runs') IS NOT NULL") = t ]]; then
        assert_idle
    fi
fi

select_release "$next"
compose up -d --wait --wait-timeout 160 postgres redis
compose --profile ops run --rm -T maintenance alembic upgrade head
compose --profile ops run --rm -T maintenance python -m ai_agent.docs.ingest --embed lexical
compose --profile ops run --rm -T maintenance python -m ai_agent.knowledge.ingest
compose --profile ops run --rm -T maintenance python -m ai_agent.composer.ingest_patterns --embed lexical
revision=$(schema_revision)
[[ -n $revision ]] || fail "No verified database revision"
verify_release
if [[ $next = "$current" ]]; then
    write_state "$next" "$revision" "$(state_get .previous)" "$(state_get .previous_revision)"
else
    write_state "$next" "$revision" "$current" "$current_revision"
fi
maintenance=0
set_maintenance off
printf 'Verified staging commit %s image %s revision %s\n' "$commit" "$APP_IMAGE" "$revision"
