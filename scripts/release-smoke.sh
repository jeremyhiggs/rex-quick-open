#!/usr/bin/env bash
set -euo pipefail

: "${PLATFORM:?}" "${ARCH:?}" "${VERSION_FILE:?}"
bash "$(dirname "$0")/release-assets.sh" check dist
asset="dist/rex-quick-open-$PLATFORM-$ARCH"
chmod +x "$asset"
if [[ "$PLATFORM" == darwin && "$ARCH" == arm64 ]]; then
  codesign --verify --strict --verbose=2 "$asset"
fi
test "$("$asset" --version)" = "rex-quick-open $(cat "$VERSION_FILE")"
"$asset" skill >/dev/null
