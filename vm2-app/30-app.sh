#!/usr/bin/env bash
# ============================================================================
# VM2 — 30-app.sh: salin aplikasi ke /var/www/travel-app.
#
# Yang disalin hanya kode runtime: app/, public/, config/config.example.php.
# Dokumen plan, database/, deploy/, parts/, dan var/ tidak ikut ke web host.
#
# Manual tanpa rsync:
#   install -d -m 0750 -o root -g www-data /var/www/travel-app
#   cp -a app public config /var/www/travel-app/
#   # lalu atur owner/permission seperti blok di bawah
#
# File config/config.php yang sudah ada TIDAK dihapus oleh rsync karena
# di-exclude. Config dibuat oleh 40-config.sh.
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
load_env_file "${ENV_FILE:-/etc/travel-app/vm2.env}"

[[ -f ${APP_SOURCE}/public/index.php ]] || die "APP_SOURCE salah: ${APP_SOURCE}/public/index.php tidak ada"
[[ -f ${APP_SOURCE}/app/bootstrap.php ]] || die "APP_SOURCE salah: app/bootstrap.php tidak ada"

log "menyalin aplikasi ${APP_SOURCE} -> ${APP_ROOT}"
ensure_dir "${APP_ROOT}" 0750 root www-data

rsync -a --delete \
    --exclude '.git/' \
    --exclude 'var/' \
    --exclude 'config/config.php' \
    --exclude 'parts/' \
    --exclude 'deploy/' \
    --exclude 'deploy-vm/' \
    --exclude 'database/' \
    --exclude '*.md' \
    --exclude '.gitignore' \
    "${APP_SOURCE}/" "${APP_ROOT}/"

# Kode read-only untuk www-data; hanya var/ yang writable.
chown -R root:www-data "${APP_ROOT}"
find "${APP_ROOT}" -type d -exec chmod 0750 {} +
find "${APP_ROOT}" -type f -exec chmod 0640 {} +

ensure_dir "${APP_ROOT}/var/sessions" 0700 www-data www-data
ensure_dir "${APP_ROOT}/var/logs" 0750 www-data www-data

# Pastikan config tidak pernah ikut tersalin ke public/.
if [[ -e ${APP_ROOT}/public/config.php ]]; then
    die "config.php ditemukan di public/ — hapus dan periksa ulang deploy"
fi

log "aplikasi tersalin. Lanjut 40-config.sh."
