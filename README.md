# Rex Quick Open File

Search a local or remote Git worktree, or follow a file link in terminal
output. Quick Open shows a read-only preview beside your Rex terminal.

See the [usage guide](docs/usage.md), check the [keyboard shortcuts](docs/usage.md#keyboard-shortcuts) or read the [changelog](CHANGELOG.md).

## Install

Quick Open 0.3.0 requires **Rex Server 1.1.0 or later** on each host that
provides the action or runs the picker. Install Git on the checkout host.
Rex 1.1.0 preview 2 and later previews also work. Use Quick Open 0.2.0
with older servers.

If you use [Amber](docs/usage.md#install-with-amber), follow its setup guide
and skip registration. Otherwise, install with [mise](https://mise.jdx.dev)
on macOS or Linux.

```sh
mise use -g github:jeremyhiggs/rex-quick-open@latest
mise x -- rex-quick-open register
```

Repeat these commands to upgrade. If the [latest release](https://github.com/jeremyhiggs/rex-quick-open/releases/latest)
is older than 0.3.0, [build from source](docs/usage.md#build-from-source)
to use both actions.

[Install without mise](docs/usage.md#install-without-mise) · [Set up a remote host](docs/usage.md#install-on-a-remote-rex-host)

## Quick Open File

Use this when you know part of a filename or path and want to search the
whole worktree.

1. In a Rex terminal in your checkout, choose **Quick Open File** from the command palette.
2. Type part of the name. Use ↑ or ↓ to select a file and press Enter.
3. Choose a viewer and press Enter to open the preview.

![File search with the selected match highlighted](docs/assets/quick-open-search.png)

[Watch Quick Open File (MP4)](docs/assets/quick-open-demo.mp4) · [Viewer menu](docs/assets/quick-open-viewers.png) · [Preview](docs/assets/quick-open-preview.png)

## Quick Open Mentioned File

Use this when a build log or an agent reply mentions a file. You can search
the pane’s output and scrollback by link title or path.

1. Focus the pane with the output and choose **Quick Open Mentioned File** from the command palette.
2. Type part of the title or path, such as `handler` or `server.go`.
3. Press Enter on a match, choose a viewer and press Enter again.

![API request handler selected in the list of mentioned files](docs/assets/quick-open-mentioned-macos-desktop.png)

[Watch Quick Open Mentioned File (MP4)](docs/assets/quick-open-mentioned-macos-desktop.mp4)

Each demo scrolls through 48 labeled paths to `src/server.go:6`. The native
Mac demo also shows the preview. The iPhone and Linux recordings use live
Rex blocks on Linux.

| Layout                         | Screenshot                                                 | Recording                                                       |
| ------------------------------ | ---------------------------------------------------------- | --------------------------------------------------------------- |
| iPhone size, live block output | [View](docs/assets/quick-open-mentioned-iphone.png)        | [Watch MP4](docs/assets/quick-open-mentioned-iphone.mp4)        |
| Linux desktop, live overlay    | [View](docs/assets/quick-open-mentioned-linux-desktop.png) | [Watch MP4](docs/assets/quick-open-mentioned-linux-desktop.mp4) |
| Native macOS desktop           | [View](docs/assets/quick-open-mentioned-macos-desktop.png) | [Watch MP4](docs/assets/quick-open-mentioned-macos-desktop.mp4) |

## Guides

- [Find a file in terminal output](docs/usage.md#open-a-file-mentioned-in-terminal-output)
- [Choose a viewer for your file](docs/usage.md#choose-a-viewer)
- [Copy a path or reveal a file in Finder](docs/usage.md#copy-a-path-or-reveal-a-file-in-finder)
  · [Demo](docs/assets/quick-open-finder.mp4)
  · [Menu](docs/assets/quick-open-finder-action.png)
  · [Result](docs/assets/quick-open-finder-result.png)
- [Open a file from the command line](docs/usage.md#open-a-file-from-the-command-line)
- [Troubleshoot setup and search](docs/usage.md#troubleshoot-quick-open)
- [Test and record demos](docs/development.md) · [Release process](docs/release-and-installation.md)
