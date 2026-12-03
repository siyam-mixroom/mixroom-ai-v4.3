#!/usr/bin/env bash
set -Eeuo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
load_host
disk=$(df -P "$root" | awk 'NR == 2 {sub(/%/, "", $5); print $5}')
healthy=0
current=$(state_get .current)
if [[ -n $current && ! -e "$STAGING_CONTROL/draining" ]]; then
    select_release "$current"
    if compose ps --format json gateway worker postgres redis caddy |
        jq -e -s 'map(if type == "array" then .[] else . end) as $s |
             ($s | length) == 6 and
             all($s[]; .State == "running" and (if .Service == "caddy" then true else .Health == "healthy" end))' >/dev/null; then
        healthy=1
    fi
fi
aws cloudwatch put-metric-data --namespace Mixroom/AIStaging --metric-data \
    "MetricName=DiskUsed,Value=$disk,Unit=Percent" "MetricName=StackHealthy,Value=$healthy,Unit=Count"
