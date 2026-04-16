#!/usr/bin/env bash
# install.sh — set up Handy for Fedora 43 + GNOME Wayland.
#
# Installs three pieces, each idempotent:
#   1. bin/handy-toggle.sh  → ~/.local/bin/handy-toggle.sh
#   2. systemd/ydotoold.service → ~/.config/systemd/user/ydotoold.service (enabled)
#   3. GNOME custom keybinding: Ctrl+Space → handy-toggle.sh
#
# Safe to re-run. Detects existing install and updates in place.

set -euo pipefail

KEYBINDING="${HANDY_KEYBINDING:-<Control>space}"
KEYBINDING_NAME="Handy Transcribe"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_BIN="$HOME/.local/bin/handy-toggle.sh"
TARGET_UNIT="$HOME/.config/systemd/user/ydotoold.service"

c_reset=""; c_red=""; c_yellow=""; c_green=""; c_dim=""
if [ -t 1 ]; then
    c_reset=$'\033[0m'; c_red=$'\033[31m'; c_yellow=$'\033[33m'
    c_green=$'\033[32m'; c_dim=$'\033[2m'
fi
info() { printf "%s==>%s %s\n" "$c_green" "$c_reset" "$*"; }
warn() { printf "%s!! %s%s\n" "$c_yellow" "$*" "$c_reset" >&2; }
err()  { printf "%sxx %s%s\n" "$c_red" "$*" "$c_reset" >&2; }
step() { printf "  %s-%s %s\n" "$c_dim" "$c_reset" "$*"; }

need_cmd() {
    if ! command -v "$1" >/dev/null 2>&1; then
        err "missing required command: $1"
        [ -n "${2:-}" ] && echo "    install with: $2" >&2
        return 1
    fi
}

check_prereqs() {
    info "Checking prerequisites"
    local missing=0
    need_cmd handy        "download from https://handy.computer or see README" || missing=1
    need_cmd ydotool      "sudo dnf install ydotool" || missing=1
    need_cmd ydotoold     "sudo dnf install ydotool" || missing=1
    need_cmd notify-send  "sudo dnf install libnotify" || missing=1
    need_cmd gsettings    "sudo dnf install glib2" || missing=1
    need_cmd systemctl    "systemd required" || missing=1
    [ "$missing" -eq 0 ] || { err "resolve missing deps and re-run"; exit 1; }

    if [ "${XDG_SESSION_TYPE:-}" != "wayland" ]; then
        warn "XDG_SESSION_TYPE is '${XDG_SESSION_TYPE:-unset}', not 'wayland' — this setup targets Wayland. Continuing anyway."
    fi
    if [ "${XDG_CURRENT_DESKTOP:-}" != "GNOME" ]; then
        warn "XDG_CURRENT_DESKTOP is '${XDG_CURRENT_DESKTOP:-unset}', not 'GNOME' — gsettings keybinding step assumes GNOME. Continuing anyway."
    fi
}

ensure_input_group() {
    info "Checking /dev/uinput access (input group)"
    if id -nG | tr ' ' '\n' | grep -qx input; then
        step "user already in input group"
        return 0
    fi
    warn "user is not in the 'input' group — ydotoold cannot open /dev/uinput"
    read -r -p "  add $(whoami) to input group now with sudo? [y/N] " reply
    if [[ "$reply" =~ ^[Yy]$ ]]; then
        sudo gpasswd -a "$(whoami)" input
        warn "log out and back in for the group change to take effect, then re-run this script"
        exit 0
    else
        err "aborting — ydotoold will not function without input group membership"
        exit 1
    fi
}

install_wrapper() {
    info "Installing handy-toggle.sh → $TARGET_BIN"
    mkdir -p "$(dirname "$TARGET_BIN")"
    install -m 0755 "$SCRIPT_DIR/bin/handy-toggle.sh" "$TARGET_BIN"
    step "installed"
}

install_systemd_unit() {
    info "Installing ydotoold user service"
    mkdir -p "$(dirname "$TARGET_UNIT")"
    install -m 0644 "$SCRIPT_DIR/systemd/ydotoold.service" "$TARGET_UNIT"
    systemctl --user daemon-reload

    # Clear any existing ydotoold before (re)starting: systemctl stops the
    # systemd-managed one, pkill catches orphans from prior sessions that
    # would otherwise hold the socket and make the new unit crash-loop on
    # "Another ydotoold is running with the same socket."
    systemctl --user stop ydotoold.service 2>/dev/null || true
    pkill -u "$USER" -x ydotoold 2>/dev/null || true
    sleep 0.3

    systemctl --user enable --now ydotoold.service >/dev/null
    # Give the daemon a moment to bind its socket before we assert success.
    for _ in 1 2 3 4 5; do
        systemctl --user is-active --quiet ydotoold.service && break
        sleep 0.2
    done
    if systemctl --user is-active --quiet ydotoold.service; then
        step "ydotoold.service enabled and running"
    else
        warn "ydotoold.service not active — check: systemctl --user status ydotoold"
    fi
}

install_keybinding() {
    info "Registering GNOME custom keybinding: $KEYBINDING → handy-toggle.sh"
    local base="/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings"
    local schema="org.gnome.settings-daemon.plugins.media-keys.custom-keybinding"
    local list existing_cmd i new_path updated

    list=$(gsettings get org.gnome.settings-daemon.plugins.media-keys custom-keybindings)

    local paths
    paths=$(echo "$list" | grep -oE "'[^']+'" | tr -d "'")
    for p in $paths; do
        existing_cmd=$(gsettings get "$schema:$p" command 2>/dev/null | tr -d "'") || continue
        if [ "$existing_cmd" = "$TARGET_BIN" ]; then
            step "already bound at $p — updating"
            gsettings set "$schema:$p" name "$KEYBINDING_NAME"
            gsettings set "$schema:$p" binding "$KEYBINDING"
            return 0
        fi
    done

    i=0
    while echo "$list" | grep -q "custom${i}/"; do i=$((i+1)); done
    new_path="$base/custom${i}/"

    gsettings set "$schema:$new_path" name "$KEYBINDING_NAME"
    gsettings set "$schema:$new_path" command "$TARGET_BIN"
    gsettings set "$schema:$new_path" binding "$KEYBINDING"

    if [ "$list" = "@as []" ] || [ -z "$list" ]; then
        gsettings set org.gnome.settings-daemon.plugins.media-keys custom-keybindings "['$new_path']"
    else
        updated=$(echo "$list" | sed "s|]|, '$new_path']|")
        gsettings set org.gnome.settings-daemon.plugins.media-keys custom-keybindings "$updated"
    fi
    step "bound $KEYBINDING → $TARGET_BIN (slot custom${i})"
}

post_install_notes() {
    info "Done. Next steps:"
    echo "  1. Launch Handy (if not already running) — it manages its own autostart."
    echo "  2. Press ${KEYBINDING} to toggle transcription."
    echo "  3. Logs: /tmp/handy-toggle.log"
    echo ""
    echo "  To change the keybinding:  HANDY_KEYBINDING='<Super>v' ./install.sh"
    echo "  To uninstall:              ./uninstall.sh"
}

main() {
    check_prereqs
    ensure_input_group
    install_wrapper
    install_systemd_unit
    install_keybinding
    post_install_notes
}

main "$@"
