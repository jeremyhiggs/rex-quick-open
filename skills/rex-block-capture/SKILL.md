---
name: rex-block-capture
description: Record and verify live Rex block demos during development. Use for screenshots, screen recordings, and desktop or mobile viewport checks.
---

# Capture Rex Blocks

Use a temporary session with sample files. Record the live Rex client when
the demo needs to show the native interface. You can also render live block
output with `rex capture -s SESSION -b BLOCK --format html` and record that
view. Name the capture source when sharing the result.

## Feature capture matrix

Run the same Quick Open workflow in all three layouts.

| Layout        | Capture source                               |
| ------------- | -------------------------------------------- |
| iPhone        | Live Rex blocks at 430 × 932                 |
| Linux desktop | Live Rex overlay at 1280 × 800               |
| macOS desktop | A disposable window in the native Rex client |

Save a screenshot and a short recording for each layout. Put the verified
assets under `docs/assets/` and link them from the README and PR. Use the
[feature demo tasks](../../README.md#feature-demos). If a layout is pending,
record what blocked it.

## Recording workflow

Set the target viewport before recording. For a browser view, measure the
block's usable area and character cell size, then resize the Rex block to the
matching columns and rows. Run the interaction at each target size so the
layout and shortcuts can adapt. Save screenshots separately.

Show the real workflow. Open the picker and use the controls the demo covers
to reach a result. Choose a viewer and show what happens when you close the
picker. Check the block state and focus in Rex. Check the video size, then
play the clip to check the text and each step.

Save the files, then close each test session with `rex kill SESSION`. Include
sessions you used to run checks. Add `-S HOST` for a remote session, then run
`rex list` on the same host to verify cleanup. Leave the user's other sessions
open.

For a browser capture, import `recordViewport` from the bundled
[recorder](scripts/record-rex-viewport.mjs). It uses Node.js 22 or later,
Chrome, and FFmpeg.

Pass an MP4 path as `video` and set `width` and `height` for the target size.
The default is 430 × 932. Set `mobile: false` for a desktop viewport. You can
set `sessionTitle` and `blockTitle` for the demo. The callback receives the
viewport size, terminal and block dimensions, and two functions.
Call `render(html, overlay)` with live HTML from Rex.
Set `overlay` to true for the block in front. Call `captureStill(file)` to
save a PNG. Drive the Rex actions from the callback while the recorder runs.
