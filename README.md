# Rex Quick Open File

Find and preview files in local or remote Git worktrees from the Rex command
palette. Quick Open opens a read-only preview beside the originating terminal.
It needs no separate language runtime.

[Watch the Quick Open File demo (MP4, 24 seconds)](docs/assets/quick-open-demo.mp4)

## Installation

Install Git, Rex, and the viewers you want on the checkout host.
Quick Open never installs other tools for you.

### Install with mise

Replace `0.2.0` with the published version you want:

```sh
mise use -g github:jeremyhiggs/rex-quick-open@0.2.0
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
Mac builds are not signed with a Developer ID or notarized. Gatekeeper can
ask you to let them run.

### Install on a remote Rex host

Install and register Quick Open on the checkout host. If the desktop's Rex
server provides the palette action, register Quick Open there too.
Use `rex hosts check` and `rex -S HOST ls --json` to identify `HOST` and `SESSION`:

```sh
rex --autostart=false -S HOST run -s SESSION --focus=false --wait -- mise use -g github:jeremyhiggs/rex-quick-open@0.2.0
rex --autostart=false -S HOST run -s SESSION --focus=false --wait -- mise x -- rex-quick-open register
```

If the remote host cannot use mise or access releases, use `rex cp` instead.
Verify the binary before copying it. See [remote host setup](cmd/rex-quick-open/skills/rex-quick-open/SKILL.md#set-up-a-remote-host).

## Usage

1. From a Git checkout, open the Rex command palette and select **Quick Open File**.
2. Type a filename or partial path.
3. Select a file and press Enter.
4. Select a viewer from **Open with…** and press Enter.
5. Quit the viewer to close the preview pane.

On iOS, turn on **Remote Control** in Rex Settings → General to switch to the
preview. Without it, Quick Open opens the pane but reports a navigation error.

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

On Mac, choose **Reveal in Finder** to show the file in its folder. This works
for local files. Choose **Copy path** to copy the full path, even for a remote
checkout. These actions do not open a preview. Copy path needs a local Mac
client; Rex has no clipboard write action for iOS.

[Watch the Finder demo (MP4, 27 seconds)](docs/assets/quick-open-finder.mp4).

![Reveal in Finder and Copy path in the Rex picker](docs/assets/quick-open-finder-action.png)

![Finder selects server.go in its enclosing folder](docs/assets/quick-open-finder-result.png)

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
or newer. Quick Open uses its own read-only keymap. It does not change your
Leaf configuration.

[Kitty icat](https://sw.kovidgoyal.net/kitty/kittens/icat/) uses the `kitten`
executable. Press a key to close its image preview.
[timg](https://github.com/hzeller/timg) plays video once, without audio.
Press Ctrl-C to stop playback early.
See also [jless](https://jless.io/) and [csvlens](https://github.com/YS-L/csvlens).

### Command line and agent skill

```sh
rex-quick-open open --session SESSION --block BLOCK
rex-quick-open open --path README.md --viewer bat
rex-quick-open open --path README.md --action finder
rex-quick-open open --path README.md --action copy-path
rex-quick-open open --server HOST --session SESSION --block BLOCK
rex-quick-open skill
```

Specify the session and block IDs if the origin is ambiguous. Use `--query`
to start with a search. Omit `--viewer` to choose a viewer interactively.
Use `--action copy-path` on Mac to copy a known path from a local or remote
checkout. `--action finder` needs a local Mac checkout.
The `skill` command prints [embedded agent instructions](cmd/rex-quick-open/skills/rex-quick-open/SKILL.md).
You do not need to install the skill. Run `rex-quick-open --help` for all options.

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
native Mac binaries. Sample builds passed live tests on Apple Silicon and Linux
x86-64. The tests included a preview from Mac to a Linux host.

To install from source, run `mise run build`. Copy the executable from `dist/`
to a stable location, then register it.

On macOS, run `mise run capture:demo` to make new captures in a temporary Rex
server and window. This task needs Rex, `bat`, and the signed Peekaboo app.
Grant Peekaboo screen recording and Accessibility permissions.
For a live MP4, run `mise run capture:demo -- --video`. The video goes to
`docs/assets/quick-open-demo.mp4`.
The video mode uses macOS `screencapture` to record the test window and its
palette as you type. It needs screen recording access for the recorder.
Keep the test window in front until the capture ends. FFmpeg trims the clip
and crops out blank space. The default capture mode saves screenshots.
Run `mise run capture:demo -- --finder` for the Finder video and screenshots.
The task hides the sample Finder window's sidebar before recording. It crops
the clip to the active test window and restores the sidebar before closing.

To publish a release, update the version and add matching changelog notes.
Merge the PR into `main`. See [how releases work](docs/release-and-installation.md).
