#!/usr/bin/env bash
# ============================================================================
# 00-pki/make-cert.sh — buat key + CSR + sertifikat server sekaligus di laptop.
#
# Catatan: jalur deploy utama sekarang 00-pki/windows/*.ps1 (Windows). Skrip
# ini dipertahankan sebagai referensi POSIX/Linux-WSL.
#
# JALANKAN DI LAPTOP/WINDOWS (Git Bash atau WSL) yang menyimpan ca.key.
# Tidak ada langkah PKI yang dijalankan di VM.
#
# Pakai:
#   PKI_DIR="$HOME/travel-pki" ./make-cert.sh <nama> <CN> <SAN>
#
# Contoh VM1:
#   PKI_DIR="$HOME/travel-pki" ./make-cert.sh vm1 \
#     "10.10.1.11" "IP:10.10.1.11"
#
# Contoh VM3:
#   PKI_DIR="$HOME/travel-pki" ./make-cert.sh vm3 \
#     "10.10.22.13" "IP:10.10.22.13,IP:10.10.33.13"
#
# Script ini memanggil make-csr.sh lalu sign-cert.sh. Passphrase ca.key
# ditanyakan saat penandatanganan. Jika penandatanganan gagal, key + CSR tetap
# ada; jalankan ulang make-cert.sh (pasangan yang ada dipakai) atau
# sign-cert.sh secara manual.
#
# Manual:
#   PKI_DIR="$PKI_DIR" ./make-csr.sh <nama> <CN> <SAN>
#   PKI_DIR="$PKI_DIR" ./sign-cert.sh <nama> "$PKI_DIR/<nama>.csr" <SAN>
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

NAME=${1:-}
CN=${2:-}
SAN=${3:-}
PKI_DIR=${PKI_DIR:-$HOME/travel-pki}
export PKI_DIR

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

[[ -n $NAME && -n $CN && -n $SAN ]] || \
    die "pakai: $0 <nama> <CN> <SAN>  (contoh: $0 vm1 10.10.1.11 'IP:10.10.1.11')"

[[ -f ${PKI_DIR}/ca.key && -f ${PKI_DIR}/ca.crt ]] || \
    die "CA belum siap di ${PKI_DIR}; jalankan make-ca.sh lebih dulu"

[[ -f ${PKI_DIR}/${NAME}.crt ]] && die "${PKI_DIR}/${NAME}.crt sudah ada; jangan ditimpa"

if [[ -f ${PKI_DIR}/${NAME}.key || -f ${PKI_DIR}/${NAME}.csr ]]; then
    [[ -f ${PKI_DIR}/${NAME}.key && -f ${PKI_DIR}/${NAME}.csr ]] || \
        die "${NAME}.key/.csr hanya ada salah satu; periksa ${PKI_DIR} sebelum lanjut"

    log "memakai key + CSR yang sudah ada untuk ${NAME}"
    csr_pub=$(openssl req -in "${PKI_DIR}/${NAME}.csr" -noout -pubkey | sha256sum | awk '{print $1}')
    key_pub=$(openssl pkey -in "${PKI_DIR}/${NAME}.key" -pubout | sha256sum | awk '{print $1}')
    [[ $csr_pub == "$key_pub" ]] || \
        die "public key ${NAME}.key tidak cocok dengan ${NAME}.csr"
else
    "${SCRIPT_DIR}/make-csr.sh" "$NAME" "$CN" "$SAN"
fi

"${SCRIPT_DIR}/sign-cert.sh" "$NAME" "${PKI_DIR}/${NAME}.csr" "$SAN"
