#!/usr/bin/env bash
# ============================================================================
# VM4 — 70-monitoring.sh: cek backup basi + pola serangan di log terpusat.
#
# Tanpa skrip:
#   install -m 0750 travel-monitoring.sh /usr/local/sbin/travel-monitoring.sh
#   tulis /etc/systemd/system/travel-monitoring.service dan .timer
#   systemctl daemon-reload && systemctl enable --now travel-monitoring.timer
#
# Ambang:
#   - backup SUKSES terakhir > 26 jam  -> exit 2 (alert)
#   - restore test SUKSES terakhir > 8 hari -> warning
#   - pola SQLi/traversal di log -> warning (bukan bukti kompromi)
#
# Skrip ini tidak mengubah firewall. Tindak lanjut tetap manual.
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
load_env_file "${ENV_FILE:-/etc/travel-app/vm4.env}"

cat > /usr/local/sbin/travel-monitoring.sh <<'SCRIPT'
#!/usr/bin/env bash
set -Eeuo pipefail

ENV_FILE=${BACKUP_ENV_FILE:-/etc/travel-app/backup.env}
[[ -r $ENV_FILE ]] || { echo "ERROR: env tidak terbaca: $ENV_FILE" >&2; exit 1; }
# shellcheck disable=SC1090
set -a
. "$ENV_FILE"
set +a

BACKUP_DIR=${BACKUP_DIR:-/var/backups/travel-app}
STALE_SECONDS=$((26 * 3600))
RESTORE_SECONDS=$((8 * 86400))
rc=0
message=""

db_query() {
    PGPASSWORD="${BACKUP_DB_PASSWORD}" \
    PGSSLMODE=verify-full \
    PGSSLROOTCERT="${BACKUP_SSLROOTCERT}" \
    PGCONNECT_TIMEOUT=10 \
    psql -X -q -t -A -v ON_ERROR_STOP=1 \
        -h "${BACKUP_DB_HOST}" -p "${BACKUP_DB_PORT}" \
        -U "${BACKUP_DB_USER}" -d "${BACKUP_DB_NAME}" -c "$1"
}

age_of_last() {
    local jenis=$1
    db_query "SELECT COALESCE(EXTRACT(EPOCH FROM (now() - max(waktu_selesai)))::bigint, -1)
              FROM app.backup_log
              WHERE jenis = '${jenis}' AND status = 'SUKSES';"
}

backup_age=$(age_of_last BACKUP || echo "")
if [[ ! $backup_age =~ ^-?[0-9]+$ ]]; then
    message="Tidak bisa membaca status backup dari database"
    rc=2
elif (( backup_age < 0 )); then
    message="Belum ada backup SUKSES di app.backup_log"
    rc=2
elif (( backup_age > STALE_SECONDS )); then
    message="Backup terakhir ${backup_age} detik lalu (> 26 jam)"
    rc=2
fi

restore_age=$(age_of_last RESTORE_TEST || echo "")
if [[ $restore_age =~ ^-?[0-9]+$ ]] && (( restore_age < 0 || restore_age > RESTORE_SECONDS )); then
    if (( restore_age < 0 )); then
        message="${message:+${message}; }belum ada restore test SUKSES"
    else
        message="${message:+${message}; }restore test terakhir ${restore_age} detik lalu (> 8 hari)"
    fi
    rc=1
fi

# Hitung pola mencurigakan di log yang diteruskan ke VM4.
if [[ -d /var/log/remote ]]; then
    # grep mengembalikan 1 saat tidak ada match; jangan biarkan pipefail
    # menghentikan monitoring justru ketika log bersih. -h + wc -l juga
    # menghitung benar saat hanya ada satu file log.
    hits=$( { grep -Eih \
        'union[[:space:]]+select|\.\./|%2e%2e|/\.git|/\.env|information_schema|sleep\(|benchmark\(' \
        /var/log/remote/*/*.log 2>/dev/null || true; } \
        | wc -l)
    if (( hits > 0 )); then
        message="${message:+${message}; }${hits} baris log cocok pola serangan"
        [[ $rc -eq 0 ]] && rc=1
    fi
fi

if [[ -n $message ]]; then
    logger -t travel-monitor -p daemon.warning "$message"
    echo "WARN: $message"
else
    logger -t travel-monitor -p daemon.info "backup dan restore test dalam batas"
    echo "OK: backup dan restore test dalam batas"
fi

exit "$rc"
SCRIPT
chmod 0750 /usr/local/sbin/travel-monitoring.sh

cat > /etc/systemd/system/travel-monitoring.service <<'EOF'
[Unit]
Description=Cek backup basi dan pola serangan di log VM4
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/travel-monitoring.sh
User=root
Group=root
PrivateTmp=true
NoNewPrivileges=true
EOF

cat > /etc/systemd/system/travel-monitoring.timer <<'EOF'
[Unit]
Description=Pemeriksaan monitoring setiap jam

[Timer]
OnCalendar=hourly
Persistent=true

[Install]
WantedBy=timers.target
EOF

systemctl daemon-reload
if [[ -f /etc/travel-app/backup.env ]] && ! grep -q '__GANTI__' /etc/travel-app/backup.env; then
    systemctl enable --now travel-monitoring.timer
    systemctl list-timers travel-monitoring.timer --no-pager || true
else
    warn "backup.env belum siap; timer monitoring TIDAK diaktifkan"
fi

log "Monitoring terpasang. Lanjut 80-firewall.sh."
