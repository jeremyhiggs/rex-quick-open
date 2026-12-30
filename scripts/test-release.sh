#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
git init -q --object-format=sha256

# Create disposable Git objects without touching the checkout or its history.
commit_tree() {
  git -c user.name=Fixture -c user.email=fixture@example.invalid -c commit.gpgsign=false commit-tree "$1" -m fixture
}

empty=$(commit_tree "$(git mktree </dev/null)")
blob=$(printf '0.1.0\n' | git hash-object -w --stdin)
versioned=$(commit_tree "$(printf '100644 blob %s\tversion.txt\n' "$blob" | git mktree)")
blob=$(printf '{"version":"0.1.0"}\n' | git hash-object -w --stdin)
json_versioned=$(commit_tree "$(printf '100644 blob %s\tpackage.json\n' "$blob" | git mktree)")

run_plan() {
  printf '%s\n' "$3" >"$2"
  : >output
  BEFORE_SHA="$1" VERSION_FILE="$2" GITHUB_OUTPUT="$tmp/output" bash "$root/scripts/release-plan.sh"
}

check_plan() {
  run_plan "$1" "$2" "$3"
  test "$(cat output)" = "$4"
}

expect_failure() {
  if "$@" >failure.log 2>&1; then
    echo "Expected failure: $*" >&2
    exit 1
  fi
}

check_plan "$empty" version.txt 0.1.0 $'version=0.1.0\ntag=v0.1.0'
check_plan "$versioned" version.txt 0.1.0 ''
check_plan "$versioned" version.txt 0.0.9 ''
check_plan "$versioned" version.txt 0.10.0 $'version=0.10.0\ntag=v0.10.0'
check_plan "$json_versioned" package.json '{"version":"0.2.0"}' $'version=0.2.0\ntag=v0.2.0'
check_plan "$json_versioned" package.json '{"version":"0.1.0","dependencies":{"example":"1.0.0"}}' ''
check_plan "$(printf '%064d' 0)" version.txt 0.1.0 ''
check_plan "$(printf '%040d' 0)" version.txt 0.1.0 ''
expect_failure run_plan "$versioned" version.txt 0.2.0-rc.1
expect_failure run_plan "${versioned:0:12}" version.txt 0.2.0
expect_failure env RELEASE_NOTES=$' \n\t' mise --cd "$root" run release:check-notes
RELEASE_NOTES='Release notes' mise --cd "$root" run release:check-notes

# Require a manifest with all four nonempty release binaries.
version=$(cat "$root/cmd/rex-quick-open/version.txt")
archive="rex-quick-open_${version}_darwin_amd64.tar.gz"
mkdir assets
expect_failure bash "$root/scripts/release-assets.sh" write assets
for platform in darwin linux; do
  for arch in amd64 arm64; do
    name="rex-quick-open-$platform-$arch"
    printf '%s' "$name" >"assets/$name"
  done
done
bash "$root/scripts/release-assets.sh" write assets
bash "$root/scripts/release-assets.sh" check assets
cp assets/SHA256SUMS first
touch -t 202501010000 assets/rex-quick-open-*
bash "$root/scripts/release-assets.sh" write assets
cmp first assets/SHA256SUMS
mkdir dist extracted
cp assets/*.tar.gz assets/SHA256SUMS dist/
for file in dist/*.tar.gz; do
  test "$(tar -tzf "$file")" = rex-quick-open
  tar -xzf "$file" -C extracted
  test -x extracted/rex-quick-open
  target=${file##*"$version"_}
  target=${target%.tar.gz}
  cmp "assets/rex-quick-open-${target/_/-}" extracted/rex-quick-open
done
test "$(wc -l <assets/SHA256SUMS)" -eq 4
(cd assets && shasum -a 256 --check --strict SHA256SUMS)
cp assets/SHA256SUMS complete-manifest
head -n 3 complete-manifest >assets/SHA256SUMS
expect_failure bash "$root/scripts/release-assets.sh" check assets
cp complete-manifest assets/SHA256SUMS
printf tampered >"assets/$archive"
expect_failure bash "$root/scripts/release-assets.sh" check assets
: >"assets/$archive"
expect_failure bash "$root/scripts/release-assets.sh" check assets
: >assets/rex-quick-open-darwin-amd64
expect_failure bash "$root/scripts/release-assets.sh" write assets

# Exercise Git's tag protection against a disposable local remote, and the
# release-state guards against a fake GitHub CLI. No network is needed.
git init -q --bare --object-format=sha256 "$tmp/remote.git"
git remote add origin "$tmp/remote.git"
mkdir bin
cat >bin/gh <<'EOF'
#!/bin/sh
case "$*" in
  *"/commits/"*) git --git-dir="$FIXTURE_REMOTE" rev-parse "refs/tags/$RELEASE_TAG^{commit}" ;;
  *"/releases/tags/"*)
    case "$SCENARIO" in
      new) echo 'gh: Not Found (HTTP 404)' >&2; exit 1 ;;
      draft|immutable) echo "$SCENARIO" ;;
      mutable) echo published ;;
      forbidden) echo 'gh: Forbidden (HTTP 403)' >&2; exit 1 ;;
    esac ;;
  'release verify'*)
    [ "$SCENARIO" = immutable ] ;;
  *) exit 2 ;;
esac
EOF
chmod +x bin/gh
export PATH="$tmp/bin:$PATH" FIXTURE_REMOTE="$tmp/remote.git" GITHUB_REPOSITORY=fixture/repo GITHUB_SHA="$versioned" RELEASE_TAG="v$version" GITHUB_OUTPUT="$tmp/output"

run_prepare() {
  : >output
  SCENARIO="$1" GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main bash "$root/scripts/release-state.sh" prepare
}

expect_failure env SCENARIO=new GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main RELEASE_TAG=v99.88.77 bash "$root/scripts/release-state.sh" prepare
expect_failure git --git-dir="$FIXTURE_REMOTE" rev-parse --verify refs/tags/v99.88.77
for scenario in new draft; do
  run_prepare "$scenario"
  test "$(cat output)" = publish=true
done
run_prepare immutable
test ! -s output
for scenario in mutable forbidden; do
  expect_failure run_prepare "$scenario"
  test ! -s output
done
SCENARIO=immutable bash "$root/scripts/release-state.sh" verify
expect_failure env SCENARIO=draft bash "$root/scripts/release-state.sh" verify
expect_failure env SCENARIO=immutable GITHUB_SHA="$empty" bash "$root/scripts/release-state.sh" verify
: >output
expect_failure env SCENARIO=new GITHUB_SHA="$empty" GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main bash "$root/scripts/release-state.sh" prepare
test "$(git --git-dir="$FIXTURE_REMOTE" rev-parse "refs/tags/$RELEASE_TAG")" = "$versioned"
expect_failure env SCENARIO=new GITHUB_EVENT_NAME=pull_request GITHUB_REF=refs/heads/main bash "$root/scripts/release-state.sh" prepare
expect_failure env SCENARIO=new GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/feature bash "$root/scripts/release-state.sh" prepare
expect_failure env SCENARIO=new GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main RELEASE_TAG=invalid bash "$root/scripts/release-state.sh" prepare
test ! -s output
printf tampered >"dist/$archive"
expect_failure run_prepare new
test ! -s output
echo 'Release tests passed'
