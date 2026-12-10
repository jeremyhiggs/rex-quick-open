# Changelog

We use [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) for these notes
and [Semantic Versioning](https://semver.org/) for versions.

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

[0.2.0]: https://github.com/jeremyhiggs/rex-quick-open/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/jeremyhiggs/rex-quick-open/releases/tag/v0.1.0
