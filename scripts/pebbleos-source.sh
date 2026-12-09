#!/bin/bash
# Puts PebbleOS at the tip of its main branch with StoneFruit's watchOS patch, and checks out
# the third-party code it builds with. StoneFruit tracks main: where the patch doesn't apply to
# main, this falls back to the commit the submodule records, the last one known to work.
#
#   scripts/pebbleos-source.sh            main, or the recorded commit
#   scripts/pebbleos-source.sh --pinned   the recorded commit (after main fails to build)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PATCH="$ROOT/patches/pebbleos-watchos.patch"
cd "$ROOT"

# Only a fresh clone: an existing checkout may be on main, with the patch, ahead of the record.
[ -e PebbleOS/.git ] || git submodule update --init PebbleOS
PINNED="$(git ls-tree HEAD PebbleOS | awk '{print $3}')"
cd PebbleOS

if [ "${1:-}" = "--pinned" ] || ! git apply --check --reverse "$PATCH" 2>/dev/null; then
  git reset -q --hard
  if [ "${1:-}" = "--pinned" ]; then
    git checkout -q --detach "$PINNED"
  else
    git fetch -q origin main
    git checkout -q --detach FETCH_HEAD
    if ! git apply --check "$PATCH" 2>/dev/null; then
      echo "warning: the watchOS patch doesn't apply to PebbleOS main ($(git rev-parse --short HEAD));" \
        "using $(git rev-parse --short "$PINNED")" >&2
      git checkout -q --detach "$PINNED"
    fi
  fi
  git apply --3way "$PATCH"
fi
echo "PebbleOS $(git log -1 --format='%h (%cs)')"

for s in nimble/mynewt-nimble nanopb/nanopb tinymt/TinyMT qr_code_generator/QR-Code-generator \
         speex/speex resources/iconography mbedtls/mbedtls uzlib/uzlib upng/upng samsa/samsa \
         devicetree/devicetree-rebasing fff/fff nonfree/pebbleos-nonfree moddable/moddable sbc/libsbc; do
  # An older commit may not have them all.
  git config -f .gitmodules --get-regexp '\.path$' | grep -q " third_party/$s$" || continue
  git submodule update --init --depth 1 -- "third_party/$s"
done
