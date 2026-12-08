#!/bin/bash
# Screenshot of the "StoneFruit Watch" simulator: scripts/sim-shot.sh out.png
set -euo pipefail
W=$(xcrun simctl list devices available | grep "StoneFruit Watch" | grep -oE "[0-9A-F-]{36}" | head -1)
xcrun simctl io "$W" screenshot "$1" >/dev/null 2>&1
