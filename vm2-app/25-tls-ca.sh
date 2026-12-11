#!/usr/bin/env bash
# ============================================================================
# VM2 — 25-tls-ca.sh: pasang CA privat untuk verifikasi TLS ke VM3.
#
# Yang dibutuhkan hanya ca.crt. Private key CA tidak boleh ada di VM2.
#
# Manual:
#   install -d -m 0750 -o root -g www-data /etc/ssl/travel-app
#   install -m 0640 -o root -g www-data ca.crt /etc/ssl/travel-app/ca.crt
#
# Jika VM3 mewajibkan mTLS, siapkan juga client cert (opsional, di luar
# baseline skrip ini) dan isi sslcert/sslkey di render-config.php.
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
load_env_file "${ENV_FILE:-/etc/travel-app/vm2.env}"

CA_SOURCE=${CA_SOURCE:-/root/pki/ca.crt}
[[ -f $CA_SOURCE ]] || die "CA tidak ada: ${CA_SOURCE} (salin ca.crt dari laptop/CA offline)"

ensure_dir /etc/ssl/travel-app 0750 root www-data
install -m 0640 -o root -g www-data "${CA_SOURCE}" /etc/ssl/travel-app/ca.crt

openssl x509 -in /etc/ssl/travel-app/ca.crt -noout -subject -dates

log "CA untuk koneksi DB terpasang di /etc/ssl/travel-app/ca.crt."
