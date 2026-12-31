# Develop Rex Quick Open

## Build and test

Run `mise install`, `mise run format`, and `mise run validate`.
To run just the Go, Lua and shell suites, use `mise run test`.
See the [test placement guidelines](../AGENTS.md#test-placement) when adding tests.

GitHub CI verifies the checksums of all four archives, then extracts and runs
each executable on its target platform. Sample builds passed live tests on Apple Silicon and Linux
x86-64. The tests included a preview from Mac to a Linux host.

Run `mise run build` to create `dist/rex-quick-open`.
[Install the local build](usage.md#build-from-source) to try it in Rex.

## Measure search performance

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

## Feature demos

Capture the same workflow at iPhone size, on a Linux desktop, and in the
native Mac client. Use a screenshot and a short recording for each layout.
Save the verified assets under `docs/assets/` and link them in the README
and PR. Close the disposable Rex sessions after capture.

Run `mise install` on the capture host. Both recording tasks use the same
FFmpeg version from `mise.toml`. Mise also supplies Node.js 24.

### Record a native Mac demo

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

On macOS, run `mise run capture:demo -- --mentioned` to record the Mentioned File
list in a native Rex window. It saves `mentioned-mac.mp4` and screenshots.
Look in `dist/mobile-focus/` for these files.

### Record browser demos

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

Both capture tasks save their output under `dist/mobile-focus/`.

The [Rex Block Capture skill](../skills/rex-block-capture/SKILL.md) covers the
capture workflow and includes the recorder for use in other Rex projects.

## Publish a release

To publish a release, update the version and add matching changelog notes.
Merge the PR into `main`. See [how releases work](release-and-installation.md).
