#!/usr/bin/env bash
# ============================================================================
# 00-pki/make-csr.sh — buat private key server + CSR di laptop/Windows.
#
# Catatan: jalur deploy utama sekarang 00-pki/windows/*.ps1 (Windows). Skrip
# ini dipertahankan sebagai referensi POSIX/Linux-WSL.
#
# Pendekatan deploy-vm: seluruh PKI dibuat di laptop/terminal Windows yang
# terpisah dari VM. Tidak ada key yang dibuat di VM.
#
# JALANKAN DI LAPTOP/WINDOWS (Git Bash atau WSL), bukan di VM.
#
# Pakai:
#   PKI_DIR="$HOME/travel-pki" ./make-csr.sh <nama> <CN> <SAN>
#
# Contoh VM1 (lab tanpa DNS, pakai IP eksternal):
#   PKI_DIR="$HOME/travel-pki" ./make-csr.sh vm1 "10.10.1.11" \
#     "IP:10.10.1.11"
#
# Contoh VM3 (dua alamat, karena VM2 memakai SEG-DB dan VM4 memakai SEG-MGMT):
#   PKI_DIR="$HOME/travel-pki" ./make-csr.sh vm3 "10.10.22.13" \
#     "IP:10.10.22.13,IP:10.10.33.13"
#
# Hasil (default PKI_DIR=$HOME/travel-pki):
#   <nama>.key  0600  — private key server, disalin ke VM tujuan
#   <nama>.csr  0644  — ditandatangani di laptop ini
#
# Manual:
#   install -d -m 0700 "$PKI_DIR"
#   openssl req -new -newkey rsa:3072 -nodes \
#     -keyout "$PKI_DIR/vm1.key" -out "$PKI_DIR/vm1.csr" \
#     -subj "/CN=10.10.1.11" \
#     -addext "subjectAltName=IP:10.10.1.11"
#   chmod 0600 "$PKI_DIR/vm1.key"
#   chmod 0644 "$PKI_DIR/vm1.csr"
#
# Catatan: `-nodes` hanya untuk key server. Key CA tidak boleh tanpa passphrase.
# ============================================================================

set -Eeuo pipefail
umask 077

NAME=${1:-}
CN=${2:-}
SAN=${3:-}
PKI_DIR=${PKI_DIR:-$HOME/travel-pki}
KEY_BITS=${KEY_BITS:-3072}

log()  { printf '\n==> %s\n' "$*"; }
warn() { printf 'WARN: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

[[ -n $NAME && -n $CN && -n $SAN ]] || \
    die "pakai: $0 <nama> <CN> <SAN>  (contoh: $0 vm1 10.10.1.11 'IP:10.10.1.11')"
[[ $NAME =~ ^[A-Za-z0-9_-]+$ ]] || die "nama hanya boleh huruf, angka, minus, underscore"
[[ $SAN == *:* ]] || die "SAN harus berformat DNS:... atau IP:..."
command -v openssl >/dev/null || die "openssl tidak ditemukan"

# Git Bash/MSYS di NTFS tidak menegakkan mode POSIX. Jangan biarkan `chmod 0600`
# memberi rasa aman palsu.
if [[ ${OSTYPE:-} == msys* || ${OSTYPE:-} == cygwin* ]] && [[ ${PKI_DIR} == /[A-Za-z]/* ]]; then
    warn "PKI_DIR (${PKI_DIR}) ada di filesystem Windows; mode 0600 tidak ditegakkan."
    warn "simpan di home WSL (ext4) atau lindungi folder dengan BitLocker/EFS."
fi

install -d -m 0700 "${PKI_DIR}"
[[ -f ${PKI_DIR}/${NAME}.key ]] && die "${PKI_DIR}/${NAME}.key sudah ada; jangan ditimpa"
[[ -f ${PKI_DIR}/${NAME}.csr ]] && die "${PKI_DIR}/${NAME}.csr sudah ada; jangan ditimpa"

log "membuat key ${KEY_BITS}-bit dan CSR untuk ${NAME}"
openssl req -new -newkey "rsa:${KEY_BITS}" -nodes \
    -keyout "${PKI_DIR}/${NAME}.key" \
    -out "${PKI_DIR}/${NAME}.csr" \
    -subj "/CN=${CN}" \
    -addext "subjectAltName=${SAN}"

chmod 0600 "${PKI_DIR}/${NAME}.key"
chmod 0644 "${PKI_DIR}/${NAME}.csr"

log "memeriksa CSR"
openssl req -in "${PKI_DIR}/${NAME}.csr" -noout -subject -verify
openssl req -in "${PKI_DIR}/${NAME}.csr" -noout -text \
    | sed -n '/Subject Alternative Name/,+2p'

cat <<EOF

Key + CSR siap di laptop:
  key : ${PKI_DIR}/${NAME}.key  (0600 — disalin ke VM tujuan)
  csr : ${PKI_DIR}/${NAME}.csr  (ditandatangani di laptop ini)

Tandatangani sekarang (masih di laptop/Windows):
  PKI_DIR="${PKI_DIR}" ./sign-cert.sh ${NAME} "${PKI_DIR}/${NAME}.csr" "${SAN}"

Atau buat semuanya sekaligus dengan:
  PKI_DIR="${PKI_DIR}" ./make-cert.sh ${NAME} "${CN}" "${SAN}"

Setelah ditandatangani, salin ${NAME}.crt, ${NAME}.key, dan ca.crt ke
/root/pki/ di VM tujuan, lalu jalankan skrip TLS VM yang bersangkutan.
EOF
