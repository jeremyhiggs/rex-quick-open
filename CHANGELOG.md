# Changelog

We use [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) for these notes
and [Semantic Versioning](https://semver.org/) for versions.

## [0.3.0] - 2026-12-24

### Changed

- Replace the Quick Open palette picker with a floating Rex Lua block. Search the full worktree as you type and page through all matches.
- Add Quick Open Mentioned File to filter and open paths from a terminal's output, newest first.
- Highlight the selected row and show why compatible viewers are unavailable. The picker closes after opening a preview.
- Request keyboard focus on supported iOS clients.
- Press Left Arrow to go back from the viewer menu. Press Esc or Ctrl+Q to close the picker. The viewer menu also closes with `q`.
- Require Rex Server 1.1.0 or later. The picker also supports 1.1.0 previews with Lua blocks, starting with preview 2. Registration installs the bundled Lua plugin and confirms Rex loads it.

### Fixed

- Resolve the worktree from the shell when Rex can't read the foreground program's directory.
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
