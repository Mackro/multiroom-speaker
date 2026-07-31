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
DETECT_PLAYBOOK="$INSTALL_DIR/ansible/detect.yml"
INVENTORY="$INSTALL_DIR/ansible/inventory.ini"
DETECT_OUTPUT="/run/multiroom-speaker-detect.env"
[ -f "$PLAYBOOK" ] || die "Playbook not found at $PLAYBOOK"

ANSIBLE_ARGS=(
  -i "$INVENTORY"
  --connection local
)
if [ -n "$TAGS" ]; then
  ANSIBLE_ARGS+=(--tags "$TAGS")
fi

ANSIBLE_ENV=(env ANSIBLE_LOCALHOST_WARNING=False ANSIBLE_INVENTORY_UNPARSED_WARNING=False)

# ---------------------------------------------------------------------------
# Detection pass: gather facts and try auto-detection / mDNS discovery
# without prompting or changing anything. Ansible module execution runs in a
# detached session with no controlling terminal, so it cannot reliably read
# interactive input (this previously failed with both ansible.builtin.pause
# and a `read` in a shell task — see ADR-0013). Any prompting needed happens
# here in bootstrap.sh instead, which does have a real controlling terminal.
# ---------------------------------------------------------------------------
log "Checking audio hardware and Snapcast server discovery..."
$SUDO "${ANSIBLE_ENV[@]}" ansible-playbook -i "$INVENTORY" --connection local \
  -e "ms_detect_output=$DETECT_OUTPUT" "$DETECT_PLAYBOOK"

NEED_CARD_PROMPT=false
MA_HOST_NEEDED=false
CARD_KEYS=""
CARD_MENU_TEXT=""
# shellcheck disable=SC1090
source <($SUDO cat "$DETECT_OUTPUT")

EXTRA_VARS=()

if [ "$NEED_CARD_PROMPT" = "true" ]; then
  [ -r /dev/tty ] || die "Audio hardware could not be auto-detected and no terminal is available to ask. Re-run this script interactively."
  echo ""
  echo "$CARD_MENU_TEXT"
  read -rp "> " CARD_NUM < /dev/tty
  IFS=',' read -ra _CARD_KEY_ARR <<< "$CARD_KEYS"
  if ! [[ "$CARD_NUM" =~ ^[0-9]+$ ]] || [ "$CARD_NUM" -lt 1 ] || [ "$CARD_NUM" -gt "${#_CARD_KEY_ARR[@]}" ]; then
    die "Invalid selection '$CARD_NUM'. Re-run and choose 1-${#_CARD_KEY_ARR[@]}."
  fi
  CARD_CHOICE_KEY="${_CARD_KEY_ARR[$((CARD_NUM - 1))]}"
  EXTRA_VARS+=(-e "ms_audio_card=$CARD_CHOICE_KEY")
  if [ "$CARD_CHOICE_KEY" = "manual" ]; then
    read -rp "Enter the dtoverlay name to use (e.g. hifiberry-dac): " MANUAL_OVERLAY < /dev/tty
    EXTRA_VARS+=(-e "ms_audio_overlay=$MANUAL_OVERLAY")
  fi
fi

if [ "$MA_HOST_NEEDED" = "true" ]; then
  [ -r /dev/tty ] || die "Could not auto-discover the Snapcast server and no terminal is available to ask. Re-run this script interactively."
  echo ""
  echo "Could not auto-discover the Snapcast server."
  read -rp "Enter the Music Assistant host (IP address or hostname, e.g. 192.168.1.10 or homeassistant.local): " MA_HOST_ANSWER < /dev/tty
  EXTRA_VARS+=(-e "ms_ma_host=$MA_HOST_ANSWER")
fi

log "Running Ansible playbook..."
cd "$INSTALL_DIR/ansible"
$SUDO "${ANSIBLE_ENV[@]}" ansible-playbook "${ANSIBLE_ARGS[@]}" "${EXTRA_VARS[@]}" "$PLAYBOOK"

log "Done. If the audio overlay changed, a reboot may be required (see messages above)."

