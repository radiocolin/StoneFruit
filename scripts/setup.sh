#!/bin/bash
# Sets up a fresh clone: PebbleOS with StoneFruit's watchOS port, its build dependencies,
# the PebbleOS.xcframework, and the Xcode project.
#
#   scripts/setup.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "==> PebbleOS"
git submodule update --init PebbleOS
cd PebbleOS
if ! git apply --check --reverse "$ROOT/patches/pebbleos-watchos.patch" 2>/dev/null; then
  git apply "$ROOT/patches/pebbleos-watchos.patch"
fi
for s in nimble/mynewt-nimble nanopb/nanopb tinymt/TinyMT qr_code_generator/QR-Code-generator \
         speex/speex resources/iconography mbedtls/mbedtls uzlib/uzlib upng/upng samsa/samsa \
         devicetree/devicetree-rebasing fff/fff nonfree/pebbleos-nonfree moddable/moddable; do
  git submodule update --init --depth 1 -- "third_party/$s"
done

echo "==> Build tools"
brew install $(cat requirements-brew.txt) python@3.13 xcodegen
if [ ! -d .venv ]; then "$(brew --prefix python@3.13)/bin/python3.13" -m venv .venv; fi
.venv/bin/pip install -q -r requirements.txt
if ! ls -d "$HOME"/pebbleos-sdk-* >/dev/null 2>&1; then
  curl -LsSf https://github.com/coredevices/PebbleOS-SDK/releases/latest/download/pebbleos-sdk-installer.sh | sh -s -- --defaults
fi
xcodebuild -downloadComponent MetalToolchain >/dev/null 2>&1 || true

echo "==> PebbleOS for watchOS"
cd "$ROOT"
scripts/build-pebbleos.sh

echo "==> Xcode project"
xcodegen generate
echo "Open StoneFruit.xcodeproj, set your team on StoneFruit and StoneFruitWatch, and run StoneFruit."
