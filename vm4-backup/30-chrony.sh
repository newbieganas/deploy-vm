#!/usr/bin/env bash
# ============================================================================
# VM4 — 30-chrony.sh: server NTP untuk SEG-MGMT.
#
# Manual:
#   # komentari pool internet, lalu tambahkan:
#   allow 10.10.33.0/24
#   local stratum 10
#   systemctl restart chrony
#   chronyc clients
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
load_env_file "${ENV_FILE:-/etc/travel-app/vm4.env}"

if ! grep -Fq 'local stratum 10' /etc/chrony/chrony.conf; then
    sed -ri 's/^(pool|server)[[:space:]]/# \1 /' /etc/chrony/chrony.conf || true
    cat >> /etc/chrony/chrony.conf <<'EOF'

# VM4 adalah sumber waktu lokal untuk lab tanpa internet.
allow 10.10.33.0/24
local stratum 10
EOF
fi

systemctl enable chrony >/dev/null 2>&1 || true
systemctl restart chrony
sleep 1
chronyc tracking || warn "chronyc tracking gagal; cek journalctl -u chrony"

log "Chrony server aktif untuk 10.10.33.0/24."
