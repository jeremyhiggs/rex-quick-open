---
name: rex-quick-open
description: Find and preview files in local or remote Git worktrees in read-only Rex panes. Use for code, documents, and media.
---

# Quick Open File in Rex

If the origin is unclear, specify the Rex session and pane IDs.

```sh
rex-quick-open open --session SESSION --block BLOCK
rex-quick-open open --server HOST --session SESSION --block BLOCK
```

Add `--query TEXT` to start with a search. Add `--path FILE` for a known
worktree-relative path. Omit `--viewer` for interactive selection, or specify
`bat`, `leaf`, `less`, `jless`, `csvlens`, `icat`, or `timg`.
On Mac, use `--path FILE --action finder` to reveal a local file in Finder.
Use `--path FILE --action copy-path` to copy the full path on the Mac, including
for a remote checkout. Do not pass `--viewer` with `--action`.

Pass paths as individual arguments. Do not type shell commands into the
originating terminal. Quick Open opens a read-only preview to its right and
reuses that position on later opens. If the pane is not in a Git worktree,
change to one before retrying. On iOS, Remote Control lets Quick Open switch to an explicitly requested viewer.

Use Leaf Reader 0.21.0 or newer for Markdown, documents, PDFs, images, SQLite,
supported 3D models, and text. CSV, TSV, and Excalidraw open as read-only text.
Use `jless` for JSON/JSONL/YAML and `csvlens` for CSV/TSV.
Use `icat` for images and video-enabled `timg` for silent video.
Do not install missing viewers automatically.

Run `rex do quick_open_mentioned_file -s SESSION -b BLOCK` to list paths and
file links from that pane. The newest links come first.

## Set up a remote host

Quick Open 0.3.0 requires Rex Server 1.1.0 or later. Rex Server 1.1.0 previews
with Lua block support also work, starting with preview 2.

Check the target host, checkout, pane, and registered actions:

```sh
rex hosts check --json
rex --autostart=false -S HOST server status --json
rex --autostart=false -S HOST ls --json
rex --autostart=false -S HOST block ls -s SESSION --json
rex --autostart=false -S HOST actions --json
```

Check that Rex lists `quick_open_file` and `quick_open_backend`.
Run `rex --autostart=false -S HOST block types` to check for
`com.github.jeremyhiggs.quick-open.picker`. Reuse an installed binary
that meets the request. If not, ask before you install, register, or
upgrade on that host.

If Amber manages Quick Open, skip all `register` commands. Install the matching
GitHub release executable on the Rex server's PATH or set `opts.helper` to its
absolute path. For upgrades, change the Amber pin and reload Rex with the
old executable in place. Run
`amber update --no-reload jeremyhiggs/rex-quick-open@cmd/rex-quick-open`.
After it succeeds, install the matching executable, reload Rex and run
`amber doctor` on that host.

For standalone installs, if you only need to register it, run `register` on the
installed binary. Verify the release tag the user wants (for example,
`gh release view v0.3.0 --repo jeremyhiggs/rex-quick-open`).
Ask before you use a build that has no release yet.

### Install with mise

Run on the checkout host:

```sh
rex --autostart=false -S HOST run -s SESSION --focus=false --wait -- mise use -g github:jeremyhiggs/rex-quick-open@0.3.0
rex --autostart=false -S HOST run -s SESSION --focus=false --wait -- mise x -- rex-quick-open register
```

Use the version the user asked for. For private releases, the host needs
access to the repo. Keep the client's token out of the Rex pane and its
environment. To debug the install, add `--keep-open --json` and capture the
block it returns.

### Install a verified binary

If the host lacks mise or cannot reach GitHub, run `uname -sm` on the host.
Use the OS and CPU type to pick `rex-quick-open_VERSION_{darwin,linux}_{amd64,arm64}.tar.gz`.
Use `arm64` on Apple Silicon and `amd64` on Intel.

Create an empty local folder. Verify the archive before you extract it. For Linux AMD64, run:

```sh
gh release download v0.3.0 --repo jeremyhiggs/rex-quick-open --pattern rex-quick-open_0.3.0_linux_amd64.tar.gz --pattern SHA256SUMS --dir DOWNLOAD_DIR
gh release verify-asset v0.3.0 DOWNLOAD_DIR/rex-quick-open_0.3.0_linux_amd64.tar.gz --repo jeremyhiggs/rex-quick-open
tar -xzf DOWNLOAD_DIR/rex-quick-open_0.3.0_linux_amd64.tar.gz -C DOWNLOAD_DIR rex-quick-open
rex --autostart=false -S HOST cp -s SESSION DOWNLOAD_DIR/rex-quick-open :REMOTE_BIN_DIR/rex-quick-open
rex --autostart=false -S HOST run -s SESSION --focus=false --wait -- chmod +x REMOTE_BIN_DIR/rex-quick-open
rex --autostart=false -S HOST run -s SESSION --focus=false --wait -- REMOTE_BIN_DIR/rex-quick-open register
```

If you lack `gh release verify-asset`, use `sha256sum` or `shasum -a 256`.
Check the result against the archive's entry in `SHA256SUMS`.
If the checksums do not match, stop.

Find the user's home directory on the host first. Replace `REMOTE_BIN_DIR`
with a full path to a bin directory for that user, such as `.local/bin` in
their home. If the path does not exist, create it. Only replace a binary for
an upgrade the user approved. Keep the binary in place when you clean up.

### Verify and open

Check the selected executable's `--version` on the target host. Verify both
registered actions with `rex --autostart=false -S HOST actions --json`.
Open the picker from the original checkout pane, or add `--path FILE`.
If the client has no Quick Open binary, use Rex directly for a known file:

```sh
rex --autostart=false -S HOST do quick_open_file -s SESSION -b BLOCK --args '{"path":"README.md","viewer":"bat"}'
```
