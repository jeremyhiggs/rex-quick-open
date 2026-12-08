---
name: rex-quick-open
description: Find or open a Git worktree file for read-only viewing in a Rex pane using Quick Open File. Use for requests to preview a source file or Markdown document beside a specific Rex terminal, locally or remotely.
---

# Quick Open File in Rex

Run `rex-quick-open --help` to check the installed CLI. Use explicit Rex host,
session and origin pane IDs when the active pane is ambiguous.

- Interactive picker: `rex-quick-open open --session SESSION --block BLOCK`.
- Start with a query: add `--query TEXT`.
- Open a known worktree-relative path: add `--path FILE`; omit `--viewer` to
  let the person choose a viewer or specify `--viewer bat`, `leaf`, `less`,
  `jless`, `csvlens`, `icat` or `timg`.
- Remote: add `--server HOST` and use the remote session and block IDs. The
  plugin and executable must be installed on that Rex host.

Pass file names as individual arguments. Do not type shell commands into the
originating terminal. Quick Open validates the file and places its read-only
preview immediately to the right of the originating pane. It reuses the
associated preview position on subsequent opens.

The first row of each native picker is Back: return from viewer selection to
the files, or return from the file picker to the command palette.
If Quick Open reports that the originating pane is not in a Git checkout,
change to a Git worktree before trying again.

Leaf Reader 0.21.0 or newer can also preview source code, logs, structured text,
PDFs, EPUBs, Office documents, images, local SQLite databases and supported 3D
models. CSV and TSV open in Leaf's read-only text mode, never its editable grid.
Use `jless` for JSON/JSONL/YAML, `csvlens` for CSV/TSV tables and `icat` for
common images when those tools are available on the host.
Use `timg` for videos when the executable has video decoding support; it
renders through Kitty graphics without audio.

## Set up a remote host

Check the host and checkout pane before installing anything:

```sh
rex hosts check --json
rex --autostart=false -S HOST ls --json
rex --autostart=false -S HOST block ls -s SESSION --json
rex --autostart=false -S HOST actions --json
```

If `quick_open_file` and `quick_open_backend` are already registered and the
installed version is suitable, use the existing installation. Otherwise,
obtain authorization to install or upgrade on that host.
Use a published release matching the requested version (examples use `v0.1.0`);
check the tag with `gh release view v0.1.0 --repo jeremyhiggs/rex-quick-open`.
Do not substitute an unreleased local build without authorization.

### Preferred: mise-managed installation

Run on the target host, not on the client Mac:

```sh
rex --autostart=false -S HOST run -s SESSION --focus=false --wait -- mise use -g github:jeremyhiggs/rex-quick-open@0.1.0
rex --autostart=false -S HOST run -s SESSION --focus=false --wait -- mise x -- rex-quick-open register
```

Use `--keep-open --json` on an install command when diagnostics are needed;
read its returned block ID with `rex -S HOST capture -s SESSION -b BLOCK --trim`.
Use the same commands with a new version when upgrading. Registration binds the
selected executable and updates the embedded Lua. For private releases, mise
needs credentials with repository read access on that host. Do not forward a
client's token into a Rex terminal or save it in its environment.

### Fallback: standalone binary

If mise or repository access is unavailable on the host, determine its OS and
architecture first (`uname -sm` on macOS/Linux, or PowerShell
`[System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture` on Windows).
Download the matching immutable release asset and `SHA256SUMS` on a machine
with access to the repository, not necessarily the target host.

| Host                | Asset                              |
| ------------------- | ---------------------------------- |
| macOS Apple Silicon | `rex-quick-open-darwin-arm64`      |
| macOS Intel         | `rex-quick-open-darwin-amd64`      |
| Linux x86-64        | `rex-quick-open-linux-amd64`       |
| Linux ARM64         | `rex-quick-open-linux-arm64`       |
| Windows x86-64      | `rex-quick-open-windows-amd64.exe` |
| Windows ARM64       | `rex-quick-open-windows-arm64.exe` |

Example for a Linux AMD64 host, with an existing local temporary download
directory:

```sh
gh release download v0.1.0 --repo jeremyhiggs/rex-quick-open --pattern rex-quick-open-linux-amd64 --pattern SHA256SUMS --dir DOWNLOAD_DIR
gh release verify-asset v0.1.0 DOWNLOAD_DIR/rex-quick-open-linux-amd64 --repo jeremyhiggs/rex-quick-open
chmod +x DOWNLOAD_DIR/rex-quick-open-linux-amd64
rex --autostart=false -S HOST cp -s SESSION DOWNLOAD_DIR/rex-quick-open-linux-amd64 :REMOTE_BIN_DIR/rex-quick-open
rex --autostart=false -S HOST run -s SESSION --focus=false --wait -- REMOTE_BIN_DIR/rex-quick-open register
```

Replace `REMOTE_BIN_DIR` with a stable absolute per-user executable directory
on the target host (for example its `~/.local/bin`). Create it if needed. Check
whether the destination already exists, and overwrite it only for an authorized
upgrade. Use `/C:/...` in the Rex copy destination for Windows paths and retain
the `.exe` extension for the installed binary.
If `gh release verify-asset` is unavailable, verify the selected file against
its exact entry in `SHA256SUMS` (`sha256sum`, `shasum -a 256`, or PowerShell
`Get-FileHash -Algorithm SHA256`). Stop if verification fails. The binary's own
`register` command configures and reloads Rex using that exact executable.
No compiler, shell installer, or sudo is required. Remove only temporary
downloaded files after verified registration; keep the registered executable.

After either method, check the selected binary's `--version` on the target
host and confirm `quick_open_file` and `quick_open_backend` appear in
`rex --autostart=false -S HOST actions --json`. Then open the file from the
original checkout pane using `rex-quick-open open --server HOST --session SESSION --block BLOCK`.
If the CLI is not installed on the client, a known path and viewer can also be
opened with `rex --autostart=false -S HOST do quick_open_file -s SESSION -b BLOCK --args '{"path":"README.md","viewer":"bat"}'`.
Do not install missing viewers automatically.
