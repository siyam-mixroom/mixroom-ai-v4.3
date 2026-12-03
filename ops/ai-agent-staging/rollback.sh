#!/usr/bin/env bash
set -Eeuo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
load_host
ops_lock
current=$(state_get .current)
current_revision=$(state_get .revision)
previous=$(state_get .previous)
previous_revision=$(state_get .previous_revision)
[[ -n $current && -n $previous && -n $previous_revision ]] || fail "No previous verified staging release"
select_release "$current"
[[ $(schema_revision) = "$previous_revision" ]] ||
    fail "Previous release was verified on a different schema; use the documented recovery procedure"
docker image inspect "$ECR_REPOSITORY@sha256:${previous#*-}" >/dev/null ||
    fail "Previous verified image is missing locally; pull its digest before rollback"

restore_current() {
    local rc=$?
    if (( rc != 0 )); then
        resume_verified "$current" "$current_revision" ||
            printf '%s\n' "Rollback failed; maintenance remains enabled" >&2
    fi
}
trap restore_current EXIT
set_maintenance on
drain
"$(dirname "${BASH_SOURCE[0]}")/backup.sh" --locked
select_release "$previous"
verify_release
write_state "$previous" "$previous_revision" "$current" "$current_revision"
trap - EXIT
set_maintenance off
printf 'Rolled back staging to %s\n' "$APP_IMAGE"
