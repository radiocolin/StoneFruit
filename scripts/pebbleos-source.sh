#!/bin/bash
# Puts PebbleOS at the release the submodule records, with StoneFruit's watchOS patch, and checks
# out the third-party code it builds with. scripts/pebbleos-update.sh moves the record to a newer
# release.
#
#   scripts/pebbleos-source.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PATCH="$ROOT/patches/pebbleos-watchos.patch"
cd "$ROOT"

[ -e PebbleOS/.git ] || git submodule update --init PebbleOS
# The index, not HEAD: pebbleos-update.sh records a new release there before it's committed.
PINNED="$(git ls-files -s PebbleOS | awk '{print $2}')"
cd PebbleOS

# Left alone if it's already the recorded release with the patch, which may hold work on it.
if [ "$(git rev-parse HEAD)" != "$PINNED" ] || ! git apply --check --reverse "$PATCH" 2>/dev/null; then
  git reset -q --hard
  git cat-file -e "$PINNED^{commit}" 2>/dev/null || git fetch -q --depth 1 origin "$PINNED"
  git checkout -q --detach "$PINNED"
  git apply --3way "$PATCH"
fi
echo "PebbleOS $(git tag --points-at HEAD | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | head -1) ($(git rev-parse --short HEAD))"

for s in nimble/mynewt-nimble nanopb/nanopb tinymt/TinyMT qr_code_generator/QR-Code-generator \
         speex/speex resources/iconography mbedtls/mbedtls uzlib/uzlib upng/upng samsa/samsa \
         devicetree/devicetree-rebasing fff/fff nonfree/pebbleos-nonfree moddable/moddable sbc/libsbc; do
  # A release may not have them all.
  git config -f .gitmodules --get-regexp '\.path$' | grep -q " third_party/$s$" || continue
  git submodule update --init --depth 1 -- "third_party/$s"
done
