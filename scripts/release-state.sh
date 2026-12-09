#!/usr/bin/env bash
set -euo pipefail

: "${GITHUB_REPOSITORY:?}" "${GITHUB_SHA:?}" "${RELEASE_TAG:?}"
[[ "$RELEASE_TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || {
  echo '::error::Invalid release tag' >&2
  exit 1
}

verify_tag() {
  test "$(gh api "repos/$GITHUB_REPOSITORY/commits/$RELEASE_TAG" --jq .sha)" = "$GITHUB_SHA"
}

prepare() {
  : "${GITHUB_OUTPUT:?}" "${GITHUB_EVENT_NAME:?}" "${GITHUB_REF:?}"
  [[ "$GITHUB_EVENT_NAME" == push && "$GITHUB_REF" == refs/heads/main ]] || {
    echo '::error::Release preparation requires a push to main' >&2
    exit 1
  }
  (cd dist && shasum -a 256 --check --strict SHA256SUMS)
  if ! gh api "repos/$GITHUB_REPOSITORY/git/ref/tags/$RELEASE_TAG" >/dev/null; then
    gh api --method POST "repos/$GITHUB_REPOSITORY/git/refs" \
      -f ref="refs/tags/$RELEASE_TAG" -f sha="$GITHUB_SHA"
  fi
  verify_tag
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
    verify_tag
    test "$(gh release view "$RELEASE_TAG" --repo "$GITHUB_REPOSITORY" --json isDraft,isImmutable --jq '.isImmutable and (.isDraft | not)')" = true
    ;;
  *)
    echo 'Usage: release-state.sh prepare|verify' >&2
    exit 2
    ;;
esac
