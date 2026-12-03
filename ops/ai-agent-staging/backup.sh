#!/usr/bin/env bash
set -Eeuo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
load_host
mode=${1:-backup}
if [[ $mode = --locked ]]; then
    flock -n 9 || fail "Expected deployment operation lock"
    mode=backup
else
    ops_lock
fi
current=$(state_get .current)
[[ -n $current ]] || { printf '%s\n' "No verified staging release to back up"; exit 0; }
select_release "$current"
tmp=$(mktemp -d "$root/backup.XXXXXX")
scratch=
cleanup() {
    local rc=$?
    if [[ -n $scratch ]]; then
        compose exec -T postgres dropdb --if-exists -U staging_admin "$scratch" || rc=1
    fi
    rm -rf -- "$tmp"
    return "$rc"
}
trap cleanup EXIT

case "$mode" in
    backup)
        stamp=$(date -u +%Y%m%dT%H%M%SZ)
        key="postgres/$stamp-$current.dump"
        compose exec -T postgres pg_dump -U staging_admin -d ai_agent -Fc >"$tmp/database.dump"
        compose exec -T postgres pg_restore --list <"$tmp/database.dump" >/dev/null
        checksum=$(openssl dgst -sha256 -binary "$tmp/database.dump" | openssl base64 -A)
        aws s3api put-object --bucket "$BACKUP_BUCKET" --key "$key" --body "$tmp/database.dump" \
            --server-side-encryption AES256 --checksum-sha256 "$checksum" --query VersionId --output text
        printf 'Uploaded verified archive s3://%s/%s\n' "$BACKUP_BUCKET" "$key"
        ;;
    --verify-restore)
        [[ $# = 2 && $2 =~ ^postgres/[0-9]{8}T[0-9]{6}Z-[a-f0-9]{40}-[a-f0-9]{64}\.dump$ ]] ||
            fail "Usage: backup.sh --verify-restore postgres/TIMESTAMP-RELEASE.dump"
        checksum=$(aws s3api get-object --bucket "$BACKUP_BUCKET" --key "$2" --checksum-mode ENABLED \
            --query ChecksumSHA256 --output text "$tmp/database.dump")
        [[ -n $checksum && $checksum = "$(openssl dgst -sha256 -binary "$tmp/database.dump" | openssl base64 -A)" ]] ||
            fail "Restored download does not match S3 checksum"
        candidate="restore_verify_$(date -u +%s)_$RANDOM"
        compose exec -T postgres createdb -U staging_admin -O ai_agent -T template0 "$candidate"
        scratch=$candidate
        compose exec -T postgres pg_restore --exit-on-error -U staging_admin -d "$scratch" <"$tmp/database.dump"
        compose exec -T postgres psql -X -v ON_ERROR_STOP=1 -U staging_admin -d "$scratch" -Atc \
            "SELECT version_num FROM alembic_version; SELECT extversion FROM pg_extension WHERE extname='vector';
             SELECT count(*) FROM runs; SELECT count(*) FROM run_operations;"
        printf '%s\n' "Verified restore in an isolated scratch database"
        ;;
    *) fail "Unknown backup command" ;;
esac
