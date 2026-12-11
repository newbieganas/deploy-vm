#!/usr/bin/env bash
# ============================================================================
# VM2 — 50-nginx.sh: web server internal di SEG-APP.
#
# Nginx di VM2 hanya mendengar port 80 dan hanya boleh diakses dari VM1
# (ditegakkan ufw di 60-firewall.sh). TLS berhenti di VM1.
#
# Manual:
#   tulis /etc/nginx/sites-available/travel-app.conf (isi di bawah)
#   ln -sfn ... /etc/nginx/sites-enabled/travel-app.conf
#   rm -f /etc/nginx/sites-enabled/default
#   nginx -t && systemctl reload nginx
#   tulis /etc/rsyslog.d/49-travel-files.conf (lihat configure_rsyslog_imfile)
#   systemctl restart rsyslog
#   tulis /etc/logrotate.d/travel-app (lihat blok di bawah)
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
load_env_file "${ENV_FILE:-/etc/travel-app/vm2.env}"

PHP_SOCK="/run/php/travel-app.sock"
[[ -S $PHP_SOCK ]] || warn "socket ${PHP_SOCK} belum ada; pastikan PHP-FPM sudah jalan"

[[ -f ${APP_ROOT}/public/index.php ]] || die "aplikasi belum ada di ${APP_ROOT} (jalankan 30-app.sh)"

log "menulis format log tanpa query string"
cat > /etc/nginx/conf.d/00-travel-log.conf <<'EOF'
# $uri tidak memuat query string. Jangan log token/PII dari query.
log_format travel_main '$remote_addr - $remote_user [$time_local] '
                       '"$request_method $uri $server_protocol" '
                       '$status $body_bytes_sent "$http_referer" '
                       '"$http_user_agent" rt=$request_time';
EOF

log "menulis vhost internal travel-app"
cat > /etc/nginx/sites-available/travel-app.conf <<EOF
server {
    listen 80;
    server_name _;

    root ${APP_ROOT}/public;
    index index.php;

    server_tokens off;
    autoindex off;
    client_max_body_size 1m;
    client_body_timeout 10s;
    client_header_timeout 10s;
    keepalive_timeout 30s;
    large_client_header_buffers 4 8k;

    access_log /var/log/nginx/travel-app.access.log travel_main;
    error_log  /var/log/nginx/travel-app.error.log warn;

    # Ambil IP klien dari header yang ditulis ulang VM1. Hanya VM1 yang
    # dipercaya; ini membuat log nginx dan app melihat IP penyerang.
    set_real_ip_from ${PROXY_IP};
    real_ip_header X-Forwarded-For;
    real_ip_recursive on;

    # Lapisan kedua; aplikasi juga mengirim header ini.
    add_header X-Content-Type-Options "nosniff" always;
    add_header X-Frame-Options "DENY" always;
    add_header Referrer-Policy "strict-origin-when-cross-origin" always;

    location / {
        try_files \$uri \$uri/ /index.php?\$query_string;
    }

    location ~ \.php\$ {
        # snippets/fastcgi-php.conf (Debian) sudah memuat try_files
        # \$fastcgi_script_name =404; jangan menambah try_files kedua.
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:${PHP_SOCK};
        fastcgi_read_timeout 30s;
        fastcgi_hide_header X-Powered-By;
    }

    # Tidak ada file internal yang boleh diambil lewat URL.
    location ~ /\.(?!well-known) { deny all; }
    location ~* \.(?:sql|dump|bak|old|swp|md|env|ini|log|conf)$ { deny all; }
}
EOF

ln -sfn /etc/nginx/sites-available/travel-app.conf /etc/nginx/sites-enabled/travel-app.conf
rm -f /etc/nginx/sites-enabled/default

nginx -t
systemctl enable nginx >/dev/null 2>&1 || true
systemctl reload nginx

# Manual: siapkan file log, atur owner/mode (nginx root:adm; app/PHP
# www-data:adm, 0640), lalu tulis 49-travel-files.conf dan restart rsyslog.
for log_file in /var/log/nginx/travel-app.access.log /var/log/nginx/travel-app.error.log; do
    touch "$log_file"
    chown root:adm "$log_file"
    chmod 0640 "$log_file"
done
for log_file in "${APP_ROOT}/var/logs/app.log" \
    /var/log/travel-app/php-error.log /var/log/travel-app/php-fpm.log; do
    touch "$log_file"
    chown www-data:adm "$log_file"
    chmod 0640 "$log_file"
done
configure_rsyslog_imfile \
    nginx-access /var/log/nginx/travel-app.access.log \
    nginx-error  /var/log/nginx/travel-app.error.log \
    travel-app   "${APP_ROOT}/var/logs/app.log" \
    php-error    /var/log/travel-app/php-error.log \
    php-fpm      /var/log/travel-app/php-fpm.log

# Log aplikasi ditulis per request (buka-tulis-tutup), jadi copytruncate aman.
# Log PHP-FPM dipegang proses; pakai create + reload agar file baru dibuka.
PHP_FPM_SERVICE=$(php_fpm_service)
cat > /etc/logrotate.d/travel-app <<EOF
${APP_ROOT}/var/logs/app.log {
    daily
    rotate 14
    compress
    delaycompress
    missingok
    notifempty
    copytruncate
}

/var/log/travel-app/php-error.log
/var/log/travel-app/php-fpm.log {
    daily
    rotate 14
    compress
    delaycompress
    missingok
    notifempty
    create 0640 www-data adm
    sharedscripts
    postrotate
        systemctl reload ${PHP_FPM_SERVICE} >/dev/null 2>&1 || true
    endscript
}
EOF

log "Nginx VM2 siap di port 80 (SEG-APP). Lanjut 60-firewall.sh."
