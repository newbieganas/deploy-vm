#!/usr/bin/env bash
# ============================================================================
# VM1 — 20-tls.sh: pasang sertifikat server dari CA privat.
#
# CA dan private key CA TIDAK boleh ada di VM1. Yang dibawa ke VM1 hanya:
#   - vm1.crt  (sertifikat server, sudah ditandatangani di laptop/Windows)
#   - vm1.key  (private key server)
#   - ca.crt   (sertifikat CA untuk verifikasi, bukan private key)
#
# Sertifikat dibuat di laptop/Windows, bukan di VM ini.
#
# Alur manual di laptop/Windows (PowerShell + openssl.exe):
#   1. Buat key + CSR + sertifikat:
#        powershell -NoProfile -ExecutionPolicy Bypass -File .\New-TravelCert.ps1 vm1
#      Setara manual:
#        openssl req -new -newkey rsa:3072 -nodes \
#          -keyout vm1.key -out vm1.csr \
#          -subj "/CN=10.10.1.11" \
#          -addext "subjectAltName=IP:10.10.1.11"
#        printf '%s\n' \
#          'subjectAltName=IP:10.10.1.11' \
#          'basicConstraints=CA:FALSE' \
#          'keyUsage=digitalSignature,keyEncipherment' \
#          'extendedKeyUsage=serverAuth' > vm1.ext
#        openssl x509 -req -in vm1.csr -CA ca.crt -CAkey ca.key \
#          -CAcreateserial -days 365 -sha256 -extfile vm1.ext -out vm1.crt
#   2. Salin vm1.crt, vm1.key, ca.crt ke VM1:/root/pki/
#   3. Set SERVER_NAME=10.10.1.11 di vm1.env (lab tanpa DNS; skrip akan
#      mencocokkan SAN IP), lalu jalankan skrip ini.
#
# Manual:
#   install -d -m 0750 /etc/ssl/travel-app
#   install -m 0644 vm1.crt /etc/ssl/travel-app/vm1.crt
#   install -m 0600 vm1.key /etc/ssl/travel-app/vm1.key
#   install -m 0644 ca.crt   /etc/ssl/travel-app/ca.crt
#   systemctl reload nginx
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
load_env_file "${ENV_FILE:-/etc/travel-app/vm1.env}"

for file in "${TLS_CERT}" "${TLS_KEY}" "${TLS_CA}"; do
    [[ -f $file ]] || die "file TLS tidak ada: $file (lihat komentar di atas)"
done

log "memeriksa kecocokan sertifikat dan private key"
cert_pub=$(openssl x509 -in "${TLS_CERT}" -noout -pubkey | sha256sum | awk '{print $1}')
key_pub=$(openssl pkey -in "${TLS_KEY}" -pubout | sha256sum | awk '{print $1}')
[[ $cert_pub == "$key_pub" ]] || die "sertifikat dan private key tidak cocok"

log "memeriksa SAN sertifikat"
if [[ ${SERVER_NAME} =~ ^[0-9.]+$ ]]; then
    openssl x509 -in "${TLS_CERT}" -noout -checkip "${SERVER_NAME}" >/dev/null \
        || die "SAN sertifikat tidak memuat IP ${SERVER_NAME}"
else
    openssl x509 -in "${TLS_CERT}" -noout -checkhost "${SERVER_NAME}" >/dev/null \
        || die "SAN sertifikat tidak memuat host ${SERVER_NAME}"
fi

log "memasang sertifikat ke /etc/ssl/travel-app"
ensure_dir /etc/ssl/travel-app 0750 root root
install -m 0644 -o root -g root "${TLS_CERT}" /etc/ssl/travel-app/vm1.crt
install -m 0600 -o root -g root "${TLS_KEY}"  /etc/ssl/travel-app/vm1.key
install -m 0644 -o root -g root "${TLS_CA}"   /etc/ssl/travel-app/ca.crt

openssl x509 -in /etc/ssl/travel-app/vm1.crt -noout -subject -issuer -dates

log "TLS VM1 siap. Lanjut 30-nginx.sh."
