# Release and installation approach

For Rex Quick Open and similar standalone CLI tools:

- GitHub Actions builds and publishes releases.
- Mise installs binaries and manages versions.
- The application registers its own integration.

The tools run without a separate language runtime.

## Releases

1. Update the embedded [version file](../cmd/rex-quick-open/version.txt) manually.
   Use a stable semantic version.
2. Add a nonempty `## [X.Y.Z] - YYYY-MM-DD` section to
   [CHANGELOG.md](../CHANGELOG.md) using [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
   Set the release date and use the standard change categories.
3. Merge both changes through a PR into `main`.

CI compares the current and previous version with Git and version sort.
An increase or first version on an existing empty baseline triggers a release.
An unchanged version, decrease, or initial branch creation does not.
[Changelog Reader](https://github.com/mindsers/changelog-reader-action) validates
the changelog and reads the matching section when the version increases.
CI fails for missing or empty notes for a release. Other PRs need neither a
version bump nor a changelog entry.

### Shared release policy

Reuse the same pinned actions and two policy scripts across projects:

- [release-plan.sh](../scripts/release-plan.sh) uses Git and version sort to
  compare the version at the event's base commit with the current value. Detection
  must handle multi-commit pushes, not just `HEAD~1` or the last published tag.
  Set `VERSION_FILE` to `package.json` for TypeScript projects and install jq
  in the package job. CI reads its `version` field or a plain text version file.
  It never updates the version or changelog.
- [release-state.sh](../scripts/release-state.sh) uses native Git and GitHub CLI.
  It accepts a new tag or an identical lightweight tag, rejects a conflicting
  tag, and leaves published immutable releases unchanged. It can resume a draft
  but rejects a published mutable release.

Use Changelog Reader with `validation_level: error`. Keep the one-line
`release:check-notes` task because the reader accepts an empty entry.
Each project owns its build matrix, artifact names and native smoke tests.

### GitHub Actions

The [CI workflow](../.github/workflows/ci.yml) follows this sequence:

1. Package the commit on a fresh GitHub-hosted runner with read-only
   repository permissions. Install only the build tools. Do not restore a mise cache.
2. Build standalone AMD64 and ARM64 binaries for macOS and Linux
   with CGO disabled. Generate [SHA256SUMS](../scripts/release-assets.sh)
   and upload the binaries and manifest as one artifact.
3. Run formatting checks, lint, tests, builds and benchmarks on all four
   native platforms. Pin tools in [mise.toml](../mise.toml) and actions to commit SHAs.
4. Each validation runner downloads the same artifact by ID, checks the
   manifest and runs its native binary to verify the embedded version.
   The Apple Silicon runner also verifies the ad-hoc signature.
5. In a separate job with contents-write and attestation-read permissions, install only the pinned
   GitHub CLI. Download that artifact by ID
   and verify its checksums. Push the lightweight `vX.Y.Z` tag for the tested
   commit without forcing. Git rejects an existing tag with a different target.
   Use [GH Release](https://github.com/softprops/action-gh-release) to upload the
   verified assets to a draft and publish it with the changelog notes.

GitHub is the sole publisher of official binaries. Local cross-builds are
preflight checks, not release artifacts. Enable
[immutable releases](https://docs.github.com/en/code-security/concepts/supply-chain-security/immutable-releases)
before you publish the first release. CI checks the exact tag. It uses
[`gh release verify`](https://cli.github.com/manual/gh_release_verify) to check
the signed release attestation.

If publication fails, rerun the original version-bump workflow. It can resume a
draft release and checks that the tag points to the intended commit.
If you merge new code after a failed release, increase the version again.

Use `mise run test:release` to test release detection and safety checks without
publishing. CI calls the named `release:*` tasks from [mise.toml](../mise.toml).
Only `release:prepare` can create a tag, and only during a push to `main`.
The `test:release-binary` task uses the same complete manifest check as
`test:package`, then executes the binary for `PLATFORM` and `ARCH`.
See [repository instructions](../AGENTS.md) for code and prose linting.

You can build from source. Mac builds lack Developer ID signatures and
notarization. Gatekeeper can block a build even if it passed its tests.
Keep Gatekeeper on. Leave quarantine attributes in place.

### Dependency security

Run the [dependency audit](../.github/workflows/dependency-audit.yml) at
00:00 UTC each day, on request, and before each release. Quick Open uses `govulncheck`.
Turn on Dependabot alerts but turn off update PRs. Review and apply each update by hand.

## Installation and registration

Quick Open 0.3.0 requires **Rex Server 1.1.0 or later** on each host where
you register it. Rex Server 1.1.0 previews with Lua block support also work,
starting with preview 2.

Use the [mise GitHub backend](https://mise.jdx.dev/dev-tools/backends/github.html)
to manage a specific version. For Rex Quick Open:

```sh
mise use -g github:jeremyhiggs/rex-quick-open@0.3.0
mise x -- rex-quick-open register
```

Mise installs the binary for the host and tracks the global version.
You need read access to the repo for private releases. If mise is not on the
host, download the binary and verify it. Put it at a path that will not change.
Do not add install scripts or Homebrew taps.

The [register command](../cmd/rex-quick-open/register.go) must do the following:

- Check that the Rex CLI and server support the requested version.
- Reference the existing absolute executable path without copying it.
- Install the bundled Lua module and add its `rex.plugin` declaration.
- Check the proposed configuration before replacing it.
- Preserve unrelated configuration. Replace only the tool's marked section.
- Reload the configuration without restarting the application, where supported.
- Confirm that Rex starts the picker after a live reload.
- Work when repeated.

For an upgrade, repeat both installation and registration commands with the new
version. If the executable is on the PATH, run `rex-quick-open register` directly.
Use `--config PATH` or `REX_CONFIG` to update an alternate configuration without
reloading the live Rex server. Install and register on the host that runs the tool.

## Agent integration

Build the [agent instructions](../cmd/rex-quick-open/skills/rex-quick-open/SKILL.md)
into the tool. Print them with a read-only command:

```sh
rex-quick-open skill
```

Do not install a separate user-level skill. Explain how to set up a remote host
with approval. Include steps to pin the version, verify a fallback binary, register
the tool, and check the installed version and actions.
