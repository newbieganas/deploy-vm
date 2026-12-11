#!/usr/bin/env bash
# ============================================================================
# 00-pki/make-ca.sh — buat root CA privat untuk lab travel-app.
#
# Catatan: jalur deploy utama sekarang 00-pki/windows/*.ps1 (Windows). Skrip
# ini dipertahankan sebagai referensi POSIX/Linux-WSL.
#
# JALANKAN DI LAPTOP/OFFLINE, BUKAN DI VM. Hasil:
#   $PKI_DIR/ca.key  (0600, jangan pernah masuk VM)
#   $PKI_DIR/ca.crt  (0644, disalin ke VM)
#
# Pakai:
#   PKI_DIR="$HOME/travel-pki" ./make-ca.sh
#
# Manual (tanpa skrip), dari terminal di laptop:
#   install -d -m 0700 "$PKI_DIR"
#   # genpkey akan meminta passphrase untuk melindungi ca.key.
#   openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:4096 \
#     -aes-256-cbc -out "$PKI_DIR/ca.key"
#   chmod 0600 "$PKI_DIR/ca.key"
#   openssl req -x509 -new -sha256 -days 3650 \
#     -key "$PKI_DIR/ca.key" \
#     -subj "/CN=Travel Lab Private CA/O=Ces Mangkati Lab" \
#     -addext "basicConstraints=critical,CA:TRUE,pathlen:0" \
#     -addext "keyUsage=critical,keyCertSign,cRLSign" \
#     -out "$PKI_DIR/ca.crt"
#   chmod 0644 "$PKI_DIR/ca.crt"
#   openssl x509 -in "$PKI_DIR/ca.crt" -noout -subject -dates -fingerprint -sha256
#
# Skrip ini menolak menimpa ca.key yang sudah ada. Membuat CA baru akan
# memutus kepercayaan semua sertifikat lama.
# ============================================================================

set -Eeuo pipefail
umask 077

PKI_DIR=${PKI_DIR:-$HOME/travel-pki}
CA_DAYS=${CA_DAYS:-3650}

log()  { printf '\n==> %s\n' "$*"; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

command -v openssl >/dev/null || die "openssl tidak ditemukan"

# Jangan pernah menjalankan ini di VM. Cek mudah: hostname VM lab diawali vm1/
# vm2/vm3/vm4, sedangkan laptop tidak.
case "$(hostname)" in
    vm[1-4]*) die "terdeteksi hostname VM ($(hostname)); jalankan di laptop offline" ;;
esac

[[ -f ${PKI_DIR}/ca.key ]] && die "ca.key sudah ada di ${PKI_DIR}; jangan ditimpa"
[[ -f ${PKI_DIR}/ca.crt ]] && die "ca.crt sudah ada di ${PKI_DIR}; jangan ditimpa"

# Passphrase yang salah atau kegagalan openssl bisa meninggalkan ca.key tanpa
# ca.crt. Hapus key yatim itu supaya percobaan berikutnya bisa dimulai bersih.
cleanup_partial_ca() {
    local rc=$?
    if (( rc != 0 )) && [[ -f ${PKI_DIR}/ca.key && ! -f ${PKI_DIR}/ca.crt ]]; then
        rm -f "${PKI_DIR}/ca.key"
        printf 'ERROR: pembuatan CA gagal; ca.key yang belum terpakai dihapus.\n' >&2
    fi
    exit "$rc"
}
trap cleanup_partial_ca EXIT

install -d -m 0700 "${PKI_DIR}"

log "membuat private key CA 4096-bit"
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:4096 \
    -aes-256-cbc -out "${PKI_DIR}/ca.key"
chmod 0600 "${PKI_DIR}/ca.key"

log "membuat sertifikat root CA (${CA_DAYS} hari)"
openssl req -x509 -new -sha256 -days "${CA_DAYS}" \
    -key "${PKI_DIR}/ca.key" \
    -subj "/CN=Travel Lab Private CA/O=Ces Mangkati Lab" \
    -addext "basicConstraints=critical,CA:TRUE,pathlen:0" \
    -addext "keyUsage=critical,keyCertSign,cRLSign" \
    -out "${PKI_DIR}/ca.crt"
chmod 0644 "${PKI_DIR}/ca.crt"

log "selesai"
openssl x509 -in "${PKI_DIR}/ca.crt" -noout \
    -subject -issuer -dates -fingerprint -sha256

cat <<EOF

CA siap di ${PKI_DIR}
  ca.key : ${PKI_DIR}/ca.key  (0600, berpassphrase — JANGAN disalin ke VM)
  ca.crt : ${PKI_DIR}/ca.crt  (0644 — disalin ke VM1, VM2, VM3, VM4)

Langkah berikutnya (jalur Windows, di folder 00-pki/windows):
  powershell -NoProfile -ExecutionPolicy Bypass -File .\New-TravelCert.ps1 vm1
  powershell -NoProfile -ExecutionPolicy Bypass -File .\New-TravelCert.ps1 vm3

Alternatif POSIX: buat key+CSR+cert di laptop ini dengan ./make-cert.sh.
EOF
