# Changelog

We use [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) for these notes
and [Semantic Versioning](https://semver.org/) for versions.

## [0.3.0] - 2026-12-30

### Added

- Load Quick Open through Amber with a matching release executable on the Rex server. No local build needed.
- **Quick Open Mentioned File** finds paths and titled links in any Rex terminal pane, newest first. It also reads links from saved Codex replies and can open linked files that Git ignores, such as screenshots.
- Open videos with `timg`. Video and `icat` image previews fill the pane on iPhone and iPad. They refit when the pane changes size on Linux and macOS hosts.

### Changed

- Move the Quick Open actions out of `init.lua`. Registration now loads versioned Lua files for the actions and the picker block.
- Use a Rex custom block UI for file search. It opens as a floating pane on desktop and a temporary foreground tab on iPhone and iPad. Close it to return to the original pane, or open a file to focus its preview.
- Search the full Git file inventory with the bundled fzf matcher. Results update when the background scan finishes. You can page through every match.
- Require Rex Server 1.1.0 or later. Compatible 1.1 previews start with preview 2. To upgrade, install 0.3.0 and run `rex-quick-open register` on each host that provides the action or runs the picker.
- Ship AMD64 and ARM64 binaries for macOS and Linux in `.tar.gz` archives. Verify the archive against `SHA256SUMS` before you extract it. Windows binaries remain available through 0.2.0.

### Fixed

- Find and launch viewers with the checkout host's login shell PATH. Reload the Rex config to pick up changes.
- Recover the worktree for explicit and interactive Codex resumes on Linux when Rex cannot read the process's working directory. Use the shell's directory for other programs in that case.
- Skip the Quick Open config block on Rex builds without the Lua plugin API.

## [0.2.0] - 2026-12-10

### Added

- Reveal local files in Finder and copy full local or remote file paths from a Mac.

### Changed

- Add live recordings of file previews and the Finder reveal workflow.

## [0.1.0] - 2026-12-09

### Added

- Search tracked and non-ignored untracked files in local or remote Git worktrees (SHA-1 or SHA-256). Quick Open caches results, ranks filename matches first, and supports Back and Refresh.
- Open files in read-only previews with bat, batcat, less, Leaf, jless, csvlens, icat, or timg. Previews reuse the pane position, show the relative path, and close when the viewer exits.
- Switch to the preview on iOS if you turn on Remote Control. If navigation fails, Quick Open reports the error and leaves the preview open.
- Detect worktrees in macOS login-wrapped terminals. Show guidance outside Git worktrees.
- Standalone CLI, explicit Rex registration without an active pane, and embedded agent instructions.
- Version-pinned mise installation or verified standalone binaries for AMD64 and ARM64 macOS, Linux, and Windows.

[0.3.0]: https://github.com/jeremyhiggs/rex-quick-open/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/jeremyhiggs/rex-quick-open/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/jeremyhiggs/rex-quick-open/releases/tag/v0.1.0
