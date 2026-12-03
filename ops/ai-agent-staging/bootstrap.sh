#!/usr/bin/env bash
# Run from a trusted checkout after the separately authorized AWS setup.
set -Eeuo pipefail
umask 077
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
source /etc/os-release
[[ $EUID = 0 && $ID = ubuntu && $VERSION_ID = 24.04 && $(uname -m) = x86_64 ]] ||
    fail "Bootstrap requires root on Ubuntu 24.04 x86_64"

apt-get update
DEBIAN_FRONTEND=noninteractive apt-get install -y ca-certificates curl gnupg jq awscli iptables
install -d -m 0755 /etc/apt/keyrings
key=$(mktemp)
trap 'rm -f "$key"' EXIT
curl -fsS https://download.docker.com/linux/ubuntu/gpg -o "$key"
fingerprint=$(gpg --batch --show-keys --with-colons "$key" | awk -F: '$1 == "fpr" && !seen++ { print $10 }')
[[ $fingerprint = 9DC858229FC7DD38854AE2D88D81803C0EBFCD88 ]] || fail "Unexpected Docker signing key fingerprint"
install -m 0644 "$key" /etc/apt/keyrings/docker.asc
cat >/etc/apt/sources.list.d/mixroom-docker.sources <<'APT'
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: noble
Components: stable
Architectures: amd64
Signed-By: /etc/apt/keyrings/docker.asc
APT
apt-get update
DEBIAN_FRONTEND=noninteractive apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
systemctl enable --now docker
docker compose version --short | python3 -c 'import re,sys; v = re.match(r"v?(\d+)\.(\d+)",sys.stdin.read().strip()); sys.exit(0 if v and tuple(map(int,v.groups())) >= (2,33) else 1)'

# Caddy needs public egress for ACME but has no use for the instance profile.
# Docker owns the forwarding chains, so reinstall this rule after Docker starts.
install -d -m 0755 /etc/systemd/system/docker.service.d
cat >/etc/systemd/system/docker.service.d/mixroom-staging.conf <<'SYSTEMD'
[Service]
ExecStartPost=/bin/sh -ec '/usr/sbin/iptables -w -C DOCKER-USER -i mixstg-edge -d 169.254.169.254/32 -j DROP || /usr/sbin/iptables -w -I DOCKER-USER 1 -i mixstg-edge -d 169.254.169.254/32 -j DROP'
SYSTEMD
/usr/sbin/iptables -w -C DOCKER-USER -i mixstg-edge -d 169.254.169.254/32 -j DROP ||
    /usr/sbin/iptables -w -I DOCKER-USER 1 -i mixstg-edge -d 169.254.169.254/32 -j DROP

install -d -m 0700 "$config" "$root" "$state" "$root/releases" /opt/mixroom-ai-staging
install -d -m 0755 "$STAGING_CONTROL"
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
install -D -m 0644 "$repo/backend/ai_agent/staging-postgres-init.sql" "$config/postgres-init.sql"
install -m 0700 "$(dirname "${BASH_SOURCE[0]}")/"{common,deploy,rollback,backup,status}.sh /opt/mixroom-ai-staging/
install -m 0600 "$(dirname "${BASH_SOURCE[0]}")/runtime-env.py" /opt/mixroom-ai-staging/
if [[ ! -f "$config/host.env" ]]; then
    install -m 0600 "$repo/backend/ai_agent/.env.staging.example" "$config/host.env"
fi
if [[ ! -e "$STAGING_CONTROL/admission.lock" ]]; then
    install -m 0644 /dev/null "$STAGING_CONTROL/admission.lock"
    set_maintenance on
fi
cat >/etc/systemd/system/mixroom-ai-staging-runtime.service <<'SYSTEMD'
[Unit]
Description=Restore protected Mixroom staging runtime configuration
Wants=network-online.target
After=network-online.target
Before=docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/opt/mixroom-ai-staging/deploy.sh --runtime-env
SYSTEMD
cat >/etc/systemd/system/docker.service.d/mixroom-staging-runtime.conf <<'SYSTEMD'
[Unit]
Wants=mixroom-ai-staging-runtime.service
After=mixroom-ai-staging-runtime.service
SYSTEMD
cat >/etc/systemd/system/mixroom-ai-staging-backup.service <<'SYSTEMD'
[Unit]
Description=Back up staging PostgreSQL
After=docker.service

[Service]
Type=oneshot
ExecStart=/opt/mixroom-ai-staging/backup.sh
SYSTEMD
cat >/etc/systemd/system/mixroom-ai-staging-backup.timer <<'SYSTEMD'
[Unit]
Description=Back up staging PostgreSQL each night

[Timer]
OnCalendar=*-*-* 03:30:00 Asia/Seoul
RandomizedDelaySec=5m
Persistent=true

[Install]
WantedBy=timers.target
SYSTEMD
cat >/etc/systemd/system/mixroom-ai-staging-status.service <<'SYSTEMD'
[Unit]
Description=Publish staging storage and availability metrics
After=docker.service

[Service]
Type=oneshot
ExecStart=/opt/mixroom-ai-staging/status.sh
SYSTEMD
cat >/etc/systemd/system/mixroom-ai-staging-status.timer <<'SYSTEMD'
[Unit]
Description=Check staging services every five minutes

[Timer]
OnBootSec=5m
OnUnitActiveSec=5m

[Install]
WantedBy=timers.target
SYSTEMD
systemctl daemon-reload
systemctl enable --now mixroom-ai-staging-backup.timer mixroom-ai-staging-status.timer
printf '%s\n' "Bootstrap installed. Populate root-owned $config/host.env before deploying."
