import assert from "node:assert/strict";
import { execFile, spawn } from "node:child_process";
import { once } from "node:events";
import {
  appendFile,
  mkdir,
  mkdtemp,
  rm,
  stat,
  writeFile,
} from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { setTimeout as sleep } from "node:timers/promises";
import { fileURLToPath, pathToFileURL } from "node:url";
import { promisify } from "node:util";
import {
  findBrowser,
  recordViewport,
  waitFor as waitForCapture,
} from "../skills/rex-block-capture/scripts/record-rex-viewport.mjs";
import {
  mentionCount,
  mentionedCommand,
  scrollToMention,
  selectedMention,
} from "./mentioned-demo.mjs";

const abort = new AbortController();
const { signal } = abort;
const executeFile = promisify(execFile);
const execute = (binary, args, options = {}) =>
  executeFile(binary, args, { ...options, signal });
const delay = (ms) => sleep(ms, undefined, { signal });
const waitFor = (read, description) =>
  waitForCapture(read, description, signal);
for (const name of ["SIGINT", "SIGTERM"]) {
  process.on(name, () => abort.abort());
}
const helper = fileURLToPath(
  new URL("../dist/rex-quick-open", import.meta.url),
);
const output = fileURLToPath(new URL("../dist/mobile-focus", import.meta.url));
const browser = findBrowser();
const recordVideo = process.argv.includes("--video");
const demoViewports = [
  {
    name: "iphone",
    width: 430,
    height: 932,
    bounds: [0, 0, 1, 1],
    mobile: true,
  },
  {
    name: "desktop",
    width: 1280,
    height: 800,
    bounds: [0.1, 0.1, 0.8, 0.66],
    mobile: false,
  },
];
let testSession;

const fixture = `
local platform = "ios"
local selected
rex.action({
  name = "quick_open_capture_selection",
  title = "Read the last tab selection",
  args = {},
  run = function()
    return selected or {}
  end,
})
rex.action({
  name = "quick_open_capture_platform",
  title = "Set the capture platform",
  args = { platform = "string" },
  run = function(_, args)
    platform = args.platform
    return {}
  end,
})
rex.client.inspect = function()
  return { client = { info = { platform = platform, kind = "app" } },
    actions = { { name = "session.select" }, { name = "client.keyboard.show" } } }
end
rex.client.perform = function(args)
  assert(args.action == "session.select" and args.args.session_id == args.session_id)
  local state = assert(rex.session.view({ session_id = args.session_id }))
  assert(state.active_window_id == args.args.window_id)
  for _, window in ipairs(state.windows) do
    if window.window_id == state.active_window_id then
      assert(window.focused_block_id == args.block_id)
      selected = { block = args.block_id, window = args.args.window_id }
      return { performed_by = args.client_id }
    end
  end
  error("Active tab missing")
end
`;

async function screenshot(work, name, capture, title, width, height) {
  const page = join(work, `${name}.html`);
  await writeFile(
    page,
    `<!doctype html><meta charset="utf-8"><style>
    *{box-sizing:border-box}html{background:#0f131a;color:#e5ecf6;font:16px system-ui}body{margin:0}
    main{margin:22px 18px;border:1px solid #42536b;border-radius:13px;overflow:hidden;background:#171e29}
    h1{font-size:16px;margin:0;padding:11px 12px;background:#263348}
    section{padding:10px 11px;overflow:hidden;font:13px/19px monospace;--vt-palette-7:#e5ecf6;--vt-palette-8:#9baac0}
    section div{font-family:inherit!important}
    </style><main><h1>${title}</h1><section>${capture}</section></main>`,
  );
  await execute(
    browser,
    [
      "--headless",
      "--no-sandbox",
      "--disable-dev-shm-usage",
      `--user-data-dir=${join(work, "chromium")}`,
      `--window-size=${width},${height}`,
      `--screenshot=${join(output, `${name}.png`)}`,
      pathToFileURL(page).href,
    ],
    { timeout: 20000 },
  );
}

