#!/usr/bin/env bash
# ============================================================================
# VM1 — 40-firewall.sh: default deny, hanya jalur di arch-plan.md.
#
# PENTING: skrip ini menyalakan ufw. Pastikan akses SSH dari VM4 sudah benar.
# Jika SSH terputus, masuk lewat konsol VMware lalu:
#   ufw disable
#
# Tanpa skrip, perintah manualnya persis sama dengan blok `ufw` di bawah.
# Cek interface dulu:
#   ip -br addr
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
load_env_file "${ENV_FILE:-/etc/travel-app/vm1.env}"

log "menonaktifkan IPv6 di ufw"
sed -i 's/^IPV6=.*/IPV6=no/' /etc/default/ufw

log "reset aturan ufw"
ufw --force reset >/dev/null
ufw default deny incoming
ufw default deny outgoing
ufw default deny routed

# Manajemen hanya dari VM4.
ufw allow in on "${MGMT_IFACE}" from "${MGMT_IP}" to any port 22 proto tcp comment 'SSH dari VM4'

# Hanya port web yang terekspos ke jaringan pentest.
ufw allow in on "${EXTERNAL_IFACE}" to any port 80 proto tcp comment 'HTTP redirect'
ufw allow in on "${EXTERNAL_IFACE}" to any port 443 proto tcp comment 'HTTPS'

# Aplikasi: VM1 -> VM2 port 80.
ufw allow out on "${APP_IFACE}" to "${APP_IP}" port 80 proto tcp comment 'proxy ke VM2'

# Manajemen: log dan waktu ke VM4.
ufw allow out on "${MGMT_IFACE}" to "${MGMT_IP}" port 514 proto tcp comment 'rsyslog ke VM4'
ufw allow out on "${MGMT_IFACE}" to "${MGMT_IP}" port 123 proto udp comment 'NTP ke VM4'

ufw --force enable
ufw status verbose

log "Firewall VM1 aktif. Lanjut 50-fail2ban.sh."
