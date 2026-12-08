#!/usr/bin/env bash
# Disposable Compose verification. Never point this at a staging or production host.
set -Eeuo pipefail
umask 077
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
config=$(mktemp -d "${TMPDIR:-/tmp}/mixroom-staging-verify.XXXXXX")
project="mixroom-staging-verify-$$-$RANDOM"
bridge="mstage$RANDOM"
export STAGING_CONFIG="$config" STAGING_ENABLE_IPV6=false
export STAGING_CONTROL="$config/control"
export STAGING_POSTGRES_INIT="$repo/backend/ai_agent/staging-postgres-init.sql"
export STAGING_DOMAIN=ai-dev.mixroom.ai ACME_EMAIL=staging-test@example.invalid TESTER_CIDRS=192.0.2.10/32
export APP_API_BASE_URL=https://example.invalid/dev-ai-staging
export APP_IMAGE="${FIXTURE_APP_IMAGE:-$project:amd64}"
export POSTGRES_IMAGE=pgvector/pgvector@sha256:484e838076e04939d27d3e176e91c86eea96236126023be8d3059761122e579f
export REDIS_IMAGE=redis@sha256:7f7d30b7fdd09467bac58198a1f166dd69789d348d4fe859cccb20e0cf287fbe
export CADDY_IMAGE=caddy@sha256:003a97808e781aa9f7e75cc2f43d34d461099031faf5e20faefb9f61126836f0

dc() {
    docker compose --env-file /dev/null --project-name "$project" \
        -f "$repo/backend/ai_agent/docker-compose.staging.yml" -f "$config/fixture.yml" "$@"
}
clear_fixture() {
    dc down --volumes >/dev/null 2>&1 || true
    if [[ -z ${FIXTURE_APP_IMAGE:-} ]]; then docker image rm "$APP_IMAGE" >/dev/null 2>&1 || true; fi
    rm -rf -- "$config"
}
trap clear_fixture EXIT
chmod 0755 "$config"
mkdir -m 0755 "$STAGING_CONTROL"
touch "$STAGING_CONTROL/admission.lock"
chmod 0644 "$STAGING_CONTROL/admission.lock"
admin=$(openssl rand -hex 24)
app=$(openssl rand -hex 24)
cat >"$config/db.env" <<ENV
POSTGRES_PASSWORD=$admin
APP_POSTGRES_PASSWORD=$app
ENV
cat >"$config/app.env" <<ENV
ENV=local
APP_AUTH_SECRET=only-for-docker-fixture
SESSION_STORE=static
DATABASE_URL=postgresql+asyncpg://ai_agent:$app@postgres:5432/ai_agent
DATABASE_URL_SYNC=postgresql://ai_agent:$app@postgres:5432/ai_agent
REDIS_URL=redis://redis:6379/0
DOC_EMBEDDING_MODEL=lexical-v1
ENV
# Use a disposable CA, keep full TLS and hostname validation on every request.
python3 - "$repo/backend/ai_agent/Caddyfile.staging" "$config/Caddyfile" <<'PY'
import re
import sys
from pathlib import Path
source = Path(sys.argv[1]).read_text()
Path(sys.argv[2]).write_text(re.sub(r"tls \{.*?\n\t\}", "tls internal", source, count=1, flags=re.S))
PY
chmod 0644 "$config/Caddyfile"
cat >"$config/fixture.yml" <<YAML
services:
  gateway:
    ports: !override []
    networks:
      proxy: {}
  caddy:
    image: $CADDY_IMAGE
    platform: linux/amd64
    environment:
      STAGING_DOMAIN: $STAGING_DOMAIN
      ACME_EMAIL: $ACME_EMAIL
      TESTER_CIDRS: $TESTER_CIDRS
    volumes:
      - "$config/Caddyfile:/etc/caddy/Caddyfile:ro"
      - caddydata:/data
    networks: [proxy]
  smoke:
    image: $APP_IMAGE
    platform: linux/amd64
    profiles: [ops]
    network_mode: service:caddy
    healthcheck: {disable: true}
    volumes:
      - "$config:/fixture:ro"
volumes:
  caddydata:
networks:
  proxy:
    driver_opts:
      com.docker.network.bridge.name: $bridge
YAML

if [[ -z ${FIXTURE_APP_IMAGE:-} ]]; then
    docker build --platform linux/amd64 -f "$repo/backend/ai_agent/Dockerfile" -t "$APP_IMAGE" "$repo"
