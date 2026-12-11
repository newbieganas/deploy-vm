#!/usr/bin/env bash
# ============================================================================
# VM1 — 10-base.sh: paket dasar, sysctl, waktu, dan log.
#
# Jalankan sebagai root:
#   cd deploy-vm/vm1-proxy
#   cp deploy.env.example /etc/travel-app/vm1.env
#   editor /etc/travel-app/vm1.env
#   chmod 0600 /etc/travel-app/vm1.env
#   ./10-base.sh
#
# Manual (tanpa skrip):
#   apt-get update
#   apt-get install -y nginx ufw fail2ban rsyslog chrony ca-certificates openssl
#   timedatectl set-timezone Asia/Jakarta
#   (lalu tulis sysctl dan konfigurasi rsyslog/chrony seperti di lib/common.sh)
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
require_debian
load_env_file "${ENV_FILE:-/etc/travel-app/vm1.env}"

apt_update
apt_install \
    nginx \
    ufw \
    fail2ban \
    rsyslog \
    chrony \
    ca-certificates \
    openssl \
    curl

harden_sysctl
set_timezone
configure_rsyslog_client "${MGMT_IP}"
configure_chrony_client "${MGMT_IP}"

# Nginx belum punya vhost final; pastikan service aktif agar konfigurasi
# 30-nginx.sh bisa langsung reload.
systemctl enable nginx >/dev/null 2>&1 || true
systemctl start nginx

log "VM1 base selesai. Lanjut 20-tls.sh."