async function capture(work, rx) {
  const checkout = join(work, "worktree");
  await mkdir(join(checkout, "docs"), { recursive: true });
  await mkdir(join(checkout, "dist"));
  await writeFile(join(checkout, ".gitignore"), "/dist/\n");
  await writeFile(join(checkout, "README.md"), "# Sample API\n");
  await writeFile(join(checkout, "docs", "network.md"), "# Network guide\n");
  await writeFile(join(checkout, "dist", "capture.txt"), "Generated capture\n");
  await execute("git", ["init", "-q"], { cwd: checkout });
  const command = recordVideo
    ? await mentionedCommand(checkout)
    : [
        "/bin/sh",
        "-c",
        "printf 'Sample API workspace\\nREADME.md:1\\ndocs/network.md:1\\n[Capture log](dist/capture.txt)\\n'; exec sleep 90",
      ];
  const terminal = JSON.parse(
    await rx(
      "new",
      "Quick Open focus test",
      "--json",
      "--cwd",
      checkout,
      "--shell=none",
      "--",
      ...command,
    ),
  );
  const session = terminal.session_id;
  testSession = session;
  const originWindow = terminal.initial_windows[0];
  const origin = originWindow.block_ids[0];
  const call = async (method, args) =>
    JSON.parse(await rx("api", "call", method, JSON.stringify(args)));
  const otherWindow = await call("session.new_window", {
    session_id: session,
    window_label: "Another tab",
    focus: false,
    layout: { block: { flavor: "com.superlogical.terminal.shell" } },
  });
  const action = (name) =>
    call("client.action", {
      action: name,
      session_id: session,
      block_id: origin,
      origin: "api",
      args: {},
    });
  const sessionView = () => call("session.view", { session_id: session });
  const view = async () => {
    const state = await sessionView();
    return state.windows.find(
      (window) => window.window_id === state.active_window_id,
    );
  };
  const restored = () =>
    waitFor(async () => {
      const state = await sessionView();
      if (state.active_window_id !== originWindow.window_id) return false;
      const terminal = state.windows.find(
        (window) => window.window_id === originWindow.window_id,
      );
      return (
        terminal.focused_block_id === origin &&
        state.windows.length === 2 &&
        state.windows.some(
          (window) => window.window_id === otherWindow.window_id,
        )
      );
    }, "the originating terminal and its sibling tab after dismissal");
  const blockArgs = (block) => ["-s", session, "-b", block];
  const resize = (block, columns, rows) =>
    rx(
      "block",
      "call",
      ...blockArgs(block),
      "resize",
      JSON.stringify({ columns, rows }),
    );
  const screen = (block, format = "text") =>
    rx("capture", ...blockArgs(block), "--trim", "--format", format);
  const key = (block, name) =>
    rx("send-key", ...blockArgs(block), "--action", "press", name);
  const shown = (block, text) =>
    waitFor(async () => (await screen(block)).includes(text), text);
  const backToSearch = async (block) => {
    await key(block, "esc");
    await shown(block, "matches");
    assert.equal((await view()).focused_block_id, block);
  };
  const frame = async (block, name, title, width = 430, height = 680) =>
    screenshot(work, name, await screen(block, "html"), title, width, height);

  async function open(name, columns = 43, rows = 25, mobile = true) {
    const { result, client_actions: actions } = await action(name);
    const picker = result.block_id;
    assert.deepEqual(
      (actions ?? []).map((entry) => entry.action),
      mobile ? ["client.keyboard.show"] : [],
    );
    assert.equal(result.window_id !== originWindow.window_id, mobile);
    const active = await view();
    assert.equal(active.window_id, result.window_id);
    assert.equal(active.focused_block_id, picker, "the picker must take focus");
    await resize(picker, columns, rows);
    return picker;
  }

  if (recordVideo) {
    for (const { name, ...layout } of demoViewports) {
      await call("client.action", {
        action: "quick_open_capture_platform",
        args: { platform: layout.mobile ? "ios" : "linux" },
      });
      await recordViewport(
        {
          ...layout,
          chrome: browser,
          signal,
          sessionTitle: "Sample API",
          blockTitle: "Quick Open Mentioned File",
          video: join(output, `mentioned-${name}.mp4`),
        },
        async (viewport, render, captureStill) => {
          await resize(origin, viewport.originColumns, viewport.originRows);
          await shown(origin, "Release checklist");
          let active = origin;
          let running = true;
          let streamError;
          const stream = (async () => {
            while (running) {
              const block = active;
              const html = await screen(block, "html").catch((error) => {
                if (running && block === active) throw error;
              });
              if (running && block === active) {
                await render(html, block !== origin);
              }
              await delay(75);
            }
          })().catch((error) => {
            streamError = error;
          });

          try {
            await delay(950);
            const picker = await open(
              "quick_open_mentioned_file",
              viewport.columns,
              viewport.rows,
              layout.mobile,
            );
            await shown(picker, `${mentionCount} of ${mentionCount} matches`);
            await shown(picker, "› Release checklist · ops/release.md");
            active = picker;
            await delay(1100);
            await scrollToMention(() => key(picker, "down"), delay);
            await shown(picker, `› ${selectedMention}`);
            await delay(1000);
            await captureStill(join(output, `mentioned-${name}.png`));
            await key(picker, "enter");
            await shown(picker, `Open with · ${selectedMention}`);
            await delay(1400);
            await backToSearch(picker);
            active = origin;
            await key(picker, "esc");
            await restored();
            await delay(850);
          } finally {
            running = false;
            await stream;
          }
          if (streamError) throw streamError;
        },
      );
    }
    return;
  }

  await resize(origin, 43, 25);
  await shown(origin, "docs/network.md:1");
  await frame(origin, "01-origin", "Agent terminal");
  const picker = await open("quick_open_mentioned_file");
  await shown(picker, "Capture log · dist/capture.txt");
  await shown(picker, "↑↓ move   enter open   esc/ctrl+q close");
  await frame(picker, "02-mentioned", "Quick Open Mentioned File");
  await resize(picker, 86, 14);
  await shown(picker, "ctrl+r refresh   ↑↓ move   enter open");
  await frame(
    picker,
    "mentioned-landscape",
    "Quick Open Mentioned File",
    830,
    390,
  );
  await resize(picker, 43, 25);
  await key(picker, "enter");
  await shown(picker, "Select a viewer");
  await shown(picker, "esc/← back");
  await frame(picker, "03-viewers", "Quick Open Mentioned File");
  await backToSearch(picker);
  await key(picker, "esc");
  await restored();
  await frame(origin, "04-restored", "Agent terminal");

  const regular = await open("quick_open_file");
  await shown(regular, "README.md");
  assert.ok(!(await screen(regular)).includes("dist/capture.txt"));
  await shown(regular, "Search");
  await frame(regular, "regular-picker", "Quick Open File");
  for (const char of ".md") await key(regular, char);
  await shown(regular, "2 of 2 matches");
  assert.equal((await screen(regular)).split("\n")[0].trim(), ".md");
  await frame(regular, "regular-query", "Quick Open File");
  await call("server.config_reload", {});
  await key(regular, "esc");
  await restored();
  await waitFor(async () => {
    const { result } = await action("quick_open_capture_selection");
    return result.block === origin && result.window === originWindow.window_id;
  }, "the iOS tab selection after a config reload");

  const linked = await open("quick_open_mentioned_file");
  await shown(linked, "Capture log · dist/capture.txt");
  await key(linked, "enter");
  await shown(linked, "Select a viewer");
  await key(linked, "enter");
  await waitFor(async () => {
    const selected = JSON.parse(
      await rx("block", "call", ...blockArgs(linked), "selection"),
    );
    return (
      selected.title === "Capture log" && selected.path === "dist/capture.txt"
    );
  }, "the selected generated file");
  await waitFor(async () => {
    const state = await sessionView();
    if (state.windows.length !== 2) return false;
    assert.ok(
      state.windows.some(
        (window) => window.window_id === otherWindow.window_id,
      ),
    );
    assert.equal(state.active_window_id, originWindow.window_id);
    const focused = state.windows.find(
      (window) => window.window_id === originWindow.window_id,
    ).focused_block_id;
    if (!focused || focused === origin || focused === linked) return false;
    const { block } = await call("session.describe_block", {
      session_id: session,
      block_id: focused,
    });
    return block.label === "Quick Open File — dist/capture.txt";
  }, "the focused file preview");
}

