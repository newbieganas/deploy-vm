#!/usr/bin/env bash
# ============================================================================
# VM3 — 10-base.sh: PostgreSQL 18 + paket dasar.
#
# Jika VM tidak punya internet, lewati bagian PGDG dan set USE_PGDG=0, lalu
# pastikan paket postgresql-18 sudah tersedia dari repo lokal/cache.
#
# Manual:
#   install -d /usr/share/postgresql-common/pgdg
#   curl -fsSL https://www.postgresql.org/media/keys/ACCC4CF8.asc \
#     -o /usr/share/postgresql-common/pgdg/apt.postgresql.org.asc
#   echo "deb [signed-by=/usr/share/postgresql-common/pgdg/apt.postgresql.org.asc] \
#     https://apt.postgresql.org/pub/repos/apt $(. /etc/os-release; echo $VERSION_CODENAME)-pgdg main" \
#     > /etc/apt/sources.list.d/pgdg.list
#   apt-get update
#   apt-get install -y postgresql-18 postgresql-client-18 postgresql-contrib-18
#   apt-get install -y postgresql-18-pgaudit   # opsional
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
require_debian
load_env_file "${ENV_FILE:-/etc/travel-app/vm3.env}"

apt_update
# php-cli hanya dipakai sekali oleh 40-schema.sh untuk menghasilkan hash
# Argon2id akun seed. Tidak ada service PHP yang berjalan di VM3.
apt_install curl gnupg lsb-release ca-certificates openssl ufw rsyslog chrony auditd \
    php-cli

if [[ ${USE_PGDG:-0} == 1 ]]; then
    log "menambahkan repo PGDG untuk PostgreSQL ${PG_VERSION}"
    install -d -m 0755 /usr/share/postgresql-common/pgdg
    curl -fsSL https://www.postgresql.org/media/keys/ACCC4CF8.asc \
        -o /usr/share/postgresql-common/pgdg/apt.postgresql.org.asc
    # shellcheck disable=SC1091
    . /etc/os-release
    printf 'deb [signed-by=/usr/share/postgresql-common/pgdg/apt.postgresql.org.asc] https://apt.postgresql.org/pub/repos/apt %s-pgdg main\n' \
        "${VERSION_CODENAME}" > /etc/apt/sources.list.d/pgdg.list
    apt_update
fi

apt_install "postgresql-${PG_VERSION}" "postgresql-client-${PG_VERSION}" "postgresql-contrib-${PG_VERSION}"
apt_install "postgresql-${PG_VERSION}-pgaudit" || warn "paket pgaudit tidak tersedia; audit DB dilewati"

harden_sysctl
set_timezone
configure_rsyslog_client "${MGMT_IP}"
configure_chrony_client "${MGMT_IP}"

systemctl enable postgresql >/dev/null 2>&1 || true

log "VM3 base selesai. Lanjut 20-tls.sh."
