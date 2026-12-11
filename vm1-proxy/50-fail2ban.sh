#!/usr/bin/env bash
# ============================================================================
# VM1 — 50-fail2ban.sh: ban IP yang gagal auth atau membanjiri rate limit.
#
# Manual:
#   apt-get install -y fail2ban
#   tulis /etc/fail2ban/jail.local (isi di bawah)
#   systemctl enable --now fail2ban
#   fail2ban-client status
#
# `ignoreip` memuat SEG-MGMT supaya VM4 tidak pernah ikut terban.
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
load_env_file "${ENV_FILE:-/etc/travel-app/vm1.env}"

cat > /etc/fail2ban/jail.local <<EOF
[DEFAULT]
# ufw dipakai supaya ban langsung terlihat di firewall host.
banaction = ufw
backend = systemd
bantime = 1h
findtime = 10m
maxretry = 5
ignoreip = 127.0.0.1/8 ::1 ${MGMT_IP} 10.10.33.0/24

[sshd]
enabled = true

[nginx-http-auth]
enabled = true
backend = auto
logpath = /var/log/nginx/travel-app.error.log

[nginx-limit-req]
enabled = true
backend = auto
logpath = /var/log/nginx/travel-app.error.log
EOF

fail2ban-client -t
systemctl enable fail2ban >/dev/null 2>&1 || true
systemctl restart fail2ban
sleep 1
fail2ban-client status || warn "fail2ban belum melaporkan status; cek: journalctl -u fail2ban"

log "Fail2ban VM1 aktif."
