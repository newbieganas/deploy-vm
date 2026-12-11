#!/usr/bin/env bash
# ============================================================================
# VM3 — 40-schema.sh: buat role, database, skema, seed, dan objek backup.
#
# Skrip ini idempoten untuk instalasi baru:
#   - role dibuat sekali (00_roles.sql memakai CREATE ROLE, bukan IF NOT EXISTS),
#   - database dibuat sekali,
#   - skema 01–07 + verifikasi 99 dijalankan sekali,
#   - 08_backup.sql selalu dijalankan setelah 99 karena 99 menghitung
#     view/function persis seperti sebelum fitur backup ditambahkan, dan 08
#     memakai CREATE ... IF NOT EXISTS / CREATE OR REPLACE sehingga aman diulang.
#
# Untuk instalasi lama yang sudah punya skema, 01–07 dan seed dilewati, tetapi
# 08_backup.sql tetap dijalankan agar role/password/grant backup sinkron.
#
# Manual (file SQL dibaca lewat stdin karena user postgres tidak bisa
# menembus /root; password/hash lewat environment + \getenv supaya tidak
# terlihat di process list, dan logging statement dimatikan per sesi):
#   psql_env() {
#     local db=$1 file=$2; shift 2
#     local v; for v in "$@"; do export "${v^^}"; done
#     { for v in "$@"; do printf '\\getenv %s %s\n' "$v" "${v^^}"; done; cat "$file"; } |
#       HOME=/var/lib/postgresql PGOPTIONS='-c log_statement=none -c log_min_duration_statement=-1 -c pgaudit.log=none' \
#       runuser -p -u postgres -- psql -d "$db"
#   }
#   export AUTH_PW='...' SOPIR_PW='...' MAINT_PW='...' TIKET_PW='...' \
#     ADMIN_PW='...' SUPER_PW='...' BACKUP_PW='...'
#   psql_env postgres database/00_roles.sql auth_pw sopir_pw maint_pw \
#     tiket_pw admin_pw super_pw backup_pw
#   createdb -O ag_owner travel_agensi
#   runuser -p -u postgres -- psql -d travel_agensi < database/01_schema.sql
#   ... 02 sampai 07, lalu 99_verify.sql; 05_seed.sql memakai pola yang sama
#   export HASH_BIMA='...' ... HASH_RINA='...'
#   psql_env travel_agensi database/05_seed.sql hash_bima ... hash_rina
#   export BACKUP_STATUS_PW='...'
#   psql_env travel_agensi database/08_backup.sql backup_status_pw
#   # Hapus -c pgaudit.log=none jika pgaudit tidak dipasang.
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
load_env_file "${ENV_FILE:-/etc/travel-app/vm3.env}"
load_env_file "${DB_ENV_FILE:-/etc/travel-app/db.env}"

SQL_DIR="${SOURCE_DIR}/database"
[[ -d $SQL_DIR ]] || die "direktori SQL tidak ada: ${SQL_DIR}"
[[ $DB_NAME =~ ^[A-Za-z0-9_]+$ ]] || die "DB_NAME tidak valid"

for name in AUTH_PW SOPIR_PW MAINT_PW TIKET_PW ADMIN_PW SUPER_PW BACKUP_PW BACKUP_STATUS_PW \
    SEED_BIMA_PW SEED_MIKEL_PW SEED_RAJA_PW SEED_RYAN_PW SEED_SABILAR_PW \
    SEED_ANDI_PW SEED_MAYA_PW SEED_JOKO_PW SEED_RINA_PW; do
    value=${!name:-}
    [[ -n $value && $value != '__GANTI__' ]] || die "${name} belum diisi di db.env"
done

seed_hash() {
    # shellcheck disable=SC2016 # kode PHP sengaja memakai tanda kutip tunggal
    php -r '
        $options = ["memory_cost" => 65536, "time_cost" => 3, "threads" => 2];
        $hash = password_hash($argv[1], PASSWORD_ARGON2ID, $options);
        if (!is_string($hash) || !str_starts_with($hash, "\$argon2id\$")) {
            fwrite(STDERR, "Gagal membuat hash Argon2id\n");
            exit(1);
        }
        echo $hash;
    ' "$1"
}

psql_postgres() {
    runuser -u postgres -- psql -v ON_ERROR_STOP=1 -d postgres "$@"
}

psql_db() {
    runuser -u postgres -- psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" "$@"
}

psql_db_file() {
    local file=$1
    shift
    # Redirect dilakukan shell root; user postgres tidak perlu menembus /root.
    runuser -u postgres -- psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" "$@" < "$file"
}

