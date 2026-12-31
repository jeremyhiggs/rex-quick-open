# Rex Quick Open File

Find files in local or remote Git worktrees with a custom Rex block.
Quick Open opens a read-only preview beside the originating terminal.
It needs no separate language runtime.

> [!IMPORTANT]
> Quick Open 0.3.0 requires **Rex Server 1.1.0 or later** on each host that
> provides the action or runs the picker. The picker also works with 1.1.0
> previews that support Lua blocks, starting with preview 2. Use Quick Open
> 0.2.0 with older Rex servers.

[Watch the Quick Open demo (MP4)](docs/assets/quick-open-demo.mp4).
The iPhone-sized and Linux desktop demos show live Rex blocks captured on Linux.
The macOS Mentioned File demo uses a native Rex window on a Mac.

## Installation

Install Git and the viewers you want on the checkout host.
Choose one way to load Quick Open. If you use [Amber](#install-with-amber),
skip the `register` commands below.

### Install with mise

Replace `VERSION` with a release that includes the picker block.
You can also [build from source](#development-and-releases).

```sh
mise use -g github:jeremyhiggs/rex-quick-open@VERSION
mise x -- rex-quick-open register
```

Mise installs the binary. The `register` command writes the actions and picker
to separate Lua files beside `init.lua`. A short block in `init.lua` loads them.
For 0.3.0, the files are `rex_quick_open_0_3_0.lua` and
`rex_quick_open_block_0_3_0.lua`. Registering the same version again replaces
its generated files if they changed.

Registration replaces the inline code from older versions. It checks the CLI
and server versions before changing the config, then reloads Rex and checks
that the picker starts. Repeat both commands to upgrade.

The command updates the old `quick-open-picker` block for you. If you added a
plugin by hand, remove that extra line first.

For a private repo, [set up a GitHub token for mise](https://mise.jdx.dev/dev-tools/github-tokens).

### Install without mise

Download the matching `.tar.gz` archive and `SHA256SUMS` from
[GitHub Releases](https://github.com/jeremyhiggs/rex-quick-open/releases).
Choose `darwin` or `linux` and `arm64` (Apple Silicon or ARM64)
or `amd64` (Intel or x86-64).
Verify the archive before you extract it. Stop if the check fails.

For example, on an Apple Silicon Mac:

```sh
archive=rex-quick-open_0.3.0_darwin_arm64.tar.gz
awk -v file="$archive" '$2 == file' SHA256SUMS | shasum -a 256 --check --strict - &&
  tar -xzf "$archive" rex-quick-open &&
  mkdir -p ~/.local/bin &&
  install -m 755 rex-quick-open ~/.local/bin/rex-quick-open
```

If you use Amber, skip this step. Otherwise, run this command once the file is in place.

```sh
~/.local/bin/rex-quick-open register
```

Mac builds are not signed with a Developer ID or notarized. Gatekeeper can
ask you to let them run.

### Install with Amber

[Amber](https://github.com/rawnly/amber) can load Quick Open v0.3.0 and later
without a build step. Amber 0.2.5 checks out the Lua actions and picker but
does not download GitHub release assets. You need one extra file, the
`rex-quick-open` executable.

1. Install the executable from the [matching GitHub release](https://github.com/jeremyhiggs/rex-quick-open/releases)
   on each Rex host. Use [the verified archive](#install-without-mise) or run this with mise.

   ```sh
   mise use -g github:jeremyhiggs/rex-quick-open@0.3.0
   ```

   Skip `rex-quick-open register`. If you used it before, remove only the section
   from `-- rex-quick-open:start` through `-- rex-quick-open:end` in `init.lua`.

2. Add this entry to the `plugins` list in your existing `amber.setup` call.

   ```lua
   {
       "jeremyhiggs/rex-quick-open",
       version = "v0.3.0",
       subdir = "cmd/rex-quick-open",
       main = "rex_quick_open",
       -- Use this if Rex cannot find the executable on its PATH.
       -- opts = { helper = os.getenv("HOME") .. "/.local/bin/rex-quick-open" },
   },
   ```

3. Reload Rex, install the plugin, then check its status.

   ```sh
   rex config reload
   amber install jeremyhiggs/rex-quick-open@cmd/rex-quick-open
   amber doctor
   ```

Rex must find `rex-quick-open` on the **server's PATH** or at the absolute path
in `opts.helper`. Quick Open checks that the executable and Lua versions match
before it registers any actions.

Quick Open looks for the `rex` CLI on the Rex server's PATH. If it is missing,
actions that need the CLI report an error. Add its directory to the server's
PATH and restart the server. Quick Open never starts a login shell to find tools.

#### Upgrade with Amber

1. Change the `version` pin in `init.lua` to the new release tag. Keep the
   current executable in place. Reload Rex to read the pin, then update
   the Lua checkout without a second reload.

   ```sh
   rex config reload
   amber update --no-reload jeremyhiggs/rex-quick-open@cmd/rex-quick-open
   ```

2. Once the update succeeds, install the matching executable with mise or
   from the verified archive. Update `opts.helper` if its path changed.
3. Run `rex config reload`, then `amber doctor`. Check that **Quick Open File**
   appears in the Rex palette.

If the versions differ, Quick Open skips its actions. Check the tag in
`init.lua`, the checkout in `amber list`, and the helper's `--version`.
Match the executable to the checkout and reload Rex. If the checkout still
uses the old tag, repeat the update step first.

### Install on a remote Rex host

Install Quick Open on the checkout host and on any desktop host that provides
the palette action. Both servers need Rex Server 1.1.0 or later.
On hosts that use [Amber](#install-with-amber), skip registration.

For standalone installs, use `rex hosts check` and `rex -S HOST ls --json` to
identify `HOST` and `SESSION`. Then run the following commands.

```sh
rex --autostart=false -S HOST run -s SESSION --focus=false --wait -- mise use -g github:jeremyhiggs/rex-quick-open@VERSION
rex --autostart=false -S HOST run -s SESSION --focus=false --wait -- mise x -- rex-quick-open register
```

If the remote host cannot use mise or access releases, use `rex cp` instead.
Verify the archive, then copy the executable. See [remote host setup](cmd/rex-quick-open/skills/rex-quick-open/SKILL.md#set-up-a-remote-host).

## Usage

From a Git checkout, choose **Quick Open File** in the Rex command palette.
On iPhone and iPad, the palette opens a temporary tab that closes when you
dismiss it or open a file. On desktop, the palette opens a floating pane above
the terminal. The `rex-quick-open open` CLI also opens a floating pane.
Type to search the entire index. Results update when the background scan finishes.

![File search with the selected match highlighted](docs/assets/quick-open-search.png)

Press Enter on a result to open its viewer menu. The picker selects Rex's
built-in viewer when available. Choose a viewer with the arrow keys and press
Enter. The picker disappears when the viewer opens. The menu shows why a
compatible viewer is unavailable.

![Viewer menu with a selected viewer and an unavailable option](docs/assets/quick-open-viewers.png)

In Rex for Mac, **Copy path** copies the selected file's full path. Remote
checkouts need Rex's File Browser to copy the path to your Mac from the menu.
**Reveal in Finder** is available for local Mac checkouts.
The Finder demo combines the current picker with earlier macOS footage.
[Watch the Finder demo (MP4)](docs/assets/quick-open-finder.mp4),
[see the selected action](docs/assets/quick-open-finder-action.png), or
[see the Finder result](docs/assets/quick-open-finder-result.png).

The preview title shows the worktree-relative path. Repeated opens from the
same terminal reuse the preview position.

![Read-only preview to the right of the original terminal](docs/assets/quick-open-preview.png)

### Open a file mentioned in terminal output

From the pane that shows the output, choose **Quick Open Mentioned File**
in the Rex command palette. It lists worktree paths from that pane's output
and scrollback, newest first. Type to filter with the same fuzzy matcher,
then press Enter to choose a viewer. Ctrl+R reads the pane again.

The picker reads paths and file links from any Rex terminal pane, including
output from Claude Code, Antigravity, and OpenCode. It shows link titles when
available and searches both titles and paths. Explicit links can open files
inside the worktree that Git ignores, such as generated screenshots.
The picker keeps line numbers in the selection metadata. When Rex identifies
the current Codex thread, links from saved replies fill in missing titles.
Links found only in saved replies appear after the pane's results.

Run `rex do quick_open_mentioned_file` to invoke the same action from the CLI.

All three demos use Down Arrow to scroll through 48 labeled paths and open
the viewer menu for `src/server.go:6`. The Mac recording also shows the preview.

| Layout                         | Screenshot                                                 | Recording                                                       |
| ------------------------------ | ---------------------------------------------------------- | --------------------------------------------------------------- |
| iPhone size, live block output | [View](docs/assets/quick-open-mentioned-iphone.png)        | [Watch MP4](docs/assets/quick-open-mentioned-iphone.mp4)        |
| Linux desktop, live overlay    | [View](docs/assets/quick-open-mentioned-linux-desktop.png) | [Watch MP4](docs/assets/quick-open-mentioned-linux-desktop.mp4) |
| Native macOS desktop           | [View](docs/assets/quick-open-mentioned-macos-desktop.png) | [Watch MP4](docs/assets/quick-open-mentioned-macos-desktop.mp4) |

### Keyboard shortcuts

| Key                 | File search                                          | Viewer menu                                           |
| ------------------- | ---------------------------------------------------- | ----------------------------------------------------- |
| Up / Down           | Move the selection                                   | Move the selection                                    |
| Enter               | Open the viewer menu or start the configured preview | Run the selected action                               |
| Left                | Move the cursor left                                 | Return to the search and keep the query and selection |
| Right               | Move the cursor right                                | —                                                     |
| Page Up / Page Down | Move to the previous or next page of results         | —                                                     |
| Ctrl+R              | Refresh the file list                                | —                                                     |
| Esc                 | Close the picker                                     | Return to the search and keep the query and selection |
| Ctrl+Q              | Close the picker                                     | Close the picker                                      |
| `q`                 | Type `q`                                             | Close the picker                                      |

Esc cancels the current step. In the viewer menu it returns to the search
with the same query and selection. Closing the picker returns focus to the
originating pane.

Left and Right move the caret in the search field. The viewer menu has no
text field, so Left can return to the search there. Typing `q` or `r` in
the search edits the query. Ctrl+Q closes the picker from either screen on
an iPad with an external keyboard that has no Esc key.

The footer lists Quick Open's shortcuts for the current view. A native
shortcut needs a key assignment from the client. Rex 1.1 reports the Close
Pane action without its assigned key.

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
Use Rex's Close Pane command, Esc, or `q` to close a Quick Open video.
Ctrl+C stops playback.

When launched from the iPhone or iPad palette, Quick Open zooms `timg` and
`icat` previews. On Linux and macOS hosts, these previews refit when the pane
changes size.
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

### Selection metadata

Opening the picker returns its block ID. Read its last confirmed selection
with `rex block call selection -b PICKER_BLOCK_ID -s SESSION`. The result
is still available after the picker disappears, until you reopen Quick Open
from that terminal.
The result contains a Rex host ID, the worktree root, and the relative path.
Add `--start-line N` and optionally `--end-line N` to the open command to
include a one-based line range in the metadata. Line ranges do not change the
preview position. The selection method grants no file permissions.

### Troubleshooting

- **Not a Git worktree:** Change to a Git worktree and try again.
- **Viewer unavailable:** Install the viewer on the checkout host. For an
  installed viewer, check its version and PATH. Standalone installs use the PATH
  saved by `rex-quick-open register`. Run it again after PATH changes. With Amber,
  add the viewer directory to the Rex server's PATH and restart the server.
- **Missing or stale file:** Press Ctrl+R in the picker.
- **Missing picker block:** With Amber, run `amber doctor` and check that the
  [plugin and executable versions match](#upgrade-with-amber). For standalone
  installs, run `rex-quick-open register` on the checkout host.
  For an alternate configuration or a stopped server, use `register --config PATH`.
  Reload that server after startup.

## Architecture and performance

Quick Open searches tracked and non-ignored untracked files on the checkout
host. It caches a sorted inventory and refreshes it in the background.
The picker uses fzf's Go matcher and ranks filename matches first. Lowercase
queries ignore case. Queries with uppercase letters match case. Quick Open
includes the matcher in its binary. Run `rex-quick-open --licenses` to read the
third-party licenses. Quick Open skips paths with invalid UTF-8. It validates
each file and viewer before preview.

The picker waits 45 ms after typing to group key presses. It searches right
away when it opens or you move to another page.

Tests ran on Linux x86-64 with Rex Server 1.1.0-preview.3. The table shows the
median time from key press to results. Each test sent one key nine times with
a warm index.

| Input                  | 10,000 files before | 10,000 files after | 100,000 files before | 100,000 files after |
| ---------------------- | ------------------: | -----------------: | -------------------: | ------------------: |
| First search character |              167 ms |              88 ms |               201 ms |              109 ms |
| Extend a search query  |              180 ms |              89 ms |               221 ms |              125 ms |
| Page Down              |              167 ms |              59 ms |               221 ms |               87 ms |

Run `mise run bench` to measure the Go matcher and Git discovery.

## Development and releases

Run `mise install`, `mise run format`, and `mise run validate`.
To run just the Go, Lua and shell suites, use `mise run test`.
See the [test placement guidelines](AGENTS.md#test-placement) when adding tests.

GitHub CI verifies the checksums of all four archives, then extracts and runs
each executable on its target platform. Sample builds passed live tests on Apple Silicon and Linux
x86-64. The tests included a preview from Mac to a Linux host.

To install from source, run `mise run build`. Copy the executable from `dist/`
to a stable location, then register it.

On macOS, run `mise run capture:demo` to make new captures in a temporary Rex
server and window. This task needs Rex, `bat`, and the signed Peekaboo app.
Grant Peekaboo screen recording and Accessibility permissions.
If the app bundles an older CLI, set `REX_CAPTURE_CLI` to a Rex 1.1 executable.
For a live MP4, run `mise run capture:demo -- --video`. The video goes to
`docs/assets/quick-open-demo.mp4`.
The video mode uses macOS `screencapture` to record the test window and its
picker block as you type. It needs screen recording access for the recorder.
Keep the test window in front until the capture ends. FFmpeg trims the clip
and crops out blank space. The default capture mode saves screenshots.
Run `mise run capture:demo -- --finder` for the Finder video and screenshots.
The task hides the sample Finder window's sidebar before recording. It crops
the clip to the active test window and restores the sidebar before closing.

### Feature demos

Capture the same workflow at iPhone size, on a Linux desktop, and in the
native Mac client. Use a screenshot and a short recording for each layout.
Save the verified assets under `docs/assets/` and link them in the README
and PR. Close the disposable Rex sessions after capture.

Run `mise install` on the capture host. Both recording tasks use the same
FFmpeg version from `mise.toml`. Mise also supplies Node.js 24.

For browser captures, install Rex 1.1 and Chromium on the host. The scripts
look for Chromium on PATH, then Chrome. If neither is available, they stop
before starting Rex. To use a browser outside PATH, set `REX_CAPTURE_CHROMIUM`
to its executable. For example, on macOS you can run the browser checks with

```sh
REX_CAPTURE_CHROMIUM="/Applications/Chromium.app/Contents/MacOS/Chromium" mise run capture:mobile-focus
```

On Linux, run `mise run capture:mentioned` to record live Rex blocks.
It saves `mentioned-iphone` at 430 × 932 and `mentioned-desktop` at 1280 × 800.
Run `mise run capture:mobile-focus` for portrait and landscape focus checks.

On macOS, run `mise run capture:demo -- --mentioned` to record the same
list in a native Rex window. It saves `mentioned-mac.mp4` and screenshots.
Both capture tasks save their output under `dist/mobile-focus/`.

The [Rex Block Capture skill](skills/rex-block-capture/SKILL.md) covers the
capture workflow and includes the recorder for use in other Rex projects.

### Publishing

To publish a release, update the version and add matching changelog notes.
Merge the PR into `main`. See [how releases work](docs/release-and-installation.md).
