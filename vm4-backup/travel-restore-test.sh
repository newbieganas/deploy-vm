#!/usr/bin/env bash
# ============================================================================
# travel-restore-test.sh — uji restore di PostgreSQL lokal VM4.
#
# Alur:
#   1. Ambil file backup terenkripsi terbaru.
#   2. Dekripsi dengan age (private key lokal).
#   3. `pg_restore --list` untuk memeriksa arsip.
#   4. Restore ke database lokal sementara di VM4.
#   5. Cek beberapa tabel inti, lalu hapus database uji.
#   6. Catat RESTORE_TEST ke app.fn_catat_backup.
#
# Database uji TIDAK pernah menyentuh VM3.
# Manual:
#   sudo /usr/local/sbin/travel-restore-test.sh
# ============================================================================

set -Eeuo pipefail
umask 077

ENV_FILE=${BACKUP_ENV_FILE:-/etc/travel-app/backup.env}
[[ -r $ENV_FILE ]] || { echo "ERROR: env tidak terbaca: $ENV_FILE" >&2; exit 1; }
set -a
# shellcheck disable=SC1090
. "$ENV_FILE"
set +a

: "${BACKUP_DB_HOST:?BACKUP_DB_HOST kosong}"
: "${BACKUP_DB_PORT:?BACKUP_DB_PORT kosong}"
: "${BACKUP_DB_NAME:?BACKUP_DB_NAME kosong}"
: "${BACKUP_STATUS_USER:?BACKUP_STATUS_USER kosong}"
: "${BACKUP_STATUS_PASSWORD:?BACKUP_STATUS_PASSWORD kosong}"
: "${BACKUP_SSLROOTCERT:?BACKUP_SSLROOTCERT kosong}"
: "${AGE_IDENTITY:?AGE_IDENTITY kosong}"

# Shared lock: restore boleh jalan bersamaan dengan pembaca, tetapi tidak
# saat backup sedang menulis file baru.
exec 9>/run/lock/travel-backup.lock
flock -s 9

BACKUP_DIR=${BACKUP_DIR:-/var/backups/travel-app}
RESTORE_TEST_DB=${RESTORE_TEST_DB:-travel_restore_test}
[[ $RESTORE_TEST_DB =~ ^[A-Za-z0-9_]+$ ]] || { echo "ERROR: nama DB uji tidak valid" >&2; exit 1; }

