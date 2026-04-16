#!/usr/bin/env bash
# handy-toggle.sh
# Toggle Handy transcription via a GNOME custom keybinding.
#
# Handy's built-in global hotkey is unreliable on Wayland (the compositor
# gatekeeps global keys). This wrapper is invoked by a GNOME custom
# keybinding — the compositor hands us the press, we:
#   1. Debounce repeated firings within 1s (GNOME sometimes doubles keys).
#   2. Tail Handy's log to derive recording state (Handy exposes no status CLI).
#   3. Fire a GNOME notification with state-appropriate mic icon.
#   4. Call `handy --toggle-transcription` to actually flip state.

set -u

LOG_FILE="${HANDY_TOGGLE_LOG:-/tmp/handy-toggle.log}"
LOCKFILE="${HANDY_TOGGLE_LOCK:-/tmp/handy-toggle.lock}"
HANDY_LOG="${HANDY_LOG:-$HOME/.local/share/com.pais.handy/logs/handy.log}"
DEBOUNCE_MS="${HANDY_TOGGLE_DEBOUNCE_MS:-1000}"

exec >>"$LOG_FILE" 2>&1
echo "[$(date '+%H:%M:%S.%3N')] fired"

if [ -f "$LOCKFILE" ]; then
    last=$(cat "$LOCKFILE")
    now=$(date +%s%N)
    diff=$(( (now - last) / 1000000 ))
    if [ "$diff" -lt "$DEBOUNCE_MS" ]; then
        echo "  debounced (${diff}ms < ${DEBOUNCE_MS}ms)"
        exit 0
    fi
fi
date +%s%N > "$LOCKFILE"

last_state=$(tail -n 200 "$HANDY_LOG" 2>/dev/null \
    | grep -E 'Recording started|Microphone stream stopped' \
    | tail -1)

if echo "$last_state" | grep -q 'Recording started'; then
    notify-send --app-name="Handy Indicator" -t 1500 -u normal \
        -i audio-input-microphone-muted \
        "Handy" "Stopped"
    echo "  was recording → stopping"
else
    notify-send --app-name="Handy Indicator" -t 4000 -u normal \
        -i audio-input-microphone \
        "Handy" "🎙 Recording…"
    echo "  was idle → starting"
fi

handy --toggle-transcription
