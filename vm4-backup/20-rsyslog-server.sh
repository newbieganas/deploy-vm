#!/usr/bin/env bash
# ============================================================================
# VM4 — 20-rsyslog-server.sh: terima log TCP 514 dari VM1/VM2/VM3.
#
# Manual:
#   owner=root; id -u syslog >/dev/null 2>&1 && owner=syslog
#   install -d -m 0750 -o "$owner" -g adm /var/log/remote
#   tulis /etc/rsyslog.d/10-travel-server.conf (isi di bawah);
#   dirOwner/fileOwner disamakan dengan "$owner"
#   systemctl restart rsyslog
#   ss -lntp | grep :514
#
# File dipisah per host dan program: /var/log/remote/<host>/<program>.log
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
load_env_file "${ENV_FILE:-/etc/travel-app/vm4.env}"

# Debian tidak membuat user syslog (itu kebiasaan Ubuntu); rsyslog Debian
# berjalan sebagai root. Pakai user yang benar-benar ada agar omfile bisa
# membuat subdirektori per host di kedua distro.
REMOTE_LOG_USER=$(rsyslog_file_user)
ensure_dir /var/log/remote 0750 "${REMOTE_LOG_USER}" adm

cat > /etc/rsyslog.d/10-travel-server.conf <<EOF
# deploy-vm/vm4-backup/20-rsyslog-server.sh
module(load="imtcp")
input(type="imtcp" port="514" ruleset="travel_remote")

template(name="travel_remote_file" type="string"
         string="/var/log/remote/%HOSTNAME%/%PROGRAMNAME%.log")

ruleset(name="travel_remote") {
    action(type="omfile"
           dynaFile="travel_remote_file"
           dirCreateMode="0750"
           dirOwner="${REMOTE_LOG_USER}"
           dirGroup="adm"
           fileCreateMode="0640"
           fileOwner="${REMOTE_LOG_USER}"
           fileGroup="adm")
}
EOF

cat > /etc/logrotate.d/travel-remote <<'EOF'
/var/log/remote/*/*.log {
    daily
    rotate 30
    compress
    delaycompress
    missingok
    notifempty
    sharedscripts
    postrotate
        [ -x /usr/lib/rsyslog/rsyslog-rotate ] && /usr/lib/rsyslog/rsyslog-rotate || true
    endscript
}
EOF

systemctl enable rsyslog >/dev/null 2>&1 || true
systemctl restart rsyslog
sleep 1
ss -lntp | grep -q ':514 ' || warn "rsyslog belum mendengar di 514; cek journalctl -u rsyslog"

log "rsyslog server aktif di 514/tcp. Lanjut 30-chrony.sh."
