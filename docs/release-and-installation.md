# Release and installation approach

For Rex Quick Open and similar standalone CLI tools:

- GitHub Actions builds and publishes releases.
- Mise installs binaries and manages versions.
- The application registers its own integration.

Installed binaries need no separate language runtime.

## Releases

1. Update the embedded [version file](../cmd/rex-quick-open/version.txt) manually.
   Use a stable semantic version.
2. Add a nonempty `## X.Y.Z` section to [CHANGELOG.md](../CHANGELOG.md).
3. Merge both changes through a PR into `main`.

CI compares the current and previous version with Git and version sort.
An increase or first version on an existing empty baseline triggers a release.
An unchanged version, decrease, or initial branch creation does not.
[Changelog Reader](https://github.com/mindsers/changelog-reader-action) reads the
matching Markdown section. CI fails for missing or empty notes.

Use the same actions and `scripts/release-plan.sh` for TypeScript projects.
Set `VERSION_FILE` to `package.json` in the Mise task. The script reads its
`version` field instead of plain text. Keep the same `## X.Y.Z` headings.
CI does not update the version or changelog.

### GitHub Actions

The [CI workflow](../.github/workflows/ci.yml) follows this sequence:

1. Check formatting and lint, then run tests and builds.
   Pin tools in [mise.toml](../mise.toml) and actions to commit SHAs.
2. Package the tested commit on a fresh GitHub-hosted runner with read-only
   repository permissions. Do not restore a mise cache.
3. Build standalone AMD64 and ARM64 binaries for macOS, Linux, and Windows
   with CGO disabled. Generate [SHA256SUMS](../cmd/release-assets/) and verify
   the embedded version and checksums.
4. Upload the binaries as an artifact. Execute the exact macOS binaries on
   Intel and Apple Silicon runners. Verify the Apple Silicon ad-hoc signature.
5. In a separate job with release-write permissions, download that artifact by ID
   and verify its checksums. Create the `vX.Y.Z` tag if necessary and verify that it
   points to the tested commit.
   Use [GH Release](https://github.com/softprops/action-gh-release) to upload the
   verified assets to a draft and publish it with the changelog notes.

GitHub is the sole publisher of official binaries. Local cross-builds are
preflight checks, not release artifacts. Enable
[immutable releases](https://docs.github.com/en/code-security/concepts/supply-chain-security/immutable-releases)
before publishing the first release. CI checks that the published release is immutable.

If publication fails, rerun the original version-bump workflow. It can resume a
draft release and checks that the tag points to the intended commit.
If you merge new code after a failed release, increase the version again.

Use `mise run test:release` to test release detection and safety checks without
publishing. CI calls the named `release:*` tasks from [mise.toml](../mise.toml).
Only `release:prepare` can create a tag, and only during a push to `main`.
The `test:release-binary` task verifies a native artifact using `PLATFORM` and `ARCH`.

Source builds remain available. Mac binaries are not Developer ID-signed or
notarized. Native execution checks do not guarantee Gatekeeper acceptance.
Do not disable Gatekeeper or remove quarantine attributes.

### Dependency security

Run the [dependency audit](../.github/workflows/dependency-audit.yml) daily at
00:00 UTC, on request, and before publication. Quick Open uses `govulncheck`.
Enable Dependabot alerts but not automated update PRs.
Review and apply dependency updates manually.

## Installation and registration

Use the [mise GitHub backend](https://mise.jdx.dev/dev-tools/backends/github.html)
to manage a specific version. For Rex Quick Open:

```sh
mise use -g github:jeremyhiggs/rex-quick-open@0.1.0
mise x -- rex-quick-open register
```

Mise installs the binary for the host and tracks the version globally.
Private releases require repository read access. If mise is unavailable,
download and verify the release asset before placing it at a stable executable path.
Do not add custom shell installers or Homebrew taps.

The separate [register command](../cmd/rex-quick-open/register.go) must:

- Reference the existing absolute executable path without copying it.
- Validate the proposed configuration before replacing it.
- Preserve unrelated configuration. Replace only the tool's marked section.
- Reload the configuration without restarting the application, where supported.
- Work when repeated.

For an upgrade, repeat both installation and registration commands with the new
version. If the executable is on the PATH, run `rex-quick-open register` directly.
Use `--config PATH` or `REX_CONFIG` to update an alternate configuration without
reloading the live Rex server. Install and register on the host that runs the tool.

## Agent integration

Embed [agent instructions](../cmd/rex-quick-open/skills/rex-quick-open/SKILL.md)
in the executable and expose them through a read-only command:

```sh
rex-quick-open skill
```

Do not install a separate user-level skill. Include instructions for authorized
remote setup, version-pinned installation, verified binary fallback, registration,
and verification of the installed version and actions.
