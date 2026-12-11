#!/usr/bin/env bash
# ============================================================================
# VM2 — 10-base.sh: paket web/app.
#
# Manual:
#   apt-get update
#   apt-get install -y nginx php-fpm php-cli php-pgsql rsync openssl \
#     ufw fail2ban rsyslog chrony aide apparmor apparmor-utils auditd
#   timedatectl set-timezone Asia/Jakarta
#   (sysctl + rsyslog + chrony seperti lib/common.sh)
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
require_debian
load_env_file "${ENV_FILE:-/etc/travel-app/vm2.env}"

apt_update
apt_install \
    nginx \
    php-fpm \
    php-cli \
    php-pgsql \
    rsync \
    openssl \
    ufw \
    fail2ban \
    rsyslog \
    chrony \
    aide \
    apparmor \
    apparmor-utils \
    auditd

harden_sysctl
set_timezone
configure_rsyslog_client "${MGMT_IP}"
configure_chrony_client "${MGMT_IP}"

# Tidak ada layanan yang perlu mendengar dari luar selain nginx.
# Unit PHP-FPM selalu berversi (mis. php8.4-fpm), jadi cari namanya dulu.
systemctl enable nginx "$(php_fpm_service)" >/dev/null 2>&1 || true

log "VM2 base selesai. Lanjut 20-php-fpm.sh."
