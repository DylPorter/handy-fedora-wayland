#!/usr/bin/env bash
# uninstall.sh — reverse install.sh. Leaves Handy itself and ydotool alone.

set -euo pipefail

TARGET_BIN="$HOME/.local/bin/handy-toggle.sh"
TARGET_UNIT="$HOME/.config/systemd/user/ydotoold.service"

info() { printf "==> %s\n" "$*"; }

info "Disabling ydotoold user service"
systemctl --user disable --now ydotoold.service 2>/dev/null || true
rm -f "$TARGET_UNIT"
systemctl --user daemon-reload 2>/dev/null || true

info "Removing handy-toggle.sh"
rm -f "$TARGET_BIN"

info "Removing GNOME keybinding (if registered)"
base="/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings"
schema="org.gnome.settings-daemon.plugins.media-keys.custom-keybinding"
list=$(gsettings get org.gnome.settings-daemon.plugins.media-keys custom-keybindings 2>/dev/null || echo "@as []")
paths=$(echo "$list" | grep -oE "'[^']+'" | tr -d "'")
remaining=()
for p in $paths; do
    cmd=$(gsettings get "$schema:$p" command 2>/dev/null | tr -d "'") || cmd=""
    if [ "$cmd" = "$TARGET_BIN" ]; then
        gsettings reset-recursively "$schema:$p" 2>/dev/null || true
        continue
    fi
    remaining+=("'$p'")
done
if [ ${#remaining[@]} -eq 0 ]; then
    gsettings set org.gnome.settings-daemon.plugins.media-keys custom-keybindings "@as []"
else
    joined=$(IFS=, ; echo "${remaining[*]}")
    gsettings set org.gnome.settings-daemon.plugins.media-keys custom-keybindings "[$joined]"
fi

info "Done. Handy and ydotool packages were not removed."
