#!/usr/bin/env bash
# ============================================================================
# VM4 — 40-ssh.sh: satu key per tujuan, tanpa forwarding.
#
# Manual:
#   install -d -m 0700 /root/.ssh
#   ssh-keygen -t ed25519 -N '' -C 'vm4@travel-vm1' -f /root/.ssh/travel_vm1_ed25519
#   # ulangi untuk vm2 dan vm3, lalu salin *.pub ke authorized_keys tujuan.
#   # tulis /root/.ssh/config (isi di bawah)
#
# Skrip ini TIDAK menyalin public key ke VM lain. Itu dilakukan manual setelah
# fingerprint host tujuan diverifikasi, supaya tidak ada trust-on-first-use
# otomatis.
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
load_env_file "${ENV_FILE:-/etc/travel-app/vm4.env}"

ensure_dir /root/.ssh 0700 root root

for target in vm1 vm2 vm3; do
    key="/root/.ssh/travel_${target}_ed25519"
    if [[ ! -f $key ]]; then
        log "membuat key ${target}"
        ssh-keygen -q -t ed25519 -N '' -C "vm4@travel-${target}" -f "$key"
    fi
    chmod 0600 "$key"
    chmod 0644 "${key}.pub"
done

cat > /root/.ssh/config <<EOF
# deploy-vm/vm4-backup/40-ssh.sh
# Key khusus per tujuan, tanpa agent/X11 forwarding.

Host vm1
    HostName ${VM1_MGMT_IP}
    User root
    IdentityFile /root/.ssh/travel_vm1_ed25519
    IdentitiesOnly yes
    ForwardAgent no
    ForwardX11 no
    PermitLocalCommand no
    StrictHostKeyChecking yes

Host vm2
    HostName ${VM2_MGMT_IP}
    User root
    IdentityFile /root/.ssh/travel_vm2_ed25519
    IdentitiesOnly yes
    ForwardAgent no
    ForwardX11 no
    PermitLocalCommand no
    StrictHostKeyChecking yes

Host vm3
    HostName ${VM3_MGMT_IP}
    User root
    IdentityFile /root/.ssh/travel_vm3_ed25519
    IdentitiesOnly yes
    ForwardAgent no
    ForwardX11 no
    PermitLocalCommand no
    StrictHostKeyChecking yes
EOF
chmod 0600 /root/.ssh/config

cat <<'EOF'

Public key yang harus dipasang di masing-masing VM:

  VM1: /root/.ssh/travel_vm1_ed25519.pub
  VM2: /root/.ssh/travel_vm2_ed25519.pub
  VM3: /root/.ssh/travel_vm3_ed25519.pub

Di tiap VM tujuan:
  install -d -m 0700 /root/.ssh
  cat >> /root/.ssh/authorized_keys < key.pub
  chmod 0600 /root/.ssh/authorized_keys

Verifikasi fingerprint host dari konsol VMware sebelum menjalankan ssh-keyscan,
lalu isi /root/.ssh/known_hosts secara manual atau dengan ssh-keyscan yang sudah
diverifikasi.
EOF

for target in vm1 vm2 vm3; do
    printf '\n%s:\n' "$target"
    cat "/root/.ssh/travel_${target}_ed25519.pub"
done

log "SSH client VM4 siap. Lanjut 50-backup.sh."
