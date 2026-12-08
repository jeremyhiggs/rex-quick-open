# Release and installation approach

Use this approach for Rex Quick Open and similar standalone CLI tools. Each
part has one owner: GitHub Actions creates releases, mise manages binary
installation and version selection, and the application manages its own
configuration. The executable must not need a language runtime after installation.

## Releases

### Version and changelog

- Keep one manually maintained version file, embedded into the executable so
  `--version` reports the exact build version. Rex Quick Open uses
  [`cmd/rex-quick-open/version.txt`](../cmd/rex-quick-open/version.txt).
- Maintain a human-written [`CHANGELOG.md`](../CHANGELOG.md) with a nonempty
  `## X.Y.Z` section for each release. Use stable semantic versions.
- Merge the version and changelog changes through a PR into `main`. CI compares
  the previous and current versions. A new version, including the introduction
  of the version file on an existing empty baseline, triggers a release.
- Do not release on branch creation, an unchanged version, or a version
  decrease. CI fails if a version increase has no matching release notes.
  CI does not change the version or changelog, and does not open release PRs.

### Build and verify in GitHub Actions

1. Run formatting checks, linting, tests, and builds on the supported platforms.
   Pin development tools in [`mise.toml`](../mise.toml) and use the same
   commands locally and in CI. Pin GitHub Actions to commit SHAs.
2. Package from the exact tested commit on a fresh GitHub-hosted runner. The
   packaging job has read-only repository permissions and does not restore a
   mise cache. Local cross-builds are preflight checks, not release artifacts.
3. Produce standalone AMD64 (x86-64) and ARM64 executables for macOS, Linux, and Windows,
   including Intel Macs (AMD64) and Apple Silicon Macs (ARM64),
   along with `SHA256SUMS`. Disable CGO for the Go release binaries to avoid
   external C library dependencies; the Go runtime is embedded. Use predictable asset names such as
   `rex-quick-open-linux-amd64` and `rex-quick-open-windows-arm64.exe`.
4. Check the embedded version and checksums, and upload the binaries as an
   artifact. Execute the exact macOS artifacts on native Intel and Apple Silicon
   runners, including the Go linker's ad-hoc signature check on Apple Silicon.
5. Only after these checks succeed, run the separate publishing job with
   release-write permissions. Download the CI artifact by its ID, recheck the
   checksums, create the `vX.Y.Z` tag on the tested commit, create a draft
   release using the changelog notes, attach the assets, and publish.

GitHub is the sole publisher of official binaries. Enable
[immutable releases](https://docs.github.com/en/code-security/concepts/supply-chain-security/immutable-releases)
before the first release so the published tag and assets cannot be changed.
CI verifies the published release is immutable. If publication fails, re-run
the original version-bump workflow. The publishing job can resume an existing
draft and checks that its tag still points to the intended commit.

GitHub also generates source archives in ZIP and tar.gz formats for each
release tag. Source builds remain available as a fallback. The Mac binaries
are not Developer ID-signed or Apple-notarized; a native execution check is
not a guarantee of Gatekeeper acceptance. Do not disable Gatekeeper or strip
quarantine attributes as part of installation.

### Security maintenance

- Run dependency vulnerability audits daily at **00:00 UTC**, on manual
  request, and before publishing a release. Quick Open uses `govulncheck`.
- Enable Dependabot alerts; do not enable automated version or security
  update PRs. Review and apply updates manually.
- Keep the release's checksums, tag, and provenance intact. Verify downloaded
  artifacts before executing them.

## Installation and version management

Prefer the standard [mise GitHub backend](https://mise.jdx.dev/dev-tools/backends/github.html)
for binary distribution. A user selects an exact release version:

```sh
mise use -g github:OWNER/REPOSITORY@0.1.0
```

Mise selects the platform binary, verifies the release download, installs it,
and tracks the version in the user's global configuration. Installing the
binary requires no custom package repository or language runtime. Private
releases require repository read access.

Avoid custom shell download installers and additional Homebrew taps. Where mise
is unavailable, download the exact release asset, verify its checksum (or
GitHub release attestation), and place it at a stable executable path. The
application must not implement its own binary-copying or package-management
command.

## Application registration

Separate installation from configuration. For Rex Quick Open:

```sh
mise use -g github:jeremyhiggs/rex-quick-open@0.1.0
mise x -- rex-quick-open register
```

Use `mise x --` to execute the selected version even without shell activation.
If the executable is already on the PATH, simply run `rex-quick-open register`.

The `register` command must:

- Reference the existing executable at its current absolute location. Do not
  copy or install the binary.
- Validate the proposed application configuration before replacing it.
- Preserve unrelated configuration and replace only the integration's own
  marked section. Make repeated registration idempotent.
- Reload the configuration where supported, without restarting the application.

For an upgrade, repeat `mise use -g` with the new version and register again,
because the integration is embedded in the executable. In Quick Open, `register`
with `--config PATH` validates and updates an alternate config without reloading
the live Rex server. Install and register on the host that actually runs the
tool; when copying a binary to a remote host, verify it first and use a stable
destination.

## Agent integration

Embed the agent skill in the executable. Expose a read-only command that prints
the instructions:

```sh
rex-quick-open skill
```

Do not install a separate user-level skill file. Keep the embedded instructions
self-contained, including how to choose the correct host, install a tagged
release, use the verified standalone binary fallback, and register the tool.

## Reference implementation

| Responsibility                                      | Source                                                                                                      |
| --------------------------------------------------- | ----------------------------------------------------------------------------------------------------------- |
| Tool versions and development tasks                 | [`mise.toml`](../mise.toml)                                                                                 |
| Version and changelog detection                     | [`cmd/release-plan/`](../cmd/release-plan/)                                                                 |
| Release asset checksum generation and verification  | [`cmd/release-assets/`](../cmd/release-assets/)                                                             |
| CI build, native smoke checks, and publication      | [`.github/workflows/ci.yml`](../.github/workflows/ci.yml)                                                   |
| Daily dependency audit                              | [`.github/workflows/dependency-audit.yml`](../.github/workflows/dependency-audit.yml)                       |
| Rex registration                                    | [`cmd/rex-quick-open/register.go`](../cmd/rex-quick-open/register.go)                                       |
| Embedded skill and remote installation instructions | [`cmd/rex-quick-open/skills/rex-quick-open/SKILL.md`](../cmd/rex-quick-open/skills/rex-quick-open/SKILL.md) |
