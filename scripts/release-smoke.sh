#!/usr/bin/env bash
set -euo pipefail

: "${PLATFORM:?}" "${ARCH:?}" "${VERSION_FILE:?}"
bash "$(dirname "$0")/release-assets.sh" check dist
version=$(cat "$VERSION_FILE")
archive="dist/rex-quick-open_${version}_${PLATFORM}_${ARCH}.tar.gz"
test "$(tar -tzf "$archive")" = rex-quick-open
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
tar -xzf "$archive" -C "$tmp" rex-quick-open
asset="$tmp/rex-quick-open"
[[ -f "$asset" && ! -L "$asset" && -x "$asset" ]]
if [[ "$PLATFORM" == darwin && "$ARCH" == arm64 ]]; then
  codesign --verify --strict --verbose=2 "$asset"
fi
test "$("$asset" --version)" = "rex-quick-open $version"
"$asset" skill >/dev/null
