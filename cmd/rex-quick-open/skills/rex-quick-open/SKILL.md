---
name: rex-quick-open
description: Find and preview files in local or remote Git worktrees in read-only Rex panes. Use for code, Markdown, structured data, documents, images, and video.
---

# Quick Open File in Rex

Use explicit Rex session and origin pane IDs if the origin is ambiguous.

```sh
rex-quick-open open --session SESSION --block BLOCK
rex-quick-open open --server HOST --session SESSION --block BLOCK
```

Add `--query TEXT` to start with a search. Add `--path FILE` for a known
worktree-relative path. Omit `--viewer` for interactive selection, or specify
`bat`, `leaf`, `less`, `jless`, `csvlens`, `icat`, or `timg`.

Pass paths as individual arguments. Do not type shell commands into the
originating terminal. Quick Open opens a read-only preview to its right and
reuses that position on subsequent opens. If the pane is not in a Git worktree,
change to one before retrying. On iOS, Remote Control is required to switch to
the preview automatically.

Use Leaf Reader 0.21.0 or newer for Markdown, documents, PDFs, images, SQLite,
supported 3D models, and text. CSV, TSV, and Excalidraw open as read-only text.
Use `jless` for JSON/JSONL/YAML and `csvlens` for CSV/TSV.
Use `icat` for images and video-enabled `timg` for silent video.
Do not install missing viewers automatically.

## Set up a remote host

Check the target host, checkout, pane, and registered actions:

```sh
rex hosts check --json
rex --autostart=false -S HOST ls --json
rex --autostart=false -S HOST block ls -s SESSION --json
rex --autostart=false -S HOST actions --json
```

Reuse an existing suitable binary if both `quick_open_file` and
`quick_open_backend` are registered. Otherwise, obtain authorization to
install, register, or upgrade on that host. If only registration is missing,
run the existing binary's `register` command. Verify the requested release tag
(for example, `gh release view v0.1.0 --repo jeremyhiggs/rex-quick-open`).
Do not substitute an unreleased build without authorization.

### Preferred: mise

Run on the checkout host:

```sh
rex --autostart=false -S HOST run -s SESSION --focus=false --wait -- mise use -g github:jeremyhiggs/rex-quick-open@0.1.0
rex --autostart=false -S HOST run -s SESSION --focus=false --wait -- mise x -- rex-quick-open register
```

Replace `0.1.0` with the authorized version. For private releases, the target
host needs repository read access. Do not forward a client's token into a Rex
terminal or its environment. If diagnostics are necessary, add
`--keep-open --json` to the install command and capture the returned block.

### Fallback: verified binary

If the host cannot use mise or access releases, determine its OS and architecture.
Use `uname -sm` on macOS/Linux or PowerShell
`[System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture` on Windows.

Select `rex-quick-open-{darwin,linux,windows}-{amd64,arm64}` (add `.exe` for
Windows). Apple Silicon uses `arm64`; Intel uses `amd64`.

Example for Linux AMD64, with an existing local temporary download directory:

```sh
gh release download v0.1.0 --repo jeremyhiggs/rex-quick-open --pattern rex-quick-open-linux-amd64 --pattern SHA256SUMS --dir DOWNLOAD_DIR
gh release verify-asset v0.1.0 DOWNLOAD_DIR/rex-quick-open-linux-amd64 --repo jeremyhiggs/rex-quick-open
rex --autostart=false -S HOST cp -s SESSION DOWNLOAD_DIR/rex-quick-open-linux-amd64 :REMOTE_BIN_DIR/rex-quick-open
rex --autostart=false -S HOST run -s SESSION --focus=false --wait -- chmod +x REMOTE_BIN_DIR/rex-quick-open
rex --autostart=false -S HOST run -s SESSION --focus=false --wait -- REMOTE_BIN_DIR/rex-quick-open register
```

If `gh release verify-asset` is unavailable, verify the binary against its
exact `SHA256SUMS` entry using `sha256sum`, `shasum -a 256`, or
`Get-FileHash -Algorithm SHA256`. Stop if verification fails.

Resolve the target home directory first. Replace `REMOTE_BIN_DIR` with a stable
absolute per-user executable directory, such as its `.local/bin` subdirectory.
Create it if necessary. Overwrite an existing binary only for an authorized
upgrade. On Windows, use `/C:/...` in the copy destination, retain `.exe`, and
omit `chmod`. Do not remove the registered binary when cleaning temporary files.

### Verify and open

Check the selected executable's `--version` on the target host. Verify both
registered actions with `rex --autostart=false -S HOST actions --json`.
Open the picker from the original checkout pane, or add `--path FILE`.
If the client has no Quick Open binary, use Rex directly for a known file:

```sh
rex --autostart=false -S HOST do quick_open_file -s SESSION -b BLOCK --args '{"path":"README.md","viewer":"bat"}'
```
