#!/bin/bash
# Xcode Cloud: builds PebbleOS.xcframework from source before Xcode builds the apps.
# PebbleOS (a submodule) gets the watchOS patch, then the native/watchos board is built for
# the device and simulator slices.
set -euo pipefail
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 HOMEBREW_NO_ENV_HINTS=1

ROOT="${CI_PRIMARY_REPOSITORY_PATH:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$ROOT"

echo "==> PebbleOS source"
git submodule update --init PebbleOS
cd PebbleOS
git apply --check "$ROOT/patches/pebbleos-watchos.patch" 2>/dev/null && git apply "$ROOT/patches/pebbleos-watchos.patch"
for s in nimble/mynewt-nimble nanopb/nanopb tinymt/TinyMT qr_code_generator/QR-Code-generator \
         speex/speex resources/iconography mbedtls/mbedtls uzlib/uzlib upng/upng samsa/samsa \
         devicetree/devicetree-rebasing fff/fff nonfree/pebbleos-nonfree moddable/moddable; do
  git submodule update --init --depth 1 -- "third_party/$s"
done

echo "==> Build tools"
# rsvg-convert (librsvg) turns the firmware's SVG icons into resources.
brew install cmake gettext librsvg python@3.13
PYTHON="$(brew --prefix python@3.13)/bin/python3.13"
"$PYTHON" -m venv .venv
.venv/bin/pip install -q --upgrade pip
.venv/bin/pip install -q -r requirements.txt
if ! ls -d "$HOME"/pebbleos-sdk-* >/dev/null 2>&1; then
  curl -LsSf https://github.com/coredevices/PebbleOS-SDK/releases/latest/download/pebbleos-sdk-installer.sh | sh -s -- --defaults
fi

echo "==> PebbleOS.xcframework"
cd "$ROOT"
scripts/build-pebbleos.sh
