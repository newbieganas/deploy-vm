#!/usr/bin/env bash
# ============================================================================
# VM3 — 30-postgresql.sh: konfigurasi cluster PostgreSQL + TLS.
#
# Manual:
#   PG_VER=18
#   cat >/etc/postgresql/$PG_VER/main/conf.d/90-travel.conf <<'EOF'
#   ...isi di bawah...
#   EOF
#   pg_ctlcluster $PG_VER main restart
#   sudo -u postgres psql -Atc 'SHOW ssl;'
#   cat >/etc/rsyslog.d/49-postgresql.conf <<'EOF'
#   module(load="imfile" PollingInterval="10")
#   input(type="imfile"
#         File="/var/log/postgresql/postgresql-$PG_VER-main.log"
#         Tag="postgresql" Severity="info" Facility="local0"
#         PersistStateInterval="100" reopenOnTruncate="on")
#   EOF
#   systemctl restart rsyslog
#
# `ssl=on` baru bisa start setelah 20-tls.sh memasang cert/key.
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
load_env_file "${ENV_FILE:-/etc/travel-app/vm3.env}"

PG_CONF_DIR="/etc/postgresql/${PG_VERSION}/main"
[[ -d $PG_CONF_DIR ]] || die "cluster ${PG_VERSION}/main tidak ada; cek pg_lsclusters"

for file in /etc/ssl/travel-app/vm3.crt /etc/ssl/travel-app/vm3.key /etc/ssl/travel-app/ca.crt; do
    [[ -f $file ]] || die "TLS belum dipasang: $file (jalankan 20-tls.sh)"
done

PGAUDIT_LINE=''
PGAUDIT_LOG_LINES=''
if [[ -f "/usr/lib/postgresql/${PG_VERSION}/lib/pgaudit.so" ]]; then
    PGAUDIT_LINE="shared_preload_libraries = 'pgaudit'"
    PGAUDIT_LOG_LINES="pgaudit.log = 'ddl, role, write'
pgaudit.log_catalog = off"
else
    warn "pgaudit.so tidak ditemukan; pgaudit dilewati"
fi

log "menulis ${PG_CONF_DIR}/conf.d/90-travel.conf"
cat > "${PG_CONF_DIR}/conf.d/90-travel.conf" <<EOF
# deploy-vm/vm3-db/30-postgresql.sh
listen_addresses = '${DB_HOST},${DB_MGMT_HOST}'
port = 5432

password_encryption = 'scram-sha-256'

ssl = on
ssl_cert_file = '/etc/ssl/travel-app/vm3.crt'
ssl_key_file  = '/etc/ssl/travel-app/vm3.key'
ssl_ca_file   = '/etc/ssl/travel-app/ca.crt'
ssl_min_protocol_version = 'TLSv1.2'

${PGAUDIT_LINE}
${PGAUDIT_LOG_LINES}

log_connections = on
log_disconnections = on
log_statement = 'ddl'
log_min_duration_statement = 500
log_line_prefix = '%m [%p] %q%u@%d/%a '
log_timezone = 'Asia/Jakarta'
timezone = 'Asia/Jakarta'

statement_timeout = '10s'
idle_in_transaction_session_timeout = '10s'
lock_timeout = '3s'
max_connections = 50
EOF

# Kirim file log PostgreSQL ke rsyslog supaya diteruskan ke VM4.
cat > /etc/rsyslog.d/49-postgresql.conf <<EOF
module(load="imfile" PollingInterval="10")
input(type="imfile"
      File="/var/log/postgresql/postgresql-${PG_VERSION}-main.log"
      Tag="postgresql"
      Severity="info"
      Facility="local0"
      PersistStateInterval="100"
      reopenOnTruncate="on")
EOF
systemctl restart rsyslog

pg_ctlcluster "${PG_VERSION}" main restart
sleep 1

runuser -u postgres -- psql -Atc 'SHOW ssl;' | grep -qx on \
    || die "PostgreSQL gagal mengaktifkan TLS"
runuser -u postgres -- psql -Atc 'SHOW password_encryption;' | grep -qx scram-sha-256 \
    || die "password_encryption bukan scram-sha-256"

log "PostgreSQL ${PG_VERSION} aktif dengan TLS. Lanjut 40-schema.sh."
