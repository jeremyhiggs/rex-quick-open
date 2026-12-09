# Rex Quick Open File

Find and preview files in local or remote Git worktrees from the Rex command
palette. Quick Open opens a read-only preview beside the originating terminal.
It needs no separate language runtime.

![Quick Open File demo: search, choose a viewer, and preview the file](docs/assets/quick-open-demo.gif)

## Installation

Install Git, Rex, and your preferred viewers on the checkout host.
Quick Open never installs dependencies automatically.

### Install with mise

Replace `0.1.0` with the published version you want:

```sh
mise use -g github:jeremyhiggs/rex-quick-open@0.1.0
mise x -- rex-quick-open register
```

Mise installs the binary. The separate `register` command adds the palette
actions and reloads Rex. Repeat both commands with the new version to upgrade.
For private releases, see [mise GitHub authentication](https://mise.jdx.dev/dev-tools/github-tokens).

### Install without mise

Download the matching binary and `SHA256SUMS` from
[GitHub Releases](https://github.com/jeremyhiggs/rex-quick-open/releases).
Choose `darwin`, `linux`, or `windows` and `arm64` (Apple Silicon or ARM64)
or `amd64` (Intel or x86-64). Windows binaries have an `.exe` extension.
Verify the binary against its SHA-256 checksum before running it.

For example, on an Apple Silicon Mac:

```sh
mkdir -p ~/.local/bin
cp rex-quick-open-darwin-arm64 ~/.local/bin/rex-quick-open
chmod +x ~/.local/bin/rex-quick-open
~/.local/bin/rex-quick-open register
```

On Windows, place the binary in a stable location and run its `register` command.
Mac binaries are not Developer ID-signed or notarized. Gatekeeper can require
approval.

### Install on a remote Rex host

Install and register Quick Open on the checkout host. If the desktop's Rex
server provides the palette action, register Quick Open there too.
Use `rex hosts check` and `rex -S HOST ls --json` to identify `HOST` and `SESSION`:

```sh
rex --autostart=false -S HOST run -s SESSION --focus=false --wait -- mise use -g github:jeremyhiggs/rex-quick-open@0.1.0
rex --autostart=false -S HOST run -s SESSION --focus=false --wait -- mise x -- rex-quick-open register
```

If the remote host cannot use mise or access releases, copy a verified binary
with `rex cp`. See the [remote setup instructions](cmd/rex-quick-open/skills/rex-quick-open/SKILL.md#set-up-a-remote-host).

## Usage

1. From a Git checkout, open the Rex command palette and select **Quick Open File**.
2. Type a filename or partial path.
3. Select a file and press Enter.
4. Select a viewer from **Open with…** and press Enter.
5. Quit the viewer to close the preview pane.

On iOS, enable **Remote Control** in Rex Settings → General for automatic
preview navigation. Otherwise, Quick Open opens the preview and reports a
navigation error.

![Native Rex file picker showing matching filenames and paths](docs/assets/quick-open-search.png)

Typing filters the initial list of up to 1,998 files. Rex cannot replace picker
results live. Use **Search all files** to search the entire worktree or
**Refresh results** to update the list.
The title shows `(refreshing)` during discovery. Quick Open omits filenames
that are not valid UTF-8.

![Viewer selection with available and unavailable viewers](docs/assets/quick-open-viewers.png)

Use the first row to go back: **Back to files** or **Back to command palette**.
Unavailable viewers show a reason. Selecting one returns to the menu because
Rex does not support disabled rows.

![Read-only bat preview to the right of the original terminal](docs/assets/quick-open-preview.png)

The preview title shows the worktree-relative path. Repeated opens from the
same terminal reuse the preview position.

### Supported viewers

| File format                                           | Viewers                                               |
| ----------------------------------------------------- | ----------------------------------------------------- |
| Source code, plain text, logs                         | `bat` / `batcat`, `less`, Leaf                        |
| JSON, JSONL, NDJSON, YAML                             | `bat` / `batcat`, `less`, Leaf, `jless`               |
| Markdown, MDX, reStructuredText, HTML                 | `bat` / `batcat`, `less`, Leaf                        |
| CSV, TSV                                              | `bat` / `batcat`, `less`, Leaf (text only), `csvlens` |
| Excalidraw                                            | `bat` / `batcat`, `less`, Leaf (text only)            |
| PDF, EPUB, modern Word, PowerPoint, Excel, ODS        | Leaf                                                  |
| PNG, JPEG, GIF, WebP, BMP, TIFF                       | Leaf, `icat` (Kitty)                                  |
| SVG and other supported pictures                      | Leaf                                                  |
| HEIC, HEIF, AVIF, JPEG XL                             | Leaf on macOS                                         |
| Local SQLite databases                                | Leaf                                                  |
| Common 3D models (OBJ, STL, GLTF, GLB, and more)      | Leaf on macOS/Linux                                   |
| MP4, MOV, WebM, MKV and other common video containers | `timg` (video-enabled build)                          |

[Leaf Reader](https://github.com/DeepanshuMishraa/leaf) requires version 0.21.0
or newer. Quick Open uses an isolated read-only keymap without changing your
usual Leaf configuration.

[Kitty icat](https://sw.kovidgoyal.net/kitty/kittens/icat/) uses the `kitten`
executable. Press a key to close its image preview.
[timg](https://github.com/hzeller/timg) plays video once, without audio.
Press Ctrl-C to stop playback early.
See also [jless](https://jless.io/) and [csvlens](https://github.com/YS-L/csvlens).

### Command line and agent skill

```sh
rex-quick-open open --session SESSION --block BLOCK
rex-quick-open open --path README.md --viewer bat
rex-quick-open open --server HOST --session SESSION --block BLOCK
rex-quick-open skill
```

Specify the session and block IDs if the origin is ambiguous. Use `--query`
to start with a search. Omit `--viewer` to choose a viewer interactively.
The `skill` command prints [embedded agent instructions](cmd/rex-quick-open/skills/rex-quick-open/SKILL.md).
No separate skill installation is necessary. Run `rex-quick-open --help` for all options.

### Troubleshooting

- **Not a Git worktree:** Change to a Git worktree and try again.
- **Viewer unavailable:** Install the viewer on the checkout host. For an
  installed viewer, check its version and PATH. Run `rex-quick-open register`
  on that host to update the PATH that Quick Open uses.
- **Missing or stale file:** Select **Refresh results**.
- **Missing palette action:** Run `rex-quick-open register` on the Rex host.
  For an alternate configuration, use `register --config PATH` and reload that server.

## Architecture and performance

Quick Open searches tracked and non-ignored untracked files on the checkout
host. It caches each worktree in memory, refreshes in the background, and ranks
filename matches first. It validates each file and viewer before opening a preview.

Measured on an Apple M3 Pro (Go 1.27.4), including SHA-256 Git fixtures:

| Operation                                     | Measurement |
| --------------------------------------------- | ----------: |
| Fuzzy search over 100,000 file paths          |  21.4 ms/op |
| Git tracked index discovery (100,000 entries) |  17.4 ms/op |
| Untracked discovery (10,000 files)            |  18.7 ms/op |
| Rex cold prepare (100,001 tracked entries)    |      170 ms |
| Rex warm prepare (same worktree)              |       30 ms |
| Rex initial picker page (same worktree)       |      110 ms |
| Rex selective query outside first page        |       30 ms |
| Remote Linux cold prepare (small worktree)    |       60 ms |
| Remote Linux selective query (small worktree) |       50 ms |

Rex timings include CLI and API overhead, not desktop rendering.
The large fixture misses the 100 ms cold and 50 ms full warm opening targets.
The first native picker page is the bottleneck. Large remote worktrees remain
unbenchmarked. Run `mise run bench` to reproduce the Go benchmarks.

## Development and releases

Run `mise install`, `mise run format`, and `mise run validate`.
See [repository instructions](AGENTS.md) for lint and maintainability checks.
GitHub CI builds six binary variants, verifies their checksums, and runs the
native Mac binaries. Sample binaries also passed live tests on Apple Silicon
and Linux x86-64, including a remote preview from Mac to Linux.

To install from source, run `mise run build`. Copy the executable from `dist/`
to a stable location, then register it.

On macOS, run `mise run capture:demo` to recreate the captures with a disposable
Rex server and window. This task needs Rex, `bat`, and the signed Peekaboo app
with screen recording and Accessibility permissions.

A manual version change and matching changelog entry merged into `main`
trigger release publication. See the [release and installation approach](docs/release-and-installation.md).
