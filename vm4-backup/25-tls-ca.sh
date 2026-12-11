#!/usr/bin/env bash
# ============================================================================
# VM4 — 25-tls-ca.sh: pasang CA privat untuk verifikasi TLS ke VM3.
#
# Manual:
#   install -d -m 0750 /etc/ssl/travel-app
#   install -m 0644 ca.crt /etc/ssl/travel-app/ca.crt
# ============================================================================

set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "${SCRIPT_DIR}/../lib/common.sh"

require_root
load_env_file "${ENV_FILE:-/etc/travel-app/vm4.env}"

CA_SOURCE=${CA_SOURCE:-/root/pki/ca.crt}
[[ -f $CA_SOURCE ]] || die "CA tidak ada: ${CA_SOURCE}"

ensure_dir /etc/ssl/travel-app 0750 root root
install -m 0644 -o root -g root "${CA_SOURCE}" /etc/ssl/travel-app/ca.crt
openssl x509 -in /etc/ssl/travel-app/ca.crt -noout -subject -dates

log "CA terpasang untuk pg_dump/psql TLS."