fi
[[ $(docker image inspect --format '{{.Os}}/{{.Architecture}} {{.Config.User}}' "$APP_IMAGE") = 'linux/amd64 10001:10001' ]]
dc config --quiet
dc run --rm --no-deps -T caddy caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
dc up -d --wait postgres redis
dc --profile ops run --rm -T maintenance alembic upgrade head
dc --profile ops run --rm -T maintenance python -m ai_agent.docs.ingest --embed lexical
dc --profile ops run --rm -T maintenance python -m ai_agent.knowledge.ingest
dc --profile ops run --rm -T maintenance python -m ai_agent.composer.ingest_patterns --embed lexical
dc up -d --wait --wait-timeout 150 --scale worker=2 gateway worker caddy
[[ $(dc ps -q worker | wc -l) -eq 2 ]]
dc cp caddy:/data/caddy/pki/authorities/local/root.crt "$config/test-ca.crt"
chmod 0644 "$config/test-ca.crt"
touch "$STAGING_CONTROL/draining"
chmod 0644 "$STAGING_CONTROL/draining"
# WSS lives on the actual staging reverse proxy and validates its certificate.
dc --profile ops run --rm --no-deps -T smoke python - <<'PY'
import asyncio
import json
import ssl
import time
from uuid import uuid4

from websockets.asyncio.client import connect

from ai_agent.auth import mint_token
from fake_daw.engine import FakeDaw


async def main():
    ctx = ssl.create_default_context(cafile="/fixture/test-ca.crt")
    make = lambda **kw: mint_token("only-for-docker-fixture", sub="fixture", sid="session", **kw)
    for token, expected, code in [
        (make(), "session.ready", None),
        ("invalid-token", "error", "unauthorized"),
        (make(extra={"exp": int(time.time()) - 1}), "error", "token_expired"),
    ]:
        async with connect("wss://ai-dev.mixroom.ai/v1/ai/ws", host="127.0.0.1", port=443, ssl=ctx, proxy=None) as ws:
            await ws.send(json.dumps({
                "type": "hello", "v": 1, "access_token": token, "project_id": f"fixture-{uuid4()}", "locale": "en",
                "capability_manifest": FakeDaw.demo_project().manifest(),
            }))
            response = json.loads(await asyncio.wait_for(ws.recv(), 10))
            assert response["type"] == expected, response
            if code:
                assert response["error"]["code"] == code, response
            else:
                # Already-open connections must also obey the host drain fence.
                with open("/fixture/control/draining") as marker:
                    assert marker.read() == ""
                await ws.send(json.dumps({"type": "user.message", "v": 1, "message_id": "maintenance", "mode": "auto", "text": "blocked"}))
                response = json.loads(await asyncio.wait_for(ws.recv(), 10))
                assert response["error"]["code"] == "busy" and response["error"]["retryable"], response


asyncio.run(main())
PY

read_counts() {
    dc exec -T postgres psql -X -v ON_ERROR_STOP=1 -U staging_admin -d "$1" -Atc \
        "SELECT version_num FROM alembic_version; SELECT extversion FROM pg_extension WHERE extname='vector';
         SELECT count(*) FROM doc_chunks; SELECT count(*) FROM patterns; SELECT count(*) FROM users;"
}
before=$(read_counts ai_agent)
dc exec -T postgres pg_dump -U staging_admin -d ai_agent -Fc >"$config/database.dump"
dc exec -T postgres pg_restore --list <"$config/database.dump" >/dev/null
dc exec -T postgres createdb -U staging_admin -O ai_agent -T template0 restore_verify_fixture
dc exec -T postgres pg_restore --exit-on-error -U staging_admin -d restore_verify_fixture <"$config/database.dump"
[[ $(read_counts restore_verify_fixture) = "$before" ]]
dc exec -T postgres dropdb -U staging_admin restore_verify_fixture
dc exec -T redis redis-cli SET fixture:persistence verified | grep -Fx OK
dc stop gateway worker postgres redis
dc up -d --wait --wait-timeout 150 --scale worker=2 gateway worker
[[ $(dc exec -T redis redis-cli GET fixture:persistence) = verified ]]
[[ $(read_counts ai_agent) = "$before" ]]
[[ $(dc exec -T redis redis-cli --raw CONFIG GET appendfsync | tail -1) = always ]]
[[ $(dc exec -T redis redis-cli --raw CONFIG GET maxmemory-policy | tail -1) = noeviction ]]
printf '%s\n' "Verified staging Compose, both workers, TLS/WSS, the drain fence, lexical seed, pg_dump/restore, and PostgreSQL/Redis restart persistence."
