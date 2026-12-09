#!/bin/bash
# Xcode Cloud: builds PebbleOS.xcframework from source before Xcode builds the apps.
# PebbleOS is the tip of its main branch with the watchOS patch, then the native/watchos board
# is built for the device and simulator slices. If main doesn't build, the commit the submodule
# records does.
set -euo pipefail
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 HOMEBREW_NO_ENV_HINTS=1

ROOT="${CI_PRIMARY_REPOSITORY_PATH:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$ROOT"

echo "==> PebbleOS source"
scripts/pebbleos-source.sh
cd PebbleOS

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
if ! scripts/build-pebbleos.sh; then
  echo "warning: PebbleOS main doesn't build; building the commit the submodule records" >&2
  scripts/pebbleos-source.sh --pinned
  rm -rf .build/pebbleos-*
  scripts/build-pebbleos.sh
fi
