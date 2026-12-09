# Changelog

## 0.1.0

### Features

- Native Rex Quick Open File action with Git worktree discovery, cached results, filename-first fuzzy search, and remote host routing. Includes tracked files and non-ignored untracked files.
- Back navigation in the file and viewer pickers, with Back as the first row.
- Switch to the preview pane on iOS when Remote Control is enabled. Report a navigation error if Rex rejects the request, without closing the preview.
- Clear guidance when Quick Open is invoked outside a Git worktree, without opening an empty picker or preview.
- Read-only previews using bat (or batcat), less, Leaf, jless, csvlens, Kitty icat, and timg. Preview titles show checkout-relative paths. Repeated opens reuse the preview position. Panes close when viewers exit, and missing viewers remain visible with a reason.
- Standalone CLI, `rex-quick-open register` for Rex configuration, and embedded `rex-quick-open skill` instructions.
- Version-pinned binary installation via mise or standalone release binaries, without duplicate executables.
- Standalone AMD64 and ARM64 builds for macOS (Intel and Apple Silicon), Linux, and Windows, with release asset checksums.
- GitHub CI builds and publishes releases after manual version bumps and matching changelog updates. Daily dependency audits run at 00:00 UTC.
- Release planning and Git discovery benchmarks support both SHA-1 and SHA-256 repositories.

### Known limitations

- The native Rex picker shows a snapshot of up to 1,998 files. Use Search all files for full-worktree fuzzy search and Refresh results for updated inventory. Rex does not support disabled rows or live result replacement.
- Mac binaries are not Developer ID-signed or notarized.
- Rex transports paths as UTF-8 JSON strings. Files with invalid UTF-8 names are omitted rather than opening the wrong path.