# File yang memuat password/hash dijalankan dengan logging per sesi dimatikan.
# PGOPTIONS berlaku sejak koneksi dibuat, sebelum statement pertama. Nilai
# rahasia dikirim lewat environment + \getenv, bukan argv, supaya tidak muncul
# di process list.
psql_sensitive_file() {
    local db=$1 file=$2
    shift 2
    local var envvar
    for var in "$@"; do
        envvar=${var^^}
        [[ -n ${!envvar:-} ]] || die "variabel ${envvar} kosong"
        export "${envvar:?}"
    done
    local pgoptions="-c log_statement=none -c log_min_duration_statement=-1"
    if [[ ${PGAUDIT_LOADED:-0} == 1 ]]; then
        pgoptions+=" -c pgaudit.log=none"
    fi
    {
        for var in "$@"; do
            printf '\\getenv %s %s\n' "$var" "${var^^}"
        done
        cat "$file"
    } | HOME=/var/lib/postgresql PGOPTIONS="${pgoptions}" \
        runuser -p -u postgres -- psql -v ON_ERROR_STOP=1 -d "$db"
}

# pgaudit.log hanya ada jika library benar-benar dimuat. Cek runtime, bukan
# sekadar keberadaan .so, supaya PGOPTIONS tidak ditolak saat cluster belum
# memuat pgaudit.
PGAUDIT_LOADED=0
if [[ -f "/usr/lib/postgresql/${PG_VERSION}/lib/pgaudit.so" ]]; then
    if runuser -u postgres -- \
        psql -X -Atc "SELECT 1 FROM pg_settings WHERE name = 'pgaudit.log'" 2>/dev/null \
        | grep -qx 1; then
        PGAUDIT_LOADED=1
    fi
fi

if ! psql_postgres -Atc "SELECT 1 FROM pg_roles WHERE rolname = 'ag_owner'" | grep -qx 1; then
    log "membuat role database dari 00_roles.sql (logging statement dimatikan)"
    psql_sensitive_file postgres "${SQL_DIR}/00_roles.sql" \
        auth_pw sopir_pw maint_pw tiket_pw admin_pw super_pw backup_pw
else
    warn "role sudah ada; 00_roles.sql dilewati (rotasi password manual jika perlu)"
fi

if ! psql_postgres -Atc "SELECT 1 FROM pg_database WHERE datname = '${DB_NAME}'" | grep -qx 1; then
    log "membuat database ${DB_NAME}"
    runuser -u postgres -- createdb -O ag_owner "${DB_NAME}"
else
    warn "database ${DB_NAME} sudah ada"
fi

if ! psql_db -Atc "SELECT 1 FROM information_schema.schemata WHERE schema_name = 'app'" | grep -qx 1; then
    log "membuat skema, view, function, seed, audit, dan grant"
    for file in 01_schema 02_helpers 03_views 04_functions; do
        log "  ${file}.sql"
        psql_db_file "${SQL_DIR}/${file}.sql"
    done

    log "  menghasilkan hash Argon2id akun seed"
    HASH_BIMA=$(seed_hash "${SEED_BIMA_PW}")
    HASH_MIKEL=$(seed_hash "${SEED_MIKEL_PW}")
    HASH_RAJA=$(seed_hash "${SEED_RAJA_PW}")
    HASH_RYAN=$(seed_hash "${SEED_RYAN_PW}")
    HASH_SABILAR=$(seed_hash "${SEED_SABILAR_PW}")
    HASH_ANDI=$(seed_hash "${SEED_ANDI_PW}")
    HASH_MAYA=$(seed_hash "${SEED_MAYA_PW}")
    HASH_JOKO=$(seed_hash "${SEED_JOKO_PW}")
    HASH_RINA=$(seed_hash "${SEED_RINA_PW}")
    export HASH_BIMA HASH_MIKEL HASH_RAJA HASH_RYAN HASH_SABILAR \
        HASH_ANDI HASH_MAYA HASH_JOKO HASH_RINA

    log "  05_seed.sql (logging statement dimatikan)"
    psql_sensitive_file "${DB_NAME}" "${SQL_DIR}/05_seed.sql" \
        hash_bima hash_mikel hash_raja hash_ryan hash_sabilar \
        hash_andi hash_maya hash_joko hash_rina

    for file in 06_audit 07_grants; do
        log "  ${file}.sql"
        psql_db_file "${SQL_DIR}/${file}.sql"
    done

    log "menjalankan verifikasi instalasi 99_verify.sql"
    psql_db_file "${SQL_DIR}/99_verify.sql"

else
    warn "skema app sudah ada; 01–07 dan seed dilewati"
fi

# 08_backup.sql idempoten: CREATE ... IF NOT EXISTS, CREATE OR REPLACE, dan
# grant ulang. Selalu dijalankan supaya role ag_backup_status serta password
# dari db.env tetap sinkron walaupun tabel backup_log sudah ada.
log "menjalankan 08_backup.sql (idempoten, logging statement dimatikan)"
psql_sensitive_file "${DB_NAME}" "${SQL_DIR}/08_backup.sql" \
    backup_status_pw

log "schema/seed/backup selesai. Lanjut 50-pg-hba.sh."
