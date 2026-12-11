#!/usr/bin/env bash
# ============================================================================
# VM4 — 50-backup.sh: pasang skrip backup + systemd timer.
#
# Tanpa skrip:
#   install -m 0750 travel-backup.sh /usr/local/sbin/travel-backup.sh
#   tulis /etc/systemd/system/travel-backup.service dan .timer (isi di bawah)
#   systemctl daemon-reload
#   systemctl enable --now travel-backup.timer
#
# Timer hanya diaktifkan jika /etc/travel-app/backup.env sudah ada dan tidak
# berisi placeholder. Untuk percobaan manual:
#   sudo /usr/local/sbin/travel-backup.sh
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
load_env_file "${ENV_FILE:-/etc/travel-app/vm4.env}"

ensure_dir "${BACKUP_DIR}" 0700 root root
ensure_dir /etc/travel-app 0750 root root

install -m 0750 -o root -g root "${SCRIPT_DIR}/travel-backup.sh" /usr/local/sbin/travel-backup.sh
install -m 0640 -o root -g root "${SCRIPT_DIR}/backup.env.example" /etc/travel-app/backup.env.example

cat > /etc/systemd/system/travel-backup.service <<EOF
[Unit]
Description=Travel app PostgreSQL backup (pg_dump + age)
After=network-online.target
Wants=network-online.target
OnFailure=travel-backup-failure.service

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/travel-backup.sh
User=root
Group=root
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true
ReadWritePaths=${BACKUP_DIR} /run/lock
NoNewPrivileges=true
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX
LockPersonality=true
EOF

cat > /etc/systemd/system/travel-backup.timer <<'EOF'
[Unit]
Description=Jadwal backup harian travel app

[Timer]
OnCalendar=*-*-* 02:15:00
Persistent=true
RandomizedDelaySec=300

[Install]
WantedBy=timers.target
EOF

cat > /etc/systemd/system/travel-backup-failure.service <<'EOF'
[Unit]
Description=Catat kegagalan backup ke syslog/log VM4

[Service]
Type=oneshot
ExecStart=/bin/sh -c 'logger -t travel-backup "BACKUP GAGAL: cek journalctl -u travel-backup.service"'
EOF

systemctl daemon-reload

if [[ -f /etc/travel-app/backup.env ]] && ! grep -q '__GANTI__' /etc/travel-app/backup.env; then
    systemctl enable --now travel-backup.timer
    systemctl list-timers travel-backup.timer --no-pager || true
else
    warn "backup.env belum diisi; timer TIDAK diaktifkan"
    warn "salin /etc/travel-app/backup.env.example -> backup.env, isi, lalu:"
    warn "  systemctl enable --now travel-backup.timer"
fi

log "Skrip backup terpasang. Lanjut 60-restore-test.sh."
