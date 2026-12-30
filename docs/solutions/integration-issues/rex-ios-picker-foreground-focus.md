---
title: Bring a Rex picker tab to the foreground on iOS
date: 2026-12-28
category: integration-issues
module: Quick Open
problem_type: integration_issue
component: frontend
symptoms:
  - The picker tab exists and has search results while the iPhone still shows the terminal.
  - A disposable Rex server reports that the picker has focus while the live client stays on the old tab.
root_cause: missing_workflow_step
resolution_type: code_fix
severity: medium
tags: [rex, ios, focus, picker, custom-blocks]
---

## Problem

An iPhone launch created a populated Quick Open tab, but the terminal stayed
visible. Block capture proved that the picker loaded. `session.view` identified
the active server window, and the user confirmed which tab the iPhone displayed.
Those checks answer separate questions.

## Cause

The launcher created a temporary tab and queued `session.select` with the
correct window ID. In the failing iPhone launch, that sequence left the
terminal selected. The disposable-server test passed because it checked the
server's state and the contents of the queued action. The native iOS tab
switch only became observable in a device test.

## Solution

1. Place the picker in a temporary tab on iOS. Keep track of the exact block
   and window IDs returned by Rex.
2. After placement, call `session.focus_block` with the picker block ID on
   the server that owns the block.
3. Ask the originating iOS client to run `session.select` via `client.perform`.
   Supply the target session and block IDs at the top level and the target
   session and window IDs in `args`. Use a short timeout and queue selection
   as a fallback if the client refuses or cannot respond.

On iOS, Rex runs palette actions on the server that owns the session. This
also applies when the session runs on a remote host. Both Quick Open actions
save the iOS client ID with the picker so it survives a config reload.

On close, Quick Open focuses the original pane or the preview and asks the
iOS client to select its tab. The picker plugin makes this call. A queued
action would go back to the plugin. If the phone declines the request, Rex
still sets server focus. You may need to select the tab on your phone.

## Regression checks

- In Lua, make placement leave focus on the terminal. Require explicit focus
  on the picker before client selection. Check the exact target IDs, refusal
  handling, and the return to the originating pane after dismissal.
- In the disposable-server test, start with an extra tab. Check that Escape
  returns from the viewer menu to file search. A second Escape closes the
  picker and restores the original tab. Exercise portrait and landscape sizes.
- On a device, launch the picker while the terminal is visible. Confirm that
  the picker comes forward and that dismissal returns to the same pane.

See the [Lua action tests](../../../cmd/rex-quick-open/tests/actions.lua), the
[mobile focus suite](../../../scripts/capture-mobile-focus.mjs), and the
[Rex Lua client API](https://www.superlogical.com/rex/docs/reference/lua).
