#!/bin/bash
# Sends debug commands to the watch app on the "StoneFruit Watch" simulator
# (DEBUG builds), e.g.: scripts/sim-cmd.sh "click back" "wait 1" "click select"
set -euo pipefail
W=$(xcrun simctl list devices available | grep "StoneFruit Watch" | grep -oE "[0-9A-F-]{36}" | head -1)
DATA=$(xcrun simctl get_app_container "$W" com.colinsentme.stonefruit.watchkitapp data)
for c in "$@"; do printf '%s\n' "$c" >> "$DATA/Documents/commands.txt"; done
