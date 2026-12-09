#!/usr/bin/env bash
set -euo pipefail

read_version() {
  case "$VERSION_FILE" in
    *.json) jq -er '.version | strings' ;;
    *) cat ;;
  esac
}

detect() {
  : "${BEFORE_SHA:?}" "${VERSION_FILE:?}" "${GITHUB_OUTPUT:?}"
  [[ "$BEFORE_SHA" =~ ^([a-f0-9]{40}|[a-f0-9]{64})$ ]] || {
    echo '::error::Expected a full commit SHA' >&2
    exit 1
  }
  if [[ "$BEFORE_SHA" =~ ^0+$ ]]; then return; fi
  git cat-file -e "$BEFORE_SHA^{commit}"
  version=$(read_version <"$VERSION_FILE")
  stable='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
  [[ "$version" =~ $stable ]] || {
    echo '::error::Expected a stable X.Y.Z version'
    exit 1
  }
  if git cat-file -e "$BEFORE_SHA:$VERSION_FILE" 2>/dev/null; then
    previous=$(git show "$BEFORE_SHA:$VERSION_FILE" | read_version)
    [[ "$previous" =~ $stable ]] || {
      echo '::error::Invalid previous version'
      exit 1
    }
    if [[ "$previous" == "$version" || "$(printf '%s\n' "$previous" "$version" | sort -V | tail -n 1)" != "$version" ]]; then
      return
    fi
  fi
  printf 'version=%s\ntag=v%s\n' "$version" "$version" >>"$GITHUB_OUTPUT"
}

case "${1:-}" in
  detect) detect ;;
  notes) test -n "${RELEASE_NOTES//[[:space:]]/}" || {
    echo '::error::Empty changelog entry'
    exit 1
  } ;;
  *)
    echo 'Usage: release-plan.sh detect|notes' >&2
    exit 2
    ;;
esac
