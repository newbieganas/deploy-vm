#!/usr/bin/env bash
# ============================================================================
# VM4 — 60-restore-test.sh: pasang uji restore mingguan.
#
# Tanpa skrip:
#   install -m 0750 travel-restore-test.sh /usr/local/sbin/travel-restore-test.sh
#   tulis /etc/systemd/system/travel-restore-test.service dan .timer
#   systemctl daemon-reload
#   systemctl enable --now travel-restore-test.timer
#
# Timer hanya diaktifkan jika backup.env ada, AGE_IDENTITY bisa dibaca, dan
# private key age sudah dipasang.
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
load_env_file "${ENV_FILE:-/etc/travel-app/vm4.env}"

install -m 0750 -o root -g root \
    "${SCRIPT_DIR}/travel-restore-test.sh" /usr/local/sbin/travel-restore-test.sh

cat > /etc/systemd/system/travel-restore-test.service <<EOF
[Unit]
Description=Uji restore backup travel app ke PostgreSQL lokal
After=network-online.target postgresql.service
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/travel-restore-test.sh
User=root
Group=root
PrivateTmp=true
NoNewPrivileges=true
ReadWritePaths=/run/lock
EOF

cat > /etc/systemd/system/travel-restore-test.timer <<'EOF'
[Unit]
Description=Uji restore mingguan

[Timer]
OnCalendar=Sun *-*-* 03:30:00
Persistent=true

[Install]
WantedBy=timers.target
EOF

systemctl daemon-reload

if [[ -f /etc/travel-app/backup.env ]] \
    && ! grep -q '__GANTI__' /etc/travel-app/backup.env \
    && [[ -r /etc/travel-app/age.key ]]; then
    systemctl enable --now travel-restore-test.timer
    systemctl list-timers travel-restore-test.timer --no-pager || true
else
    warn "backup.env/age.key belum siap; timer restore TIDAK diaktifkan"
    warn "setelah siap: systemctl enable --now travel-restore-test.timer"
fi

log "Uji restore terpasang. Lanjut 70-monitoring.sh."
