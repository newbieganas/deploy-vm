#!/usr/bin/env bash
# ============================================================================
# VM3 — 50-pg-hba.sh: hanya VM2 (aplikasi) dan VM4 (backup) yang boleh konek.
#
# Semua koneksi TCP wajib TLS (hostssl). hostnossl ditolak.
# Manual:
#   backup /etc/postgresql/18/main/pg_hba.conf
#   tulis isi baru (lihat heredoc di bawah)
#   pg_ctlcluster 18 main reload
#   sudo -u postgres psql -c "SELECT * FROM pg_hba_file_rules WHERE error IS NOT NULL;"
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
load_env_file "${ENV_FILE:-/etc/travel-app/vm3.env}"

HBA="/etc/postgresql/${PG_VERSION}/main/pg_hba.conf"
[[ -f $HBA ]] || die "pg_hba.conf tidak ada: ${HBA}"

backup_file "$HBA"

log "menulis ${HBA}"
cat > "$HBA" <<EOF
# deploy-vm/vm3-db/50-pg-hba.sh
# TYPE     DATABASE        USER                ADDRESS            METHOD

# Administrasi lokal lewat socket (runuser -u postgres).
local     all             postgres                               peer
local     all             all                                    scram-sha-256

# Aplikasi: hanya ag_* dari VM2 di SEG-DB, hanya lewat TLS.
hostssl   ${DB_NAME}       ag_auth             ${APP_IP}/32       scram-sha-256
hostssl   ${DB_NAME}       ag_sopir            ${APP_IP}/32       scram-sha-256
hostssl   ${DB_NAME}       ag_maint            ${APP_IP}/32       scram-sha-256
hostssl   ${DB_NAME}       ag_tiket            ${APP_IP}/32       scram-sha-256
hostssl   ${DB_NAME}       ag_admin            ${APP_IP}/32       scram-sha-256
hostssl   ${DB_NAME}       ag_super            ${APP_IP}/32       scram-sha-256

# Backup dari VM4.
hostssl   ${DB_NAME}       ag_backup           ${MGMT_IP}/32       scram-sha-256
hostssl   ${DB_NAME}       ag_backup_status    ${MGMT_IP}/32       scram-sha-256

# Semua yang tidak cocok ditolak, termasuk koneksi tanpa TLS.
hostnossl all             all                 0.0.0.0/0          reject
hostnossl all             all                 ::/0               reject
hostssl   all             all                 0.0.0.0/0          reject
hostssl   all             all                 ::/0               reject
EOF

chown postgres:postgres "$HBA"
chmod 0640 "$HBA"

pg_ctlcluster "${PG_VERSION}" main reload
sleep 1

errors=$(runuser -u postgres -- psql -Atc \
    "SELECT count(*) FROM pg_hba_file_rules WHERE error IS NOT NULL;" | tr -d '[:space:]')
[[ $errors == 0 ]] || die "pg_hba.conf punya ${errors} baris error; periksa pg_hba_file_rules"

log "pg_hba.conf valid. Lanjut 60-firewall.sh."
