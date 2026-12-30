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
  in the release plan job. CI reads its `version` field or a plain text version file.
  It never updates the version or changelog.
- [release-state.sh](../scripts/release-state.sh) uses native Git and GitHub CLI.
  It accepts a new tag or an identical lightweight tag, rejects a conflicting
  tag, and leaves published immutable releases unchanged. It can resume a draft
  but rejects a published mutable release.

Use Changelog Reader with `validation_level: error`. Keep the one-line
`release:check-notes` task because the reader accepts an empty entry.
Each project owns its build matrix, artifact names and native smoke tests.

### Pre-merge verification

[CI](../.github/workflows/ci.yml) tests all four builds before each PR can merge.
You can keep the same version. Bump it to ship a release from `main`.

1. Push the change. Linux AMD64 and Intel macOS run validation and benchmarks.
   Linux also builds all four targets. The release plan checks the version.
   A version increase triggers the changelog check and dependency audit.
2. When the PR is ready, open its latest **CI** run. Check the commit and
   review any workflow changes. Choose **Review deployments**, select
   **pre-merge-verification**, then choose **Approve and deploy**.
   This lets the package job start. It publishes nothing.
3. A fresh Linux runner builds four binaries with the pinned Go toolchain.
   It packs each as `rex-quick-open_VERSION_OS_ARCH.tar.gz` and writes
   [checksums](../scripts/release-assets.sh) for the archives to `SHA256SUMS`.
   Each native runner downloads the same artifact by ID and checks the manifest.
   It extracts `rex-quick-open` from the archive root and checks its version and
   skill output. Apple Silicon also checks the ad hoc signature.
4. Wait for `merge-readiness`. It requires success from validation, the release
   plan, approval, packaging and all native checks. Each push cancels the old
   PR run and requires fresh approval. Update the branch if `main` advances.

| Native check | AMD64            | ARM64              |
| ------------ | ---------------- | ------------------ |
| Linux        | `ubuntu-24.04`   | `ubuntu-24.04-arm` |
| macOS        | `macos-15-intel` | `macos-15`         |

If a runner never starts, check the job annotations. Retry just that job
on the latest PR run. If a test fails, fix the issue in the PR. A separate
**Run workflow** run can test packages but cannot clear the PR check.

#### Repository settings

- In **Settings → Environments**, create `pre-merge-verification`.
  Set the maintainer as a required reviewer. Allow self-review, disable
  administrator bypass and add no secrets. Only the approval job uses this
  environment. It waits before GitHub assigns a runner.
- In **Settings → Rules → Rulesets**, target `main` with an active branch
  ruleset. Require `merge-readiness` from GitHub Actions, require branches
  to be up to date and leave the bypass list empty. Keep the existing PR rule.
  Check these settings before adopting the workflow in another repository.

### Publication

On a version-bump push to `main`, CI validates the merged commit and repeats
packaging and native checks on fresh runners. It does not reuse PR artifacts.
An unchanged version skips packaging and publication on `main`.

Only the publish job has write access. It downloads the verified artifact by ID,
checks the manifest and pushes the lightweight `vX.Y.Z` tag without force.
Git rejects a tag that points elsewhere. [GH Release](https://github.com/softprops/action-gh-release)
uploads the archives and checksums to a draft and publishes the changelog notes.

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
`test:package`, then extracts and runs the binary for `PLATFORM` and `ARCH`.
See [repository instructions](../AGENTS.md) for code and prose linting.

You can build from source. Mac builds lack Developer ID signatures and
notarization. Gatekeeper can block a build even if it passed its tests.
Keep Gatekeeper on. Leave quarantine attributes in place.

### Dependency security

Run the [dependency audit](../.github/workflows/dependency-audit.yml) at
00:00 UTC each day, on request, and before each release. Quick Open uses `govulncheck`.
Turn on Dependabot alerts but turn off update PRs. Review and apply each update by hand.

## Installation and registration

Quick Open 0.3.0 requires **Rex Server 1.1.0 or later** on each host that
provides the action or runs the picker. Rex Server 1.1.0 previews with Lua
block support also work, starting with preview 2.

If you use [Amber](../README.md#install-with-amber), pin the Lua plugin and
install the matching executable on each host. Skip standalone registration.
Follow the [Amber upgrade steps](../README.md#upgrade-with-amber) to keep the
two versions in sync.

### Standalone installation

Use the [mise GitHub backend](https://mise.jdx.dev/dev-tools/backends/github.html)
to manage a specific version. For Rex Quick Open:

```sh
mise use -g github:jeremyhiggs/rex-quick-open@0.3.0
mise x -- rex-quick-open register
```

Mise installs the binary for the host and tracks the global version.
You need read access to the repo for private releases. If mise is not on the
host, verify the downloaded archive before you extract it. Keep the executable at a stable path.
Do not add install scripts or Homebrew taps.

The [register command](../cmd/rex-quick-open/register.go) must do the following:

- Check that the Rex CLI and server support the requested version.
- Reference the existing absolute executable path without copying it.
- Write the action and block modules beside the config entry point. Use
  underscores for version dots because Lua reads dots as slashes. Check the
  new files before replacing modules from the same release. Give alternate
  config files their own module names so they can share a directory.
- Replace the old inline actions with a guarded `require` and `rex.plugin`
  declaration. Migrate the managed plugin name from `quick-open-picker` to
  `quick-open-block`. Keep the old modules intact while Rex checks the new config.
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
