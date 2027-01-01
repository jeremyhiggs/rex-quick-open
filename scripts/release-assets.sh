#!/usr/bin/env bash
set -euo pipefail

version=$(cat "$(dirname "$0")/../cmd/rex-quick-open/version.txt")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
cd "${2:?Expected an asset directory}"

if [[ "$1" == write ]]; then
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  if [[ $(tar --version) == *bsdtar* ]]; then
    owner=(--uid 0 --gid 0 --uname root --gname root)
  else
    owner=(--owner=root --group=root)
  fi
fi

assets=()
for target in darwin-amd64 darwin-arm64 linux-amd64 linux-arm64; do
  asset="rex-quick-open_${version}_${target/-/_}.tar.gz"
  if [[ "$1" == write ]]; then
    binary="rex-quick-open-$target"
    test -f "$binary" && test -s "$binary" || exit 1
    install -m 755 "$binary" "$tmp/rex-quick-open"
    TZ=UTC touch -t 200001010000 "$tmp/rex-quick-open"
    COPYFILE_DISABLE=1 tar --format ustar "${owner[@]}" -cf - -C "$tmp" rex-quick-open | gzip -n >"$asset"
  fi
  if [[ ! -f "$asset" || ! -s "$asset" ]]; then
    echo "Missing or empty release asset: $asset" >&2
    exit 1
  fi
  assets+=("$asset")
done
checksums=$(shasum -a 256 "${assets[@]}")

case "${1:-}" in
  write) printf '%s\n' "$checksums" >SHA256SUMS ;;
  check) printf '%s\n' "$checksums" | cmp SHA256SUMS - ;;
  *) exit 2 ;;
esac
