#!/usr/bin/env bash
# ============================================================================
# VM3 — 70-pgaudit.sh: aktifkan extension pgaudit di database aplikasi.
#
# Manual:
#   sudo -u postgres psql -d travel_agensi -c 'CREATE EXTENSION IF NOT EXISTS pgaudit;'
#   sudo -u postgres psql -d travel_agensi -c 'SHOW pgaudit.log;'
#
# `shared_preload_libraries` dan `pgaudit.log` diatur di 30-postgresql.sh.
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
load_env_file "${ENV_FILE:-/etc/travel-app/vm3.env}"

if [[ ! -f "/usr/lib/postgresql/${PG_VERSION}/lib/pgaudit.so" ]]; then
    warn "pgaudit tidak terpasang; lewati. Audit aplikasi tetap berjalan lewat trigger."
    exit 0
fi

runuser -u postgres -- psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" \
    -c 'CREATE EXTENSION IF NOT EXISTS pgaudit;'

runuser -u postgres -- psql -d "${DB_NAME}" -Atc \
    "SELECT extname FROM pg_extension WHERE extname = 'pgaudit';" | grep -qx pgaudit \
    || die "extension pgaudit tidak aktif"

runuser -u postgres -- psql -d "${DB_NAME}" -Atc 'SHOW pgaudit.log;'

log "pgaudit aktif."
