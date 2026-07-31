#!/usr/bin/env bash
#
# multiroom-speaker bootstrap
# ---------------------------
# Turns this Raspberry Pi into a synchronized multi-room audio client.
#
# It installs Ansible + git if needed, fetches this repository, and runs the
# provisioning playbook locally. Safe to re-run: it only changes what is out of date.
#
# Usage:
#   curl -sSL https://raw.githubusercontent.com/Mackro/multiroom-speaker/master/bootstrap.sh | bash
# or, from a local clone:
#   sudo ./bootstrap.sh
#
# Environment overrides (optional):
#   REPO_URL   Git URL to clone (default: this repo on GitHub)
#   REPO_REF   Git branch/tag to check out (default: master)
#   INSTALL_DIR  Where to place the repo (default: /opt/multiroom-speaker)
#   TAGS         Comma-separated Ansible tags to limit the run
#   SKIP_UPDATE  If set to 1, do not git pull an existing checkout

set -euo pipefail

REPO_URL="${REPO_URL:-https://github.com/Mackro/multiroom-speaker.git}"
REPO_REF="${REPO_REF:-master}"
INSTALL_DIR="${INSTALL_DIR:-/opt/multiroom-speaker}"
TAGS="${TAGS:-}"
SKIP_UPDATE="${SKIP_UPDATE:-0}"

log()  { printf '\033[1;34m[multiroom-speaker]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[multiroom-speaker]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[multiroom-speaker]\033[0m %s\n' "$*" >&2; exit 1; }

# ---------------------------------------------------------------------------
# Privilege handling: we need root for apt + system config. Re-exec via sudo if
# not already root.
# ---------------------------------------------------------------------------
SUDO=""
if [ "$(id -u)" -ne 0 ]; then
  if command -v sudo >/dev/null 2>&1; then
    SUDO="sudo"
  else
    die "This tool needs root privileges and 'sudo' is not available. Run as root."
  fi
fi

# ---------------------------------------------------------------------------
# Sanity checks
# ---------------------------------------------------------------------------
if ! command -v apt-get >/dev/null 2>&1; then
  die "apt-get not found. This tool targets Raspberry Pi OS / Debian."
fi

if [ ! -e /proc/device-tree/model ] || ! grep -qi "raspberry pi" /proc/device-tree/model 2>/dev/null; then
  warn "This does not look like a Raspberry Pi. Continuing anyway, but audio-hardware detection may not apply."
fi

# ---------------------------------------------------------------------------
# Dependencies: git + ansible. Only install what's missing (idempotent).
# ---------------------------------------------------------------------------
APT_UPDATED=0
apt_update_once() {
  if [ "$APT_UPDATED" -eq 0 ]; then
    log "Updating apt package index..."
    $SUDO apt-get update -qq
    APT_UPDATED=1
  fi
}

ensure_pkg() {
  # ensure_pkg <command> <apt-package>
  local cmd="$1" pkg="$2"
  if command -v "$cmd" >/dev/null 2>&1; then
    log "$cmd already present."
    return 0
  fi
  apt_update_once
  log "Installing $pkg..."
  $SUDO apt-get install -y --no-install-recommends "$pkg"
}

ensure_pkg git git
ensure_pkg ansible-playbook ansible

# ---------------------------------------------------------------------------
# Fetch or update the repository.
# If we are already running from inside a checkout, use it in place.
# ---------------------------------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" >/dev/null 2>&1 && pwd)"

if [ -f "$SCRIPT_DIR/ansible/site.yml" ]; then
  log "Running from local checkout at $SCRIPT_DIR"
  INSTALL_DIR="$SCRIPT_DIR"
elif [ -d "$INSTALL_DIR/.git" ]; then
  if [ "$SKIP_UPDATE" != "1" ]; then
    log "Updating existing checkout at $INSTALL_DIR..."
    $SUDO git -C "$INSTALL_DIR" fetch --quiet origin "$REPO_REF"
    $SUDO git -C "$INSTALL_DIR" checkout --quiet "$REPO_REF"
    $SUDO git -C "$INSTALL_DIR" reset --hard --quiet "origin/$REPO_REF"
  else
    log "Using existing checkout at $INSTALL_DIR (update skipped)."
  fi
else
  log "Cloning $REPO_URL ($REPO_REF) into $INSTALL_DIR..."
  $SUDO mkdir -p "$INSTALL_DIR"
  $SUDO git clone --quiet --branch "$REPO_REF" "$REPO_URL" "$INSTALL_DIR"
fi

# ---------------------------------------------------------------------------
# Run the playbook locally.
# ---------------------------------------------------------------------------
PLAYBOOK="$INSTALL_DIR/ansible/site.yml"
INVENTORY="$INSTALL_DIR/ansible/inventory.ini"
[ -f "$PLAYBOOK" ] || die "Playbook not found at $PLAYBOOK"

ANSIBLE_ARGS=(
  -i "$INVENTORY"
  --connection local
)
if [ -n "$TAGS" ]; then
  ANSIBLE_ARGS+=(--tags "$TAGS")
fi

log "Running Ansible playbook..."
cd "$INSTALL_DIR/ansible"

# First-run prompts need a real terminal. When the script is piped (curl | bash)
# stdin is the pipe, so attach /dev/tty for the playbook if one is available.
# ANSIBLE_STDOUT_CALLBACK=default keeps the changed/ok summary visible.
if [ -r /dev/tty ]; then
  $SUDO env ANSIBLE_LOCALHOST_WARNING=False ANSIBLE_INVENTORY_UNPARSED_WARNING=False \
    ansible-playbook "${ANSIBLE_ARGS[@]}" "$PLAYBOOK" < /dev/tty
else
  $SUDO env ANSIBLE_LOCALHOST_WARNING=False ANSIBLE_INVENTORY_UNPARSED_WARNING=False \
    ansible-playbook "${ANSIBLE_ARGS[@]}" "$PLAYBOOK"
fi

log "Done. If the audio overlay changed, a reboot may be required (see messages above)."
