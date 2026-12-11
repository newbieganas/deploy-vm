#!/usr/bin/env bash
# ============================================================================
# VM3 — 20-tls.sh: pasang sertifikat server PostgreSQL.
#
# Sertifikat harus punya SAN IP 10.10.22.13 dan 10.10.33.13 (DB_HOST dan
# DB_MGMT_HOST). VM2 memakai sslmode=verify-full ke 10.10.22.13, VM4 ke
# 10.10.33.13, jadi keduanya harus cocok.
#
# Sertifikat dibuat di laptop/Windows, bukan di VM3. Tidak ada key yang dibuat
# di VM3; file yang dibawa ke sini hanya vm3.crt, vm3.key, dan ca.crt.
#
# Alur manual di laptop/Windows (PowerShell + openssl.exe):
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\New-TravelCert.ps1 vm3
#
# Setara manual:
#   openssl req -new -newkey rsa:3072 -nodes \
#     -keyout vm3.key -out vm3.csr -subj "/CN=10.10.22.13"
#   printf '%s\n' \
#     'subjectAltName=IP:10.10.22.13,IP:10.10.33.13' \
#     'basicConstraints=CA:FALSE' \
#     'keyUsage=digitalSignature,keyEncipherment' \
#     'extendedKeyUsage=serverAuth' > vm3.ext
#   openssl x509 -req -in vm3.csr -CA ca.crt -CAkey ca.key \
#     -CAcreateserial -days 365 -sha256 -extfile vm3.ext -out vm3.crt
#   # salin vm3.crt, vm3.key, ca.crt ke VM3:/root/pki/
#
# Manual di VM3:
#   install -d -m 0750 -o postgres -g postgres /etc/ssl/travel-app
#   install -m 0644 -o postgres -g postgres vm3.crt /etc/ssl/travel-app/vm3.crt
#   install -m 0600 -o postgres -g postgres vm3.key /etc/ssl/travel-app/vm3.key
#   install -m 0644 -o postgres -g postgres ca.crt   /etc/ssl/travel-app/ca.crt
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
load_env_file "${ENV_FILE:-/etc/travel-app/vm3.env}"

for file in "${TLS_CERT}" "${TLS_KEY}" "${TLS_CA}"; do
    [[ -f $file ]] || die "file TLS tidak ada: $file"
done

log "memeriksa kecocokan sertifikat dan private key"
cert_pub=$(openssl x509 -in "${TLS_CERT}" -noout -pubkey | sha256sum | awk '{print $1}')
key_pub=$(openssl pkey -in "${TLS_KEY}" -pubout | sha256sum | awk '{print $1}')
[[ $cert_pub == "$key_pub" ]] || die "sertifikat dan private key tidak cocok"

log "memeriksa SAN ${DB_HOST} dan ${DB_MGMT_HOST}"
for ip in "${DB_HOST}" "${DB_MGMT_HOST}"; do
    openssl x509 -in "${TLS_CERT}" -noout -checkip "${ip}" >/dev/null \
        || die "SAN sertifikat tidak memuat IP ${ip}"
done

ensure_dir /etc/ssl/travel-app 0750 postgres postgres
install -m 0644 -o postgres -g postgres "${TLS_CERT}" /etc/ssl/travel-app/vm3.crt
install -m 0600 -o postgres -g postgres "${TLS_KEY}"  /etc/ssl/travel-app/vm3.key
install -m 0644 -o postgres -g postgres "${TLS_CA}"   /etc/ssl/travel-app/ca.crt

openssl x509 -in /etc/ssl/travel-app/vm3.crt -noout -subject -issuer -dates

log "TLS VM3 siap. Lanjut 30-postgresql.sh."
