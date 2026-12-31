# Use Rex Quick Open

Start with the Rex terminal that holds your checkout. If you haven’t set up
Quick Open yet, [install it with mise](../README.md#install) or
[choose another setup](#install-or-upgrade-quick-open).

- [Find a file by name](#find-a-file-by-name)
- [Open a file mentioned in terminal output](#open-a-file-mentioned-in-terminal-output)
- [Choose a viewer](#choose-a-viewer)
- [Copy a path or reveal a file in Finder](#copy-a-path-or-reveal-a-file-in-finder)
- [Keyboard shortcuts](#keyboard-shortcuts)
- [Open a file from the command line](#open-a-file-from-the-command-line)
- [Read the last selection](#read-the-last-selection)
- [Install or upgrade Quick Open](#install-or-upgrade-quick-open)
- [Troubleshoot Quick Open](#troubleshoot-quick-open)

## Find a file by name

1. Open the Rex command palette and choose **Quick Open File**.
2. Type part of a filename or path. Try `readme` to match both `README.md`
   and `Readme.txt`. Use uppercase letters to match case.
3. Select a result with ↑ or ↓ and press Enter to [choose a viewer](#choose-a-viewer).

![Search results with the current match highlighted](assets/quick-open-search.png)

Quick Open ranks filename matches first. It searches tracked files and
untracked files that Git does not ignore. Results update when the scan ends.
Press Ctrl+R to scan again.

On desktop, the picker floats above your terminal. On iPhone and iPad, the
palette opens a temporary tab. It closes when you open a file or dismiss
the picker.

## Open a file mentioned in terminal output

1. Focus the pane with the link, build log or agent reply.
2. Choose **Quick Open Mentioned File** in the Rex command palette.
3. Type part of the link title or path. For example, `handler` and `server.go`
   both match **API request handler · src/server.go:6**.
4. Press Enter, choose a viewer and press Enter again. If the pane has new
   output, press Ctrl+R in the results to read it again.

![A labeled path in the Mentioned File picker](assets/quick-open-mentioned-macos-desktop.png)

Quick Open lists matches from the pane and its scrollback, newest first.
An explicit link can open an ignored file inside the worktree, such as a
generated screenshot. Line numbers appear in the [selection](#read-the-last-selection).
They do not move the preview to that line.

This works with any Rex terminal pane. If Rex identifies the current Codex
thread, Quick Open uses saved replies to fill in missing titles. Links found
only in those replies follow the pane results.

## Choose a viewer

Select a file and press Enter. Quick Open highlights Rex’s built-in viewer
when available. Use ↑ or ↓ to pick another viewer and press Enter to open it.
The menu explains why a viewer is unavailable.

![Viewer menu with an unavailable option](assets/quick-open-viewers.png)

The preview title shows the path relative to the worktree. Open another file
from the same terminal to reuse the preview position.

### Match a viewer to the file type

Install external viewers on the host with the checkout.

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
tool. [timg](https://github.com/hzeller/timg) plays video once without sound.

When launched from the iPhone or iPad palette, Quick Open zooms `timg` and
`icat` previews. On Linux and macOS hosts, these previews refit when the pane
changes size.
See also [jless](https://jless.io/) and [csvlens](https://github.com/YS-L/csvlens).

## Copy a path or reveal a file in Finder

In Rex for Mac, select a file and press Enter. Choose an action and press
Enter again.

- **Copy path** copies the full path to your Mac. For a remote checkout,
  this menu action needs Rex’s File Browser.
- **Reveal in Finder** shows the selected file in its folder. The checkout
  must be on your Mac.

[Watch the Finder demo](assets/quick-open-finder.mp4) or compare the
[menu selection](assets/quick-open-finder-action.png) with the
[Finder result](assets/quick-open-finder-result.png). The demo combines the
current picker with earlier Mac footage.

## Keyboard shortcuts

These shortcuts apply while **Quick Open File** or **Quick Open Mentioned File**
has focus. Closing the picker returns focus to the original pane.

### File search

| Key                 | Action                                                       |
| ------------------- | ------------------------------------------------------------ |
| Up / Down           | Move the selection                                           |
| Enter               | Open the viewer menu or start the configured preview         |
| Left / Right        | Move the cursor in the query                                 |
| Page Up / Page Down | Move between pages of results                                |
| Ctrl+R              | Refresh the file list or reread the pane for mentioned files |
| Esc or Ctrl+Q       | Close the picker                                             |

Type to filter results. Letters such as `q` and `r` are part of the query.

### Viewer menu

| Key         | Action                                             |
| ----------- | -------------------------------------------------- |
| Up / Down   | Move the selection                                 |
| Enter       | Run the selected action                            |
| Esc or Left | Return to search with the same query and selection |
| Ctrl+Q      | Close the picker                                   |

The viewer menu ignores `q`. On a keyboard without Esc, use Left to go back
or Ctrl+Q to close the picker. If the picker is loading or shows a worktree
error, Esc and Ctrl+Q still close it.

### Preview pane

Use these keys to close the preview when it has focus.

| Viewer                                            | Close preview | Supports standard keyboard shortcuts?                              |
| ------------------------------------------------- | ------------- | ------------------------------------------------------------------ |
| `less`, `bat`, `batcat`, Leaf, `jless`, `csvlens` | `q`           | Yes, for navigation and search in read-only mode.                  |
| Kitty `icat`                                      | Any key       | No. Any key closes the image.                                      |
| [timg](https://github.com/hzeller/timg)           | Esc or Ctrl+Q | No. `timg` has no quit key, so Quick Open supplies both shortcuts. |

## Open a file from the command line

Run these commands in a Rex terminal. Use a path relative to the worktree root.

```sh
# Start a search or list files from the current pane.
rex-quick-open open --query readme
rex do quick_open_mentioned_file

# Choose a viewer, or go straight to bat.
rex-quick-open open --path README.md
rex-quick-open open --path README.md --viewer bat

# On Mac, copy a path or show a local file in Finder.
rex-quick-open open --path README.md --action copy-path
rex-quick-open open --path README.md --action finder
```

Use either `--action` or `--viewer` for a file. To copy a remote path to your
Mac, target the pane with the remote checkout.

### Target a specific terminal

If Rex cannot tell which pane to use, supply its session and block IDs.
Add `--server HOST` for a remote server.

```sh
rex-quick-open open --session SESSION --block BLOCK
rex-quick-open open --server HOST --session SESSION --block BLOCK
rex do quick_open_mentioned_file -s SESSION -b BLOCK
```

The CLI opens a floating picker. Run `rex-quick-open --help` for all options
or `rex-quick-open skill` to print the [agent instructions](../cmd/rex-quick-open/skills/rex-quick-open/SKILL.md).
You don’t need to install the skill.

## Read the last selection

Use the picker block ID returned when you opened Quick Open. After you
confirm a file, run this command to get the Rex host ID, worktree root
and relative path.

```sh
rex block call selection -b PICKER_BLOCK_ID -s SESSION
```

You can read the result after the picker closes until you reopen Quick Open
from that terminal. The result grants no file permissions.

To include a line range, add `--start-line` and optionally `--end-line`.
Line numbers start at 1 and affect only the selection metadata.

```sh
rex-quick-open open --path README.md --start-line 3 --end-line 5
```

## Install or upgrade Quick Open

Install Git and your viewers on the host with the checkout. Choose one setup
per host. If you use Amber, skip all `register` commands.

- **Standalone** — [Use mise](#install-with-mise), [download an archive](#install-without-mise) or [build from source](#build-from-source).
- **Amber** — [Install the plugin and helper](#install-with-amber) or [upgrade both](#upgrade-with-amber).
- **Remote checkout** — [Set up each Rex host](#install-on-a-remote-rex-host).

### Install with mise

Use the [latest release](https://github.com/jeremyhiggs/rex-quick-open/releases/latest)
on each host. If it predates 0.3.0, [build from source](#build-from-source)
to use both palette actions.

```sh
mise use -g github:jeremyhiggs/rex-quick-open@latest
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

If you use Amber, skip this step. Otherwise, run this command to add the actions to Rex.

```sh
~/.local/bin/rex-quick-open register
```

Mac builds are not signed with a Developer ID or notarized. Gatekeeper can
ask you to let them run.

### Build from source

From the repository root, run these commands to install a standalone build.

```sh
mise install
mise run build
mkdir -p ~/.local/bin
install -m 755 dist/rex-quick-open ~/.local/bin/rex-quick-open
~/.local/bin/rex-quick-open register
```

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

Add the `rex` CLI to the server’s PATH too. If Quick Open cannot find it,
actions that need the CLI report an error.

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
rex --autostart=false -S HOST run -s SESSION --focus=false --wait -- mise use -g github:jeremyhiggs/rex-quick-open@latest
rex --autostart=false -S HOST run -s SESSION --focus=false --wait -- mise x -- rex-quick-open register
```

If the remote host cannot use mise or access releases, use `rex cp` instead.
Verify the archive, then copy the executable. See [remote host setup](../cmd/rex-quick-open/skills/rex-quick-open/SKILL.md#set-up-a-remote-host).

## Troubleshoot Quick Open

### The palette has no Quick Open actions

For a standalone install, run `rex-quick-open register` on the checkout host
and the host that provides the palette. If you use a separate config file or
the server has stopped, run `rex-quick-open register --config PATH`. Reload
the config when that server starts.

With Amber, run `amber doctor` and [match the plugin and executable versions](#upgrade-with-amber).
If an action cannot find `rex`, add its directory to the server’s PATH and
restart the server.

### A file is missing or out of date

Press Ctrl+R in the search results. If Rex reports **Not a Git worktree**,
change to the checkout in the original terminal and reopen the picker.
For an ignored file, use [a link in terminal output](#open-a-file-mentioned-in-terminal-output).

### A viewer is unavailable

Check the reason in the viewer menu. Install the [right viewer](#match-a-viewer-to-the-file-type)
on the checkout host and check its version. If it works in your shell but
Quick Open cannot find it, check which PATH Quick Open uses.

- **Standalone** uses the PATH saved at registration. Run
  `rex-quick-open register` again after you change it.
- **Amber** uses the Rex server’s PATH. Add the viewer’s directory there
  and restart the server.

Quick Open does not run login scripts to find tools.
