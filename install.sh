#!/usr/bin/env bash
set -euo pipefail

REPO_RAW_BASE="https://raw.githubusercontent.com/pedrostefanogv/DiscoveryRMM_Installer"
INSTALLER_REF="${DISCOVERY_INSTALLER_REF:-main}"

if [[ -n "${BASH_SOURCE[0]:-}" && -f "${BASH_SOURCE[0]}" ]]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  LOCAL_BOOTSTRAP="$SCRIPT_DIR/linux/bootstrap_install_discovery.sh"
  if [[ -f "$LOCAL_BOOTSTRAP" ]]; then
    exec bash "$LOCAL_BOOTSTRAP" "$@"
  fi
fi

# Allow --installer-ref <ref> to also select the bootstrap script ref.
prev=""
for arg in "$@"; do
  if [[ "$prev" == "--installer-ref" && -n "$arg" ]]; then
    INSTALLER_REF="$arg"
    break
  fi
  prev="$arg"
done

if [[ ! "$INSTALLER_REF" =~ ^[A-Za-z0-9][A-Za-z0-9._/-]*$ || "$INSTALLER_REF" == *..* ]]; then
  printf '[install][error] Invalid installer ref: %s\n' "$INSTALLER_REF" >&2
  exit 1
fi

if ! command -v curl >/dev/null 2>&1; then
  printf '[install][error] Required command missing: curl\n' >&2
  exit 1
fi

TMP_BOOTSTRAP="$(mktemp /tmp/discovery-installer-bootstrap.XXXXXX.sh)"
trap 'rm -f "$TMP_BOOTSTRAP"' EXIT INT TERM

BOOTSTRAP_URL="${REPO_RAW_BASE}/${INSTALLER_REF}/linux/bootstrap_install_discovery.sh"
curl -fsSL "$BOOTSTRAP_URL" -o "$TMP_BOOTSTRAP"

rc=0
DISCOVERY_INSTALLER_REF="$INSTALLER_REF" bash "$TMP_BOOTSTRAP" "$@" || rc=$?
exit "$rc"
