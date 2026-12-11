#!/usr/bin/env bash
# ============================================================================
# common.sh — helper untuk semua skrip deploy-vm.
#
# File ini TIDAK dijalankan sendiri. Setiap skrip VM melakukan:
#
#   source "$(dirname "$0")/../lib/common.sh"
#
# Semua fungsi di bawah sengaja kecil dan eksplisit supaya blok yang sama bisa
# diketik manual saat VM tidak bisa menjalankan skrip (misalnya rescue mode).
# ============================================================================

set -Eeuo pipefail
umask 027

log()  { printf '\n==> %s\n' "$*"; }
warn() { printf 'WARN: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

require_root() {
    [[ ${EUID:-$(id -u)} -eq 0 ]] || die "jalankan sebagai root: sudo $0"
}

require_debian() {
    [[ -r /etc/os-release ]] || die "/etc/os-release tidak ditemukan"
    # shellcheck disable=SC1091
    . /etc/os-release
    if [[ ${ID:-} != debian ]]; then
        warn "skrip ditulis untuk Debian, terdeteksi ID=${ID:-unknown}"
    fi
}

load_env_file() {
    local file=$1
    [[ -f $file ]] || die "env file tidak ada: $file (salin dari deploy.env.example)"
    set -a
    # shellcheck disable=SC1090
    . "$file"
    set +a
}

apt_update() {
    log "apt-get update"
    DEBIAN_FRONTEND=noninteractive apt-get update
}

apt_install() {
    log "apt-get install: $*"
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "$@"
}

ensure_dir() {
    # ensure_dir <path> <mode> <owner> <group>
    install -d -m "$2" -o "$3" -g "$4" "$1"
}

backup_file() {
    local file=$1
    [[ -e $file ]] || return 0
    local backup
    backup="${file}.bak.$(date +%Y%m%d%H%M%S)"
    cp -a "$file" "$backup"
    log "backup $file -> $backup"
}

install_root_file() {
    # install_root_file <source> <destination> [mode]
    local src=$1 dst=$2 mode=${3:-0644}
    [[ -f $src ]] || die "file sumber tidak ada: $src"
    install -m "$mode" -o root -g root "$src" "$dst"
}

# Hardening dasar yang sama untuk semua VM.
# Manual:
#   cat >/etc/sysctl.d/90-travel-hardening.conf <<'EOF'
#   ...isi di bawah...
#   EOF
#   sysctl --system
harden_sysctl() {
    log "menulis /etc/sysctl.d/90-travel-hardening.conf"
    cat > /etc/sysctl.d/90-travel-hardening.conf <<'EOF'
# Baseline deploy-vm. IPv6 dimatikan sesuai arch-plan.md.
net.ipv6.conf.all.disable_ipv6 = 1
net.ipv6.conf.default.disable_ipv6 = 1

# Jangan pernah meneruskan paket antar-interface.
net.ipv4.ip_forward = 0
net.ipv6.conf.all.forwarding = 0

# Kurangi risiko spoofing dan redirect.
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv4.conf.all.accept_source_route = 0
net.ipv4.conf.default.accept_source_route = 0
net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.default.rp_filter = 1
net.ipv4.tcp_syncookies = 1
EOF
    sysctl --system >/dev/null
}

set_timezone() {
    log "timezone Asia/Jakarta"
    timedatectl set-timezone Asia/Jakarta
}

# Kirim seluruh log ke VM4 lewat TCP 514.
# Manual: tulis file yang sama, lalu `systemctl restart rsyslog`.
configure_rsyslog_client() {
    local server=$1
    log "rsyslog client -> ${server}:514/tcp"
    cat > /etc/rsyslog.d/90-travel-remote.conf <<EOF
# Dikirim ke VM4. queue.type linkedList supaya log tidak hilang saat VM4
# restart sebentar; resumeRetryCount -1 berarti rsyslog terus mencoba.
*.* action(type="omfwd"
           target="${server}"
           port="514"
           protocol="tcp"
           action.resumeRetryCount="-1"
           queue.type="linkedList"
           queue.saveOnShutdown="on")
EOF
    systemctl enable rsyslog >/dev/null 2>&1 || true
    systemctl restart rsyslog
}

# User yang menjalankan rsyslog untuk menulis file log.
# Manual: id -u syslog >/dev/null 2>&1 && echo syslog || echo root
# Debian tidak membuat user syslog; Ubuntu membuatnya.
rsyslog_file_user() {
    if id -u syslog >/dev/null 2>&1; then
        printf 'syslog\n'
    else
        printf 'root\n'
    fi
}

# Kirim file log (nginx/aplikasi) ke VM4 lewat imfile rsyslog.
# Manual:
#   cat >/etc/rsyslog.d/49-travel-files.conf <<'EOF'
#   module(load="imfile" PollingInterval="10")
#   input(type="imfile" File="/path/ke/file.log" Tag="nama-program"
#         Severity="info" Facility="local0" PersistStateInterval="100"
#         reopenOnTruncate="on")
#   EOF
#   systemctl restart rsyslog
# Pemakaian: configure_rsyslog_imfile <tag> <file> [<tag> <file> ...]
configure_rsyslog_imfile() {
    local conf=/etc/rsyslog.d/49-travel-files.conf
    (($# >= 2 && $# % 2 == 0)) || die "configure_rsyslog_imfile butuh pasangan tag/file"
    log "rsyslog imfile: $*"
    {
        printf '# deploy-vm/lib/common.sh configure_rsyslog_imfile\n'
        printf 'module(load="imfile" PollingInterval="10")\n'
        while (($# > 0)); do
            printf 'input(type="imfile"\n      File="%s"\n      Tag="%s"\n      Severity="info"\n      Facility="local0"\n      PersistStateInterval="100"\n      reopenOnTruncate="on")\n' \
                "$2" "$1"
            shift 2
        done
    } > "$conf"
    systemctl enable rsyslog >/dev/null 2>&1 || true
    systemctl restart rsyslog
}

# Sinkronisasi waktu ke VM4. Pool Debian dimatikan karena lab tidak punya
# internet; VM4 adalah sumber waktu lokal.
# Manual: edit /etc/chrony/chrony.conf lalu `systemctl restart chrony`.
configure_chrony_client() {
    local server=$1
    log "chrony client -> ${server}"
    if ! grep -Fq "server ${server} iburst" /etc/chrony/chrony.conf; then
        sed -ri 's/^(pool|server)[[:space:]]/# \1 /' /etc/chrony/chrony.conf || true
        printf '\n# Sumber waktu lokal (VM4)\nserver %s iburst\n' "$server" \
            >> /etc/chrony/chrony.conf
    fi
    systemctl enable chrony >/dev/null 2>&1 || true
    systemctl restart chrony
    chronyc -a 'burst 4/4' >/dev/null 2>&1 || true
}

# Matikan layanan yang tidak dipakai di VM ini.
# Manual: `systemctl disable --now <unit>`.
disable_units() {
    local unit
    for unit in "$@"; do
        if systemctl list-unit-files "$unit" >/dev/null 2>&1; then
            systemctl disable --now "$unit" >/dev/null 2>&1 || true
        fi
    done
}

# Ambil versi PHP (mis. 8.4) dari binary php.
php_version() {
    php -r 'echo PHP_MAJOR_VERSION . "." . PHP_MINOR_VERSION;'
}

# Temukan unit php-fpm yang terpasang.
php_fpm_service() {
    local unit
    unit=$(systemctl list-unit-files --type=service --no-legend 'php*-fpm.service' 2>/dev/null \
        | awk '{print $1; exit}')
    [[ -n $unit ]] || die "unit php-fpm tidak ditemukan; install php-fpm dulu"
    printf '%s\n' "$unit"
}
