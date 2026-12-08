#!/bin/bash
# Builds the watch app and runs it on the "StoneFruit Watch" simulator.
set -euo pipefail
cd "$(dirname "$0")/.." && xcodegen generate >/dev/null
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

W=$(xcrun simctl list devices available | grep "StoneFruit Watch" | grep -oE "[0-9A-F-]{36}" | head -1)
xcodebuild -project StoneFruit.xcodeproj -scheme StoneFruitWatch -destination "id=$W" \
  -configuration Debug -derivedDataPath .build/dd build 2>&1 | grep -E "error:|BUILD"
xcrun simctl terminate "$W" com.colinsentme.stonefruit.watchkitapp 2>/dev/null || true
xcrun simctl install "$W" .build/dd/Build/Products/Debug-watchsimulator/StoneFruitWatch.app
if [ -n "${CONSOLE_LOG:-}" ]; then
  # Keeps the app's stdout (the firmware console in debug builds) in a file.
  nohup xcrun simctl launch --console-pty "$W" com.colinsentme.stonefruit.watchkitapp > "$CONSOLE_LOG" 2>&1 &
  sleep 1
else
  xcrun simctl launch "$W" com.colinsentme.stonefruit.watchkitapp
fi
