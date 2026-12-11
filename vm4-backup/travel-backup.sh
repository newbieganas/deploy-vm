#!/usr/bin/env bash
# ============================================================================
# travel-backup.sh — jalan di VM4, bukan di webapp.
#
# Alur:
#   1. pg_dump -Fc dari VM3 memakai role ag_backup + TLS verify-full.
#   2. Verifikasi arsip dengan `pg_restore --list`.
#   3. Enkripsi dengan age (kunci publik).
#   4. Hitung SHA-256 file terenkripsi.
#   5. Catat status ke app.fn_catat_backup sebagai ag_backup_status.
#   6. Simpan di /var/backups/travel-app dan hapus yang lebih tua.
#
# Jika langkah mana pun gagal, trap tetap mencatat status GAGAL. Pesan tidak
# memuat password, path lengkap, atau isi dump.
#
# Manual (tanpa systemd):
#   sudo /usr/local/sbin/travel-backup.sh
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
: "${BACKUP_DB_USER:?BACKUP_DB_USER kosong}"
: "${BACKUP_DB_PASSWORD:?BACKUP_DB_PASSWORD kosong}"
: "${BACKUP_STATUS_USER:?BACKUP_STATUS_USER kosong}"
: "${BACKUP_STATUS_PASSWORD:?BACKUP_STATUS_PASSWORD kosong}"
: "${BACKUP_SSLROOTCERT:?BACKUP_SSLROOTCERT kosong}"
: "${AGE_RECIPIENT:?AGE_RECIPIENT kosong}"

BACKUP_DIR=${BACKUP_DIR:-/var/backups/travel-app}
RETENTION_DAYS=${RETENTION_DAYS:-14}

log() { printf '[%s] %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

ts_start=$(date -u +%Y-%m-%dT%H:%M:%SZ)
stamp=$(date -u +%Y%m%dT%H%M%SZ)
file_name="travel_${stamp}.dump.age"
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
  'BACKUP',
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
        record GAGAL "backup gagal (exit ${rc})" || \
            echo "WARN: gagal mencatat status GAGAL ke database" >&2
        recorded=1
    fi
    if [[ $rc -ne 0 && -n ${ALERT_COMMAND:-} ]]; then
        # ALERT_COMMAND berasal dari /etc/travel-app/backup.env (root, 0600).
        bash -c "${ALERT_COMMAND}" || true
    fi
    if [[ -n ${tmp} && -d ${tmp} ]]; then
        rm -rf "$tmp"
    fi
    exit "$rc"
}
trap on_exit EXIT

mkdir -p "$BACKUP_DIR"
exec 9>/run/lock/travel-backup.lock
flock -n 9 || die "backup lain sedang berjalan"

tmp=$(mktemp -d /tmp/travel-backup.XXXXXX)
archive="${tmp}/travel_${stamp}.dump"
encrypted="${BACKUP_DIR}/${file_name}"

[[ -r ${BACKUP_SSLROOTCERT} ]] || die "CA tidak terbaca: ${BACKUP_SSLROOTCERT}"
command -v pg_dump >/dev/null || die "pg_dump tidak ada"
command -v pg_restore >/dev/null || die "pg_restore tidak ada"
command -v age >/dev/null || die "age tidak ada"

log "pg_dump dari ${BACKUP_DB_NAME}"
PGPASSWORD="${BACKUP_DB_PASSWORD}" \
PGSSLMODE=verify-full \
PGSSLROOTCERT="${BACKUP_SSLROOTCERT}" \
PGCONNECT_TIMEOUT=15 \
pg_dump --no-password -Fc -Z 6 \
    -h "${BACKUP_DB_HOST}" -p "${BACKUP_DB_PORT}" \
    -U "${BACKUP_DB_USER}" -d "${BACKUP_DB_NAME}" \
    -f "${archive}"

[[ -s ${archive} ]] || die "dump kosong"

log "verifikasi arsip dengan pg_restore --list"
pg_restore --list "${archive}" >/dev/null

log "enkripsi dengan age"
age --encrypt --recipient "${AGE_RECIPIENT}" \
    --output "${encrypted}" "${archive}"
chmod 0600 "${encrypted}"

checksum=$(sha256sum "${encrypted}" | awk '{print $1}')
size=$(stat -c %s "${encrypted}")
printf '%s  %s\n' "${checksum}" "${file_name}" > "${encrypted}.sha256"
chmod 0600 "${encrypted}.sha256"

# Plaintext hanya hidup di /tmp selama proses; hapus segera.
rm -f "${archive}"

log "retensi ${RETENTION_DAYS} hari"
find "$BACKUP_DIR" -maxdepth 1 -type f -name 'travel_*.dump.age' \
    -mtime +"${RETENTION_DAYS}" -delete
find "$BACKUP_DIR" -maxdepth 1 -type f -name 'travel_*.dump.age.sha256' \
    -mtime +"${RETENTION_DAYS}" -delete

log "mencatat status SUKSES ke app.backup_log"
if ! record SUKSES "pg_dump + age + pg_restore --list OK"; then
    recorded=1
    die "gagal mencatat status SUKSES"
fi
recorded=1

log "selesai: ${file_name} (${size} byte)"
