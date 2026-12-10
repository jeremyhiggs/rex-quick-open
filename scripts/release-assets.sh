#!/usr/bin/env bash
set -euo pipefail

cd "${2:?Expected an asset directory}"
assets=(
  rex-quick-open-darwin-amd64 rex-quick-open-darwin-arm64
  rex-quick-open-linux-amd64 rex-quick-open-linux-arm64
  rex-quick-open-windows-amd64.exe rex-quick-open-windows-arm64.exe
)
for asset in "${assets[@]}"; do
  if [[ ! -f "$asset" || ! -s "$asset" ]]; then
    echo "Missing or empty release asset: $asset" >&2
    exit 1
  fi
done
checksums=$(shasum -a 256 "${assets[@]}")

case "${1:-}" in
  write) printf '%s\n' "$checksums" >SHA256SUMS ;;
  check) printf '%s\n' "$checksums" | cmp SHA256SUMS - ;;
  *) exit 2 ;;
esac
