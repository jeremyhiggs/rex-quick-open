# Rex Quick Open File

Find files in a Git worktree from the Rex command palette. Preview them beside
the originating terminal without editing the file or changing the terminal session.
Quick Open works with local and remote Rex hosts. The standalone executable
requires no separate Go, Node.js, or Python runtime.

![Quick Open File demo: search for a file, choose a viewer, and open a preview alongside the terminal](docs/assets/quick-open-demo.gif)

## Installation

Install Git and Rex on the checkout host. Install the viewers you want to use
on that host. Quick Open never installs viewers automatically.

### Install with mise

Install a specific release and register the executable with Rex. These examples
use the first planned release, `v0.1.0`.

```sh
mise use -g github:jeremyhiggs/rex-quick-open@0.1.0
mise x -- rex-quick-open register
```

Mise manages the installed version. Registration validates and updates the Rex
configuration, then reloads the command palette. It does not copy or download
any binaries. Repeat both commands with the new version when upgrading.
Private releases require repository read access. See
[mise GitHub authentication](https://mise.jdx.dev/dev-tools/github-tokens).

### Install without mise

Download the matching binary and `SHA256SUMS` from
[GitHub Releases](https://github.com/jeremyhiggs/rex-quick-open/releases).
Verify the file against its checksum before running it.

| Platform            | Release binary                     |
| ------------------- | ---------------------------------- |
| Mac (Apple Silicon) | `rex-quick-open-darwin-arm64`      |
| Mac (Intel, x86-64) | `rex-quick-open-darwin-amd64`      |
| Linux (x86-64)      | `rex-quick-open-linux-amd64`       |
| Linux (ARM64)       | `rex-quick-open-linux-arm64`       |
| Windows (x86-64)    | `rex-quick-open-windows-amd64.exe` |
| Windows (ARM64)     | `rex-quick-open-windows-arm64.exe` |

On macOS or Linux, place the verified binary in a stable location on your PATH.
For example, after downloading the Apple Silicon binary:

```sh
mkdir -p ~/.local/bin
cp rex-quick-open-darwin-arm64 ~/.local/bin/rex-quick-open
chmod +x ~/.local/bin/rex-quick-open
~/.local/bin/rex-quick-open register
```

On Windows, place the binary in a stable location, such as
`%LOCALAPPDATA%\Programs\rex-quick-open\rex-quick-open.exe`, and run its `register`
command. Mac release binaries are not Developer ID-signed or Apple-notarized.
Gatekeeper can require approval for downloaded executables.

To build from source, run `mise run build` instead of downloading a binary.
Copy the resulting `dist/rex-quick-open` (or `.exe` on Windows) to the stable
location before registration.

### Install on a remote Rex host

Register Quick Open on the Rex client host and the host that contains the
checkout. Use `rex hosts check` and `rex -S HOST ls --json` to identify the remote
host and session. Replace `HOST` and `SESSION` in the following commands:

```sh
rex --autostart=false -S HOST run -s SESSION --focus=false --wait -- mise use -g github:jeremyhiggs/rex-quick-open@0.1.0
rex --autostart=false -S HOST run -s SESSION --focus=false --wait -- mise x -- rex-quick-open register
```

If mise or release access is unavailable on the remote host, copy a verified
binary to that host with `rex cp` and run `register` there. See the
[remote installation instructions](cmd/rex-quick-open/skills/rex-quick-open/SKILL.md#set-up-a-remote-host)
for the complete procedure.

## Usage

1. Open the Rex command palette and select **Quick Open File**.
2. Type a filename or partial path to filter the file picker.
3. Select a file and press Enter.
4. Select a viewer from **Open with…** and press Enter.
5. Quit the viewer to close the preview pane.

On iOS, enable **Remote Control** in Rex Settings → General to switch to the
preview automatically. If Remote Control is off, Quick Open still opens the
preview and reports that it could not switch to it.

![Native Rex file picker showing matching filenames and paths](docs/assets/quick-open-search.png)

Quick Open lists up to 1,998 files on opening, even in large worktrees. Use
**Search all files** to submit a fuzzy query against the entire worktree.
Use **Refresh results** to update the inventory. The picker is a snapshot:
Rex does not support replacing its results while you type.
If the initial inventory is incomplete, the picker title says `(refreshing)`.
A full-worktree query completes discovery before searching.
Files with names that are not valid UTF-8 are omitted because Rex uses JSON
to transmit filenames.

![Viewer selection with available and unavailable viewers](docs/assets/quick-open-viewers.png)

The first row in each picker is a Back action. **Back to files** returns to
file selection. **Back to command palette** returns to the main Rex palette.
Compatible viewers that are unavailable remain visible with a reason. Rex does
not support disabled rows, so selecting an unavailable viewer returns to the menu.

![Read-only bat preview to the right of the original terminal](docs/assets/quick-open-preview.png)

The preview title is `Quick Open File — <path>`, relative to the worktree.
Repeated opens from the same terminal reuse the preview position. Rex replaces
the preview block because it cannot change a terminal block's running command.

More captures: [command palette](docs/assets/quick-open-palette.png),
[initial files](docs/assets/quick-open-files.png),
[Back to files](docs/assets/quick-open-back.png), and
[Back to command palette](docs/assets/quick-open-returned-palette.png).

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
or newer. Quick Open supplies an isolated read-only keymap. It disables
spreadsheet editing, agent shortcuts, and translation commands. The preview
does not receive multiplexer pane identifiers for delivering agent prompts. CSV, TSV and
Excalidraw files open as text. Your normal Leaf configuration stays unchanged.

[jless](https://jless.io/) browses structured text, and
[csvlens](https://github.com/YS-L/csvlens) browses delimited tables.
[Kitty icat](https://sw.kovidgoyal.net/kitty/kittens/icat/) uses the `kitten`
executable to stream images through Rex, including remote hosts. Press a key to
close the image preview. [timg](https://github.com/hzeller/timg) plays silent
video once through Kitty graphics. Press Ctrl-C to stop playback early.
Quick Open does not offer audio playback because sound stays on the checkout host.

### Command line and agent skill

```sh
rex-quick-open open --session SESSION --block BLOCK
rex-quick-open open --query readme
rex-quick-open open --path README.md --viewer bat
rex-quick-open open --server HOST --session SESSION --block BLOCK
rex-quick-open skill
```

The CLI calls the same Rex action as the command palette. If the origin is
ambiguous, specify the session and block IDs. Omit `--viewer` to choose a viewer
interactively. The `skill` command prints embedded agent instructions. No
separate skill installation is necessary. Run `rex-quick-open --help` for the
command reference, or read the [skill source](cmd/rex-quick-open/skills/rex-quick-open/SKILL.md).

### Troubleshooting

- **Not in a Git worktree:** Change the originating terminal's working directory
  to a Git checkout and open Quick Open again.
- **Viewer unavailable:** Install the compatible viewer on the checkout host.
  If the viewer is already installed, verify its version and PATH, then register again.
- **Missing or stale file:** Select **Refresh results**. Quick Open validates
  the current Git inventory and file existence before opening a preview.
- **Missing command palette action:** Run `rex-quick-open register` on the Rex
  host. For an alternate configuration, use `register --config PATH` and reload
  the server that uses that configuration.

## Architecture and performance

The Lua integration stores a separate in-memory inventory for each worktree
on its Rex host. Cold discovery reads the tracked Git index first. A short-lived
asynchronous refresh discovers untracked files using Git's standard ignore rules.
Remote requests have a short deadline so slow discovery can continue in the
background rather than exceeding Rex's cross-server reply timeout.
The Go helper ranks filename matches ahead of directory matches using a bounded
heap. It checks viewer availability and file existence on the checkout host,
and passes file paths as arguments, not shell commands.

Measured on an Apple M3 Pro (Go 1.27.4), including SHA-256 Git fixtures for
the latest Go benchmark run:

| Operation                                     | Measurement |
| --------------------------------------------- | ----------: |
| Fuzzy search over 100,000 file paths          |  21.4 ms/op |
| Git tracked index discovery (100,000 entries) |  17.4 ms/op |
| Untracked discovery (10,000 files)            |  18.7 ms/op |
| Rex cold prepare (100,001 tracked entries)    |      170 ms |
| Rex warm prepare (same worktree)              |       30 ms |
| Rex initial 1,999-result page (same worktree) |      110 ms |
| Rex selective query outside first page        |       30 ms |
| Devbox cold prepare (small demo worktree)     |       60 ms |
| Devbox selective query (small demo worktree)  |       50 ms |

Rex timings include CLI process and API overhead, not desktop rendering.
The 100 ms cold and 50 ms full warm opening targets are not met in this large
fixture. The first native page remains the bottleneck. Large remote worktrees
have not been benchmarked. Run `mise run bench` to reproduce the Go benchmarks.

## Development and releases

Run `mise install`, `mise run format`, and `mise run validate`. GitHub CI uses
the same pinned tools to check formatting, lint, and run tests. `mise run package`
builds all six binary variants. `mise run test:package` verifies the checksums.
Version 0.1.0 sample binaries passed live smoke tests on Apple Silicon and Linux
x86-64, including a remote preview from Mac to Linux. Other variants are
cross-compiled locally. CI also runs the exact macOS binaries on Intel and Apple
Silicon runners before publishing.

On macOS, run `mise run capture:demo` to recreate the README captures. The task
requires Rex, `bat`, and the signed Peekaboo app with screen recording and
Accessibility permissions. It uses a disposable server and demo window, not your
normal workspace. It saves the captures in `docs/assets/`.

Update `cmd/rex-quick-open/version.txt` and add matching release notes to
[CHANGELOG.md](CHANGELOG.md). A version increase merged into `main` triggers
GitHub CI to build, verify, tag and publish the release. The daily dependency
audit runs at 00:00 UTC. CI does not open dependency update PRs.
See [Release and installation approach](docs/release-and-installation.md) for
the full process, repository setup, and publication recovery steps.
