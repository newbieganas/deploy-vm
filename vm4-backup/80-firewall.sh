#!/usr/bin/env bash
# ============================================================================
# VM4 — 80-firewall.sh: terima log/NTP, keluar hanya ke VM lain.
#
# Manual: blok `ufw` di bawah.
# Jika terkunci dari SSH: masuk konsol VMware, `ufw disable`.
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
load_env_file "${ENV_FILE:-/etc/travel-app/vm4.env}"

sed -i 's/^IPV6=.*/IPV6=no/' /etc/default/ufw

ufw --force reset >/dev/null
ufw default deny incoming
ufw default deny outgoing
ufw default deny routed

ufw allow from "${ADMIN_SSH_FROM}" to any port 22 proto tcp comment 'SSH operator ke VM4'

# Log dan waktu dari ketiga VM.
ufw allow from 10.10.33.0/24 to any port 514 proto tcp comment 'rsyslog dari VM1-3'
ufw allow from 10.10.33.0/24 to any port 123 proto udp comment 'NTP dari VM1-3'

# Keluar ke VM3 untuk pg_dump/psql dan ke VM1-3 untuk SSH.
ufw allow out to "${DB_HOST}" port "${DB_PORT}" proto tcp comment 'PostgreSQL TLS ke VM3'
for ip in "${VM1_MGMT_IP}" "${VM2_MGMT_IP}" "${VM3_MGMT_IP}"; do
    ufw allow out to "${ip}" port 22 proto tcp comment "SSH ke ${ip}"
done

ufw --force enable
ufw status verbose

log "Firewall VM4 aktif."