log() { printf '[%s] %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

ts_start=$(date -u +%Y-%m-%dT%H:%M:%SZ)
latest=""
file_name=""
size=0
checksum=""
recorded=0
tmp=""

record() {
    local status=$1
    local message=$2
    local finished
    finished=$(date -u +%Y-%m-%dT%H:%M:%SZ)

    PGPASSWORD="${BACKUP_STATUS_PASSWORD}" \
    PGSSLMODE=verify-full \
    PGSSLROOTCERT="${BACKUP_SSLROOTCERT}" \
    PGCONNECT_TIMEOUT=10 \
    psql -X -q -t -A -v ON_ERROR_STOP=1 \
        -h "${BACKUP_DB_HOST}" -p "${BACKUP_DB_PORT}" \
        -U "${BACKUP_STATUS_USER}" -d "${BACKUP_DB_NAME}" \
        -v mulai="${ts_start}" \
        -v selesai="${finished}" \
        -v status="${status}" \
        -v file="${file_name}" \
        -v ukuran="${size}" \
        -v checksum="${checksum}" \
        -v pesan="${message}" \
        -v oleh="$(hostname):$(id -un)" >/dev/null <<'SQL'
SELECT app.fn_catat_backup(
  :'mulai'::timestamptz,
  :'selesai'::timestamptz,
  'RESTORE_TEST',
  :'status',
  :'file',
  :'ukuran'::bigint,
  :'checksum',
  :'pesan',
  :'oleh'
);
SQL
}

on_exit() {
    local rc=$?
    if [[ ${recorded} -eq 0 ]]; then
        record GAGAL "restore test gagal (exit ${rc})" || \
            echo "WARN: gagal mencatat status GAGAL ke database" >&2
        recorded=1
    fi
    if [[ -n ${tmp} && -d ${tmp} ]]; then
        rm -rf "$tmp"
    fi
    # Database uji selalu dihapus, termasuk saat gagal, supaya tidak menumpuk.
    runuser -u postgres -- dropdb --if-exists "${RESTORE_TEST_DB}" >/dev/null 2>&1 || true
    exit "$rc"
}
trap on_exit EXIT

latest=$(find "$BACKUP_DIR" -maxdepth 1 -type f -name 'travel_*.dump.age' \
    -printf '%T@ %p\n' | sort -n | tail -1 | cut -d' ' -f2-)
[[ -n $latest && -f $latest ]] || die "tidak ada file backup di ${BACKUP_DIR}"
file_name=$(basename "$latest")
size=$(stat -c %s "$latest")
if [[ -f "${latest}.sha256" ]]; then
    checksum=$(awk '{print $1}' "${latest}.sha256")
fi
[[ -r ${AGE_IDENTITY} ]] || die "private key age tidak terbaca: ${AGE_IDENTITY}"

tmp=$(mktemp -d /tmp/travel-restore.XXXXXX)
plain="${tmp}/${file_name%.age}"

log "dekripsi ${file_name}"
age --decrypt --identity "${AGE_IDENTITY}" --output "${plain}" "${latest}"

log "verifikasi arsip"
pg_restore --list "${plain}" >/dev/null

# File sementara harus bisa dibaca user postgres untuk pg_restore.
chown -R postgres:postgres "${tmp}"
chmod 0700 "${tmp}"
chmod 0600 "${plain}"

systemctl is-active --quiet postgresql || die "PostgreSQL lokal VM4 tidak aktif"
pg_isready -q || die "PostgreSQL lokal VM4 tidak menerima koneksi"

# Role global tidak ikut pg_dump. Buat versi NOLOGIN di cluster uji supaya
# ALTER ... OWNER TO dan ALTER DEFAULT PRIVILEGES bisa dipulihkan.
for role in ag_owner ag_auth ag_sopir ag_maint ag_tiket ag_admin ag_super ag_backup ag_backup_status; do
    if ! runuser -u postgres -- psql -Atc "SELECT 1 FROM pg_roles WHERE rolname = '${role}'" | grep -qx 1; then
        runuser -u postgres -- psql -q -c "CREATE ROLE ${role} NOLOGIN" >/dev/null
    fi
done

log "restore ke database lokal ${RESTORE_TEST_DB}"
runuser -u postgres -- dropdb --if-exists "${RESTORE_TEST_DB}"
runuser -u postgres -- createdb "${RESTORE_TEST_DB}"
runuser -u postgres -- pg_restore --exit-on-error --no-owner --no-privileges \
    -d "${RESTORE_TEST_DB}" "${plain}"

log "cek data inti"
akun=$(runuser -u postgres -- psql -d "${RESTORE_TEST_DB}" -Atc \
    'SELECT count(*) FROM app.akun_pengguna;')
[[ ${akun:-0} -ge 1 ]] || die "tabel akun_pengguna kosong setelah restore"

tabel=$(runuser -u postgres -- psql -d "${RESTORE_TEST_DB}" -Atc \
    "SELECT count(*) FROM information_schema.tables WHERE table_schema = 'app';")
[[ ${tabel:-0} -ge 10 ]] || die "jumlah tabel app terlalu sedikit setelah restore: ${tabel}"

log "mencatat status RESTORE_TEST SUKSES"
if ! record SUKSES "restore ke PostgreSQL lokal OK (akun=${akun}, tabel=${tabel})"; then
    recorded=1
    die "gagal mencatat status SUKSES"
fi
recorded=1

log "selesai: ${file_name}"
