#!/bin/bash
# Moves StoneFruit to PebbleOS's newest release, by version number: v4.49.0 after v4.48.2, but
# never a fix to an older line (a v4.30.7 published after v4.48.2). Puts the watchOS patch on it,
# records the release in the submodule and the patch in patches/, and builds the
# PebbleOS.xcframework. Commit the submodule and the patch once the apps work with it.
#
#   scripts/pebbleos-update.sh            to the newest release, if it's newer
#   scripts/pebbleos-update.sh --finish   after resolving the patch's conflicts on it
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PATCH="$ROOT/patches/pebbleos-watchos.patch"
cd "$ROOT/PebbleOS"

releases() { grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V; }

if [ "${1:-}" != "--finish" ]; then
  git fetch -q --tags origin
  PINNED="$(cd "$ROOT" && git ls-files -s PebbleOS | awk '{print $2}')"
  current="$(git tag --points-at "$PINNED" | releases | tail -1)"
  latest="$(git tag -l 'v*' | releases | tail -1)"
  if [ -z "$current" ]; then
    echo "error: the recorded PebbleOS commit ($(git rev-parse --short "$PINNED")) isn't a release" >&2
    exit 1
  fi
  if [ "$(printf '%s\n%s\n' "$current" "$latest" | sort -V | tail -1)" = "$current" ]; then
    echo "PebbleOS $current is the newest release"
    exit 0
  fi
  echo "==> PebbleOS $current -> $latest"
  git reset -q --hard
  git checkout -q --detach "$latest"
  if ! git apply --3way --index "$PATCH"; then
    echo >&2
    echo "The patch conflicts with $latest in:" >&2
    git diff --name-only --diff-filter=U | sed 's/^/  /' >&2
    echo "Resolve them in PebbleOS/, then run scripts/pebbleos-update.sh --finish" >&2
    exit 1
  fi
fi

if [ -n "$(git diff --name-only --diff-filter=U)" ]; then
  echo "error: conflicts remain in PebbleOS/:" >&2
  git diff --name-only --diff-filter=U | sed 's/^/  /' >&2
  exit 1
fi
version="$(git tag --points-at HEAD | releases | tail -1)"
git add -A -- . ':!third_party'
git diff --cached --binary > "$PATCH"
cd "$ROOT"
git add PebbleOS
scripts/pebbleos-source.sh
rm -rf .build/pebbleos-*
scripts/build-pebbleos.sh
echo "PebbleOS $version is recorded. Build and try the apps, then commit PebbleOS and the patch."
