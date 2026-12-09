# Changelog

## 0.1.0

### Features

- Search tracked and non-ignored untracked files in local or remote Git worktrees (SHA-1 or SHA-256). Quick Open caches results, ranks filename matches first, and supports Back and Refresh.
- Open files in read-only previews with bat, batcat, less, Leaf, jless, csvlens, icat, or timg. Previews reuse the pane position, show the relative path, and close when the viewer exits.
- Switch to the preview on iOS when Remote Control is enabled. If navigation fails, Quick Open reports the error and leaves the preview open.
- Detect worktrees in macOS login-wrapped terminals. Show guidance outside Git worktrees.
- Standalone CLI, explicit Rex registration without an active pane, and embedded agent instructions.
- Version-pinned mise installation or verified standalone binaries for AMD64 and ARM64 macOS, Linux, and Windows.

### Known limitations

- The native picker lists up to 1,998 files. Use Search all files to search the whole worktree. Rex does not support live result replacement or disabled rows.
- Mac binaries are not Developer ID-signed or notarized.
- Quick Open omits filenames that are not valid UTF-8.
