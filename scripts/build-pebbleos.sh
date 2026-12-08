#!/bin/bash
# Builds PebbleOS (native/watchos board) for every watchOS slice and packages
# Frameworks/PebbleOS.xcframework for the watch app.
#
#   scripts/build-pebbleos.sh [platform]    platform: emery (default), gabbro, flint
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/PebbleOS"
PLATFORM="${1:-emery}"
PLATFORM_UPPER="$(echo "$PLATFORM" | tr '[:lower:]' '[:upper:]')"
OUT="$ROOT/Frameworks"
BUILDS="$ROOT/.build/pebbleos-$PLATFORM"

source "$SRC/.venv/bin/activate"
cd "$SRC"

build_slice() { # name sdk arch
  local dir="$BUILDS/$1"
  if [ ! -f "$dir/build.ninja" ]; then
    pbl configure -b "$dir" --board native/watchos \
      -DPBL_WATCHOS_SDK="$2" -DPBL_WATCHOS_ARCH="$3" \
      -DCONFIG_PLATFORM_${PLATFORM_UPPER}=y >/dev/null
  fi
  pbl build -b "$dir" | grep -E "error|FAILED" || true
  test -f "$dir/PebbleOS.framework/PebbleOS"
}

build_slice sim watchsimulator arm64 &
build_slice dev64 watchos arm64 &
build_slice dev32 watchos arm64_32 &
wait

# The device slices share one framework, with both architectures.
rm -rf "$BUILDS/device" && mkdir -p "$BUILDS/device"
cp -R "$BUILDS/dev64/PebbleOS.framework" "$BUILDS/device/"
lipo -create "$BUILDS/dev64/PebbleOS.framework/PebbleOS" "$BUILDS/dev32/PebbleOS.framework/PebbleOS" \
  -output "$BUILDS/device/PebbleOS.framework/PebbleOS"

# Watch apps require MinimumOSVersion in an embedded framework's Info.plist.
for fw in "$BUILDS/device/PebbleOS.framework" "$BUILDS/sim/PebbleOS.framework"; do
  /usr/libexec/PlistBuddy -c "Add :MinimumOSVersion string 10.0" "$fw/Info.plist" 2>/dev/null || \
    /usr/libexec/PlistBuddy -c "Set :MinimumOSVersion 10.0" "$fw/Info.plist"
done

mkdir -p "$OUT"
rm -rf "$OUT/PebbleOS.xcframework"
xcodebuild -create-xcframework \
  -framework "$BUILDS/device/PebbleOS.framework" \
  -framework "$BUILDS/sim/PebbleOS.framework" \
  -output "$OUT/PebbleOS.xcframework" >/dev/null
echo "Built $OUT/PebbleOS.xcframework ($PLATFORM)"
