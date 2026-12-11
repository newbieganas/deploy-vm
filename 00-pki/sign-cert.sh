#!/usr/bin/env bash
# ============================================================================
# 00-pki/sign-cert.sh — tandatangani CSR server dengan CA offline.
#
# Catatan: jalur deploy utama sekarang 00-pki/windows/*.ps1 (Windows). Skrip
# ini dipertahankan sebagai referensi POSIX/Linux-WSL.
#
# JALANKAN DI LAPTOP/OFFLINE, di folder yang berisi ca.key + ca.crt.
#
# Pakai:
#   PKI_DIR="$HOME/travel-pki" ./sign-cert.sh <nama> <csr> <SAN>
#
# Contoh:
#   PKI_DIR="$HOME/travel-pki" ./sign-cert.sh vm1 /tmp/vm1.csr \
#     "IP:10.10.1.11"
#   PKI_DIR="$HOME/travel-pki" ./sign-cert.sh vm3 /tmp/vm3.csr \
#     "IP:10.10.22.13,IP:10.10.33.13"
#
# Hasil: $PKI_DIR/<nama>.crt (365 hari, serverAuth).
#
# Manual (tanpa skrip):
#   cat > /tmp/server.ext <<'EOF'
#   subjectAltName=IP:10.10.1.11
#   basicConstraints=CA:FALSE
#   keyUsage=digitalSignature,keyEncipherment
#   extendedKeyUsage=serverAuth
#   subjectKeyIdentifier=hash
#   authorityKeyIdentifier=keyid,issuer
#   EOF
#   # openssl akan meminta passphrase ca.key.
#   openssl x509 -req -in /tmp/vm1.csr -CA "$PKI_DIR/ca.crt" \
#     -CAkey "$PKI_DIR/ca.key" -CAcreateserial -days 365 -sha256 \
#     -extfile /tmp/server.ext -out "$PKI_DIR/vm1.crt"
#   openssl x509 -in "$PKI_DIR/vm1.crt" -noout -subject -issuer -dates \
#     -ext subjectAltName
# ============================================================================

set -Eeuo pipefail
umask 077

NAME=${1:-}
CSR=${2:-}
SAN=${3:-}
PKI_DIR=${PKI_DIR:-$HOME/travel-pki}
DAYS=${DAYS:-365}

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

[[ -n $NAME && -n $CSR && -n $SAN ]] || \
    die "pakai: $0 <nama> <csr> <SAN>"
[[ -f $CSR ]] || die "CSR tidak ada: $CSR"
[[ -f ${PKI_DIR}/ca.key ]] || die "ca.key tidak ada di ${PKI_DIR}"
[[ -f ${PKI_DIR}/ca.crt ]] || die "ca.crt tidak ada di ${PKI_DIR}"
[[ -f ${PKI_DIR}/${NAME}.crt ]] && die "${PKI_DIR}/${NAME}.crt sudah ada; jangan ditimpa"
[[ $SAN == *:* ]] || die "SAN harus berformat DNS:... atau IP:..."
command -v openssl >/dev/null || die "openssl tidak ditemukan"

case "$(hostname)" in
    vm[1-4]*) die "terdeteksi hostname VM; private key CA tidak boleh ada di VM" ;;
esac

log "memeriksa tanda tangan CSR"
openssl req -in "$CSR" -noout -verify >/dev/null \
    || die "CSR tidak valid atau tanda tangannya rusak"

tmp=$(mktemp -d /tmp/travel-sign.XXXXXX)
trap 'rm -rf "$tmp"' EXIT

cat > "${tmp}/server.ext" <<EOF
subjectAltName=${SAN}
basicConstraints=CA:FALSE
keyUsage=digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
subjectKeyIdentifier=hash
authorityKeyIdentifier=keyid,issuer
EOF

log "menandatangani ${NAME} selama ${DAYS} hari (masukkan passphrase ca.key)"
openssl x509 -req \
    -in "$CSR" \
    -CA "${PKI_DIR}/ca.crt" \
    -CAkey "${PKI_DIR}/ca.key" \
    -CAcreateserial \
    -days "${DAYS}" \
    -sha256 \
    -extfile "${tmp}/server.ext" \
    -out "${PKI_DIR}/${NAME}.crt"

chmod 0644 "${PKI_DIR}/${NAME}.crt"

log "memeriksa sertifikat"
openssl x509 -in "${PKI_DIR}/${NAME}.crt" -noout \
    -subject -issuer -dates -ext subjectAltName
openssl verify -CAfile "${PKI_DIR}/ca.crt" "${PKI_DIR}/${NAME}.crt"

# Cocokkan public key CSR dengan sertifikat hasil.
csr_pub=$(openssl req -in "$CSR" -noout -pubkey | sha256sum | awk '{print $1}')
crt_pub=$(openssl x509 -in "${PKI_DIR}/${NAME}.crt" -noout -pubkey | sha256sum | awk '{print $1}')
[[ $csr_pub == "$crt_pub" ]] || die "public key sertifikat tidak cocok dengan CSR"

cat <<EOF

Sertifikat siap: ${PKI_DIR}/${NAME}.crt

Salin ke VM tujuan:
  ${PKI_DIR}/${NAME}.crt  -> /root/pki/${NAME}.crt
  ${PKI_DIR}/ca.crt       -> /root/pki/ca.crt

Private key ${NAME}.key ada di laptop ini dan tidak boleh dibagikan lewat
chat/email/repo. Jalur deployment utama memakai 00-pki/windows/New-TravelCert.ps1.
EOF
