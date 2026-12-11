#!/usr/bin/env bash
# ============================================================================
# VM2 — 20-php-fpm.sh: PHP-FPM pool khusus aplikasi.
#
# Manual:
#   PHP_VER=$(php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;')
#   install -d -m 0750 -o root -g www-data /var/www/travel-app
#   install -d -m 0750 -o www-data -g www-data \
#     /var/lib/travel-app/sessions /var/log/travel-app
#   tulis /etc/php/$PHP_VER/fpm/conf.d/99-travel.ini  (isi di bawah)
#   tulis /etc/php/$PHP_VER/fpm/pool.d/travel-app.conf (isi di bawah)
#   php-fpm${PHP_VER} -t
#   systemctl restart php${PHP_VER}-fpm
#
# Pool memakai socket Unix, bukan TCP, supaya tidak ada port PHP yang terbuka.
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
load_env_file "${ENV_FILE:-/etc/travel-app/vm2.env}"

PHP_VER=$(php_version)
PHP_ETC="/etc/php/${PHP_VER}/fpm"
PHP_SOCK="/run/php/travel-app.sock"
[[ -d $PHP_ETC ]] || die "PHP-FPM ${PHP_VER} tidak ditemukan di ${PHP_ETC}"

# php-fpm -t memeriksa chdir; 30-app.sh baru menyalin aplikasi. Buat direktori
# induk lebih dulu supaya 20-php-fpm.sh tidak gagal di config test.
ensure_dir "${APP_ROOT}" 0750 root www-data
ensure_dir /var/lib/travel-app/sessions 0750 www-data www-data
ensure_dir /var/log/travel-app 0750 www-data www-data
ensure_dir /run/php 0755 root root

log "menulis konfigurasi PHP ${PHP_VER}"
cat > "${PHP_ETC}/conf.d/99-travel.ini" <<'EOF'
; deploy-vm/vm2-app/20-php-fpm.sh
expose_php = Off
display_errors = Off
display_startup_errors = Off
log_errors = On
error_log = /var/log/travel-app/php-error.log
html_errors = Off

; Session: aplikasi juga mengatur ini lewat ini_set(), ini lapisan kedua.
session.use_strict_mode = 1
session.use_only_cookies = 1
session.use_trans_sid = 0
session.cookie_httponly = 1
session.cookie_samesite = Lax
session.cookie_secure = 1

; Aplikasi tidak butuh URL wrapper atau upload dari internet.
allow_url_fopen = Off
allow_url_include = Off
file_uploads = Off
cgi.fix_pathinfo = 0

; Batasi file yang bisa dibaca proses PHP. Termasuk direktori sertifikat DB
; karena PDO/libpq membaca ca.crt dari sana, dan /var/log/travel-app agar
; error_log PHP tetap bisa ditulis (open_basedir juga membatasi error_log).
open_basedir = /var/www/travel-app:/var/lib/travel-app:/var/log/travel-app:/etc/ssl/travel-app:/usr/share/zoneinfo:/tmp

; Perkakas shell tidak dipakai aplikasi.
disable_functions = exec,passthru,shell_exec,system,proc_open,popen,pcntl_exec,dl

memory_limit = 128M
max_execution_time = 30
post_max_size = 1M
upload_max_filesize = 1M
date.timezone = Asia/Jakarta
EOF

log "menulis pool PHP-FPM"
cat > "${PHP_ETC}/pool.d/travel-app.conf" <<EOF
; deploy-vm/vm2-app/20-php-fpm.sh
[travel-app]
user = www-data
group = www-data

listen = ${PHP_SOCK}
listen.owner = www-data
listen.group = www-data
listen.mode = 0660

pm = dynamic
pm.max_children = 10
pm.start_servers = 2
pm.min_spare_servers = 2
pm.max_spare_servers = 4
pm.max_requests = 500

chdir = /var/www/travel-app
clear_env = yes
catch_workers_output = yes

; Log error FPM tidak boleh masuk ke respons HTTP.
php_admin_value[error_log] = /var/log/travel-app/php-fpm.log
php_admin_flag[log_errors] = on
php_admin_flag[display_errors] = off
php_admin_value[session.save_path] = /var/lib/travel-app/sessions
php_admin_value[open_basedir] = /var/www/travel-app:/var/lib/travel-app:/var/log/travel-app:/etc/ssl/travel-app:/usr/share/zoneinfo:/tmp
EOF

# Debian menyertakan conf.d secara otomatis; pastikan pool default tidak
# mengambil www-data pada socket lain.
if [[ -f ${PHP_ETC}/pool.d/www.conf ]]; then
    backup_file "${PHP_ETC}/pool.d/www.conf"
    mv "${PHP_ETC}/pool.d/www.conf" "${PHP_ETC}/pool.d/www.conf.disabled"
fi

php-fpm"${PHP_VER}" -t
systemctl enable "php${PHP_VER}-fpm" >/dev/null 2>&1 || true
systemctl restart "php${PHP_VER}-fpm"

log "PHP-FPM siap: ${PHP_SOCK}"