const work = await mkdtemp(join(tmpdir(), "rex-focus-"));
const endpoint = `unix://${join(work, "rex.sock")}`;
const config = join(work, "init.lua");
const env = Object.fromEntries(
  Object.entries(process.env).filter(([name]) => !/^(REX_|XDG_)/.test(name)),
);
for (const name of ["STATE", "DATA", "CACHE", "CONFIG"])
  env[`XDG_${name}_HOME`] = work;
env.XDG_RUNTIME_DIR = work;
let server;
let exited;
try {
  await mkdir(output, { recursive: true });
  await execute(helper, ["register", "--config", config], { env });
  await appendFile(config, fixture);
  const options = ["--autostart=false", "-S", endpoint, "--timeout", "4s"];
  server = spawn(
    "rex",
    [
      ...options,
      "server",
      "run",
      "--listen",
      endpoint,
      "--restore=false",
      "--state-dir",
      work,
      "--config",
      config,
    ],
    { env, stdio: "ignore" },
  );
  exited = new Promise((resolve) => server.once("close", resolve));
  await once(server, "spawn", { signal });
  await waitFor(
    async () =>
      (await stat(join(work, "rex.sock")).catch(() => null))?.isSocket(),
    "the test server",
  );
  const rx = async (...args) =>
    (await execute("rex", [...options, ...args], { env, timeout: 8000 }))
      .stdout;
  await capture(work, rx);
  console.log(
    recordVideo
      ? `Mentioned-file recordings saved in ${output}`
      : `Mobile focus checks passed. Screenshots saved in ${output}`,
  );
} finally {
  try {
    if (
      testSession &&
      server?.exitCode === null &&
      server.signalCode === null
    ) {
      const close = (...args) =>
        executeFile("rex", ["--autostart=false", "-S", endpoint, ...args], {
          env,
          timeout: 6000,
        });
      await close("kill", testSession);
      const { stdout } = await close("list", "--json");
      assert.ok(
        !JSON.parse(stdout).sessions.some((s) => s.session_id === testSession),
      );
    }
  } finally {
    if (server?.pid && server.exitCode === null && server.signalCode === null) {
      server.kill("SIGTERM");
      await Promise.race([exited, sleep(2000, undefined, { ref: false })]);
      if (server.exitCode === null && server.signalCode === null)
        server.kill("SIGKILL");
      await exited;
    }
    await rm(work, { recursive: true, force: true });
  }
}
