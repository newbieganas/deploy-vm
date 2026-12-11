#!/usr/bin/env bash
# ============================================================================
# VM2 — 40-config.sh: buat config/config.php produksi.
#
# Prasyarat:
#   /etc/travel-app/vm2.env       (dibuat dari deploy.env.example)
#   /etc/travel-app/db-roles.env  (dibuat dari db-roles.env.example)
#
# Skrip ini:
#   1. menolak placeholder __GANTI__,
#   2. menghasilkan hash dummy Argon2id untuk mitigasi timing login,
#   3. menulis config lewat PHP (bukan sed) supaya password aman,
#   4. memvalidasi config dengan app/config.php (production fail-closed),
#   5. mengatur owner root:www-data dan mode 0640.
#
# Manual: jalankan blok `export ...` lalu `php render-config.php <tujuan>`.
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
load_env_file "${ENV_FILE:-/etc/travel-app/vm2.env}"
load_env_file "${DB_ENV_FILE:-/etc/travel-app/db-roles.env}"

for name in AUTH_PW SOPIR_PW MAINT_PW TIKET_PW ADMIN_PW SUPER_PW APP_SECRET; do
    value=${!name:-}
    [[ -n $value && $value != '__GANTI__' ]] || die "${name} belum diisi di db-roles.env"
done
[[ ${#APP_SECRET} -ge 32 ]] || die "APP_SECRET minimal 32 karakter"

[[ -f ${APP_ROOT}/app/config.php ]] || die "aplikasi belum disalin (jalankan 30-app.sh)"
[[ -f ${SCRIPT_DIR}/render-config.php ]] || die "render-config.php tidak ada"

log "membuat hash dummy Argon2id"
DUMMY_HASH=$(php -r '
    $options = ["memory_cost" => 65536, "time_cost" => 3, "threads" => 2];
    echo password_hash(bin2hex(random_bytes(16)), PASSWORD_ARGON2ID, $options);
')
[[ ${DUMMY_HASH} == \$argon2id\$* ]] || die "gagal membuat hash dummy"

log "merender ${APP_ROOT}/config/config.php"
ensure_dir "${APP_ROOT}/config" 0750 root www-data

export TRAVEL_BASE_URL="${BASE_URL}"
export TRAVEL_DB_HOST="${DB_HOST}"
export TRAVEL_DB_PORT="${DB_PORT}"
export TRAVEL_DB_NAME="${DB_NAME}"
export TRAVEL_DB_SSLMODE="${DB_SSLMODE}"
export TRAVEL_DB_SSLROOTCERT="${DB_SSLROOTCERT}"
export TRAVEL_DB_AUTH_PASSWORD="${AUTH_PW}"
export TRAVEL_DB_SOPIR_PASSWORD="${SOPIR_PW}"
export TRAVEL_DB_MAINT_PASSWORD="${MAINT_PW}"
export TRAVEL_DB_TIKET_PASSWORD="${TIKET_PW}"
export TRAVEL_DB_ADMIN_PASSWORD="${ADMIN_PW}"
export TRAVEL_DB_SUPER_PASSWORD="${SUPER_PW}"
export TRAVEL_SESSION_PATH="${APP_ROOT}/var/sessions"
export TRAVEL_LOG_PATH="${APP_ROOT}/var/logs/app.log"
export TRAVEL_APP_SECRET="${APP_SECRET}"
export TRAVEL_DUMMY_HASH="${DUMMY_HASH}"
export TRAVEL_TRUSTED_PROXIES="${PROXY_IP},127.0.0.1,::1"

php "${SCRIPT_DIR}/render-config.php" "${APP_ROOT}/config/config.php"

chown root:www-data "${APP_ROOT}/config/config.php"
chmod 0640 "${APP_ROOT}/config/config.php"

php -l "${APP_ROOT}/config/config.php"
php -r 'require $argv[1]; \app\config\load();' "${APP_ROOT}/app/config.php"

if grep -q '__GANTI__' "${APP_ROOT}/config/config.php"; then
    die "config masih berisi placeholder __GANTI__"
fi

log "config produksi siap (root:www-data 0640). Lanjut 50-nginx.sh."
