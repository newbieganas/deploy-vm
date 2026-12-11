#!/usr/bin/env bash
# ============================================================================
# VM1 — 30-nginx.sh: vhost HTTPS, rate limit, header, dan proxy ke VM2.
#
# Tanpa skrip, file yang ditulis di sini dapat dibuat manual:
#   /etc/nginx/conf.d/00-travel-limits.conf
#   /etc/nginx/snippets/travel-proxy-params.conf
#   /etc/nginx/sites-available/travel-app.conf
#   /etc/rsyslog.d/49-travel-files.conf (lihat configure_rsyslog_imfile)
# lalu:
#   ln -s /etc/nginx/sites-available/travel-app.conf /etc/nginx/sites-enabled/
#   rm -f /etc/nginx/sites-enabled/default
#   nginx -t && systemctl reload nginx
#   systemctl restart rsyslog
#
# Catatan arsitektur:
#   - Hanya VM1 yang mendengar 443 dari jaringan pentest.
#   - VM1 meneruskan HTTP 80 ke VM2 di SEG-APP.
#   - X-Forwarded-For ditulis ULANG dengan $remote_addr, bukan ditambahkan,
#     supaya penyerang tidak bisa memalsukan IP lewat header kiriman sendiri.
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
load_env_file "${ENV_FILE:-/etc/travel-app/vm1.env}"

for file in /etc/ssl/travel-app/vm1.crt /etc/ssl/travel-app/vm1.key /etc/ssl/travel-app/ca.crt; do
    [[ -f $file ]] || die "TLS belum dipasang: $file (jalankan 20-tls.sh)"
done

log "menulis zone rate limit"
cat > /etc/nginx/conf.d/00-travel-limits.conf <<'EOF'
# Login: 10 request/menit per IP, burst kecil.
limit_req_zone $binary_remote_addr zone=travel_login:10m rate=10r/m;
# Aplikasi umum: 30 request/detik per IP.
limit_req_zone $binary_remote_addr zone=travel_app:10m rate=30r/s;
limit_conn_zone $binary_remote_addr zone=travel_conn:10m;
limit_req_status 429;
limit_conn_status 429;

# Jangan log query string mentah: bisa memuat token/PII. $uri sudah tanpa
# query string; method dan status tetap terlihat.
log_format travel_main '$remote_addr - $remote_user [$time_local] '
                       '"$request_method $uri $server_protocol" '
                       '$status $body_bytes_sent "$http_referer" '
                       '"$http_user_agent" rt=$request_time';
EOF

log "menulis parameter proxy bersama"
cat > /etc/nginx/snippets/travel-proxy-params.conf <<EOF
proxy_pass http://travel_app;
proxy_http_version 1.1;
proxy_set_header Host \$host;
proxy_set_header X-Real-IP \$remote_addr;
proxy_set_header X-Forwarded-For \$remote_addr;
proxy_set_header X-Forwarded-Proto \$scheme;
proxy_set_header X-Forwarded-Host \$host;
# Header transport dipasang di edge (lihat server block). Buang salinan dari
# PHP supaya tidak ada header ganda. CSP, Cache-Control, dan X-Request-Id tetap
# berasal dari aplikasi.
proxy_hide_header X-Powered-By;
proxy_hide_header Strict-Transport-Security;
proxy_hide_header X-Content-Type-Options;
proxy_hide_header X-Frame-Options;
proxy_hide_header Referrer-Policy;
proxy_connect_timeout 5s;
proxy_send_timeout 30s;
proxy_read_timeout 30s;
EOF

log "menulis vhost travel-app"
cat > /etc/nginx/sites-available/travel-app.conf <<EOF
upstream travel_app {
    server ${APP_IP}:80;
    keepalive 16;
}

server {
    listen 80;
    server_name ${SERVER_NAME};

    # Satu-satunya port HTTP yang terbuka. Semua diarahkan ke HTTPS.
    return 301 https://\$host\$request_uri;
}

server {
    listen 443 ssl;
    http2 on;
    server_name ${SERVER_NAME};

    ssl_certificate     /etc/ssl/travel-app/vm1.crt;
    ssl_certificate_key /etc/ssl/travel-app/vm1.key;
    ssl_trusted_certificate /etc/ssl/travel-app/ca.crt;

    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_ciphers 'ECDHE-ECDSA-AES128-GCM-SHA256:ECDHE-RSA-AES128-GCM-SHA256:ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-RSA-AES256-GCM-SHA384:ECDHE-ECDSA-CHACHA20-POLY1305:ECDHE-RSA-CHACHA20-POLY1305';
    ssl_prefer_server_ciphers off;
    ssl_session_cache shared:travel_tls:10m;
    ssl_session_timeout 1d;
    ssl_session_tickets off;

    server_tokens off;
    server_name_in_redirect off;
    autoindex off;
    client_max_body_size 1m;
    client_body_timeout 10s;
    client_header_timeout 10s;
    keepalive_timeout 30s;
    large_client_header_buffers 4 8k;

    access_log /var/log/nginx/travel-app.access.log travel_main;
    error_log  /var/log/nginx/travel-app.error.log warn;

    # Header ini juga dikirim aplikasi. Di edge tetap dipasang supaya respons
    # error dari nginx (400/429/502) tidak kehilangan header keamanan.
    add_header Strict-Transport-Security "max-age=31536000; includeSubDomains" always;
    add_header X-Content-Type-Options "nosniff" always;
    add_header X-Frame-Options "DENY" always;
    add_header Referrer-Policy "strict-origin-when-cross-origin" always;
    add_header Permissions-Policy "geolocation=(), camera=(), microphone=(), payment=()" always;
    add_header Cross-Origin-Opener-Policy "same-origin" always;
    add_header Cross-Origin-Resource-Policy "same-origin" always;
    add_header X-XSS-Protection "0" always;

    # Jangan pernah meneruskan dotfile, dump, atau dokumen internal.
    location ~ /\.(?!well-known) { deny all; }
    location ~* \.(?:sql|dump|bak|old|swp|md|env|ini|log|conf)$ { deny all; }

    # Aplikasi menormalkan /login/ menjadi /login. Keduanya harus memakai
    # zone login, bukan zone aplikasi.
    location = /login {
        limit_req zone=travel_login burst=5 nodelay;
        limit_conn travel_conn 20;
        include snippets/travel-proxy-params.conf;
    }

    location = /login/ {
        limit_req zone=travel_login burst=5 nodelay;
        limit_conn travel_conn 20;
        include snippets/travel-proxy-params.conf;
    }

    location / {
        limit_req zone=travel_app burst=60 nodelay;
        limit_conn travel_conn 20;
        include snippets/travel-proxy-params.conf;
    }
}
EOF

ln -sfn /etc/nginx/sites-available/travel-app.conf /etc/nginx/sites-enabled/travel-app.conf
rm -f /etc/nginx/sites-enabled/default

nginx -t
systemctl enable nginx >/dev/null 2>&1 || true
systemctl reload nginx

# Manual: touch file log, chown root:adm, chmod 0640, lalu restart rsyslog.
for log_file in /var/log/nginx/travel-app.access.log /var/log/nginx/travel-app.error.log; do
    touch "$log_file"
    chown root:adm "$log_file"
    chmod 0640 "$log_file"
done
configure_rsyslog_imfile \
    nginx-access /var/log/nginx/travel-app.access.log \
    nginx-error  /var/log/nginx/travel-app.error.log

log "Nginx VM1 siap. Lanjut 40-firewall.sh."
