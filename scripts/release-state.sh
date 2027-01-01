#!/usr/bin/env bash
set -euo pipefail

: "${GITHUB_REPOSITORY:?}" "${GITHUB_SHA:?}" "${RELEASE_TAG:?}"
[[ "$RELEASE_TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || {
  echo '::error::Invalid release tag' >&2
  exit 1
}

[[ "$RELEASE_TAG" == "v$(cat "$(dirname "$0")/../cmd/rex-quick-open/version.txt")" ]] || {
  echo '::error::Release tag does not match the package version' >&2
  exit 1
}

prepare() {
  : "${GITHUB_OUTPUT:?}" "${GITHUB_EVENT_NAME:?}" "${GITHUB_REF:?}"
  [[ "$GITHUB_EVENT_NAME" == push && "$GITHUB_REF" == refs/heads/main ]] || {
    echo '::error::Release preparation requires a push to main' >&2
    exit 1
  }
  bash "$(dirname "$0")/release-assets.sh" check dist
  test "$(git rev-parse --verify --end-of-options "$GITHUB_SHA^{commit}")" = "$GITHUB_SHA"
  # Git rejects a non-forced update to an existing tag.
  git -c credential.helper= -c 'credential.helper=!gh auth git-credential' \
    push --no-follow-tags origin "$GITHUB_SHA:refs/tags/$RELEASE_TAG"
  if state=$(gh api "repos/$GITHUB_REPOSITORY/releases/tags/$RELEASE_TAG" \
    --jq 'if .draft then "draft" elif .immutable then "immutable" else "published" end' 2>&1); then
    if [[ "$state" == immutable ]]; then
      echo "Release $RELEASE_TAG is already immutable."
      return
    fi
    test "$state" = draft
  elif [[ "$state" != *'(HTTP 404)'* ]]; then
    printf '%s\n' "$state" >&2
    exit 1
  fi
  echo 'publish=true' >>"$GITHUB_OUTPUT"
}

case "${1:-}" in
  prepare) prepare ;;
  verify)
    test "$(gh api "repos/$GITHUB_REPOSITORY/commits/$RELEASE_TAG" --jq .sha)" = "$GITHUB_SHA"
    gh release verify "$RELEASE_TAG" --repo "$GITHUB_REPOSITORY"
    ;;
  *)
    echo 'Usage: release-state.sh prepare|verify' >&2
    exit 2
    ;;
esac
