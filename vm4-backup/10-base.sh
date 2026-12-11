#!/usr/bin/env bash
# ============================================================================
# VM4 — 10-base.sh: paket backup/monitoring, server waktu, sysctl.
#
# VM4 juga memasang PostgreSQL lokal (bukan untuk produksi) agar uji restore
# bisa dilakukan tanpa menyentuh VM3.
#
# Manual:
#   apt-get install -y rsyslog chrony ufw fail2ban age gnupg openssh-client \
#     pgbadger goaccess postgresql-18 postgresql-client-18 postgresql-contrib-18 \
#     postgresql-18-pgaudit
#   # PGDG ditambahkan seperti di VM3 jika perlu.
#   # pgaudit harus dimuat agar pg_restore bisa membuat extension dari dump VM3:
#   install -d -m 0755 /etc/postgresql/18/main/conf.d
#   printf "shared_preload_libraries = 'pgaudit'\n" \
#     > /etc/postgresql/18/main/conf.d/90-travel-restore.conf
#   pg_ctlcluster 18 main restart
#   # Log terpusat: Debian memakai root:adm, Ubuntu memakai syslog:adm.
#   owner=root; id -u syslog >/dev/null 2>&1 && owner=syslog
#   install -d -m 0750 -o "$owner" -g adm /var/log/remote
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
require_debian
load_env_file "${ENV_FILE:-/etc/travel-app/vm4.env}"

apt_update
apt_install curl gnupg lsb-release ca-certificates openssl ufw rsyslog chrony \
    fail2ban age pgbadger goaccess openssh-client auditd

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
apt_install "postgresql-${PG_VERSION}-pgaudit" || \
    warn "paket pgaudit tidak tersedia; restore dump yang memuat extension pgaudit akan gagal"

if [[ -f "/usr/lib/postgresql/${PG_VERSION}/lib/pgaudit.so" ]]; then
    log "mengaktifkan pgaudit di cluster lokal VM4 untuk uji restore"
    install -d -m 0755 "/etc/postgresql/${PG_VERSION}/main/conf.d"
    cat > "/etc/postgresql/${PG_VERSION}/main/conf.d/90-travel-restore.conf" <<'EOF'
# deploy-vm/vm4-backup/10-base.sh
# pg_restore membuat extension pgaudit dari dump VM3, jadi library harus
# sudah dimuat di cluster lokal ini.
shared_preload_libraries = 'pgaudit'
EOF
    pg_ctlcluster "${PG_VERSION}" main restart
fi

harden_sysctl
set_timezone

log "menjadikan VM4 sumber waktu SEG-MGMT"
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

ensure_dir "${BACKUP_DIR}" 0700 root root
ensure_dir /etc/travel-app 0750 root root
# Debian: root (tidak ada user syslog); Ubuntu: syslog.
REMOTE_LOG_USER=$(rsyslog_file_user)
ensure_dir /var/log/remote 0750 "${REMOTE_LOG_USER}" adm

log "VM4 base selesai. Lanjut 20-rsyslog-server.sh."
