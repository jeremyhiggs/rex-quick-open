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
  BEFORE_SHA="$1" VERSION_FILE="$2" GITHUB_OUTPUT="$tmp/output" bash "$root/scripts/release-plan.sh" detect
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
check_plan "$(printf '%064d' 0)" version.txt 0.1.0 ''
check_plan "$(printf '%040d' 0)" version.txt 0.1.0 ''
expect_failure run_plan "$versioned" version.txt 0.2.0-rc.1
expect_failure run_plan "${versioned:0:12}" version.txt 0.2.0
expect_failure env RELEASE_NOTES=$' \n\t' bash "$root/scripts/release-plan.sh" notes
RELEASE_NOTES='Release notes' bash "$root/scripts/release-plan.sh" notes

# Exercise the publication guards against a fake GitHub CLI. No credentials or
# network access are needed, and no real tags or releases are created.
mkdir bin dist
cat >bin/gh <<'EOF'
#!/bin/sh
case "$*" in
  *"/git/ref/tags/"*) [ "$SCENARIO" != new ] ;;
  *"--method POST"*) ;;
  *"/commits/"*)
    if [ "$SCENARIO" = wrong-tag ]; then echo wrong; else echo "$GITHUB_SHA"; fi ;;
  *"/releases/tags/"*)
    case "$SCENARIO" in
      new) echo 'gh: Not Found (HTTP 404)' >&2; exit 1 ;;
      draft|immutable) echo "$SCENARIO" ;;
      mutable) echo published ;;
      forbidden) echo 'gh: Forbidden (HTTP 403)' >&2; exit 1 ;;
    esac ;;
  'release view'*)
    if [ "$SCENARIO" = immutable ]; then echo true; else echo false; fi ;;
  *) exit 2 ;;
esac
EOF
chmod +x bin/gh
printf fixture >dist/binary
(cd dist && shasum -a 256 binary >SHA256SUMS)
export PATH="$tmp/bin:$PATH" GITHUB_REPOSITORY=fixture/repo GITHUB_SHA="$versioned" RELEASE_TAG=v0.1.0 GITHUB_OUTPUT="$tmp/output"

run_prepare() {
  : >output
  SCENARIO="$1" GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main bash "$root/scripts/release-state.sh" prepare
}

for scenario in new draft; do
  run_prepare "$scenario"
  test "$(cat output)" = publish=true
done
run_prepare immutable
test ! -s output
for scenario in wrong-tag mutable forbidden; do
  expect_failure run_prepare "$scenario"
  test ! -s output
done
SCENARIO=immutable bash "$root/scripts/release-state.sh" verify
expect_failure env SCENARIO=draft bash "$root/scripts/release-state.sh" verify
: >output
expect_failure env SCENARIO=new GITHUB_EVENT_NAME=pull_request GITHUB_REF=refs/heads/main bash "$root/scripts/release-state.sh" prepare
expect_failure env SCENARIO=new GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/feature bash "$root/scripts/release-state.sh" prepare
expect_failure env SCENARIO=new GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main RELEASE_TAG=invalid bash "$root/scripts/release-state.sh" prepare
test ! -s output
printf tampered >dist/binary
expect_failure run_prepare new
test ! -s output
echo 'Release tests passed'
