#!/usr/bin/env bash
# ============================================================================
# VM2 — 60-firewall.sh: hanya VM1 yang boleh masuk, hanya VM3/VM4 yang boleh
# dihubungi keluar.
#
# PENTING: pastikan SSH dari VM4 sudah bisa. Jika terkunci:
#   masuk konsol VMware, lalu `ufw disable`.
#
# Manual: blok `ufw` di bawah dapat diketik langsung.
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
load_env_file "${ENV_FILE:-/etc/travel-app/vm2.env}"

sed -i 's/^IPV6=.*/IPV6=no/' /etc/default/ufw

ufw --force reset >/dev/null
ufw default deny incoming
ufw default deny outgoing
ufw default deny routed

ufw allow from "${MGMT_IP}" to any port 22 proto tcp comment 'SSH dari VM4'
ufw allow from "${PROXY_IP}" to any port 80 proto tcp comment 'HTTP dari VM1'

ufw allow out to "${DB_HOST}" port "${DB_PORT}" proto tcp comment 'PostgreSQL TLS ke VM3'
ufw allow out to "${MGMT_IP}" port 514 proto tcp comment 'rsyslog ke VM4'
ufw allow out to "${MGMT_IP}" port 123 proto udp comment 'NTP ke VM4'

ufw --force enable
ufw status verbose

log "Firewall VM2 aktif. Lanjut 70-aide.sh."
